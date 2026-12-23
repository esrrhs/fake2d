#include "platform/window.h"
#include "fake2d/shader.h"
#include "fake2d/texture.h"

#include <GLFW/glfw3.h>

#include "render/gl.h"

#if defined(__APPLE__)
#include <OpenGL/OpenGL.h>
namespace fake2d::platform::detail {
void SetCocoaImeCursorRect(GLFWwindow *handle, int window_x, int window_y, int line_height);
void ClearCocoaImeCursorRect(GLFWwindow *handle);
void InstallCocoaImeCompositionHooks(GLFWwindow *handle, Window *owner);
void ClearCocoaImeCompositionHooks(GLFWwindow *handle);
} // namespace fake2d::platform::detail
#elif defined(_WIN32)
#define GLFW_EXPOSE_NATIVE_WIN32
#include <GLFW/glfw3native.h>
#include <windows.h>
#include <imm.h>
#endif

#include <algorithm>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#endif
#include <cstdio>
#include <string>
#include <vector>
#include <cstring>

namespace fake2d::platform {

Window::~Window() {
    Destroy();
}

bool Window::CreateGLFW(const WindowDesc &desc, int major, int minor, bool core_profile) {
    glfwDefaultWindowHints();
    // Opaque framebuffer: Emscripten's GLFW creates the WebGL canvas with
    // alpha = (GLFW_ALPHA_BITS > 0), and the default alpha bits are 8. An
    // alpha canvas is composited by the browser over the page (premultiplied),
    // so any destination alpha the blend lowers below 1 lets the white page
    // bleed through glyph edges. Desktop compositors ignore the alpha of an
    // opaque window, so this only ever showed on the web.
    glfwWindowHint(GLFW_ALPHA_BITS, 0);
    glfwWindowHint(GLFW_CONTEXT_VERSION_MAJOR, major);
    glfwWindowHint(GLFW_CONTEXT_VERSION_MINOR, minor);
    if (core_profile) {
        glfwWindowHint(GLFW_OPENGL_PROFILE, GLFW_OPENGL_CORE_PROFILE);
#if defined(__APPLE__)
        glfwWindowHint(GLFW_OPENGL_FORWARD_COMPAT, GLFW_TRUE);
#endif
    }
    if (desc.headless) {
        glfwWindowHint(GLFW_VISIBLE, GLFW_FALSE);
#if defined(__APPLE__)
        // Headless 截图必须与显示器 backing scale 无关：Retina 屏会把不可见窗口的
        // framebuffer 放大到 2x，而 content scale 随显示状态在 1x/2x 间漂移（逐进程
        // 不定），截图基线因此不可复现。headless 钉死 1x，可见窗口不受影响。
        glfwWindowHint(GLFW_COCOA_RETINA_FRAMEBUFFER, GLFW_FALSE);
#endif
    }
    glfwWindowHint(GLFW_RESIZABLE, desc.resizable ? GLFW_TRUE : GLFW_FALSE);

    handle_ = glfwCreateWindow(desc.width, desc.height, desc.title, nullptr, nullptr);
    if (!handle_) {
        return false;
    }

    glfwMakeContextCurrent(handle_);
    vsync_ = desc.vsync;
    glfwSwapInterval(desc.vsync ? 1 : 0);
    width_ = desc.width;
    height_ = desc.height;
    resizable_ = desc.resizable;
    RefreshSize();
    render_mode_ = RenderMode::GLFW;
    return true;
}

#if defined(__APPLE__)
bool Window::CreateCGLHeadless(int width, int height) {
    // The GL2 software renderer only shows up with offline renderers allowed;
    // try without the attribute as a last resort.
    CGLPixelFormatAttribute attrs[] = {kCGLPFAAllowOfflineRenderers,
                                       (CGLPixelFormatAttribute)0};
    CGLPixelFormatAttribute no_attrs[] = {(CGLPixelFormatAttribute)0};
    CGLPixelFormatObj pix = nullptr;
    GLint npix = 0;
    if (CGLChoosePixelFormat(attrs, &pix, &npix) != kCGLNoError || npix == 0) {
        if (CGLChoosePixelFormat(no_attrs, &pix, &npix) != kCGLNoError || npix == 0) {
            return false;
        }
    }
    CGLContextObj ctx = nullptr;
    const CGLError ctx_err = CGLCreateContext(pix, nullptr, &ctx);
    CGLReleasePixelFormat(pix);
    if (ctx_err != kCGLNoError || !ctx) {
        return false;
    }
    if (CGLSetCurrentContext(ctx) != kCGLNoError) {
        CGLReleaseContext(ctx);
        return false;
    }

    // Offscreen render target. The unsuffixed FBO entry points dispatch
    // correctly on legacy 2.1 contexts (probe-verified on the software
    // renderer: FRAMEBUFFER_COMPLETE + exact-color glReadPixels).
    glGenTextures(1, &fbo_texture_);
    glBindTexture(GL_TEXTURE_2D, fbo_texture_);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA,
                 GL_UNSIGNED_BYTE, nullptr);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glGenFramebuffers(1, &fbo_);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo_);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                           fbo_texture_, 0);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
        std::fprintf(stderr, "fake2d: CGL headless framebuffer incomplete (0x%x)\n",
                     glCheckFramebufferStatus(GL_FRAMEBUFFER));
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &fbo_);
        glDeleteTextures(1, &fbo_texture_);
        fbo_ = 0;
        fbo_texture_ = 0;
        CGLSetCurrentContext(nullptr);
        CGLReleaseContext(ctx);
        return false;
    }
    glViewport(0, 0, width, height);

    cgl_context_ = ctx;
    render_mode_ = RenderMode::CGLHeadlessFBO;
    should_close_ = false;
    width_ = width;
    height_ = height;
    fb_width_ = width;
    fb_height_ = height;
    content_scale_ = 1.0f;
    return true;
}
#endif

bool Window::Create(const WindowDesc &desc) {
    should_close_ = false;
    glfwSetErrorCallback([](int code, const char *message) {
        std::fprintf(stderr, "fake2d: GLFW error %d: %s\n", code,
                     message ? message : "(no message)");
    });
    if (!glfwInit()) {
        std::fprintf(stderr, "fake2d: glfwInit failed\n");
        return false;
    }

    // Ladder: 3.3 core first; a 2.1 legacy context keeps every machine
    // without a core pixel format rendering (the engine's GL2 path handles
    // the reduced API).
    if (CreateGLFW(desc, 3, 3, true)) {
        return true;
    }
    if (CreateGLFW(desc, 2, 1, false)) {
        std::fprintf(stderr, "fake2d: no GL 3.3 pixel format; created a legacy 2.1 context\n");
        return true;
    }
#if defined(__APPLE__)
    // macOS VMs whose only renderer is the Apple Software Renderer expose no
    // NSGL pixel format at all (GLFW 65545). Headless runs fall back to a
    // drawable-less CGL context + offscreen FBO.
    if (desc.headless) {
        glfwTerminate();
        if (CreateCGLHeadless(desc.width, desc.height)) {
            std::fprintf(stderr, "fake2d: GLFW pixel format unavailable; "
                                 "rendering offscreen through a CGL headless context\n");
            return true;
        }
        std::fprintf(stderr, "fake2d: CGL headless fallback failed\n");
        return false;
    }
#endif
    std::fprintf(stderr, "fake2d: glfwCreateWindow failed\n");
    glfwTerminate();
    return false;
}

bool Window::RefreshSize() {
    if (!handle_) {
        return false;
    }
    int w = width_;
    int h = height_;
    int fbw = 0;
    int fbh = 0;
    float sx = 1.0f;
    float sy = 1.0f;
    glfwGetWindowSize(handle_, &w, &h);
    glfwGetFramebufferSize(handle_, &fbw, &fbh);
    glfwGetWindowContentScale(handle_, &sx, &sy);

    float scale = (sx + sy) * 0.5f;
    if (!(scale > 0.0f)) {
        scale = 1.0f;
    }
    // Some platforms expose a zero framebuffer size transiently; fall back to
    // the logical window size scaled by the reported content scale.
    if (fbw <= 0 || fbh <= 0) {
        fbw = static_cast<int>(w * scale);
        fbh = static_cast<int>(h * scale);
    }

#if defined(__EMSCRIPTEN__)
    // The page stretches the canvas with CSS (width:100%) and browsers may
    // run at devicePixelRatio > 1. Render at CSS size x min(DPR, 2.5)
    // physical pixels while the logical window size (what scripts and the
    // mouse see, in GLFW "window" coordinates) stays untouched.
    {
        int bw = 0;
        int bh = 0;
        // clang-format off
        const int synced = MAIN_THREAD_EM_ASM_INT({
            var c = Module['canvas'];
            if (!c) return 0;
            var rect = c.getBoundingClientRect();
            var cssW = rect.width > 0 ? rect.width : c.clientWidth;
            var cssH = rect.height > 0 ? rect.height : c.clientHeight;
            if (!(cssW > 0) || !(cssH > 0)) return 0;
            var dpr = (typeof window.devicePixelRatio === 'number' && window.devicePixelRatio > 0)
                          ? window.devicePixelRatio : 1.0;
            dpr = Math.min(dpr, 2.5);
            var wantW = Math.max(1, Math.round(cssW * dpr));
            var wantH = Math.max(1, Math.round(cssH * dpr));
            // Only touch the backing store when it differs: resizing a canvas
            // clears it, and GLFW may reset it to the logical size.
            if (c.width !== wantW || c.height !== wantH) {
                c.width = wantW;
                c.height = wantH;
            }
            setValue($0, c.width, 'i32');
            setValue($1, c.height, 'i32');
            return 1;
        }, &bw, &bh);
        // clang-format on
        if (synced && bw > 0 && bh > 0) {
            fbw = bw;
            fbh = bh;
            if (w > 0 && h > 0) {
                scale = 0.5f * (static_cast<float>(fbw) / static_cast<float>(w) +
                                static_cast<float>(fbh) / static_cast<float>(h));
            }
        }
    }
#endif

    const bool changed = w != width_ || h != height_ ||
                         fbw != fb_width_ || fbh != fb_height_ ||
                         scale != content_scale_;
    width_ = w;
    height_ = h;
    fb_width_ = fbw;
    fb_height_ = fbh;
    content_scale_ = scale;
    return changed;
}

void Window::Destroy() {
    for (GLFWcursor *&cursor : cursors_) {
        if (cursor != nullptr) {
            glfwDestroyCursor(cursor);
            cursor = nullptr;
        }
    }
    if (render_mode_ == RenderMode::CGLHeadlessFBO) {
#if defined(__APPLE__)
        if (cgl_context_) {
            CGLContextObj ctx = static_cast<CGLContextObj>(cgl_context_);
            CGLSetCurrentContext(ctx);
            Shader::ReleaseDefault2D();
            Texture2D::ReleaseWhite();
            if (fbo_) {
                glDeleteFramebuffers(1, &fbo_);
                fbo_ = 0;
            }
            if (fbo_texture_) {
                glDeleteTextures(1, &fbo_texture_);
                fbo_texture_ = 0;
            }
            CGLSetCurrentContext(nullptr);
            CGLReleaseContext(ctx);
            cgl_context_ = nullptr;
        }
#endif
        render_mode_ = RenderMode::GLFW;
        return;
    }
    if (handle_) {
#if defined(__APPLE__)
        detail::ClearCocoaImeCursorRect(handle_);
#endif
        glfwMakeContextCurrent(handle_);
        Shader::ReleaseDefault2D();
        Texture2D::ReleaseWhite();
        glfwDestroyWindow(handle_);
        handle_ = nullptr;
        glfwTerminate();
    }
}

void Window::PollEvents() {
    if (handle_) {
        glfwPollEvents();
    }
}

void Window::SwapBuffers() {
    if (handle_) {
        glfwSwapBuffers(handle_);
    }
    // CGLHeadlessFBO: no drawable to swap with; the FBO contents are read
    // via SaveScreenshot.
}

void Window::SetSize(int width, int height) {
    if (width <= 0 || height <= 0) {
        return;
    }
    width_ = width;
    height_ = height;
    if (handle_) {
        glfwSetWindowSize(handle_, width, height);
        RefreshSize();
    }
}

void Window::SetResizable(bool resizable) {
    resizable_ = resizable;
    if (handle_) {
        glfwSetWindowAttrib(handle_, GLFW_RESIZABLE,
                            resizable ? GLFW_TRUE : GLFW_FALSE);
    }
}

void Window::SetMinSize(int width, int height) {
    min_width_ = width > 0 ? width : 0;
    min_height_ = height > 0 ? height : 0;
    if (handle_) {
        glfwSetWindowSizeLimits(handle_,
                                min_width_ > 0 ? min_width_ : GLFW_DONT_CARE,
                                min_height_ > 0 ? min_height_ : GLFW_DONT_CARE,
                                GLFW_DONT_CARE, GLFW_DONT_CARE);
    }
}

void Window::SetCursorShape(int shape) {
    if (shape < 0 || shape >= 6) {
        return;
    }
    if (shape == cursor_shape_) {
        return;
    }
    cursor_shape_ = shape;
    if (handle_ == nullptr) {
        return;
    }
    if (cursors_[shape] == nullptr) {
        int glfw_shape = GLFW_ARROW_CURSOR;
        switch (shape) {
            case 1: glfw_shape = GLFW_IBEAM_CURSOR; break;
            case 2: glfw_shape = GLFW_CROSSHAIR_CURSOR; break;
            case 3: glfw_shape = GLFW_HAND_CURSOR; break;
            case 4: glfw_shape = GLFW_HRESIZE_CURSOR; break;
            case 5: glfw_shape = GLFW_VRESIZE_CURSOR; break;
            default: break;
        }
        cursors_[shape] = glfwCreateStandardCursor(glfw_shape);
    }
    glfwSetCursor(handle_, cursors_[shape]);
}

void Window::SetImeCursorRect(int window_x, int window_y, int line_height) {
    ime_rect_ = {window_x, window_y, line_height};
    if (!handle_) {
        return;
    }
#if defined(__APPLE__)
    detail::SetCocoaImeCursorRect(handle_, window_x, window_y, line_height);
#elif defined(_WIN32)
    if (HWND hwnd = glfwGetWin32Window(handle_)) {
        if (HIMC himc = ImmGetContext(hwnd)) {
            COMPOSITIONFORM cf{};
            cf.dwStyle = CFS_POINT;
            cf.ptCurrentPos.x = static_cast<LONG>(window_x);
            cf.ptCurrentPos.y = static_cast<LONG>(window_y);
            ImmSetCompositionWindow(himc, &cf);
            CANDIDATEFORM cdf{};
            cdf.dwIndex = 0;
            cdf.dwStyle = CFS_CANDIDATEPOS;
            cdf.ptCurrentPos.x = static_cast<LONG>(window_x);
            cdf.ptCurrentPos.y = static_cast<LONG>(window_y + (line_height > 0 ? line_height : 16));
            ImmSetCandidateWindow(himc, &cdf);
            ImmReleaseContext(hwnd, himc);
        }
    }
#endif
}

bool Window::ShouldClose() const {
    if (render_mode_ == RenderMode::CGLHeadlessFBO) {
        // No GLFW window exists; RequestQuit / RequestRelaunch still have
        // to stop the loop before the frame budget runs out.
        return should_close_;
    }
    return handle_ == nullptr || glfwWindowShouldClose(handle_);
}

void Window::SetShouldClose(bool close) {
    should_close_ = close;
    if (handle_) {
        glfwSetWindowShouldClose(handle_, close ? GLFW_TRUE : GLFW_FALSE);
    }
}

void Window::SetTitle(const char *title) {
    if (handle_ && title != nullptr) {
        glfwSetWindowTitle(handle_, title);
    }
}

void Window::SetFullscreen(bool fullscreen) {
    if (!handle_ || fullscreen == fullscreen_) {
        return;
    }
    if (fullscreen) {
        glfwGetWindowPos(handle_, &windowed_x_, &windowed_y_);
        glfwGetWindowSize(handle_, &windowed_w_, &windowed_h_);
        GLFWmonitor *monitor = glfwGetPrimaryMonitor();
        if (!monitor) {
            return;
        }
        const GLFWvidmode *mode = glfwGetVideoMode(monitor);
        glfwSetWindowMonitor(handle_, monitor, 0, 0, mode->width, mode->height,
                             mode->refreshRate);
        fullscreen_ = true;
    } else {
        glfwSetWindowMonitor(handle_, nullptr, windowed_x_, windowed_y_,
                             windowed_w_ > 0 ? windowed_w_ : width_,
                             windowed_h_ > 0 ? windowed_h_ : height_, GLFW_DONT_CARE);
        fullscreen_ = false;
    }
}


void Window::SetIcon(const unsigned char *rgba, int width, int height) {
    if (!handle_ || rgba == nullptr || width <= 0 || height <= 0) {
        return;
    }
    GLFWimage image{};
    image.width = width;
    image.height = height;
    image.pixels = const_cast<unsigned char *>(rgba);
    glfwSetWindowIcon(handle_, 1, &image);
}

void Window::SetVSync(bool enabled) {
    vsync_ = enabled;
    if (handle_) {
        glfwSwapInterval(enabled ? 1 : 0);
    }
}

bool Window::IsFocused() const {
    if (!handle_) {
        return false;
    }
    return glfwGetWindowAttrib(handle_, GLFW_FOCUSED) == GLFW_TRUE;
}

std::vector<Window::VideoMode> Window::VideoModes() const {
    std::vector<VideoMode> out;
    GLFWmonitor *monitor = glfwGetPrimaryMonitor();
    if (!monitor) {
        return out;
    }
    int count = 0;
    const GLFWvidmode *modes = glfwGetVideoModes(monitor, &count);
    if (!modes || count <= 0) {
        return out;
    }
    out.reserve(static_cast<size_t>(count));
    for (int i = 0; i < count; ++i) {
        out.push_back({modes[i].width, modes[i].height, modes[i].refreshRate});
    }
    return out;
}

void Window::PumpFrame() {
    PollEvents();
    SwapBuffers();
}

void Window::SetImeCompositionHandler(void *user, ImeCompositionHandler handler) {
    ime_user_ = user;
    ime_handler_ = handler;
#if defined(__APPLE__)
    if (handle_) {
        if (handler) {
            detail::InstallCocoaImeCompositionHooks(handle_, this);
        } else {
            detail::ClearCocoaImeCompositionHooks(handle_);
        }
    }
#elif defined(_WIN32)
    if (handle_ && handler) {
        InstallWin32ImeHooks();
    }
#endif
}

void Window::EmitImeComposition(const char *utf8, int bytes) {
    if (!ime_handler_) {
        return;
    }
    if (utf8 == nullptr || bytes <= 0) {
        ime_handler_(ime_user_, "", 0);
        return;
    }
    ime_handler_(ime_user_, utf8, bytes);
}

#if defined(_WIN32)
namespace {
struct Win32ImeState {
    WNDPROC prev = nullptr;
    Window *owner = nullptr;
};
const wchar_t *kWin32ImeProp = L"fake2d.ime";

LRESULT CALLBACK Fake2dImeWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto *state = reinterpret_cast<Win32ImeState *>(GetPropW(hwnd, kWin32ImeProp));
    WNDPROC prev = state ? state->prev : nullptr;
    if (state && state->owner) {
        if (msg == WM_IME_COMPOSITION) {
            if (HIMC himc = ImmGetContext(hwnd)) {
                if (lParam & GCS_COMPSTR) {
                    const LONG bytes = ImmGetCompositionStringW(himc, GCS_COMPSTR, nullptr, 0);
                    if (bytes > 0) {
                        std::wstring wide(static_cast<size_t>(bytes / sizeof(wchar_t)), L'\0');
                        ImmGetCompositionStringW(himc, GCS_COMPSTR, wide.data(),
                                                 static_cast<DWORD>(bytes));
                        const int need = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                                             static_cast<int>(wide.size()), nullptr,
                                                             0, nullptr, nullptr);
                        std::string utf8(static_cast<size_t>(std::max(need, 0)), '\0');
                        if (need > 0) {
                            WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                                static_cast<int>(wide.size()), utf8.data(), need,
                                                nullptr, nullptr);
                        }
                        state->owner->EmitImeComposition(utf8.c_str(), need);
                    } else {
                        state->owner->EmitImeComposition("", 0);
                    }
                }
                if (lParam & GCS_RESULTSTR) {
                    state->owner->EmitImeComposition("", 0);
                }
                ImmReleaseContext(hwnd, himc);
            }
        } else if (msg == WM_IME_ENDCOMPOSITION) {
            state->owner->EmitImeComposition("", 0);
        }
    }
    if (prev) {
        return CallWindowProcW(prev, hwnd, msg, wParam, lParam);
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}
} // namespace

void Window::InstallWin32ImeHooks() {
    if (!handle_) {
        return;
    }
    HWND hwnd = glfwGetWin32Window(handle_);
    if (!hwnd || GetPropW(hwnd, kWin32ImeProp)) {
        return;
    }
    auto *state = new Win32ImeState();
    state->owner = this;
    state->prev = reinterpret_cast<WNDPROC>(
        SetWindowLongPtrW(hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(Fake2dImeWndProc)));
    SetPropW(hwnd, kWin32ImeProp, state);
}
#endif

} // namespace fake2d::platform
