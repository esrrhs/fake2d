#include "gtest_support.h"
#include "fake2d/engine.h"
#include "fake2d/input.h"
#include "fake2d/web_bridge.h"

#include <GLFW/glfw3.h>
#include <cstdint>
#include <exception>
#include <functional>
#include <limits>
#include <string>
#include <string_view>
#include <vector>

#ifdef FAKE2D_WITH_FAKELUA
#include <fakelua.h>
#include "script/script_bindings.h"
#endif

namespace {
using namespace fake2d;
using Codepoints = std::vector<unsigned int>;
static int checks = 0;

TEST(WebBridgeNative, WebsocketAndLocationStubs) {
    namespace wb = web_bridge;
    EXPECT_EQ(wb::kWsConnecting, 0);
    EXPECT_EQ(wb::kWsOpen, 1);
    EXPECT_EQ(wb::kWsClosing, 2);
    EXPECT_EQ(wb::kWsClosed, 3);
    EXPECT_FALSE(wb::IsBrowser());

    for (const std::string_view url : {"", "ws://127.0.0.1:8081/socket",
                                       "wss://example.com/path?q=1", "not a url"}) {
        SCOPED_TRACE(url);
        EXPECT_EQ(wb::WsConnect(url), 0);
    }

    const std::string unicode = "\xE4\xB8\xAD\xF0\x9F\x90\x9F";
    for (const std::int64_t handle : {std::int64_t{-1}, std::int64_t{0}, std::int64_t{1},
                                      std::int64_t{99999},
                                      std::numeric_limits<std::int64_t>::max()}) {
        SCOPED_TRACE(handle);
        EXPECT_FALSE(wb::WsSend(handle, ""));
        EXPECT_FALSE(wb::WsSend(handle, unicode));
        EXPECT_TRUE(wb::WsPoll(handle).empty());
        EXPECT_TRUE(wb::WsPollEvent(handle).empty());
        EXPECT_EQ(wb::WsPendingCount(handle), 0);
        EXPECT_EQ(wb::WsState(handle), wb::kWsClosed);
        EXPECT_FALSE(wb::WsSetKeepalive(handle, 1000, "ping"));
        EXPECT_FALSE(wb::WsSetKeepalive(handle, 0, "ping"));
        EXPECT_FALSE(wb::WsSetKeepalive(handle, -1, "ping"));
        EXPECT_FALSE(wb::WsSetKeepalive(handle, 1000, ""));
        wb::WsClose(handle);
        wb::WsClose(handle);
        EXPECT_EQ(wb::WsState(handle), wb::kWsClosed);
        EXPECT_TRUE(wb::WsPollEvent(handle).empty());
    }

    EXPECT_EQ(wb::GetHref(), "");
    EXPECT_EQ(wb::GetProtocol(), "");
    EXPECT_EQ(wb::GetHost(), "");
    EXPECT_EQ(wb::GetHostname(), "");
    EXPECT_EQ(wb::GetPathname(), "");
    EXPECT_EQ(wb::GetSearch(), "");
}

TEST(WebBridgeNative, LocalStorageDoesNotPersist) {
    namespace wb = web_bridge;
    for (const std::string_view key : {"", "save", "missing"}) {
        SCOPED_TRACE(key);
        EXPECT_FALSE(wb::StorageHas(key));
        EXPECT_TRUE(wb::StorageGet(key).empty());
        EXPECT_FALSE(wb::StorageSet(key, ""));
        EXPECT_FALSE(wb::StorageSet(key, "value"));
        EXPECT_FALSE(wb::StorageHas(key));
        EXPECT_TRUE(wb::StorageGet(key).empty());
        EXPECT_FALSE(wb::StorageRemove(key));
        EXPECT_FALSE(wb::StorageRemove(key));
    }
}

TEST(Utf8Input, DecodesAllSequenceLengthsAndDropsControls) {
    Input input;
    EXPECT_TRUE(input.TextCodepoints().empty());
    input.PushTextUtf8(std::string_view{});
    EXPECT_FALSE(input.HasTextInput());

    std::string text;
    for (unsigned int c = 0; c < 0x80; ++c) text.push_back(static_cast<char>(c));
    input.PushTextUtf8(text);
    input.NewFrame(nullptr);
    Codepoints expected;
    for (unsigned int c = 0x20; c < 0x7F; ++c) expected.push_back(c);
    EXPECT_EQ(input.TextCodepoints(), expected);

    input = Input{};
    input.PushTextUtf8("\xC2\x80\xDF\xBF");             // U+0080, U+07FF
    input.PushTextUtf8("\xE0\xA0\x80\xEF\xBF\xBF");     // U+0800, U+FFFF
    input.PushTextUtf8("\xF0\x90\x80\x80\xF4\x8F\xBF\xBF"); // U+10000, U+10FFFF
    input.NewFrame(nullptr);
    EXPECT_EQ(input.TextCodepoints(),
              (Codepoints{0x80, 0x7FF, 0x800, 0xFFFF, 0x10000, 0x10FFFF}));
}

TEST(Utf8Input, RecoversFromMalformedBytes) {
    const std::vector<std::pair<std::string, Codepoints>> cases = {
        {"\x80" "A", {'A'}},
        {"\xBF" "B", {'B'}},
        {"\xFF" "C", {'C'}},
        {"\xF8\xFC" "D", {'D'}},
        {"\xC2" "E", {'E'}},
        {"\xE4" "F\xAD", {'F'}},
        {"\xE4\xB8" "G", {'G'}},
        {"\xF0" "H\x9F\x90", {'H'}},
        {"\xF0\x9F" "I\x90", {'I'}},
        {"\xF0\x9F\x90" "J", {'J'}},
        {"K\xC3", {'K'}},
        {"L\xE4\xB8", {'L'}},
        {"M\xF0\x9F\x90", {'M'}},
        {"\xFF\xE4\xB8\xAD\x80\xC3\xA9", {0x4E2D, 0xE9}},
    };
    for (std::size_t i = 0; i < cases.size(); ++i) {
        SCOPED_TRACE(i);
        Input input;
        input.PushTextUtf8(cases[i].first);
        input.NewFrame(nullptr);
        EXPECT_EQ(input.TextCodepoints(), cases[i].second);
    }

    // The view bounds, rather than a terminating NUL, delimit the input.
    Input bounded;
    const std::string storage = "x\xE4\xB8\xAD" "y";
    bounded.PushTextUtf8(std::string_view(storage).substr(1, 2));
    bounded.NewFrame(nullptr);
    EXPECT_TRUE(bounded.TextCodepoints().empty());
    bounded.PushTextUtf8(std::string_view(storage).substr(1, 3));
    bounded.NewFrame(nullptr);
    EXPECT_EQ(bounded.TextCodepoints(), (Codepoints{0x4E2D}));
}

TEST(Utf8Input, QueuesCommitsAndTracksImeComposition) {
    Input input;
    Input other;
    input.InjectFrame({}, {}, {}, 0.0, {'?'});

    input.SetComposition("n");
    input.SetComposition("ni");
    EXPECT_TRUE(input.HasComposition());
    EXPECT_EQ(input.CompositionText(), "ni");
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{'?'}));

    input.ClearComposition();
    input.PushTextUtf8("\xE4\xBD\xA0");
    input.PushTextUtf8("");
    input.PushTextUtf8("\xE5\xA5\xBD!");
    EXPECT_FALSE(input.HasComposition());
    // Committed text is deferred until the next frame.
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{'?'}));

    input.NewFrame(nullptr);
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{0x4F60, 0x597D, '!'}));
    input.PushTextUtf8("A");
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{0x4F60, 0x597D, '!'}));
    input.NewFrame(nullptr);
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{'A'}));

    input.SetComposition("cancel");
    input.ClearComposition();
    input.ClearComposition();
    EXPECT_FALSE(input.HasComposition());
    input.SetComposition("preview");
    input.SetComposition("");
    EXPECT_TRUE(input.CompositionText().empty());
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{'A'}));

    input.InjectFrame({}, {}, {});
    EXPECT_FALSE(input.HasTextInput());
    EXPECT_TRUE(other.TextCodepoints().empty());
    EXPECT_FALSE(other.HasComposition());
}

struct TestWindow {
    GLFWwindow *window = nullptr;
    bool initialized = false;

    TestWindow() {
        initialized = glfwInit() == GLFW_TRUE;
        if (!initialized) return;
        glfwDefaultWindowHints();
        glfwWindowHint(GLFW_CLIENT_API, GLFW_NO_API);
        glfwWindowHint(GLFW_VISIBLE, GLFW_FALSE);
        glfwWindowHint(GLFW_FOCUSED, GLFW_FALSE);
        window = glfwCreateWindow(160, 120, "fake2d input test", nullptr, nullptr);
    }
    ~TestWindow() {
        if (window) glfwDestroyWindow(window);
        if (initialized) glfwTerminate();
    }
    TestWindow(const TestWindow &) = delete;
    TestWindow &operator=(const TestWindow &) = delete;
};

TEST(Utf8Input, WindowCallbacksMergeWithCommittedText) {
    TestWindow fixture;
    if (!fixture.window) GTEST_SKIP() << "GLFW window unavailable";
    GLFWwindow *window = fixture.window;
    Input input;
    input.Attach(window);

    const auto onChar = glfwSetCharCallback(window, nullptr);
    glfwSetCharCallback(window, onChar);
    const auto onKey = glfwSetKeyCallback(window, nullptr);
    glfwSetKeyCallback(window, onKey);
    ASSERT_NE(onChar, nullptr);
    ASSERT_NE(onKey, nullptr);

    onChar(window, 'A');
    input.PushTextUtf8("\xE4\xB8\xAD");
    onChar(window, 0x1F41F);
    input.NewFrame(window);
    // Hidden windows do not consume the pending text.
    EXPECT_TRUE(input.TextCodepoints().empty());

    glfwShowWindow(window);
    input.NewFrame(window);
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{'A', 0x4E2D, 0x1F41F}));
    input.NewFrame(window);
    EXPECT_TRUE(input.TextCodepoints().empty());

    onKey(window, GLFW_KEY_SPACE, 0, GLFW_PRESS, 0);
    onKey(window, GLFW_KEY_SPACE, 0, GLFW_RELEASE, 0);
    onKey(window, GLFW_KEY_UNKNOWN, 0, GLFW_PRESS, 0);
    input.NewFrame(window);
    EXPECT_TRUE(input.KeyDown("space"));
    EXPECT_TRUE(input.KeyPressed("space"));

    input.Attach(nullptr);
    input.PushTextUtf8("Z");
    input.NewFrame(nullptr);
    EXPECT_EQ(input.TextCodepoints(), (Codepoints{'Z'}));
}

TEST(Utf8Input, TouchQueueTransitionsAndCoordinateMapping) {
    Input input;
    input.PushTouchEventNormalized(7, 0.5f, 0.25f, TouchPhase::Began);
    EXPECT_EQ(input.TouchCount(), 0);
    input.AdvanceTouchFrame();
    ASSERT_NE(input.FindTouch(7), nullptr);
    EXPECT_FLOAT_EQ(input.FindTouch(7)->x, input.GetViewportLayout().logical_width * 0.5f);
    EXPECT_FLOAT_EQ(input.FindTouch(7)->y, input.GetViewportLayout().logical_height * 0.25f);
    EXPECT_TRUE(input.TouchPressed());
    EXPECT_TRUE(input.IsTouchDevice());

    input.PushTouchEventLogical(7, 10, 20, TouchPhase::Moved);
    input.AdvanceTouchFrame();
    ASSERT_NE(input.FindTouch(7), nullptr);
    EXPECT_EQ(TouchPhaseName(input.FindTouch(7)->phase), "moved");
    EXPECT_FALSE(input.TouchPressed());

    input.AdvanceTouchFrame();
    ASSERT_NE(input.FindTouch(7), nullptr);
    EXPECT_EQ(input.FindTouch(7)->phase, TouchPhase::Stationary);
    EXPECT_FLOAT_EQ(input.FindTouch(7)->dx, 0);

    const ViewportLayout layout = ComputeViewportLayout(ViewportScaleMode::FitLetterbox,
                                                        800, 600, 800, 600, 800, 600);
    input.SetViewportLayout(layout);
    input.PushTouchEventNormalized(8, 0.25f, 0.75f, TouchPhase::Began);
    input.PushTouchEventLogical(7, 10, 20, TouchPhase::Cancelled);
    input.AdvanceTouchFrame();
    EXPECT_EQ(input.FindTouch(7), nullptr);
    ASSERT_NE(input.FindTouch(8), nullptr);
    EXPECT_FLOAT_EQ(input.FindTouch(8)->x, 200);
    EXPECT_FLOAT_EQ(input.FindTouch(8)->y, 450);
    EXPECT_TRUE(input.TouchReleased());

    input.PushTouchEventLogical(8, 200, 450, TouchPhase::Ended);
    input.AdvanceTouchFrame();
    EXPECT_EQ(input.TouchCount(), 0);
    input.AdvanceTouchFrame();
    EXPECT_FALSE(input.TouchReleased());
    EXPECT_EQ(TouchPhaseName(static_cast<TouchPhase>(255)), "stationary");
}

#ifdef FAKE2D_WITH_FAKELUA
class WebBridgeLua : public testing::Test {
protected:
    Engine engine;
    fakelua::FakeluaStateGuard state;
    fakelua::State *st = nullptr;

    void SetUp() override {
        st = state.GetState();
        ASSERT_NE(st, nullptr);
        RegisterScriptApi(st, &engine);
        fakelua::RegisterNativeFunction(
            st, "bridge_expect", false,
            std::function<void(fakelua::State *, bool, std::string_view)>(
                [](fakelua::State *, bool ok, std::string_view label) {
                    ++checks;
                    EXPECT_TRUE(ok) << "Lua assertion failed: " << label;
                }));
    }

    void Compile(const std::string &source) {
        fakelua::CompileConfig cfg;
        cfg.debug_mode = false;
        fakelua::DisableAllJit(cfg);
        cfg.disable_jit[fakelua::JIT_INTERP] = false;
        fakelua::CompileString(st, source, cfg);
    }

    template <typename... Args>
    int Run(const char *name, Args &&...args) {
        int result = 0;
        fakelua::Call(st, fakelua::JIT_INTERP, name, result, std::forward<Args>(args)...);
        return result;
    }
};

TEST_F(WebBridgeLua, AllBridgeFunctionsReturnNativeDefaults) {
    Compile(R"LUA(
function web_contract(text)
  bridge_expect(ws_connect(text) == 0, "connect")
  bridge_expect(ws_connect("") == 0, "empty url")
  for _, h in ipairs({1.0, 0.0, -1.0, 1.6, -2.6}) do
    bridge_expect(ws_send(h, text) == false, "send")
    bridge_expect(ws_poll(h) == "", "poll")
    bridge_expect(ws_poll_event(h) == "", "poll event")
    bridge_expect(ws_pending_count(h) == 0, "pending count")
    bridge_expect(ws_state(h) == 3, "closed state")
    bridge_expect(ws_set_keepalive(h, 1000.0, text) == false, "keepalive")
    bridge_expect(ws_set_keepalive(h, 0.0, "") == false, "disable keepalive")
    ws_close(h)
    bridge_expect(ws_state(h) == 3, "after close")
  end
  bridge_expect(web_is_browser() == false, "native platform")
  bridge_expect(web_get_href() == "", "href")
  bridge_expect(web_get_protocol() == "", "protocol")
  bridge_expect(web_get_host() == "", "host")
  bridge_expect(web_get_hostname() == "", "hostname")
  bridge_expect(web_get_pathname() == "", "pathname")
  bridge_expect(web_get_search() == "", "search")
  bridge_expect(web_storage_set("save", text) == false, "storage set")
  bridge_expect(web_storage_has("save") == false, "storage has")
  bridge_expect(web_storage_get("save") == "", "storage get")
  bridge_expect(web_storage_remove("save") == false, "storage remove")
  bridge_expect(web_storage_set("", "") == false, "empty storage key")
  bridge_expect(web_storage_has("") == false, "empty storage lookup")
  return 1
end
)LUA");
    EXPECT_EQ(Run("web_contract", std::string("")), 1);
    EXPECT_EQ(Run("web_contract", std::string("wss://example.com/")), 1);
    EXPECT_EQ(Run("web_contract", std::string("\xE4\xB8\xAD\xE6\x96\x87")), 1);
}

TEST_F(WebBridgeLua, RejectsMissingArgumentsAndWrongTypes) {
    const std::vector<std::string> calls = {
        "ws_connect()",
        "ws_send(1.0)",
        "ws_poll()",
        "ws_state()",
        "ws_set_keepalive(1.0, 100.0)",
        "web_storage_set(\"key\")",
        "web_storage_get()",
        "input_key_down()",
        "input_touch_id()",
        "ws_connect(true)",
        "ws_state(true)",
        "web_storage_set(\"key\", true)",
        "input_bind(true, \"space\")",
    };
    std::string source;
    for (std::size_t i = 0; i < calls.size(); ++i) {
        source += "function bad_" + std::to_string(i) + "()\n  " + calls[i] +
                  "\n  return 1\nend\n";
    }
    source += "function valid() return ws_state(1.0) end\n";

    Compile(source);
    for (std::size_t i = 0; i < calls.size(); ++i) {
        SCOPED_TRACE(calls[i]);
        const std::string name = "bad_" + std::to_string(i);
        EXPECT_THROW(Run(name.c_str()), std::exception);
    }
    // The interpreter remains usable after rejected calls.
    EXPECT_EQ(Run("valid"), 3);
}

TEST_F(WebBridgeLua, InputKeyAndActionTransitions) {
    Compile(R"LUA(
function check_input(stage)
  if stage == 0 then
    input_bind("jump", "space")
    input_bind("jump", "space")
    input_bind("jump", "up")
    input_bind("", "space")
    input_bind("jump", "")
    bridge_expect(not input_action_down("jump"), "initial action")
  elseif stage == 1 then
    bridge_expect(input_key_down("space"), "space down")
    bridge_expect(input_key_pressed("space"), "space pressed")
    bridge_expect(not input_key_released("space"), "space not released")
    bridge_expect(input_action_down("jump"), "action down")
    bridge_expect(input_action_pressed("jump"), "action pressed")
    bridge_expect(input_mouse_down(0), "mouse down")
    bridge_expect(input_mouse_pressed(0), "mouse pressed")
    bridge_expect(input_mouse_x() == 12 and input_mouse_y() == 24, "mouse position")
  elseif stage == 2 then
    bridge_expect(input_key_down("space"), "held key")
    bridge_expect(not input_key_pressed("space"), "hold is not a new press")
    bridge_expect(not input_action_pressed("jump"), "held action")
  elseif stage == 3 then
    bridge_expect(not input_key_down("space"), "key up")
    bridge_expect(input_key_released("space"), "key released")
    bridge_expect(input_action_released("jump"), "action released")
    bridge_expect(not input_mouse_down(0), "mouse released")
  elseif stage == 4 then
    bridge_expect(not input_action_down("jump"), "cleared action")
    bridge_expect(input_key_down("space"), "key remains independent")
  end
  bridge_expect(not input_key_down("") and not input_key_down("unknown"), "unknown keys")
  bridge_expect(not input_key_pressed("unknown") and not input_key_released("unknown"), "unknown edges")
  bridge_expect(not input_action_down("missing"), "unknown action")
  bridge_expect(not input_mouse_down(-1) and not input_mouse_down(8), "invalid mouse buttons")
  bridge_expect(not input_pad_connected(-1) and not input_pad_connected(99), "invalid gamepads")
  bridge_expect(input_pad_name(-1) == "" and input_pad_axis(-1, "left_x") == 0, "invalid gamepad values")
  return 1
end
function clear_actions()
  input_actions_clear("jump")
  return 1
end
)LUA");
    Input &input = engine.GetInput();
    EXPECT_EQ(Run("check_input", 0), 1);
    input.InjectFrame({12, 24}, {"space"}, {0});
    EXPECT_EQ(Run("check_input", 1), 1);
    input.InjectFrame({12, 24}, {"space"}, {0});
    EXPECT_EQ(Run("check_input", 2), 1);
    input.InjectFrame({12, 24}, {}, {});
    EXPECT_EQ(Run("check_input", 3), 1);
    input.InjectFrame({12, 24}, {"space"}, {});
    EXPECT_EQ(Run("clear_actions"), 1);
    EXPECT_EQ(Run("check_input", 4), 1);
}

TEST_F(WebBridgeLua, TouchLifecycleAndInvalidIndices) {
    Compile(R"LUA(
function check_touch(stage)
  if stage == 1 then
    bridge_expect(input_is_touch_device() and input_touch_count() == 2, "two touches")
    bridge_expect(input_touch_pressed() and not input_touch_released(), "touch began")
    bridge_expect(input_touch_id(1) == 3 and input_touch_id(2) == 9, "touch order")
    bridge_expect(input_touch_x(1) == 10 and input_touch_y(1) == 20, "touch position")
    bridge_expect(input_touch_phase(1) == "began", "began phase")
  elseif stage == 2 then
    bridge_expect(input_touch_x(1) == 17 and input_touch_y(1) == 15, "moved position")
    bridge_expect(input_touch_dx(1) == 7 and input_touch_dy(1) == -5, "accumulated movement")
    bridge_expect(input_touch_phase(1) == "moved", "moved phase")
    bridge_expect(input_touch_phase(2) == "stationary", "stationary phase")
    bridge_expect(not input_touch_pressed(), "press is transient")
  elseif stage == 3 then
    bridge_expect(input_touch_count() == 0 and input_touch_released(), "touches ended")
  elseif stage == 4 then
    bridge_expect(input_touch_count() == 0 and not input_touch_released(), "release is transient")
  end
  for _, idx in ipairs({-1, 0, 3, 100}) do
    bridge_expect(input_touch_id(idx) == -1, "invalid touch id")
    bridge_expect(input_touch_x(idx) == 0 and input_touch_y(idx) == 0, "invalid touch position")
    bridge_expect(input_touch_phase(idx) == "", "invalid touch phase")
  end
  return 1
end
)LUA");
    Input &input = engine.GetInput();
    input.PushTouchEventLogical(3, 10, 20, TouchPhase::Began);
    input.PushTouchEventLogical(9, 30, 40, TouchPhase::Began);
    input.AdvanceTouchFrame();
    EXPECT_EQ(Run("check_touch", 1), 1);

    input.PushTouchEventLogical(3, 12, 18, TouchPhase::Moved);
    input.PushTouchEventLogical(3, 17, 15, TouchPhase::Moved);
    input.AdvanceTouchFrame();
    EXPECT_EQ(Run("check_touch", 2), 1);

    input.PushTouchEventLogical(3, 17, 15, TouchPhase::Ended);
    input.PushTouchEventLogical(9, 30, 40, TouchPhase::Cancelled);
    input.AdvanceTouchFrame();
    EXPECT_EQ(Run("check_touch", 3), 1);
    input.AdvanceTouchFrame();
    EXPECT_EQ(Run("check_touch", 4), 1);
}
#endif
} // namespace

void RegisterFake2dTestEnvironment() {}
int Fake2dAssertionCount() { return checks; }
