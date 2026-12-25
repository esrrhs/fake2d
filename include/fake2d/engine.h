#pragma once

#include "fake2d/animation.h"
#include "fake2d/skeleton.h"
#include "fake2d/achievements.h"
#include "fake2d/audio.h"
#include "fake2d/entity_store.h"
#include "fake2d/i18n.h"
#include "fake2d/input.h"
#include "fake2d/input_recording.h"
#include "fake2d/mod.h"
#include "fake2d/particle.h"
#include "fake2d/physics.h"
#include "fake2d/renderer.h"
#include "fake2d/resource_manager.h"
#include "fake2d/rng.h"
#include "fake2d/save_store.h"
#include "fake2d/settings.h"
#include "fake2d/tilemap.h"
#include "fake2d/ui.h"
#include "fake2d/version.h"
#include "fake2d/viewport.h"
#include "fake2d/world_hash.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace fake2d {

class Engine;

struct EngineConfig {
    std::string title = "fake2d";
    int width = 1280;
    int height = 720;
    bool vsync = true;
    bool headless = false;
    /// `--ai`: hand the controls to the attract driver. A demo that carries a
    /// script-side policy reads this through `ai_mode()` and switches itself
    /// on; for the demos that have no policy the host injects a generic key
    /// and pointer rhythm instead (see examples/hello/main.cpp).
    bool ai_input = false;
    /// Start resizable; games can toggle it later with SetWindowResizable().
    bool resizable = true;
    /// Minimum user-resizable size (0 = no constraint).
    int min_width = 0;
    int min_height = 0;
    /// Responsive viewport scaling policy (default FitLetterbox keeps games
    /// undistorted and unclipped across desktop, phone portrait/landscape, and tablets).
    ViewportScaleMode viewport_scale_mode = ViewportScaleMode::FitLetterbox;
    /// Reference design resolution for viewport scaling (0 = use width/height).
    int design_width = 0;
    int design_height = 0;
    /// Relative path to the FakeLua entry script (e.g. scripts/game.lua).
    std::string script_entry = "scripts/game.lua";
    /// Watch the entry script's mtime and hot-reload it on change.
    bool hot_reload = false;
    /// Compile scripts with the GCC JIT backend. The JIT spends seconds turning
    /// a script into native code before the first frame, which pays for itself
    /// in a game that runs for hours and not at all in a demo someone wants to
    /// look at now — so a windowed demo or launcher run clears this and goes
    /// straight to the interpreter. Same program, same semantics, called
    /// through the VM.
    bool script_jit = true;
    /// Directory holding save slots. Empty (the default) resolves to
    /// `AppPaths::SavesDir()` — the per-user save directory — so games write
    /// where the platform expects. Set an explicit path for portable builds.
    std::string save_dir;
    /// Directory with `<code>.tsv` language packs. Empty (the default) tries
    /// `<resource root>/assets/lang` when that directory exists.
    std::string localization_dir;
    /// Language activated after the packs load (empty = the first pack).
    std::string language = "en";
    /// Fixed physics timestep in seconds. Physics advances in whole steps of
    /// this size (accumulator + max_physics_steps guard), so simulation
    /// results never depend on the frame rate. `<= 0` restores the legacy
    /// single variable-dt step per frame.
    float fixed_dt = 1.0f / 60.0f;
    /// Headless only: advance the whole simulation (scripts, camera, particles,
    /// tiles, shader time) by exactly `fixed_dt` per frame instead of the
    /// measured frame delta. A `--frames N` budget then means N * fixed_dt
    /// seconds of gameplay on every host, so a frame-count gate cannot flip
    /// when CI renders slower (llvmpipe + Xvfb) than a local machine (CGL).
    bool fixed_sim_dt = false;
    /// Upper bound of fixed steps simulated in one frame (spiral-of-death
    /// guard). Leftover backlog is dropped, never carried over.
    int max_physics_steps = 5;
    /// Optional per-frame C++ hook, invoked after the script update and
    /// before the frame is flushed (e.g. to draw a scene graph).
    std::function<void(Engine &)> on_frame;
    /// When non-empty, capture every frame's Input snapshot into this path
    /// (F2IR) when Run() finishes. Mutually exclusive with replay_path.
    std::string record_path;
    /// When non-empty, feed Input from this F2IR recording instead of the
    /// device. Mutually exclusive with record_path.
    std::string replay_path;
    /// When true, `Init` seeds `GetRandom()` with `rng_seed` so a run (or a
    /// replay) starts from a pinned stream. Scripts may still call
    /// `rng_seed` later; this only sets the starting state.
    bool pin_rng = false;
    std::uint64_t rng_seed = 0;
    /// Report (and count) file-backed texture loads that fail instead of
    /// silently handing scripts handle 0. The host's packaged-build gate turns
    /// this on so a missing shipped asset is visible in CI, not a quiet
    /// fallback to the procedural painters.
    bool strict_assets = false;
};

/// Host-owned engine: window + renderer + FakeLua state.
/// Game data lives in C++; scripts orchestrate per-frame logic then Reset().
class Engine {
public:
    Engine();
    ~Engine();

    Engine(const Engine &) = delete;
    Engine &operator=(const Engine &) = delete;

    /// Create window, GL context, FakeLua state, compile entry script.
    bool Init(const EngineConfig &config);

    /// Run until the window closes or max_frames is reached (0 = run indefinitely).
    /// Returns 1 if any script update() threw (the loop still finishes so
    /// headless frame budgets and screenshots can complete).
    int Run(int max_frames = 0);

    /// Host-driven frame loop, for embedders that own the event loop (the
    /// browser build drives these from emscripten_set_main_loop). Call
    /// BeginFrames() once, StepFrame() once per frame until it returns false,
    /// then FinishFrames() which performs the same end-of-run work as Run()
    /// (input recording save, Shutdown) and returns Run()'s status.
#if defined(__EMSCRIPTEN__)
    struct WebLoopState;
    static void WebLoopTick(void *arg);
#endif
    void BeginFrames();
    bool StepFrame(int max_frames = 0);
    int FinishFrames();

    void Shutdown();

    /// Set/replace the per-frame C++ hook (usable any time, including after Init).
    void SetFrameCallback(std::function<void(Engine &)> callback);

    // --- window control (safe no-ops in headless runs) ---
    /// Ask the host window to close after this frame; ends Run().
    void RequestQuit();
    /// Close this session and ask the host to start another demo instead.
    /// The launcher uses this: the host re-execs itself with `--<demo>-demo`,
    /// so switching demos never has to unwind a live engine.
    void RequestRelaunch(std::string_view demo);
    /// The demo requested by RequestRelaunch, empty when the user did not pick
    /// one. Only the host entry point reads this.
    [[nodiscard]] std::string PendingRelaunch() const;
    /// Replace the OS title bar text.
    void SetWindowTitle(std::string_view title);
    /// Enter/leave borderless fullscreen on the primary monitor.
    void SetFullscreen(bool fullscreen);
    [[nodiscard]] bool IsFullscreen() const;
    [[nodiscard]] int WindowWidth() const;
    [[nodiscard]] int WindowHeight() const;
    /// Responsive viewport scaling and safe-area controls.
    void SetViewportScaleMode(ViewportScaleMode mode);
    [[nodiscard]] ViewportScaleMode GetViewportScaleMode() const;
    void SetDesignResolution(int width, int height);
    [[nodiscard]] const ViewportLayout &GetViewportLayout() const;
    void SetLetterboxColor(const Color &color);
    void SetSafeAreaInsets(const SafeAreaInsets &insets);
    [[nodiscard]] SafeAreaInsets GetSafeAreaInsets() const;
    /// Resize the OS window (logical points); the renderer follows on the
    /// next frame through the normal resize path.
    void SetWindowSize(int width, int height);
    void SetWindowResizable(bool resizable);
    [[nodiscard]] bool WindowResizable() const;
    void SetMinWindowSize(int width, int height);
    /// Cursor shape: 0 arrow, 1 ibeam, 2 crosshair, 3 hand, 4 hresize,
    /// 5 vresize.
    void SetCursorShape(int shape);
    [[nodiscard]] int WindowCursorShape() const;
    /// Last native IME candidate rect pushed to the OS window (window points, top-left origin).
    [[nodiscard]] Rect WindowImeCursorRect() const;
    /// Window icon from 32-bit RGBA pixels (top-left). No-op when headless.
    void SetWindowIcon(const unsigned char *rgba, int width, int height);
    void SetVSync(bool enabled);
    [[nodiscard]] bool VSync() const;
    [[nodiscard]] bool WindowFocused() const;
    struct VideoMode {
        int width = 0;
        int height = 0;
        int refresh_hz = 0;
    };
    [[nodiscard]] std::vector<VideoMode> VideoModes() const;
    /// PollEvents + SwapBuffers without running a full frame callback.
    void PumpWindowFrame();

    [[nodiscard]] bool IsRunning() const;
    /// Gameplay delta after time scale / hitstop. This is the `dt` scripts
    /// receive; a hitstop freezes it to 0 without stalling the frame loop.
    [[nodiscard]] double DeltaTime() const;
    /// Seconds since Init (sum of scaled frame deltas, so it pauses with
    /// hitstop).
    [[nodiscard]] double TimeElapsed() const;
    [[nodiscard]] std::uint64_t FrameIndex() const;
    /// True when the run was started with `--ai`.
    [[nodiscard]] bool AiInput() const;
    /// True when this run is capturing Input to `record_path`.
    [[nodiscard]] bool IsRecordingInput() const;
    /// True when this run feeds Input from `replay_path`.
    [[nodiscard]] bool IsReplayingInput() const;

    /// FNV-1a digest over RNG state, physics body poses, entity-store slots,
    /// and camera pose. Cheap probe for determinism gates — not called on the
    /// hot path.
    [[nodiscard]] WorldHashParts WorldHash() const;

    // --- gameplay time control ---
    /// Global gameplay time multiplier (0 = frozen, 1 = real time, 2 = double).
    /// Applies to script `dt`, physics stepping, animations, particles, tiles
    /// and camera effects; rendering and input keep running. Clamped to
    /// [0, 100].
    void SetTimeScale(float scale);
    [[nodiscard]] float TimeScale() const;
    /// Freeze gameplay for `seconds` of real time, then resume at the current
    /// time scale. Overlapping calls extend the freeze. This is the hit-stop
    /// primitive: set it for 2-6 frames on every impact and the world stops
    /// while the impact spark still draws.
    void Hitstop(float seconds);

    /// Physics timestep actually used: the configured fixed step, or the
    /// frame delta when fixed stepping is disabled.
    [[nodiscard]] double PhysicsDt() const;
    /// Number of physics steps simulated during the current frame (0 when the
    /// accumulator had not reached a full step yet).
    [[nodiscard]] int PhysicsStepsLastFrame() const;
    /// Render interpolation factor [0,1] between the last two physics steps.
    [[nodiscard]] double InterpAlpha() const;

    Renderer &GetRenderer();
    [[nodiscard]] const Renderer &GetRenderer() const;

    /// Shared handle-based texture/atlas pool.
    ResourceManager &GetResources();
    [[nodiscard]] const ResourceManager &GetResources() const;

    /// Number of texture loads that failed under `strict_assets`. Zero when
    /// strict loading is off, because only strict runs count them.
    [[nodiscard]] std::size_t FailedAssetLoads() const;

    /// Per-frame input snapshot, refreshed after event polling each frame.
    const Input &GetInput() const;
    /// Mutable handle for synthetic frames: `Input::InjectFrame` lets
    /// headless tests (and input replays) drive widgets that would otherwise
    /// need a real mouse and keyboard.
    Input &GetInput();

    /// Best-effort one-shot sound effect player (disabled on audio-less hosts).
    AudioEngine &GetAudio();
    [[nodiscard]] const AudioEngine &GetAudio() const;

    /// CPU particle pool, updated once per frame before the script runs.
    ParticleSystem &GetParticles();
    [[nodiscard]] const ParticleSystem &GetParticles() const;

    /// Built-in 2D physics world (auto-stepped once per frame).
    PhysicsWorld &GetPhysics();
    [[nodiscard]] const PhysicsWorld &GetPhysics() const;

    /// Frame-animation clip pool (auto-advanced once per frame).
    AnimationSystem &GetAnimations();
    [[nodiscard]] const AnimationSystem &GetAnimations() const;

    /// Skeletal animation: rigs, clips, and the instances posing them
    /// (auto-advanced once per frame, drawn by the game when it wants them).
    SkeletonSystem &GetSkeletons();
    [[nodiscard]] const SkeletonSystem &GetSkeletons() const;

    /// Loaded Tiled tile maps.
    TilemapLibrary &GetTilemaps();
    [[nodiscard]] const TilemapLibrary &GetTilemaps() const;

    /// Cursor-box immediate UI; click/hover state is refreshed per frame.
    UISystem &GetUI();
    [[nodiscard]] const UISystem &GetUI() const;

    /// Persistent save-slot key/value store (see save_dir).
    SaveStore &GetSaves();
    [[nodiscard]] const SaveStore &GetSaves() const;

    /// Typed settings + key bindings (JSON at AppPaths::ConfigPath()).
    Settings &GetSettings();
    [[nodiscard]] const Settings &GetSettings() const;

    /// Runtime localization table (language packs + instant switching).
    I18n &GetI18n();
    [[nodiscard]] const I18n &GetI18n() const;

    /// Local achievement mirror with Steam sync (see achievements.h).
    Achievements &GetAchievements();
    [[nodiscard]] const Achievements &GetAchievements() const;

    /// Data-pack mod discovery/ordering (see mod.h).
    ModManager &GetMods();
    [[nodiscard]] const ModManager &GetMods() const;

    /// Deterministic random stream (seed it from a save for reproducible runs).
    Random &GetRandom();
    [[nodiscard]] const Random &GetRandom() const;

    /// Smoothed frames per second and the last frame's duration in ms.
    [[nodiscard]] double Fps() const;
    [[nodiscard]] double FrameMs() const;

    /// C++-owned fixed-slot entity database for scripts.
    EntityStore &GetEntities();
    [[nodiscard]] const EntityStore &GetEntities() const;

    [[nodiscard]] const std::string &SaveDir() const;

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace fake2d
