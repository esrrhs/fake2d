#pragma once

#include <vector>

struct GLFWwindow;
struct GLFWcursor;

namespace fake2d::platform {

struct WindowDesc {
    const char *title = "fake2d";
    int width = 1280;
    int height = 720;
    bool vsync = true;
    bool headless = false;
    bool resizable = true;
};

/// How the GL context was created.
enum class RenderMode {
    /// GLFW window: 3.3 core, falling back to a 2.1 legacy context when the
    /// system offers no 3.3 pixel format (the engine renders either way).
    GLFW,
    /// macOS headless only: GLFW cannot find any pixel format on software-
    /// renderer-only VMs (NSGL 65545), so the context is created directly
    /// through CGL with no drawable and all rendering goes into an offscreen
    /// FBO (screenshots read from it; SwapBuffers is a no-op).
    CGLHeadlessFBO,
};

class Window {
public:
    Window() = default;
    ~Window();

    Window(const Window &) = delete;
    Window &operator=(const Window &) = delete;

    bool Create(const WindowDesc &desc);
    void Destroy();
    void PollEvents();
    void SwapBuffers();
    [[nodiscard]] bool ShouldClose() const;
    /// Programmatic close request (equivalent to the user clicking the X).
    void SetShouldClose(bool close = true);
    /// Update the OS window title bar text.
    void SetTitle(const char *title);
    /// Toggle borderless fullscreen on the primary monitor; restoring
    /// returns to the windowed geometry captured at enter time.
    void SetFullscreen(bool fullscreen);
    [[nodiscard]] bool IsFullscreen() const { return fullscreen_; }
    [[nodiscard]] GLFWwindow *Handle() const { return handle_; }
    /// Resize the OS window (logical points); ignored for headless contexts.
    void SetSize(int width, int height);
    void SetResizable(bool resizable);
    [[nodiscard]] bool Resizable() const { return resizable_; }
    /// Minimum user-resizable size (0 = no constraint on that axis).
    void SetMinSize(int width, int height);
    /// Cursor shape: 0 arrow, 1 ibeam, 2 crosshair, 3 hand, 4 hresize,
    /// 5 vresize (ignored for headless contexts).
    void SetCursorShape(int shape);
    [[nodiscard]] int CursorShape() const { return cursor_shape_; }
    /// Notify native OS IME of the active text caret rect (logical window points, top-left origin).
    void SetImeCursorRect(int window_x, int window_y, int line_height);
    struct ImeRect {
        int x = 0;
        int y = 0;
        int height = 0;
    };
    [[nodiscard]] ImeRect ImeCursorRect() const { return ime_rect_; }

    /// Replace the window icon (32-bit RGBA, top-left origin). No-op when
    /// headless / width or height <= 0 / pixels null. Copies pixels into GLFW.
    void SetIcon(const unsigned char *rgba, int width, int height);
    /// Enable or disable vertical sync (glfwSwapInterval 1/0).
    void SetVSync(bool enabled);
    [[nodiscard]] bool VSync() const { return vsync_; }
    /// True when the OS window currently has input focus (false when headless).
    [[nodiscard]] bool IsFocused() const;
    struct VideoMode {
        int width = 0;
        int height = 0;
        int refresh_hz = 0;
    };
    /// Primary-monitor video modes from GLFW (may be empty headless / no monitor).
    [[nodiscard]] std::vector<VideoMode> VideoModes() const;
    /// One-shot pump: PollEvents + SwapBuffers. Used by hosts that need a
    /// loading-frame present without running the full Engine::Run loop.
    void PumpFrame();

    /// Optional sink for OS IME composition (preedit) UTF-8. User pointer is
    /// typically the Input instance; null handler disables the bridge.
    using ImeCompositionHandler = void (*)(void *user, const char *utf8, int bytes);
    void SetImeCompositionHandler(void *user, ImeCompositionHandler handler);
    void EmitImeComposition(const char *utf8, int bytes);

    /// Logical window size in points.
    [[nodiscard]] int Width() const { return width_; }
    [[nodiscard]] int Height() const { return height_; }
    /// Physical framebuffer size in pixels (differs on HiDPI/Retina).
    [[nodiscard]] int FramebufferWidth() const { return fb_width_; }
    [[nodiscard]] int FramebufferHeight() const { return fb_height_; }
    /// framebuffer points -> pixels scale, x/y averaged.
    [[nodiscard]] float ContentScale() const { return content_scale_; }
    /// Context-creation path actually taken (see RenderMode).
    [[nodiscard]] RenderMode GetRenderMode() const { return render_mode_; }
    /// Re-query sizes after event polling; returns true when any changed.
    bool RefreshSize();

private:
    bool CreateGLFW(const WindowDesc &desc, int major, int minor, bool core_profile);
#if defined(_WIN32)
    void InstallWin32ImeHooks();
#endif
#if defined(__APPLE__)
    bool CreateCGLHeadless(int width, int height);
    void *cgl_context_ = nullptr; // CGLContextObj
    unsigned fbo_ = 0;
    unsigned fbo_texture_ = 0;
#endif
    RenderMode render_mode_ = RenderMode::GLFW;
    // GLFW close flag has no handle on the CGL headless fallback, so
    // RequestQuit / RequestRelaunch keep their request here instead.
    bool should_close_ = false;
    GLFWwindow *handle_ = nullptr;
    int width_ = 0;
    int height_ = 0;
    int fb_width_ = 0;
    int fb_height_ = 0;
    float content_scale_ = 1.0f;
    bool fullscreen_ = false;
    bool resizable_ = true;
    int min_width_ = 0;
    int min_height_ = 0;
    int cursor_shape_ = 0;
    ImeRect ime_rect_{};
    bool vsync_ = true;
    void *ime_user_ = nullptr;
    ImeCompositionHandler ime_handler_ = nullptr;
    GLFWcursor *cursors_[6] = {}; // lazily created standard cursors
    // Windowed geometry saved when entering fullscreen for a clean restore.
    int windowed_x_ = 0;
    int windowed_y_ = 0;
    int windowed_w_ = 0;
    int windowed_h_ = 0;
};

} // namespace fake2d::platform
