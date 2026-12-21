// fake2d WebAssembly browser demo.
//
// This entry is intentionally C++-only: it runs the engine without FakeLua
// (the WASM build configures FAKE2D_WITH_FAKELUA=OFF) and drives the scene
// through the public Renderer / UISystem / Input APIs from EngineConfig's
// per-frame callback. It proves that the engine's window, WebGL2 rendering,
// 2D batching, embedded font, event/input loop and frame scheduler work in a
// browser. Build with Emscripten; see web/CMakeLists.txt.

#include "fake2d/engine.h"

#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

namespace {

constexpr float kWidth = 960.0f;
constexpr float kHeight = 540.0f;

struct TrailDot {
    float x;
    float y;
    float life;
};

struct DemoState {
    double anim_time = 0.0;
    bool paused = false;
    bool prev_space = false;
    std::vector<TrailDot> trail;
};

void DrawScene(fake2d::Engine &engine, DemoState &s) {
    auto &renderer = engine.GetRenderer();
    auto &ui = engine.GetUI();
    const auto &input = engine.GetInput();

    const double dt = engine.DeltaTime();
    if (input.KeyDown("space") && !s.prev_space) {
        s.paused = !s.paused;
    }
    s.prev_space = input.KeyDown("space");
    if (!s.paused) {
        s.anim_time += dt;
    }
    const float t = static_cast<float>(s.anim_time);

    // --- Title / HUD (embedded 8x8 font, no external assets) ---
    ui.DrawTextPx(40.0f, 34.0f, "fake2d + WebAssembly", 34.0f,
                  fake2d::Color{0.95f, 0.97f, 1.0f, 1.0f});
    const std::string hud =
        "fps " + std::to_string(static_cast<int>(engine.Fps() + 0.5)) +
        "   frame " + std::to_string(engine.FrameIndex()) +
        "   mouse " + std::to_string(static_cast<int>(input.MousePosition().x)) +
        "," + std::to_string(static_cast<int>(input.MousePosition().y)) +
        (s.paused ? "   [paused]" : "");
    ui.DrawTextPx(40.0f, 74.0f, hud, 16.0f,
                  fake2d::Color{0.62f, 0.72f, 0.86f, 1.0f});
    ui.DrawTextPx(40.0f, kHeight - 30.0f,
                  "move the mouse  -  hold the button  -  press space to pause",
                  15.0f, fake2d::Color{0.55f, 0.64f, 0.78f, 1.0f});

    // --- Animated equalizer bars along the bottom ---
    constexpr int kBars = 24;
    const float slot = (kWidth - 80.0f) / kBars;
    for (int i = 0; i < kBars; ++i) {
        const float phase = t * 2.1f + static_cast<float>(i) * 0.42f;
        const float h = 36.0f + 90.0f * (0.5f + 0.5f * std::sin(phase));
        const float x = 40.0f + i * slot + slot * 0.18f;
        const float y = kHeight - 70.0f - h;
        const float hue = 0.5f + 0.5f * std::sin(phase * 0.7f);
        fake2d::Color top{0.30f + 0.35f * hue, 0.75f, 0.95f, 1.0f};
        fake2d::Color bottom{0.16f, 0.30f + 0.25f * hue, 0.72f, 1.0f};
        renderer.DrawGradientQuad(fake2d::Rect{x, y, slot * 0.64f, h}, top, top,
                                  bottom, bottom);
    }

    // --- Concentric pulsing outlines ---
    const float cx = kWidth * 0.5f;
    const float cy = kHeight * 0.46f;
    for (int i = 0; i < 4; ++i) {
        const float radius = 46.0f + i * 26.0f + 8.0f * std::sin(t * 1.6f + i);
        const fake2d::Color col{0.45f + 0.12f * i, 0.85f - 0.08f * i, 0.95f,
                                 0.85f - 0.18f * i};
        renderer.DrawCircleOutline(cx, cy, radius, 48, col);
    }
    renderer.DrawRectOutline(fake2d::Rect{cx - 14.0f, cy - 14.0f, 28.0f, 28.0f},
                             fake2d::Color{1.0f, 0.86f, 0.35f, 1.0f});

    // --- Mouse trail + cursor block (pointer input via GLFW/Emscripten) ---
    const fake2d::Vec2 m = input.MousePosition();
    if (!s.paused) {
        s.trail.push_back(TrailDot{m.x, m.y, 0.45f});
        if (s.trail.size() > 28) s.trail.erase(s.trail.begin());
        for (auto &d : s.trail) d.life -= static_cast<float>(dt);
        std::erase_if(s.trail, [](const TrailDot &d) { return d.life <= 0.0f; });
    }
    for (const auto &d : s.trail) {
        const float a = d.life / 0.45f;
        renderer.DrawQuad(d.x - 5.0f, d.y - 5.0f, 10.0f, 10.0f,
                          fake2d::Color{0.40f, 0.90f, 1.0f, 0.35f * a});
    }
    const float cursor_size = input.MouseDown(0) ? 34.0f : 22.0f;
    renderer.DrawQuad(m.x - cursor_size * 0.5f, m.y - cursor_size * 0.5f,
                      cursor_size, cursor_size,
                      input.MouseDown(0)
                          ? fake2d::Color{1.0f, 0.55f, 0.25f, 0.95f}
                          : fake2d::Color{0.95f, 0.98f, 1.0f, 0.90f});
}

} // namespace

int main() {
    fake2d::EngineConfig cfg;
    cfg.title = "fake2d wasm";
    cfg.width = static_cast<int>(kWidth);
    cfg.height = static_cast<int>(kHeight);
    cfg.resizable = true;
    // No Lua entry in the script-disabled WASM build; the C++ frame callback
    // supplies all content.
    cfg.script_entry.clear();

    fake2d::Engine engine;
    if (!engine.Init(cfg)) {
        std::fprintf(stderr, "fake2d web: engine.Init failed\n");
        return 1;
    }

    DemoState state;
    engine.SetFrameCallback([&state](fake2d::Engine &e) { DrawScene(e, state); });

    std::fprintf(stderr, "fake2d web: entering frame loop\n");
    return engine.Run(0);
}
