#include "fake2d/engine.h"
#include "fake2d/world_hash.h"
#include "fake2d/app_paths.h"
#include "fake2d/renderer.h"
#include "fake2d/script_host.h"

#include "platform/window.h"

#if defined(__EMSCRIPTEN__)
#include <cstdlib>
#include <cstring>
#endif
#include <algorithm>
#include <cstdint>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <string_view>
#include <vector>

#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#include <emscripten/html5.h>
#endif

namespace fake2d {

struct Engine::Impl {
    EngineConfig config;
    platform::Window window;
    Renderer renderer;
    ScriptHost script;
    ResourceManager resources;
    Input input;
    AudioEngine audio;
    ParticleSystem particles;
    PhysicsWorld physics;
    AnimationSystem animations;
    SkeletonSystem skeletons;
    TilemapLibrary tilemaps;
    UISystem ui;
    SafeAreaInsets safe_area{};
    SaveStore saves;
    Settings settings;
    EntityStore entities;
    I18n i18n;
    Achievements achievements;
    ModManager mods;
    Random random;
    bool running = false;
    /// Gameplay delta handed to scripts/systems (after time scale + hitstop).
    double delta_time = 0.0;
    double elapsed = 0.0;
    /// Global gameplay speed multiplier; hitstop temporarily forces it to 0.
    float time_scale = 1.0f;
    /// Remaining hit-stop time in real seconds.
    double hitstop_remaining = 0.0;
    double fps_smoothed = 0.0;
    double frame_ms = 0.0;
    std::uint64_t frame_index = 0;
    // Fixed-step accumulator: physics advances in whole `fixed_dt` steps so
    // simulation results never depend on the frame rate. `step_accumulator`
    // carries the leftover time into the next frame.
    double step_accumulator = 0.0;
    int last_physics_steps = 0;
    float interp_alpha = 1.0f;
    /// Demo the launcher asked to start next; consumed by the host entry point.
    std::string pending_relaunch;
    /// Set when script update() throws; Run() still finishes the frame budget
    /// (headless screenshots need that) but returns non-zero afterward.
    bool update_failed = false;
    InputRecorder input_recorder;
    InputReplay input_replay;
    bool recording_input = false;
    bool replaying_input = false;
    bool ui_owned_cursor = false;
    /// Frame clock carried between StepFrame() calls (see Engine::Run).
    std::chrono::steady_clock::time_point prev_frame_time{};
    bool run_finished = false;
    int run_result = 0;
};

Engine::Engine() : impl_(std::make_unique<Impl>()) {}

Engine::~Engine() {
    Shutdown();
}

bool Engine::Init(const EngineConfig &config) {
    impl_->config = config;
    if (impl_->config.save_dir.empty()) {
        // Platform-correct default instead of a CWD-relative "saves" folder.
        impl_->config.save_dir = AppPaths::SavesDir();
    }
    if (impl_->config.pin_rng) {
        impl_->random.Seed(impl_->config.rng_seed);
    }
    impl_->resources.SetStrictLoads(impl_->config.strict_assets);

    platform::WindowDesc desc;
    desc.title = impl_->config.title.c_str();
    desc.width = impl_->config.width;
    desc.height = impl_->config.height;
    desc.vsync = impl_->config.vsync;
    desc.headless = impl_->config.headless;
    desc.resizable = impl_->config.resizable;

    if (!impl_->window.Create(desc)) {
        return false;
    }
    if (impl_->config.min_width > 0 || impl_->config.min_height > 0) {
        impl_->window.SetMinSize(impl_->config.min_width,
                                 impl_->config.min_height);
    }
    const int design_w = impl_->config.design_width > 0 ? impl_->config.design_width
                                                        : impl_->config.width;
    const int design_h = impl_->config.design_height > 0 ? impl_->config.design_height
                                                         : impl_->config.height;
    impl_->renderer.SetDesignResolution(static_cast<float>(design_w),
                                        static_cast<float>(design_h));
    impl_->renderer.SetViewportScaleMode(impl_->config.viewport_scale_mode);
    if (!impl_->renderer.Init(impl_->window.Width(), impl_->window.Height())) {
        return false;
    }
    impl_->renderer.Resize(impl_->window.FramebufferWidth(),
                           impl_->window.FramebufferHeight(),
                           impl_->window.Width(), impl_->window.Height(),
                           impl_->window.ContentScale());
    impl_->input.SetViewportLayout(impl_->renderer.GetViewportLayout());
    impl_->input.Attach(impl_->window.Handle());
    impl_->window.SetImeCompositionHandler(&impl_->input, [](void *user, const char *utf8, int bytes) {
        auto *input = static_cast<Input *>(user);
        if (!input) {
            return;
        }
        if (utf8 == nullptr || bytes <= 0) {
            input->ClearComposition();
        } else {
            input->SetComposition(std::string_view(utf8, static_cast<size_t>(bytes)));
        }
    });

    if (!impl_->config.record_path.empty() && !impl_->config.replay_path.empty()) {
        std::fprintf(stderr,
                     "fake2d: --record and --replay are mutually exclusive\n");
        return false;
    }
    if (!impl_->config.replay_path.empty()) {
        if (!impl_->input_replay.Load(impl_->config.replay_path)) {
            return false;
        }
        impl_->replaying_input = true;
    }
    if (!impl_->config.record_path.empty()) {
        // Pre-size for a few minutes at 60 Hz; Capture grows without heap
        // traffic until this is exhausted.
        impl_->input_recorder.Begin(16 * 1024, impl_->config.fixed_dt);
        impl_->recording_input = true;
    }

    if (!impl_->script.Init()) {
        return false;
    }
    impl_->script.BindEngine(this);

    // Audio is optional: a headless CI box without a device simply disables
    // playback and every Play() becomes a no-op.
    impl_->audio.Init();

    // UI reads the input snapshot and viewport every frame.
    impl_->ui.Bind(&impl_->input, &impl_->renderer.GetCamera(), &impl_->renderer);
    impl_->ui.SetImeRectCallback([this](const Rect &caret_logical) {
        if (!impl_) {
            return;
        }
        const Vec2 wp = impl_->ui.LogicalToWindow({caret_logical.x, caret_logical.y});
        const float h = caret_logical.height * impl_->ui.Scale();
        impl_->window.SetImeCursorRect(static_cast<int>(wp.x), static_cast<int>(wp.y),
                                       static_cast<int>(h));
    });

    // Gameplay reads contacts once per frame, but the fixed-step loop may
    // step the world several times in a frame: accumulate so no event is
    // dropped between reads (cleared at the top of each frame).
    impl_->physics.SetEventAccumulation(true);

    // Optional localization: an explicit directory wins, otherwise a packaged
    // <resource root>/assets/lang is picked up automatically.
    std::string language_dir = impl_->config.localization_dir;
    if (language_dir.empty()) {
        std::error_code ec;
        const std::string candidate = AppPaths::Resolve("assets/lang");
        if (std::filesystem::is_directory(candidate, ec)) {
            language_dir = candidate;
        }
    }
    if (!language_dir.empty()) {
        impl_->i18n.LoadDirectory(language_dir, impl_->config.language);
    }

#if defined(FAKE2D_WITH_FAKELUA) && FAKE2D_WITH_FAKELUA
    if (!impl_->config.script_entry.empty()) {
#if defined(__EMSCRIPTEN__)
        // Web default is FakeLua JIT_WASM compiled by the page (see
        // script_host_web_jit.cpp); --interp / ?jit=interp selects JIT_INTERP.
        const char *web_jit = std::getenv("FAKE2D_WEB_JIT");
        if (!impl_->config.script_jit && (web_jit == nullptr || std::strcmp(web_jit, "wasm") != 0)) {
            impl_->script.PreferInterpreter();
        }
#else
        if (!impl_->config.script_jit) {
            impl_->script.PreferInterpreter();
        }
#endif
        if (!impl_->script.CompileFile(impl_->config.script_entry)) {
            std::fprintf(stderr, "fake2d: warning: script entry compile failed, continuing without scripts\n");
        }
    }
#endif

    impl_->running = true;
    return true;
}

#if defined(__EMSCRIPTEN__)
struct Engine::WebLoopState {
    Engine *engine;
    int max_frames;
};

#endif

void Engine::BeginFrames() {
    impl_->prev_frame_time = std::chrono::steady_clock::now();
    impl_->run_finished = false;
    impl_->run_result = 0;
}

bool Engine::StepFrame(int max_frames) {
    if (!impl_->running || impl_->run_finished) {
        return false;
    }
    using clock = std::chrono::steady_clock;
    if (impl_->window.ShouldClose() ||
        (max_frames > 0 && impl_->frame_index >= static_cast<std::uint64_t>(max_frames))) {
        return false;
    }
    {
        auto &prev = impl_->prev_frame_time;
        const auto now = clock::now();
        const double real_dt = std::chrono::duration<double>(now - prev).count();
        prev = now;
        impl_->frame_ms = real_dt * 1000.0;
        if (real_dt > 0.0) {
            const double fps = 1.0 / real_dt;
            // ~10-frame smoothing so a single hitch does not make the read-out
            // jump around; the first frame seeds the average.
            impl_->fps_smoothed = impl_->fps_smoothed <= 0.0
                                      ? fps
                                      : impl_->fps_smoothed * 0.9 + fps * 0.1;
        }
        // Gameplay time: a hitstop burns real time while forcing dt to 0; otherwise
        // the configured time scale multiplies the frame delta. Everything that
        // auto-advances (physics, animations, particles, tiles, camera effects,
        // scripts) reads this value, so the whole world freezes together.
        //
        // A headless run can opt into a fixed simulation clock: then one frame
        // is exactly `fixed_dt` seconds of gameplay no matter how fast the host
        // renders, so `--frames N` is a deterministic time budget and frame-count
        // CI gates behave the same on llvmpipe and CGL.
        const bool use_fixed_sim =
            impl_->config.headless && impl_->config.fixed_sim_dt &&
            impl_->config.fixed_dt > 0.0f;
        const double base_dt =
            use_fixed_sim ? static_cast<double>(impl_->config.fixed_dt) : real_dt;
        double scaled_dt = base_dt * static_cast<double>(impl_->time_scale);
        if (impl_->hitstop_remaining > 0.0) {
            impl_->hitstop_remaining -= base_dt;
            if (impl_->hitstop_remaining < 0.0) {
                impl_->hitstop_remaining = 0.0;
            }
            scaled_dt = 0.0;
        }
        impl_->delta_time = scaled_dt;

        impl_->window.PollEvents();
        if (impl_->window.RefreshSize()) {
            // Live window resize / monitor DPI change (e.g. dragged between
            // Retina and external displays, or mobile screen rotation).
            impl_->renderer.Resize(impl_->window.FramebufferWidth(),
                                   impl_->window.FramebufferHeight(),
                                   impl_->window.Width(), impl_->window.Height(),
                                   impl_->window.ContentScale());
            impl_->input.SetViewportLayout(impl_->renderer.GetViewportLayout());
        }
        if (impl_->replaying_input) {
            // Device poll skipped: the fixture owns the snapshot for this
            // frame index (last sample is held past the end).
            (void)impl_->input_replay.Apply(impl_->frame_index, impl_->input);
        } else {
            impl_->input.NewFrame(impl_->window.Handle());
            if (impl_->recording_input) {
                impl_->input_recorder.Capture(impl_->frame_index, impl_->input);
            }
        }
        impl_->ui.NewFrame();
        impl_->elapsed += impl_->delta_time;
        // Custom shaders that declare `u_time` are stamped from this, so an
        // animated pass advances on its own instead of every script feeding
        // the uniform by hand.
        impl_->renderer.SetTime(static_cast<float>(impl_->elapsed));

        // Advance gameplay systems; scripts read results / emit per frame.
        impl_->renderer.GetCamera().UpdateEffects(static_cast<float>(impl_->delta_time));
        impl_->particles.Update(static_cast<float>(impl_->delta_time));
        impl_->animations.Update(static_cast<float>(impl_->delta_time));
        // Skeletons ride the same clock, so a rig and a frame clip on
        // the same character cannot drift apart over a long session.
        impl_->skeletons.Update(static_cast<float>(impl_->delta_time));
        // Animated tiles ride their own clock, like the animator and unlike
        // a script-fed uniform: water and torches loop with no bookkeeping.
        impl_->tilemaps.AdvanceAll(static_cast<float>(impl_->delta_time));

        // Physics: fixed-step accumulator (config.fixed_dt <= 0 keeps the
        // legacy single variable-dt step). Frames that do not reach a whole
        // step still refresh the contact buffers with a zero-dt pass, so
        // gameplay never sees a stale or replayed event set. Events raised by
        // every step of this frame accumulate until the next frame's clear,
        // so a multi-step frame never hides a began/ended from gameplay.
        impl_->physics.ClearFrameEvents();
        if (impl_->config.fixed_dt > 0.0f) {
            const double fixed = static_cast<double>(impl_->config.fixed_dt);
            // A stall (tab suspended, breakpoint) must not dump seconds of
            // simulation into one frame.
            impl_->step_accumulator += impl_->delta_time > 0.25 ? 0.25 : impl_->delta_time;
            int steps = 0;
            while (impl_->step_accumulator >= fixed &&
                   steps < impl_->config.max_physics_steps) {
                impl_->physics.Step(static_cast<float>(fixed));
                impl_->step_accumulator -= fixed;
                ++steps;
            }
            if (steps == 0) {
                impl_->physics.Step(0.0f);
            } else if (steps == impl_->config.max_physics_steps) {
                // Spiral-of-death guard: drop the backlog instead of
                // accumulating debt we can never pay back.
                impl_->step_accumulator = 0.0;
            }
            impl_->last_physics_steps = steps;
            impl_->interp_alpha = static_cast<float>(impl_->step_accumulator / fixed);
            impl_->physics.SetInterpAlpha(impl_->interp_alpha);
        } else {
            impl_->physics.Step(static_cast<float>(impl_->delta_time));
            impl_->last_physics_steps = 1;
            impl_->interp_alpha = 1.0f;
            impl_->physics.SetInterpAlpha(1.0f);
        }

        // Clear color cycles slightly so the skeleton window is visibly alive.
        const float t = static_cast<float>(impl_->frame_index) * 0.01f;
        const float r = 0.08f + 0.02f * (t - static_cast<int>(t));
        impl_->renderer.BeginFrame(r, 0.10f, 0.14f);

        // Script update then arena reset — FakeLua per-frame contract.
        // Keep looping after a failure so --frames N / screenshots still run;
        // remember it so Run() exits non-zero once the budget ends.
        if (!impl_->script.CallUpdate(impl_->delta_time)) {
            impl_->update_failed = true;
        }
        impl_->script.ResetFrame();

        if (impl_->config.hot_reload) {
            impl_->script.PollHotReload();
        }
        if (impl_->config.on_frame) {
            impl_->config.on_frame(*this);
        }

        const int desired_cursor = impl_->ui.DesiredCursorShape();
        if (desired_cursor > 0) {
            impl_->window.SetCursorShape(desired_cursor);
            impl_->ui_owned_cursor = true;
        } else if (impl_->ui_owned_cursor) {
            impl_->window.SetCursorShape(0);
            impl_->ui_owned_cursor = false;
        }

        impl_->renderer.EndFrame();
        impl_->window.SwapBuffers();

        ++impl_->frame_index;
    }
    // Keep going unless this frame closed the window or used up the budget.
    return !impl_->window.ShouldClose() &&
           !(max_frames > 0 && impl_->frame_index >= static_cast<std::uint64_t>(max_frames));
}

int Engine::FinishFrames() {
    if (impl_->run_finished) {
        return impl_->run_result;
    }
    impl_->run_finished = true;
    if (impl_->recording_input) {
        if (!impl_->input_recorder.Save(impl_->config.record_path)) {
            Shutdown();
            impl_->run_result = 1;
            return 1;
        }
        std::fprintf(stderr,
                     "fake2d: wrote %zu input samples to '%s'\n",
                     impl_->input_recorder.Size(),
                     impl_->config.record_path.c_str());
    }

    Shutdown();
    impl_->run_result = impl_->update_failed ? 1 : 0;
    return impl_->run_result;
}

int Engine::Run(int max_frames) {
    if (!impl_->running) {
        return 1;
    }
    BeginFrames();
#if defined(__EMSCRIPTEN__)
    // The browser owns the event loop: hand one-frame steps to
    // requestAnimationFrame through emscripten_set_main_loop and unwind out of
    // main without returning (simulate_infinite_loop = 1). No Asyncify needed.
    // The host entry point performs demo switching / relaunch from the loop
    // callback via StepFrame/FinishFrames directly; Run() on the web is for
    // simple single-session programs.
    WebLoopState *state = new WebLoopState{this, max_frames};
    emscripten_set_main_loop_arg(&Engine::WebLoopTick, state, 0, 1);
    return 0;  // unreachable
#else
    while (StepFrame(max_frames)) {
    }
    return FinishFrames();
#endif
}

#if defined(__EMSCRIPTEN__)
void Engine::WebLoopTick(void *arg) {
    auto *state = static_cast<WebLoopState *>(arg);
    if (!state->engine->StepFrame(state->max_frames)) {
        const int rc = state->engine->FinishFrames();
        emscripten_cancel_main_loop();
        delete state;
        // Leave the page alive (canvas keeps the last frame) but report the
        // status the desktop Run() would have returned.
        emscripten_force_exit(rc);
    }
}
#endif

double Engine::PhysicsDt() const {
    return impl_->config.fixed_dt > 0.0f
               ? static_cast<double>(impl_->config.fixed_dt)
               : impl_->delta_time;
}

int Engine::PhysicsStepsLastFrame() const {
    return impl_->last_physics_steps;
}

double Engine::InterpAlpha() const {
    return static_cast<double>(impl_->interp_alpha);
}

void Engine::Shutdown() {
    if (!impl_) {
        return;
    }
    impl_->running = false;
    impl_->particles.Clear();
    impl_->physics.Clear();
    impl_->animations.Clear();
    impl_->skeletons.Clear();
    impl_->tilemaps.Clear();
    impl_->audio.Shutdown();
    impl_->resources.Clear();
    impl_->script.Shutdown();
    impl_->renderer.Shutdown();
    impl_->window.Destroy();
}

void Engine::SetFrameCallback(std::function<void(Engine &)> callback) {
    impl_->config.on_frame = std::move(callback);
}

void Engine::RequestQuit() {
    impl_->window.SetShouldClose(true);
}

void Engine::RequestRelaunch(std::string_view demo) {
    impl_->pending_relaunch = std::string(demo);
    impl_->window.SetShouldClose(true);
}

std::string Engine::PendingRelaunch() const {
    return impl_->pending_relaunch;
}

void Engine::SetWindowTitle(std::string_view title) {
    impl_->window.SetTitle(std::string(title).c_str());
}

void Engine::SetFullscreen(bool fullscreen) {
    impl_->window.SetFullscreen(fullscreen);
}

bool Engine::IsFullscreen() const {
    return impl_ && impl_->window.IsFullscreen();
}

int Engine::WindowWidth() const {
    return impl_ ? impl_->window.Width() : 0;
}

int Engine::WindowHeight() const {
    return impl_ ? impl_->window.Height() : 0;
}

void Engine::SetViewportScaleMode(ViewportScaleMode mode) {
    if (!impl_) {
        return;
    }
    impl_->renderer.SetViewportScaleMode(mode);
    impl_->input.SetViewportLayout(impl_->renderer.GetViewportLayout());
}

ViewportScaleMode Engine::GetViewportScaleMode() const {
    return impl_ ? impl_->renderer.GetViewportScaleMode() : ViewportScaleMode::FitLetterbox;
}

void Engine::SetDesignResolution(int width, int height) {
    if (!impl_ || width <= 0 || height <= 0) {
        return;
    }
    impl_->renderer.SetDesignResolution(static_cast<float>(width), static_cast<float>(height));
    impl_->input.SetViewportLayout(impl_->renderer.GetViewportLayout());
}

const ViewportLayout &Engine::GetViewportLayout() const {
    static const ViewportLayout kDefault{};
    return impl_ ? impl_->renderer.GetViewportLayout() : kDefault;
}

void Engine::SetLetterboxColor(const Color &color) {
    if (impl_) {
        impl_->renderer.SetLetterboxColor(color);
    }
}

void Engine::SetSafeAreaInsets(const SafeAreaInsets &insets) {
    if (!impl_) {
        return;
    }
    impl_->safe_area = insets;
    impl_->ui.SetSafeAreaInsets(insets.left, insets.top, insets.right, insets.bottom);
}

SafeAreaInsets Engine::GetSafeAreaInsets() const {
    return impl_ ? impl_->safe_area : SafeAreaInsets{};
}

void Engine::SetWindowSize(int width, int height) {
    if (impl_) {
        impl_->window.SetSize(width, height);
    }
}

void Engine::SetWindowResizable(bool resizable) {
    if (impl_) {
        impl_->window.SetResizable(resizable);
    }
}

bool Engine::WindowResizable() const {
    return impl_ && impl_->window.Resizable();
}

void Engine::SetMinWindowSize(int width, int height) {
    if (impl_) {
        impl_->window.SetMinSize(width, height);
    }
}

void Engine::SetCursorShape(int shape) {
    if (impl_) {
        impl_->ui_owned_cursor = false;
        impl_->window.SetCursorShape(shape);
    }
}

int Engine::WindowCursorShape() const {
    return impl_ ? impl_->window.CursorShape() : 0;
}

Rect Engine::WindowImeCursorRect() const {
    if (!impl_) {
        return {};
    }
    const auto r = impl_->window.ImeCursorRect();
    return {static_cast<float>(r.x), static_cast<float>(r.y), 2.0f, static_cast<float>(r.height)};
}

void Engine::SetWindowIcon(const unsigned char *rgba, int width, int height) {
    if (impl_) {
        impl_->window.SetIcon(rgba, width, height);
    }
}

void Engine::SetVSync(bool enabled) {
    if (impl_) {
        impl_->window.SetVSync(enabled);
    }
}

bool Engine::VSync() const {
    return impl_ && impl_->window.VSync();
}

bool Engine::WindowFocused() const {
    return impl_ && impl_->window.IsFocused();
}

std::vector<Engine::VideoMode> Engine::VideoModes() const {
    std::vector<VideoMode> out;
    if (!impl_) {
        return out;
    }
    for (const auto &m : impl_->window.VideoModes()) {
        out.push_back({m.width, m.height, m.refresh_hz});
    }
    return out;
}

void Engine::PumpWindowFrame() {
    if (impl_) {
        impl_->window.PumpFrame();
    }
}

bool Engine::IsRunning() const {
    return impl_ && impl_->running;
}

double Engine::DeltaTime() const {
    return impl_ ? impl_->delta_time : 0.0;
}

double Engine::TimeElapsed() const {
    return impl_ ? impl_->elapsed : 0.0;
}

void Engine::SetTimeScale(float scale) {
    if (!impl_) {
        return;
    }
    impl_->time_scale = std::clamp(scale, 0.0f, 100.0f);
}

float Engine::TimeScale() const {
    return impl_ ? impl_->time_scale : 1.0f;
}

void Engine::Hitstop(float seconds) {
    if (!impl_ || seconds <= 0.0f) {
        return;
    }
    // Overlapping impacts extend the freeze instead of shortening it.
    impl_->hitstop_remaining =
        std::max(impl_->hitstop_remaining, static_cast<double>(seconds));
}

const Input &Engine::GetInput() const {
    return impl_->input;
}

Input &Engine::GetInput() {
    return impl_->input;
}

std::uint64_t Engine::FrameIndex() const {
    return impl_ ? impl_->frame_index : 0;
}

bool Engine::AiInput() const {
    return impl_ && impl_->config.ai_input;
}

bool Engine::IsRecordingInput() const {
    return impl_ && impl_->recording_input;
}

bool Engine::IsReplayingInput() const {
    return impl_ && impl_->replaying_input;
}


WorldHashParts Engine::WorldHash() const {
    return ComputeWorldHash(*this);
}

Renderer &Engine::GetRenderer() {
    return impl_->renderer;
}

const Renderer &Engine::GetRenderer() const {
    return impl_->renderer;
}

ResourceManager &Engine::GetResources() {
    return impl_->resources;
}

const ResourceManager &Engine::GetResources() const {
    return impl_->resources;
}

std::size_t Engine::FailedAssetLoads() const {
    return impl_->resources.FailedLoads();
}

AudioEngine &Engine::GetAudio() {
    return impl_->audio;
}

const AudioEngine &Engine::GetAudio() const {
    return impl_->audio;
}

ParticleSystem &Engine::GetParticles() {
    return impl_->particles;
}

const ParticleSystem &Engine::GetParticles() const {
    return impl_->particles;
}

PhysicsWorld &Engine::GetPhysics() {
    return impl_->physics;
}

const PhysicsWorld &Engine::GetPhysics() const {
    return impl_->physics;
}

SkeletonSystem &Engine::GetSkeletons() {
    return impl_->skeletons;
}

const SkeletonSystem &Engine::GetSkeletons() const {
    return impl_->skeletons;
}

AnimationSystem &Engine::GetAnimations() {
    return impl_->animations;
}

const AnimationSystem &Engine::GetAnimations() const {
    return impl_->animations;
}

TilemapLibrary &Engine::GetTilemaps() {
    return impl_->tilemaps;
}

const TilemapLibrary &Engine::GetTilemaps() const {
    return impl_->tilemaps;
}

UISystem &Engine::GetUI() {
    return impl_->ui;
}

const UISystem &Engine::GetUI() const {
    return impl_->ui;
}

Settings &Engine::GetSettings() {
    return impl_->settings;
}

const Settings &Engine::GetSettings() const {
    return impl_->settings;
}

SaveStore &Engine::GetSaves() {
    return impl_->saves;
}

I18n &Engine::GetI18n() {
    return impl_->i18n;
}

const I18n &Engine::GetI18n() const {
    return impl_->i18n;
}

Achievements &Engine::GetAchievements() {
    return impl_->achievements;
}

const Achievements &Engine::GetAchievements() const {
    return impl_->achievements;
}

ModManager &Engine::GetMods() {
    return impl_->mods;
}

const ModManager &Engine::GetMods() const {
    return impl_->mods;
}

Random &Engine::GetRandom() {
    return impl_->random;
}

const Random &Engine::GetRandom() const {
    return impl_->random;
}

double Engine::Fps() const {
    return impl_->fps_smoothed;
}

double Engine::FrameMs() const {
    return impl_->frame_ms;
}

const SaveStore &Engine::GetSaves() const {
    return impl_->saves;
}

EntityStore &Engine::GetEntities() {
    return impl_->entities;
}

const EntityStore &Engine::GetEntities() const {
    return impl_->entities;
}

const std::string &Engine::SaveDir() const {
    return impl_->config.save_dir;
}

} // namespace fake2d
