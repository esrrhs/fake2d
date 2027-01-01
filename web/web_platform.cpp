// Browser platform glue: IDBFS persistence, animation-frame session loop,
// in-process demo switching for the demo host.
#include "web_platform.h"

#include "fake2d/app_paths.h"
#include "fake2d/demos.h"
#include "fake2d/engine.h"

#include <emscripten.h>
#include <emscripten/html5.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <string>
#include <string_view>
#include <vector>

struct SessionHooks {
    fake2d::Engine *engine = nullptr;
    bool *shot_blank = nullptr;
    bool strict_assets = false;
    bool headless = false;
    int max_frames = 0;
};

namespace fake2d::web {
int StartDemoSession(int argc, char **argv, SessionHooks *hooks);
int FinishDemoSession(SessionHooks *hooks);
std::string PendingDemo(SessionHooks *hooks);
bool SessionHeadless(SessionHooks *hooks);
void DestroyDemoSession(SessionHooks *hooks);
}  // namespace fake2d::web

namespace fake2d::web {

namespace {
std::string g_requested_demo;
bool g_storage_ready = false;
Engine *g_session_engine = nullptr;
bool g_is_touch_device = false;
bool g_last_text_focused = false;
float g_safe_top_css = 0.0f;
float g_safe_right_css = 0.0f;
float g_safe_bottom_css = 0.0f;
float g_safe_left_css = 0.0f;
float g_safe_css_w = 0.0f;
float g_safe_css_h = 0.0f;

void ApplyCachedMobileState(Engine *engine) {
    if (!engine) return;
    if (g_is_touch_device) {
        engine->GetInput().SetTouchDevice(true);
    }
    if (g_safe_css_w > 0.0f && g_safe_css_h > 0.0f) {
        const SafeAreaInsets insets = engine->GetViewportLayout().CssSafeAreaToLogical(
            g_safe_top_css, g_safe_right_css, g_safe_bottom_css, g_safe_left_css,
            g_safe_css_w, g_safe_css_h);
        engine->SetSafeAreaInsets(insets);
    }
}
int g_session_max_frames = 0;
int g_session_result = 0;

struct Host {
    std::vector<std::string> base_args;  // argv without demo selection flags
    std::string flag;                    // current demo flag, empty = launcher
    bool app_mode = false;               // --script/--entry: one exported game, no launcher
    bool from_launcher = false;
    bool started_from_launcher = true;
    SessionHooks hooks;
    bool active = false;
    double last_sync = 0.0;
};
Host *g_host = nullptr;
}  // namespace

}  // namespace fake2d::web

extern "C" {

// Browser JIT_WASM bridge (src/script/script_host_web_jit.cpp). Weak so the
// zero-asset showcase and FAKE2D_WITH_FAKELUA=OFF builds still link.
__attribute__((weak)) std::uint32_t fake2d_jit_pending();

EMSCRIPTEN_KEEPALIVE void fake2d_web_launch(const char *flag) {
    fake2d::web::g_requested_demo = flag ? flag : "";
    if (fake2d::web::g_session_engine != nullptr) {
        fake2d::web::g_session_engine->RequestQuit();
    }
}

// While the page compiles the session script to JIT_WASM the frame loop keeps
// running (so the page can poll and switch demos) but frames are not stepped.
static bool ScriptCompilePending() {
    return fake2d_jit_pending != nullptr && fake2d_jit_pending() != 0;
}

EMSCRIPTEN_KEEPALIVE void fake2d_web_sync_fs() {
    fake2d::web::SyncPersistentFiles();
}

EMSCRIPTEN_KEEPALIVE void fake2d_web_touch_event(int id, float norm_x, float norm_y, int phase) {
    fake2d::web::g_is_touch_device = true;
    if (fake2d::web::g_session_engine != nullptr && phase >= 0 && phase <= 4) {
        fake2d::web::g_session_engine->GetInput().PushTouchEventNormalized(
            static_cast<std::int64_t>(id), norm_x, norm_y,
            static_cast<fake2d::TouchPhase>(phase));
    }
}

EMSCRIPTEN_KEEPALIVE void fake2d_web_set_safe_area(float top_css, float right_css,
                                                   float bottom_css, float left_css,
                                                   float css_w, float css_h) {
    fake2d::web::g_safe_top_css = top_css;
    fake2d::web::g_safe_right_css = right_css;
    fake2d::web::g_safe_bottom_css = bottom_css;
    fake2d::web::g_safe_left_css = left_css;
    fake2d::web::g_safe_css_w = css_w;
    fake2d::web::g_safe_css_h = css_h;
    fake2d::web::ApplyCachedMobileState(fake2d::web::g_session_engine);
}

EMSCRIPTEN_KEEPALIVE void fake2d_web_virtual_key(const char *key, int down) {
    if (fake2d::web::g_session_engine != nullptr && key != nullptr) {
        // Web controls use the generic "shift" name; the engine uses sided modifiers.
        const std::string_view name(key);
        fake2d::web::g_session_engine->GetInput().SetVirtualKey(
            name == "shift" ? std::string_view("left_shift") : name, down != 0);
    }
}

EMSCRIPTEN_KEEPALIVE void fake2d_web_set_touch_device(int is_touch) {
    fake2d::web::g_is_touch_device = (is_touch != 0);
    if (fake2d::web::g_session_engine != nullptr) {
        fake2d::web::g_session_engine->GetInput().SetTouchDevice(fake2d::web::g_is_touch_device);
    }
}

EMSCRIPTEN_KEEPALIVE void fake2d_web_text_input(const char *utf8) {
    if (fake2d::web::g_session_engine != nullptr && utf8 != nullptr && utf8[0] != '\0') {
        fake2d::web::g_session_engine->GetInput().PushTextUtf8(utf8);
    }
}

EMSCRIPTEN_KEEPALIVE void fake2d_web_ime_composition(const char *utf8) {
    if (fake2d::web::g_session_engine != nullptr) {
        if (utf8 != nullptr && utf8[0] != '\0') {
            fake2d::web::g_session_engine->GetInput().SetComposition(utf8);
        } else {
            fake2d::web::g_session_engine->GetInput().ClearComposition();
        }
    }
}

EMSCRIPTEN_KEEPALIVE int fake2d_web_has_focused_text_input() {
    if (fake2d::web::g_session_engine == nullptr) {
        return 0;
    }
    return fake2d::web::g_session_engine->GetUI().FocusedTextInput().empty() ? 0 : 1;
}

}  // extern "C"

namespace fake2d::web {

void InitPersistentStorage() {
    if (g_storage_ready) {
        return;
    }
    g_storage_ready = true;
    AppPaths::SetUserDir("/fake2d-user");
    // Scripts that keep demo saves under $TMPDIR (text demo) land in the
    // IDBFS mount too, so they persist across reloads.
    std::filesystem::create_directories("/fake2d-user/tmp");
    setenv("TMPDIR", "/fake2d-user/tmp/", 1);
}

void SyncPersistentFiles() {
    // clang-format off
    MAIN_THREAD_EM_ASM({
        if (!Module.__fake2dIdbReady) return;
        if (Module.__fake2dSyncing) { Module.__fake2dSyncPending = true; return; }
        Module.__fake2dSyncing = true;
        FS.syncfs(false, function (err) {
            Module.__fake2dSyncing = false;
            if (err) console.warn('[fake2d] IDBFS sync failed', err);
            if (Module.__fake2dSyncPending) {
                Module.__fake2dSyncPending = false;
                FS.syncfs(false, function () {});
            }
        });
    });
    // clang-format on
}

namespace {

void NotifyPage(const char *flag) {
    // clang-format off
    MAIN_THREAD_EM_ASM({
        if (Module.__fake2dSession) Module.__fake2dSession(UTF8ToString($0));
    }, flag);
    // clang-format on
}

void SyncTextFocusToPage(Engine *engine) {
    const bool focused = (engine != nullptr) && !engine->GetUI().FocusedTextInput().empty();
    if (focused == g_last_text_focused) {
        return;
    }
    g_last_text_focused = focused;
    // clang-format off
    MAIN_THREAD_EM_ASM({
        if (Module.__fake2dTextFocus) Module.__fake2dTextFocus($0);
    }, focused ? 1 : 0);
    // clang-format on
}

bool StartSession(Host *host, const std::string &flag) {
    std::vector<std::string> args = host->base_args;
    if (flag.empty()) {
        args.push_back("--launcher");
    } else {
        args.push_back("--" + flag + "-demo");
    }
    std::vector<char *> argv;
    for (auto &a : args) {
        argv.push_back(a.data());
    }
    argv.push_back(nullptr);
    host->hooks = SessionHooks{};
    const int rc = StartDemoSession(static_cast<int>(args.size()), argv.data(), &host->hooks);
    if (rc != 0 || host->hooks.engine == nullptr) {
        std::fprintf(stderr, "fake2d web: session '%s' failed to start (%d)\n", flag.c_str(), rc);
        host->active = false;
        return false;
    }
    host->flag = flag;
    host->active = true;
    g_session_engine = host->hooks.engine;
    ApplyCachedMobileState(g_session_engine);
    NotifyPage(flag.empty() ? "launcher" : flag.c_str());
    std::fprintf(stderr, "fake2d web: session started: %s\n", flag.empty() ? "launcher" : flag.c_str());
    return true;
}

// Ends the current session and decides what runs next. Returns false when the
// host should stop.
bool AdvanceSession(Host *host) {
    const std::string chosen = PendingDemo(&host->hooks);
    const int rc = FinishDemoSession(&host->hooks);
    (void)rc;
    SyncPersistentFiles();
    const bool in_launcher = host->flag.empty();
    const std::string requested = TakeRequestedDemo();
    DestroyDemoSession(&host->hooks);
    g_session_engine = nullptr;
    SyncTextFocusToPage(nullptr);

    std::string next;
    if (!requested.empty()) {
        if (requested == "launcher") {
            next.clear();
        } else if (FindDemo(requested) != nullptr) {
            next = requested;
        } else {
            std::fprintf(stderr, "fake2d web: unknown demo '%s'\n", requested.c_str());
            next.clear();
        }
        host->from_launcher = false;
        return StartSession(host, next);
    }
    if (!chosen.empty() && FindDemo(chosen) != nullptr) {
        host->from_launcher = in_launcher;
        return StartSession(host, chosen);
    }
    if (!in_launcher) {
        // Demo closed: back to the picker.
        host->from_launcher = false;
        return StartSession(host, "");
    }
    return false;  // launcher quit
}

void HostTick(void *arg) {
    auto *host = static_cast<Host *>(arg);
    if (!host->active) {
        return;
    }
    Engine *engine = host->hooks.engine;
    if (!host->app_mode && !g_requested_demo.empty()) {
        engine->RequestQuit();
    }
    if (ScriptCompilePending() && (host->app_mode || g_requested_demo.empty())) {
        return;
    }
    if (engine->StepFrame(host->hooks.max_frames)) {
        SyncTextFocusToPage(engine);
        const double now = emscripten_get_now();
        if (now - host->last_sync > 5000.0) {
            host->last_sync = now;
            SyncPersistentFiles();
        }
        return;
    }
    if (host->app_mode) {
        FinishDemoSession(&host->hooks);
        DestroyDemoSession(&host->hooks);
        g_session_engine = nullptr;
        host->active = false;
        emscripten_cancel_main_loop();
        SyncPersistentFiles();
        NotifyStopped();
        return;
    }
    if (!AdvanceSession(host)) {
        host->active = false;
        emscripten_cancel_main_loop();
        SyncPersistentFiles();
        NotifyStopped();
    }
}

void SessionTick(void *) {
    Engine *engine = g_session_engine;
    if (engine == nullptr) {
        return;
    }
    if (ScriptCompilePending()) {
        return;
    }
    if (!engine->StepFrame(g_session_max_frames)) {
        g_session_result = engine->FinishFrames();
        emscripten_cancel_main_loop();
    }
}

}  // namespace

int StartBrowserHost(int argc, char **argv) {
    InitPersistentStorage();
    auto *host = new Host();
    g_host = host;
    bool saw_demo = false;
    for (int i = 0; i < argc; ++i) {
        const std::string a = argv[i];
        if (i > 0 && a == "--launcher") {
            continue;
        }
        if (i > 0 && a.size() > 7 && a.rfind("--", 0) == 0 &&
            a.compare(a.size() - 5, 5, "-demo") == 0) {
            const std::string flag = a.substr(2, a.size() - 7);
            if (FindDemo(flag) != nullptr) {
                host->flag = flag;
                host->started_from_launcher = false;
                saw_demo = true;
                continue;
            }
        }
        host->base_args.push_back(a);
    }
    (void)saw_demo;
    if (host->base_args.empty()) {
        host->base_args.push_back("fake2d_hello");
    }
    for (std::size_t i = 1; i < host->base_args.size(); ++i) {
        if ((host->base_args[i] == "--script" || host->base_args[i] == "--entry") &&
            i + 1 < host->base_args.size()) {
            host->app_mode = true;
        }
    }
    if (host->app_mode) {
        // Exported project: run the entry script passed on the command line as
        // the only session; the demo picker and demo switching stay disabled.
        std::vector<char *> argv_app;
        for (auto &a : host->base_args) {
            argv_app.push_back(a.data());
        }
        argv_app.push_back(nullptr);
        host->hooks = SessionHooks{};
        const int rc = StartDemoSession(static_cast<int>(host->base_args.size()), argv_app.data(), &host->hooks);
        if (rc != 0 || host->hooks.engine == nullptr) {
            std::fprintf(stderr, "fake2d web: app session failed to start (%d)\n", rc);
            return 1;
        }
        host->active = true;
        g_session_engine = host->hooks.engine;
        ApplyCachedMobileState(g_session_engine);
        NotifyPage("app");
        std::fprintf(stderr, "fake2d web: session started: app\n");
        emscripten_set_main_loop_arg(&HostTick, host, 0, 0);
        return 0;
    }
    if (!StartSession(host, host->flag)) {
        return 1;
    }
    emscripten_set_main_loop_arg(&HostTick, host, 0, 0);
    return 0;
}

int RunSessionInBrowser(Engine &engine, int max_frames) {
    g_session_engine = &engine;
    g_session_max_frames = max_frames;
    engine.BeginFrames();
    emscripten_set_main_loop_arg(&SessionTick, nullptr, 0, 1);
    return g_session_result;
}

std::string TakeRequestedDemo() {
    std::string r = g_requested_demo;
    g_requested_demo.clear();
    return r;
}

void NotifyStopped() {
    // clang-format off
    MAIN_THREAD_EM_ASM({
        if (Module.__fake2dStopped) Module.__fake2dStopped();
    });
    // clang-format on
}

}  // namespace fake2d::web
