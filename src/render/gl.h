#pragma once

#include <cstdio>

#if defined(__EMSCRIPTEN__)
// Browser/WASM build targets WebGL2 = OpenGL ES 3.0. The final link uses
// -sMIN_WEBGL_VERSION=2 -sMAX_WEBGL_VERSION=2; all GL entry points are
// provided by Emscripten's libGL (no runtime loader needed).
#include <GLES3/gl3.h>
#elif defined(__APPLE__)
#define GL_SILENCE_DEPRECATION 1
#include <OpenGL/gl3.h>
#else
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef GL_GLEXT_PROTOTYPES
#define GL_GLEXT_PROTOTYPES 1
#endif
#include <GL/gl.h>
#include <GL/glext.h>
#endif

// MinGW's GL/gl.h pulls in windows.h. windef.h leaves `near`/`far` (and
// NEAR/FAR) as empty macros, and wingdi.h #defines DrawText to
// DrawTextA/DrawTextW (and DrawTextEx to DrawTextExA/W). Those collide
// with identifiers in this library and in the hello tests (`auto near =`).
// wingdi.h also #defines GetObject to GetObjectA/GetObjectW, which
// rewrites fakelua::NativeObject::GetObject at Windows call sites and
// leaves an undefined GetObjectA reference. Scrub them on every platform
// so a Linux regression can inject the same macros and fail here instead
// of only on Windows CI. This block must stay after the GL includes:
// windows.h arrives through <GL/gl.h>.
#ifdef DrawText
#undef DrawText
#endif
#ifdef DrawTextEx
#undef DrawTextEx
#endif
#ifdef GetObject
#undef GetObject
#endif
#ifdef near
#undef near
#endif
#ifdef far
#undef far
#endif
#ifdef NEAR
#undef NEAR
#endif
#ifdef FAR
#undef FAR
#endif

#if defined(_WIN32)
// opengl32 only exports GL 1.1; pull in the runtime function-pointer layer.
#include "render/gl_loader.h"
#else
static inline void fake2d_gl_load_functions() {}
#endif

namespace fake2d::glcaps {

// True when the active context predates GL 3.0 (legacy 2.1). On such
// contexts the engine takes its GL2 compatibility path: GLSL 120 shader
// variants, no VAO (attribute pointers re-specified per flush), and
// GL_LUMINANCE for single-channel textures. Detection happens once in
// Renderer::Init while the context is current.
inline bool legacy_mode = false;

// True on the Emscripten/WebGL2 build. The GL version string there starts
// with "WebGL 2.0", which the desktop major-version parse would otherwise
// misclassify as a legacy GL 2.x context. Shaders are rewritten to
// "#version 300 es" instead of GLSL 1.20.
inline bool gles_mode = false;

inline void Detect() {
#if defined(__EMSCRIPTEN__)
    gles_mode = true;
    legacy_mode = false;
    return;
#else
    const char *version = reinterpret_cast<const char *>(glGetString(GL_VERSION));
    int major = 0;
    if (version) {
        // "2.1 APPLE-..." / "3.3 Core ..." / "4.6.0 ..."
        if (std::sscanf(version, "%d", &major) != 1) {
            major = 3;
        }
    }
    legacy_mode = major < 3;
#endif
}

} // namespace fake2d::glcaps
