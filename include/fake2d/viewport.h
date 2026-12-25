#pragma once

#include "fake2d/math.h"

#include <string_view>

namespace fake2d {

/// Engine-level responsive viewport scaling policy (inspired by Godot 4 stretch modes).
enum class ViewportScaleMode : int {
    /// Legacy 1:1 window-to-camera mapping (logical size == window size, no letterbox).
    Disabled = 0,
    /// Preserve design aspect ratio, fit entirely inside the framebuffer with
    /// letterbox/pillarbox bars. Guarantees zero clipping and zero distortion on
    /// any screen aspect ratio (phone portrait/landscape, tablet, ultrawide).
    FitLetterbox = 1,
    /// Preserve design scale without distortion and expand the visible logical
    /// area to fill the entire framebuffer (no letterbox bars).
    Expand = 2,
    /// Preserve design aspect ratio and fill the entire framebuffer (crops
    /// overflow symmetrically).
    Fill = 3,
};

/// Canonical lowercase string name for a ViewportScaleMode.
[[nodiscard]] std::string_view ViewportScaleModeName(ViewportScaleMode mode);

/// Parse a mode name ("disabled", "fit", "letterbox", "fit_letterbox",
/// "expand", "fill"; case-insensitive). Returns false if unrecognized.
bool ParseViewportScaleMode(std::string_view name, ViewportScaleMode &out);

/// Screen safe-area insets (notch, status bar, home indicator) in logical
/// viewport coordinates. Desktop defaults to all zeros.
struct SafeAreaInsets {
    float top = 0.0f;
    float right = 0.0f;
    float bottom = 0.0f;
    float left = 0.0f;
};

/// Computed physical-to-logical viewport mapping for the active frame.
struct ViewportLayout {
    ViewportScaleMode mode = ViewportScaleMode::FitLetterbox;
    float design_width = 1280.0f;
    float design_height = 720.0f;
    int fb_width = 1280;
    int fb_height = 720;
    float window_width = 1280.0f;
    float window_height = 720.0f;
    float logical_width = 1280.0f;
    float logical_height = 720.0f;
    /// Active physical viewport rectangle in framebuffer pixels (top-left origin).
    int viewport_x = 0;
    int viewport_y = 0;
    int viewport_w = 1280;
    int viewport_h = 720;
    /// Effective physical pixels per logical unit (feeds HiDPI font rasterization).
    float pixel_scale = 1.0f;

    /// OpenGL bottom-left origin Y coordinate for glViewport / glScissor.
    [[nodiscard]] int GlViewportY() const { return fb_height - (viewport_y + viewport_h); }

    /// True when the active viewport does not cover the full framebuffer.
    [[nodiscard]] bool HasLetterbox() const {
        return viewport_x != 0 || viewport_y != 0 || viewport_w != fb_width ||
               viewport_h != fb_height;
    }

    /// Map a point in host window coordinates ([0, window_width] x [0, window_height])
    /// into logical viewport coordinates ([0, logical_width] x [0, logical_height]).
    [[nodiscard]] Vec2 WindowToLogical(float wx, float wy) const;

    /// Inverse of WindowToLogical.
    [[nodiscard]] Vec2 LogicalToWindow(float lx, float ly) const;

    /// Map a normalized canvas coordinate ([0, 1] x [0, 1], top-left origin)
    /// into logical viewport coordinates.
    [[nodiscard]] Vec2 NormalizedToLogical(float nx, float ny) const;

    /// Map a logical top-left rectangle into OpenGL physical bottom-left scissor
    /// coordinates for the window framebuffer.
    [[nodiscard]] Rect LogicalRectToPhysicalGl(const Rect &logical_rect) const;

    /// Convert CSS safe-area insets overlapping the canvas (in CSS pixels) into
    /// logical viewport units, automatically discounting any margin already
    /// absorbed by letterbox/pillarbox bars.
    [[nodiscard]] SafeAreaInsets CssSafeAreaToLogical(float top_css, float right_css,
                                                      float bottom_css, float left_css,
                                                      float css_w, float css_h) const;
};

/// Pure calculation of ViewportLayout from mode, design resolution, physical
/// framebuffer size, and host window size.
[[nodiscard]] ViewportLayout ComputeViewportLayout(ViewportScaleMode mode,
                                                   float design_w, float design_h,
                                                   int fb_w, int fb_h,
                                                   float window_w, float window_h,
                                                   float fallback_content_scale = 1.0f);

} // namespace fake2d
