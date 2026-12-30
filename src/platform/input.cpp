#include "fake2d/input.h"
#include "fake2d/input_recording.h"

#include <cstdint>
#include <GLFW/glfw3.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <unordered_map>

namespace fake2d {

namespace {

const std::unordered_map<std::string_view, int> &KeyNameTable() {
    static const std::unordered_map<std::string_view, int> table = {
        // editing & navigation
        {"space", GLFW_KEY_SPACE},         {"escape", GLFW_KEY_ESCAPE},
        {"enter", GLFW_KEY_ENTER},         {"return", GLFW_KEY_ENTER},
        {"tab", GLFW_KEY_TAB},             {"backspace", GLFW_KEY_BACKSPACE},
        {"insert", GLFW_KEY_INSERT},       {"delete", GLFW_KEY_DELETE},
        {"page_up", GLFW_KEY_PAGE_UP},     {"page_down", GLFW_KEY_PAGE_DOWN},
        {"home", GLFW_KEY_HOME},           {"end", GLFW_KEY_END},
        {"caps_lock", GLFW_KEY_CAPS_LOCK},
        // arrows
        {"up", GLFW_KEY_UP}, {"down", GLFW_KEY_DOWN},
        {"left", GLFW_KEY_LEFT}, {"right", GLFW_KEY_RIGHT},
        // modifiers
        {"left_shift", GLFW_KEY_LEFT_SHIFT},     {"right_shift", GLFW_KEY_RIGHT_SHIFT},
        {"left_control", GLFW_KEY_LEFT_CONTROL}, {"right_control", GLFW_KEY_RIGHT_CONTROL},
        {"left_alt", GLFW_KEY_LEFT_ALT},         {"right_alt", GLFW_KEY_RIGHT_ALT},
        {"left_super", GLFW_KEY_LEFT_SUPER},     {"right_super", GLFW_KEY_RIGHT_SUPER},
        {"menu", GLFW_KEY_MENU},
        // punctuation
        {"-", GLFW_KEY_MINUS}, {"=", GLFW_KEY_EQUAL}, {"[", GLFW_KEY_LEFT_BRACKET},
        {"]", GLFW_KEY_RIGHT_BRACKET}, {"\\", GLFW_KEY_BACKSLASH}, {";", GLFW_KEY_SEMICOLON},
        {"'", GLFW_KEY_APOSTROPHE}, {"`", GLFW_KEY_GRAVE_ACCENT}, {",", GLFW_KEY_COMMA},
        {".", GLFW_KEY_PERIOD}, {"/", GLFW_KEY_SLASH},
    };
    return table;
}

int KeyToGlfw(std::string_view key) {
    // letters a-z and digits 0-9 follow a fixed layout
    if (key.size() == 1) {
        const char c = key[0];
        if (c >= 'a' && c <= 'z') {
            return GLFW_KEY_A + (c - 'a');
        }
        if (c >= '0' && c <= '9') {
            return GLFW_KEY_0 + (c - '0');
        }
    }
    // function keys f1..f12
    if (key.size() >= 2 && key[0] == 'f' && key.size() <= 3) {
        int number = 0;
        bool digits_only = true;
        for (const char c : key.substr(1)) {
            if (c < '0' || c > '9') {
                digits_only = false;
                break;
            }
            number = number * 10 + (c - '0');
        }
        if (digits_only && number >= 1 && number <= 12) {
            return GLFW_KEY_F1 + (number - 1);
        }
    }
    const auto it = KeyNameTable().find(key);
    return it != KeyNameTable().end() ? it->second : -1;
}

int PadButtonToGlfw(std::string_view button) {
    static const std::unordered_map<std::string_view, int> table = {
        {"a", GLFW_GAMEPAD_BUTTON_A},
        {"b", GLFW_GAMEPAD_BUTTON_B},
        {"x", GLFW_GAMEPAD_BUTTON_X},
        {"y", GLFW_GAMEPAD_BUTTON_Y},
        {"left_bumper", GLFW_GAMEPAD_BUTTON_LEFT_BUMPER},
        {"right_bumper", GLFW_GAMEPAD_BUTTON_RIGHT_BUMPER},
        {"back", GLFW_GAMEPAD_BUTTON_BACK},
        {"start", GLFW_GAMEPAD_BUTTON_START},
        {"guide", GLFW_GAMEPAD_BUTTON_GUIDE},
        {"left_thumb", GLFW_GAMEPAD_BUTTON_LEFT_THUMB},
        {"right_thumb", GLFW_GAMEPAD_BUTTON_RIGHT_THUMB},
        {"dpad_up", GLFW_GAMEPAD_BUTTON_DPAD_UP},
        {"dpad_right", GLFW_GAMEPAD_BUTTON_DPAD_RIGHT},
        {"dpad_down", GLFW_GAMEPAD_BUTTON_DPAD_DOWN},
        {"dpad_left", GLFW_GAMEPAD_BUTTON_DPAD_LEFT},
    };
    const auto it = table.find(button);
    return it != table.end() ? it->second : -1;
}

int PadAxisToGlfw(std::string_view axis) {
    static const std::unordered_map<std::string_view, int> table = {
        {"left_x", GLFW_GAMEPAD_AXIS_LEFT_X},
        {"left_y", GLFW_GAMEPAD_AXIS_LEFT_Y},
        {"right_x", GLFW_GAMEPAD_AXIS_RIGHT_X},
        {"right_y", GLFW_GAMEPAD_AXIS_RIGHT_Y},
        {"left_trigger", GLFW_GAMEPAD_AXIS_LEFT_TRIGGER},
        {"right_trigger", GLFW_GAMEPAD_AXIS_RIGHT_TRIGGER},
    };
    const auto it = table.find(axis);
    return it != table.end() ? it->second : -1;
}

constexpr float kStickDeadzone = 0.20f;

/// Radial dead zone on a stick pair, rescaled so full deflection still
/// reaches 1.0. `other` is the sibling axis (x for y and vice versa).
float ApplyStickDeadzone(const float axes[6], int axis, int other) {
    const float x = axes[axis];
    const float y = axes[other];
    const float magnitude = std::sqrt(x * x + y * y);
    if (!(magnitude > kStickDeadzone)) {
        return 0.0f;
    }
    const float scale = (magnitude - kStickDeadzone) / ((1.0f - kStickDeadzone) * magnitude);
    return x * scale;
}

} // namespace

std::string Input::Clipboard() const {
    if (window_) {
        const char *text = glfwGetClipboardString(static_cast<GLFWwindow *>(window_));
        return text ? text : "";
    }
    return clipboard_;
}
void Input::SetClipboard(std::string_view text) const {
    clipboard_.assign(text);
    if (window_)
        glfwSetClipboardString(static_cast<GLFWwindow *>(window_), clipboard_.c_str());
}

void Input::Attach(void *native_window) {
    window_ = native_window;
    if (window_ != nullptr) {
        GLFWwindow *window = static_cast<GLFWwindow *>(window_);
        // The engine owns no other user pointer on this window.
        glfwSetWindowUserPointer(window, this);
        glfwSetScrollCallback(window, [](GLFWwindow *win, double dx, double dy) {
            if (Input *input = static_cast<Input *>(glfwGetWindowUserPointer(win))) {
                input->wheel_x_pending_ += dx;
                input->wheel_pending_ += dy;
            }
        });
        // Typed characters (one callback per codepoint, layout- and
        // modifier-aware). Collected into the next frame's snapshot; text
        // fields read it through TextCodepoints().
        glfwSetCharCallback(window, [](GLFWwindow *win, unsigned int codepoint) {
            if (Input *input = static_cast<Input *>(glfwGetWindowUserPointer(win))) {
                input->text_pending_.push_back(codepoint);
            }
        });
        // Capture button press edges even if released within the same polling frame
        // (crucial for macOS trackpad tap-to-click).
        glfwSetMouseButtonCallback(window, [](GLFWwindow *win, int button, int action, int /*mods*/) {
            if (Input *input = static_cast<Input *>(glfwGetWindowUserPointer(win))) {
                if (button >= 0 && button < static_cast<int>(kButtonCount)) {
                    if (action == GLFW_PRESS) {
                        input->had_mouse_press_[button] = 1;
                    }
                }
            }
        });
        glfwSetKeyCallback(window, [](GLFWwindow *win, int key, int /*scancode*/, int action, int /*mods*/) {
            if (Input *input = static_cast<Input *>(glfwGetWindowUserPointer(win))) {
                if (key >= 0 && key < static_cast<int>(kKeyCount)) {
                    if (action == GLFW_PRESS) {
                        input->had_key_press_[key] = 1;
                    }
                }
            }
        });
    }
}

void Input::InjectFrame(const Vec2 &mouse_pos,
                        const std::vector<std::string_view> &keys_down,
                        const std::vector<std::int64_t> &buttons_down, double wheel,
                        const std::vector<unsigned int> &text) {
    std::fill(had_mouse_press_, had_mouse_press_ + kButtonCount, static_cast<std::uint8_t>(0));
    std::fill(tap_hold_, tap_hold_ + kButtonCount, static_cast<std::uint8_t>(0));
    std::fill(had_key_press_, had_key_press_ + kKeyCount, static_cast<std::uint8_t>(0));
    std::fill(key_tap_hold_, key_tap_hold_ + kKeyCount, static_cast<std::uint8_t>(0));

    // Same edge bookkeeping as NewFrame: current becomes previous, then the
    // new state is written on top.
    std::copy(keys_, keys_ + kKeyCount, prev_keys_);
    std::copy(buttons_, buttons_ + kButtonCount, prev_buttons_);

    std::fill(keys_, keys_ + kKeyCount, static_cast<std::uint8_t>(0));
    std::fill(buttons_, buttons_ + kButtonCount, static_cast<std::uint8_t>(0));
    for (std::string_view key : keys_down) {
        const int code = KeyToGlfw(key);
        if (code >= 0 && code < static_cast<int>(kKeyCount)) {
            keys_[code] = 1;
        }
    }
    for (std::int64_t button : buttons_down) {
        if (button >= 0 && button < static_cast<std::int64_t>(kButtonCount)) {
            buttons_[button] = 1;
        }
    }

    mouse_delta_ = {mouse_pos.x - mouse_pos_.x, mouse_pos.y - mouse_pos_.y};
    mouse_pos_ = mouse_pos;
    wheel_ = wheel;
    wheel_x_ = 0.0;
    pinch_delta_ = 0.0;
    text_input_ = text;
    std::fill(ai_applied_keys_, ai_applied_keys_ + kKeyCount, std::uint8_t{0});
    std::fill(ai_applied_buttons_, ai_applied_buttons_ + kButtonCount, std::uint8_t{0});
}

void Input::AiHoldKey(std::string_view key, bool down) {
    const int code = KeyToGlfw(key);
    if (code >= 0 && code < static_cast<int>(kKeyCount)) {
        ai_keys_[code] = down ? 1 : 0;
    }
}

void Input::AiHoldButton(std::int64_t button, bool down) {
    if (button >= 0 && button < static_cast<std::int64_t>(kButtonCount)) {
        ai_buttons_[button] = down ? 1 : 0;
    }
}

void Input::AiHoldMouse(const Vec2 &pos, bool down) {
    ai_mouse_pos_ = pos;
    ai_mouse_held_ = down;
}

void Input::AiClear() {
    std::fill(ai_keys_, ai_keys_ + kKeyCount, static_cast<std::uint8_t>(0));
    std::fill(ai_buttons_, ai_buttons_ + kButtonCount, static_cast<std::uint8_t>(0));
    ai_mouse_held_ = false;
}

void Input::CaptureSnapshot(InputFrameSnapshot &out, std::uint64_t step_index) const {
    out.Clear();
    out.step_index = step_index;
    out.mouse_x = mouse_pos_.x;
    out.mouse_y = mouse_pos_.y;
    out.mouse_dx = mouse_delta_.x;
    out.mouse_dy = mouse_delta_.y;
    out.wheel = wheel_;
    for (std::size_t k = 0; k < kKeyCount; ++k) {
        if (keys_[k] != 0) {
            out.SetKey(k, true);
        }
    }
    for (std::size_t b = 0; b < kButtonCount; ++b) {
        if (buttons_[b] != 0) {
            out.SetButton(b, true);
        }
    }
    for (int pad = 0; pad < kPadCount; ++pad) {
        out.pad_connected[pad] = pad_connected_[pad];
        for (int button = 0; button < kPadButtonCount; ++button) {
            if (pad_buttons_[pad][button] != 0) {
                out.SetPadButton(pad, button, true);
            }
        }
        for (int axis = 0; axis < kPadAxisCount; ++axis) {
            out.pad_axes[pad][axis] = pad_axes_[pad][axis];
        }
    }
    const std::size_t n =
        text_input_.size() < InputFrameSnapshot::kMaxText ? text_input_.size()
                                                          : InputFrameSnapshot::kMaxText;
    out.text_count = static_cast<std::uint16_t>(n);
    for (std::size_t i = 0; i < n; ++i) {
        out.text[i] = text_input_[i];
    }
}

void Input::ApplySnapshot(const InputFrameSnapshot &snap) {
    std::fill(ai_applied_keys_, ai_applied_keys_ + kKeyCount, std::uint8_t{0});
    std::fill(ai_applied_buttons_, ai_applied_buttons_ + kButtonCount, std::uint8_t{0});
    std::fill(had_mouse_press_, had_mouse_press_ + kButtonCount, static_cast<std::uint8_t>(0));
    std::fill(tap_hold_, tap_hold_ + kButtonCount, static_cast<std::uint8_t>(0));
    std::fill(had_key_press_, had_key_press_ + kKeyCount, static_cast<std::uint8_t>(0));
    std::fill(key_tap_hold_, key_tap_hold_ + kKeyCount, static_cast<std::uint8_t>(0));

    std::copy(keys_, keys_ + kKeyCount, prev_keys_);
    std::copy(buttons_, buttons_ + kButtonCount, prev_buttons_);
    for (int pad = 0; pad < kPadCount; ++pad) {
        std::copy(pad_buttons_[pad], pad_buttons_[pad] + kPadButtonCount,
                  prev_pad_buttons_[pad]);
    }

    std::fill(keys_, keys_ + kKeyCount, static_cast<std::uint8_t>(0));
    std::fill(buttons_, buttons_ + kButtonCount, static_cast<std::uint8_t>(0));
    for (std::size_t k = 0; k < kKeyCount; ++k) {
        keys_[k] = snap.Key(k) ? 1 : 0;
    }
    for (std::size_t b = 0; b < kButtonCount; ++b) {
        buttons_[b] = snap.Button(b) ? 1 : 0;
    }

    mouse_pos_ = {snap.mouse_x, snap.mouse_y};
    mouse_delta_ = {snap.mouse_dx, snap.mouse_dy};
    wheel_ = snap.wheel;
    wheel_x_ = 0.0;
    pinch_delta_ = 0.0;

    text_input_.clear();
    text_input_.reserve(InputFrameSnapshot::kMaxText);
    for (std::uint16_t i = 0; i < snap.text_count && i < InputFrameSnapshot::kMaxText; ++i) {
        text_input_.push_back(snap.text[i]);
    }

    for (int pad = 0; pad < kPadCount; ++pad) {
        pad_connected_[pad] = snap.pad_connected[pad];
        std::memset(pad_buttons_[pad], 0, sizeof(pad_buttons_[pad]));
        for (int button = 0; button < kPadButtonCount; ++button) {
            pad_buttons_[pad][button] = snap.PadButton(pad, button) ? 1 : 0;
        }
        for (int axis = 0; axis < kPadAxisCount; ++axis) {
            pad_axes_[pad][axis] = snap.pad_axes[pad][axis];
        }
    }
}

void Input::ApplyAiOverlay(bool advance_edges) {
    for (std::size_t k = 0; k < kKeyCount; ++k) {
        if (advance_edges) {
            prev_keys_[k] = keys_[k];
            if (ai_applied_keys_[k]) keys_[k] = ai_base_keys_[k];
        }
        ai_base_keys_[k] = keys_[k];
        ai_applied_keys_[k] = ai_keys_[k];
        if (ai_keys_[k]) keys_[k] = 1;
    }
    for (std::size_t b = 0; b < kButtonCount; ++b) {
        if (advance_edges) {
            prev_buttons_[b] = buttons_[b];
            if (ai_applied_buttons_[b]) buttons_[b] = ai_base_buttons_[b];
        }
        ai_base_buttons_[b] = buttons_[b];
        ai_applied_buttons_[b] = ai_buttons_[b];
        if (ai_buttons_[b]) buttons_[b] = 1;
    }
    if (ai_mouse_held_) {
        mouse_delta_ = {ai_mouse_pos_.x - mouse_pos_.x,
                        ai_mouse_pos_.y - mouse_pos_.y};
        mouse_pos_ = ai_mouse_pos_;
    }
}

void Input::NewFrame(void *native_window) {
    GLFWwindow *window = static_cast<GLFWwindow *>(native_window);
    if (window == nullptr) {
        // Nothing to poll, but the AI overlay still has to land: a CGL
        // headless run has no window either, and that is exactly where the
        // attract driver does most of its work.
        if (!text_pending_.empty()) {
            text_input_.clear();
            text_input_.swap(text_pending_);
            text_pending_.clear();
        }
        ApplyAiOverlay(true);
        return;
    }
    if (glfwGetWindowAttrib(window, GLFW_VISIBLE) == GLFW_FALSE) {
        // An invisible (headless) window never receives real input events,
        // but macOS still maps the global cursor into its coordinate space —
        // polling would make hover states follow the physical pointer, so
        // screenshot baselines differed run to run with the same binary and
        // seed. Treat it like no window at all: only InjectFrame and the AI
        // overlay feed the snapshot.
        ApplyAiOverlay(true);
        return;
    }

    std::copy(keys_, keys_ + kKeyCount, prev_keys_);
    std::copy(buttons_, buttons_ + kButtonCount, prev_buttons_);

    // glfwGetKey rejects anything outside [GLFW_KEY_SPACE, GLFW_KEY_LAST]
    // with a GLFW_INVALID_VALUE error, and those codes have no key behind
    // them anyway — scanning the whole array would spam the error callback
    // 35 times per frame. The skipped slots stay 0 (never pressed).
    for (int key = GLFW_KEY_SPACE; key <= GLFW_KEY_LAST; ++key) {
        const bool physical_down = (glfwGetKey(window, key) == GLFW_PRESS);
        if (key_tap_hold_[key]) {
            key_tap_hold_[key] = 0;
            keys_[key] = static_cast<std::uint8_t>(physical_down ? 1 : 0);
            had_key_press_[key] = 0;
        } else if (physical_down) {
            keys_[key] = 1;
            had_key_press_[key] = 0;
        } else if (had_key_press_[key]) {
            keys_[key] = 1;
            key_tap_hold_[key] = 1;
            had_key_press_[key] = 0;
        } else {
            keys_[key] = 0;
        }
    }
    for (int button = 0; button < static_cast<int>(kButtonCount); ++button) {
        const bool physical_down = (glfwGetMouseButton(window, button) == GLFW_PRESS);
        if (tap_hold_[button]) {
            tap_hold_[button] = 0;
            buttons_[button] = static_cast<std::uint8_t>(physical_down ? 1 : 0);
            had_mouse_press_[button] = 0;
        } else if (physical_down) {
            buttons_[button] = 1;
            had_mouse_press_[button] = 0;
        } else if (had_mouse_press_[button]) {
            buttons_[button] = 1;
            tap_hold_[button] = 1;
            had_mouse_press_[button] = 0;
        } else {
            buttons_[button] = 0;
        }
    }

    if (!has_primary_touch_ && pending_touches_.empty() && touch_mouse_guard_frames_ == 0) {
        double x = 0.0;
        double y = 0.0;
        glfwGetCursorPos(window, &x, &y);
        const Vec2 logical = has_viewport_layout_
                                 ? viewport_layout_.WindowToLogical(static_cast<float>(x),
                                                                    static_cast<float>(y))
                                 : Vec2{static_cast<float>(x), static_cast<float>(y)};
        mouse_delta_ = {logical.x - mouse_pos_.x, logical.y - mouse_pos_.y};
        mouse_pos_ = logical;
    }

    wheel_ = wheel_pending_;
    wheel_pending_ = 0.0;
    wheel_x_ = wheel_x_pending_;
    wheel_x_pending_ = 0.0;
    pinch_delta_ = pinch_pending_;
    pinch_pending_ = 0.0;

    // Publish the codepoints that arrived since the previous frame (the
    // callback runs during PollEvents, which precedes NewFrame).
    text_input_.clear();
    text_input_.swap(text_pending_);
    text_pending_.clear();

    // Merge mobile virtual keys and multi-touch (with primary-touch mouse
    // emulation) before the AI overlay.
    ProcessTouchesAndVirtualKeys();

    // Last, so the AI rides on top of whatever the window reported rather
    // than being mistaken for a physical release.
    ApplyAiOverlay(false);

    // Gamepads: poll every joystick slot. Hot-unplug simply reads neutral.
    for (int pad = 0; pad < kPadCount; ++pad) {
        std::copy(pad_buttons_[pad], pad_buttons_[pad] + kPadButtonCount, prev_pad_buttons_[pad]);
        pad_connected_[pad] = 0;
        std::memset(pad_buttons_[pad], 0, sizeof(pad_buttons_[pad]));
        std::memset(pad_axes_[pad], 0, sizeof(pad_axes_[pad]));
        // Emscripten's GLFW3 port does not implement the mapped-gamepad API
        // (glfwGetGamepadState is absent from libglfw); pads stay neutral on
        // the web build until the HTML5 Gamepad API is wired in directly.
#if !defined(__EMSCRIPTEN__)
        if (glfwJoystickIsGamepad(GLFW_JOYSTICK_1 + pad)) {
            GLFWgamepadstate state{};
            if (glfwGetGamepadState(GLFW_JOYSTICK_1 + pad, &state)) {
                pad_connected_[pad] = 1;
                for (int b = 0; b < kPadButtonCount; ++b) {
                    pad_buttons_[pad][b] = static_cast<std::uint8_t>(state.buttons[b] == GLFW_PRESS);
                }
                for (int a = 0; a < kPadAxisCount; ++a) {
                    pad_axes_[pad][a] = state.axes[a];
                }
            }
        }
#endif
    }
}

bool Input::KeyDown(std::string_view key) const {
    const int glfw_key = KeyToGlfw(key);
    return glfw_key >= 0 && keys_[glfw_key] != 0;
}

bool Input::KeyPressed(std::string_view key) const {
    const int glfw_key = KeyToGlfw(key);
    return glfw_key >= 0 && keys_[glfw_key] != 0 && prev_keys_[glfw_key] == 0;
}

bool Input::KeyReleased(std::string_view key) const {
    const int glfw_key = KeyToGlfw(key);
    return glfw_key >= 0 && keys_[glfw_key] == 0 && prev_keys_[glfw_key] != 0;
}

void Input::BindAction(std::string_view action, std::string_view key) {
    if (action.empty() || key.empty()) {
        return;
    }
    auto &keys = actions_[std::string(action)];
    for (const std::string &bound : keys) {
        if (bound == key) {
            return; // already bound
        }
    }
    keys.emplace_back(key);
}

void Input::ClearActions(std::string_view action) {
    if (action.empty()) {
        actions_.clear();
    } else {
        actions_.erase(std::string(action));
    }
}

bool Input::ActionDown(std::string_view action) const {
    const auto it = actions_.find(std::string(action));
    if (it == actions_.end()) {
        return false;
    }
    for (const std::string &key : it->second) {
        if (KeyDown(key)) {
            return true;
        }
    }
    return false;
}

bool Input::ActionPressed(std::string_view action) const {
    const auto it = actions_.find(std::string(action));
    if (it == actions_.end()) {
        return false;
    }
    for (const std::string &key : it->second) {
        if (KeyPressed(key)) {
            return true;
        }
    }
    return false;
}

bool Input::ActionReleased(std::string_view action) const {
    const auto it = actions_.find(std::string(action));
    if (it == actions_.end()) {
        return false;
    }
    for (const std::string &key : it->second) {
        if (KeyReleased(key)) {
            return true;
        }
    }
    return false;
}

bool Input::MouseDown(std::int64_t button) const {
    return button >= 0 && button < static_cast<std::int64_t>(kButtonCount) && buttons_[button] != 0;
}

bool Input::MousePressed(std::int64_t button) const {
    return button >= 0 && button < static_cast<std::int64_t>(kButtonCount) && buttons_[button] != 0 &&
           prev_buttons_[button] == 0;
}

bool Input::MouseReleased(std::int64_t button) const {
    return button >= 0 && button < static_cast<std::int64_t>(kButtonCount) && buttons_[button] == 0 &&
           prev_buttons_[button] != 0;
}

bool Input::GamepadConnected(int pad) const {
    return pad >= 0 && pad < kPadCount && pad_connected_[pad] != 0;
}

bool Input::GamepadButtonDown(int pad, std::string_view button) const {
    const int b = PadButtonToGlfw(button);
    return GamepadConnected(pad) && b >= 0 && pad_buttons_[pad][b] != 0;
}

bool Input::GamepadButtonPressed(int pad, std::string_view button) const {
    const int b = PadButtonToGlfw(button);
    return GamepadConnected(pad) && b >= 0 &&
           pad_buttons_[pad][b] != 0 && prev_pad_buttons_[pad][b] == 0;
}

bool Input::GamepadButtonReleased(int pad, std::string_view button) const {
    const int b = PadButtonToGlfw(button);
    return b >= 0 && pad >= 0 && pad < kPadCount &&
           pad_buttons_[pad][b] == 0 && prev_pad_buttons_[pad][b] != 0;
}

float Input::GamepadAxis(int pad, std::string_view axis) const {
    const int a = PadAxisToGlfw(axis);
    if (!GamepadConnected(pad) || a < 0) {
        return 0.0f;
    }
    switch (a) {
    case GLFW_GAMEPAD_AXIS_LEFT_X:
        return ApplyStickDeadzone(pad_axes_[pad], GLFW_GAMEPAD_AXIS_LEFT_X,
                                  GLFW_GAMEPAD_AXIS_LEFT_Y);
    case GLFW_GAMEPAD_AXIS_LEFT_Y:
        return ApplyStickDeadzone(pad_axes_[pad], GLFW_GAMEPAD_AXIS_LEFT_Y,
                                  GLFW_GAMEPAD_AXIS_LEFT_X);
    case GLFW_GAMEPAD_AXIS_RIGHT_X:
        return ApplyStickDeadzone(pad_axes_[pad], GLFW_GAMEPAD_AXIS_RIGHT_X,
                                  GLFW_GAMEPAD_AXIS_RIGHT_Y);
    case GLFW_GAMEPAD_AXIS_RIGHT_Y:
        return ApplyStickDeadzone(pad_axes_[pad], GLFW_GAMEPAD_AXIS_RIGHT_Y,
                                  GLFW_GAMEPAD_AXIS_RIGHT_X);
    default:
        // Triggers rest at -1; remap the full travel to 0..1.
        return std::clamp((pad_axes_[pad][a] + 1.0f) * 0.5f, 0.0f, 1.0f);
    }
}

std::string_view Input::GamepadName(int pad) const {
    if (!GamepadConnected(pad) || window_ == nullptr) {
        return {};
    }
#if defined(__EMSCRIPTEN__)
    // Emscripten's GLFW3 port has no mapped-gamepad API.
    const char *name = nullptr;
#else
    const char *name = glfwGetGamepadName(GLFW_JOYSTICK_1 + pad);
#endif
    return name ? std::string_view{name} : std::string_view{};
}

void Input::SetComposition(std::string_view utf8) {
    composition_.assign(utf8.begin(), utf8.end());
}

void Input::ClearComposition() {
    composition_.clear();
}

void Input::PushTextUtf8(std::string_view utf8) {
    const auto *p = reinterpret_cast<const unsigned char *>(utf8.data());
    const std::size_t n = utf8.size();
    std::size_t i = 0;
    while (i < n) {
        const unsigned char c = p[i];
        unsigned int cp = 0;
        if (c < 0x80u) {
            cp = c;
            i += 1;
        } else if ((c & 0xE0u) == 0xC0u && i + 1 < n && (p[i + 1] & 0xC0u) == 0x80u) {
            cp = ((static_cast<unsigned int>(c & 0x1Fu) << 6) |
                  static_cast<unsigned int>(p[i + 1] & 0x3Fu));
            i += 2;
        } else if ((c & 0xF0u) == 0xE0u && i + 2 < n && (p[i + 1] & 0xC0u) == 0x80u &&
                   (p[i + 2] & 0xC0u) == 0x80u) {
            cp = ((static_cast<unsigned int>(c & 0x0Fu) << 12) |
                  (static_cast<unsigned int>(p[i + 1] & 0x3Fu) << 6) |
                  static_cast<unsigned int>(p[i + 2] & 0x3Fu));
            i += 3;
        } else if ((c & 0xF8u) == 0xF0u && i + 3 < n && (p[i + 1] & 0xC0u) == 0x80u &&
                   (p[i + 2] & 0xC0u) == 0x80u && (p[i + 3] & 0xC0u) == 0x80u) {
            cp = ((static_cast<unsigned int>(c & 0x07u) << 18) |
                  (static_cast<unsigned int>(p[i + 1] & 0x3Fu) << 12) |
                  (static_cast<unsigned int>(p[i + 2] & 0x3Fu) << 6) |
                  static_cast<unsigned int>(p[i + 3] & 0x3Fu));
            i += 4;
        } else {
            i += 1;
            continue;
        }
        if (cp >= 0x20u && cp != 0x7Fu) {
            text_pending_.push_back(cp);
        }
    }
}

std::string_view TouchPhaseName(TouchPhase phase) {
    switch (phase) {
    case TouchPhase::Began:
        return "began";
    case TouchPhase::Moved:
        return "moved";
    case TouchPhase::Stationary:
        return "stationary";
    case TouchPhase::Ended:
        return "ended";
    case TouchPhase::Cancelled:
        return "cancelled";
    }
    return "stationary";
}

void Input::SetViewportLayout(const ViewportLayout &layout) {
    viewport_layout_ = layout;
    has_viewport_layout_ = true;
}

void Input::PushTouchEventLogical(std::int64_t id, float logical_x, float logical_y,
                                  TouchPhase phase) {
    pending_touches_.push_back(PendingTouch{id, logical_x, logical_y, phase});
}

void Input::PushTouchEventNormalized(std::int64_t id, float norm_x, float norm_y,
                                     TouchPhase phase) {
    const Vec2 pos = has_viewport_layout_
                         ? viewport_layout_.NormalizedToLogical(norm_x, norm_y)
                         : Vec2{norm_x * viewport_layout_.logical_width,
                                norm_y * viewport_layout_.logical_height};
    pending_touches_.push_back(PendingTouch{id, pos.x, pos.y, phase});
}

void Input::SetVirtualKey(std::string_view key, bool down) {
    const int code = KeyToGlfw(key);
    if (code >= 0 && code < static_cast<int>(kKeyCount)) {
        if (down) {
            had_virtual_key_press_[code] = 1;
        }
        virtual_keys_[code] = down ? 1 : 0;
    }
}

void Input::ClearVirtualKeys() {
    std::fill(virtual_keys_, virtual_keys_ + kKeyCount, static_cast<std::uint8_t>(0));
    std::fill(had_virtual_key_press_, had_virtual_key_press_ + kKeyCount,
              static_cast<std::uint8_t>(0));
    std::fill(virtual_key_tap_hold_, virtual_key_tap_hold_ + kKeyCount,
              static_cast<std::uint8_t>(0));
}

const TouchPoint *Input::FindTouch(std::int64_t id) const {
    for (const auto &t : touches_) {
        if (t.id == id) {
            return &t;
        }
    }
    return nullptr;
}

void Input::ProcessTouchesAndVirtualKeys() {
    // 1. Overlay virtual keys (e.g. mobile on-screen gamepad).
    for (std::size_t k = 0; k < kKeyCount; ++k) {
        if (virtual_key_tap_hold_[k]) {
            virtual_key_tap_hold_[k] = 0;
            if (virtual_keys_[k]) {
                keys_[k] = 1;
            }
            had_virtual_key_press_[k] = 0;
        } else if (virtual_keys_[k]) {
            keys_[k] = 1;
            had_virtual_key_press_[k] = 0;
        } else if (had_virtual_key_press_[k]) {
            keys_[k] = 1;
            virtual_key_tap_hold_[k] = 1;
            had_virtual_key_press_[k] = 0;
        }
    }

    // 2. Advance active touch contacts.
    touch_pressed_this_frame_ = false;
    touch_released_this_frame_ = false;
    for (auto &t : touches_) {
        t.dx = 0.0f;
        t.dy = 0.0f;
        t.phase = TouchPhase::Stationary;
    }

    bool primary_began_this_frame = false;
    bool primary_ended_this_frame = false;
    Vec2 primary_ended_pos = mouse_pos_;

    auto find_mut = [&](std::int64_t id) -> TouchPoint * {
        for (auto &t : touches_) {
            if (t.id == id) {
                return &t;
            }
        }
        return nullptr;
    };

    for (const PendingTouch &ev : pending_touches_) {
        if (ev.phase == TouchPhase::Began) {
            is_touch_device_ = true;
            touch_pressed_this_frame_ = true;
            if (TouchPoint *existing = find_mut(ev.id)) {
                existing->x = ev.x;
                existing->y = ev.y;
                existing->dx = 0.0f;
                existing->dy = 0.0f;
                existing->phase = TouchPhase::Began;
            } else {
                touches_.push_back(
                    TouchPoint{ev.id, ev.x, ev.y, 0.0f, 0.0f, TouchPhase::Began});
            }
            if (!has_primary_touch_) {
                has_primary_touch_ = true;
                primary_touch_id_ = ev.id;
                primary_began_this_frame = true;
            }
        } else if (ev.phase == TouchPhase::Moved) {
            is_touch_device_ = true;
            if (TouchPoint *existing = find_mut(ev.id)) {
                existing->dx += ev.x - existing->x;
                existing->dy += ev.y - existing->y;
                existing->x = ev.x;
                existing->y = ev.y;
                if (existing->phase != TouchPhase::Began) {
                    existing->phase = TouchPhase::Moved;
                }
            } else {
                touches_.push_back(
                    TouchPoint{ev.id, ev.x, ev.y, 0.0f, 0.0f, TouchPhase::Moved});
                if (!has_primary_touch_) {
                    has_primary_touch_ = true;
                    primary_touch_id_ = ev.id;
                    primary_began_this_frame = true;
                }
            }
        } else if (ev.phase == TouchPhase::Ended || ev.phase == TouchPhase::Cancelled) {
            touch_released_this_frame_ = true;
            for (auto it = touches_.begin(); it != touches_.end(); ++it) {
                if (it->id == ev.id) {
                    touches_.erase(it);
                    break;
                }
            }
            if (has_primary_touch_ && primary_touch_id_ == ev.id) {
                primary_ended_this_frame = true;
                primary_ended_pos = {ev.x, ev.y};
                has_primary_touch_ = false;
            }
        }
    }
    pending_touches_.clear();

    // 3. Drive mouse pointer & left button seamlessly from the primary touch.
    if (touch_tap_hold_) {
        touch_tap_hold_ = false;
        if (!has_primary_touch_) {
            buttons_[0] = 0;
        }
    }
    if (has_primary_touch_) {
        if (const TouchPoint *pt = FindTouch(primary_touch_id_)) {
            if (primary_began_this_frame) {
                mouse_delta_ = {0.0f, 0.0f};
            } else {
                mouse_delta_ = {pt->x - mouse_pos_.x, pt->y - mouse_pos_.y};
            }
            mouse_pos_ = {pt->x, pt->y};
            buttons_[0] = 1;
            touch_mouse_guard_frames_ = 3;
        }
    } else if (primary_ended_this_frame) {
        mouse_delta_ = {primary_ended_pos.x - mouse_pos_.x,
                        primary_ended_pos.y - mouse_pos_.y};
        mouse_pos_ = primary_ended_pos;
        if (primary_began_this_frame) {
            // Fast tap (began + ended before next frame): pulse left button for
            // one full frame so MousePressed(0) is guaranteed to be observed.
            buttons_[0] = 1;
            touch_tap_hold_ = true;
        } else {
            buttons_[0] = 0;
        }
        touch_mouse_guard_frames_ = 3;
    } else if (touch_mouse_guard_frames_ > 0) {
        --touch_mouse_guard_frames_;
        buttons_[0] = 0;
        mouse_delta_ = {0.0f, 0.0f};
    }
}

void Input::AdvanceTouchFrame() {
    std::copy(keys_, keys_ + kKeyCount, prev_keys_);
    std::copy(buttons_, buttons_ + kButtonCount, prev_buttons_);
    std::fill(keys_, keys_ + kKeyCount, static_cast<std::uint8_t>(0));
    ProcessTouchesAndVirtualKeys();
}

} // namespace fake2d
