#include "fake2d/viewport.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <string>

namespace fake2d {

std::string_view ViewportScaleModeName(ViewportScaleMode mode) {
    switch (mode) {
    case ViewportScaleMode::Disabled:
        return "disabled";
    case ViewportScaleMode::FitLetterbox:
        return "fit";
    case ViewportScaleMode::Expand:
        return "expand";
    case ViewportScaleMode::Fill:
        return "fill";
    }
    return "fit";
}

bool ParseViewportScaleMode(std::string_view name, ViewportScaleMode &out) {
    std::string lower;
    lower.reserve(name.size());
    for (unsigned char c : name) {
        lower.push_back(static_cast<char>(std::tolower(c)));
    }
    if (lower == "disabled" || lower == "none" || lower == "off") {
        out = ViewportScaleMode::Disabled;
        return true;
    }
    if (lower == "fit" || lower == "letterbox" || lower == "fit_letterbox") {
        out = ViewportScaleMode::FitLetterbox;
        return true;
    }
    if (lower == "expand") {
        out = ViewportScaleMode::Expand;
        return true;
    }
    if (lower == "fill" || lower == "cover") {
        out = ViewportScaleMode::Fill;
        return true;
    }
    return false;
}

Vec2 ViewportLayout::WindowToLogical(float wx, float wy) const {
    if (window_width <= 0.0f || window_height <= 0.0f || viewport_w <= 0 || viewport_h <= 0) {
        return {wx, wy};
    }
    const float fx = wx * (static_cast<float>(fb_width) / window_width);
    const float fy = wy * (static_cast<float>(fb_height) / window_height);
    const float lx = (fx - static_cast<float>(viewport_x)) *
                     (logical_width / static_cast<float>(viewport_w));
    const float ly = (fy - static_cast<float>(viewport_y)) *
                     (logical_height / static_cast<float>(viewport_h));
    return {lx, ly};
}

Vec2 ViewportLayout::LogicalToWindow(float lx, float ly) const {
    if (fb_width <= 0 || fb_height <= 0 || logical_width <= 0.0f || logical_height <= 0.0f) {
        return {lx, ly};
    }
    const float fx = static_cast<float>(viewport_x) +
                     lx * (static_cast<float>(viewport_w) / logical_width);
    const float fy = static_cast<float>(viewport_y) +
                     ly * (static_cast<float>(viewport_h) / logical_height);
    const float wx = fx * (window_width / static_cast<float>(fb_width));
    const float wy = fy * (window_height / static_cast<float>(fb_height));
    return {wx, wy};
}

Vec2 ViewportLayout::NormalizedToLogical(float nx, float ny) const {
    if (viewport_w <= 0 || viewport_h <= 0) {
        return {nx * logical_width, ny * logical_height};
    }
    const float fx = nx * static_cast<float>(fb_width);
    const float fy = ny * static_cast<float>(fb_height);
    const float lx = (fx - static_cast<float>(viewport_x)) *
                     (logical_width / static_cast<float>(viewport_w));
    const float ly = (fy - static_cast<float>(viewport_y)) *
                     (logical_height / static_cast<float>(viewport_h));
    return {lx, ly};
}

Rect ViewportLayout::LogicalRectToPhysicalGl(const Rect &logical_rect) const {
    if (logical_width <= 0.0f || logical_height <= 0.0f || viewport_w <= 0 || viewport_h <= 0) {
        return logical_rect;
    }
    const float sx = static_cast<float>(viewport_w) / logical_width;
    const float sy = static_cast<float>(viewport_h) / logical_height;
    const float gl_vp_y = static_cast<float>(GlViewportY());
    const float px = static_cast<float>(viewport_x) + logical_rect.x * sx;
    const float py = gl_vp_y + (logical_height - (logical_rect.y + logical_rect.height)) * sy;
    return {px, py, logical_rect.width * sx, logical_rect.height * sy};
}

SafeAreaInsets ViewportLayout::CssSafeAreaToLogical(float top_css, float right_css,
                                                    float bottom_css, float left_css,
                                                    float css_w, float css_h) const {
    SafeAreaInsets out{};
    if (css_w <= 0.0f || css_h <= 0.0f || viewport_w <= 0 || viewport_h <= 0 ||
        fb_width <= 0 || fb_height <= 0) {
        return out;
    }
    const float fb_per_css_x = static_cast<float>(fb_width) / css_w;
    const float fb_per_css_y = static_cast<float>(fb_height) / css_h;

    const float top_fb = std::max(0.0f, top_css) * fb_per_css_y;
    const float bottom_fb = std::max(0.0f, bottom_css) * fb_per_css_y;
    const float left_fb = std::max(0.0f, left_css) * fb_per_css_x;
    const float right_fb = std::max(0.0f, right_css) * fb_per_css_x;

    const float margin_top = static_cast<float>(std::max(0, viewport_y));
    const float margin_left = static_cast<float>(std::max(0, viewport_x));
    const float margin_bottom = static_cast<float>(std::max(0, fb_height - (viewport_y + viewport_h)));
    const float margin_right = static_cast<float>(std::max(0, fb_width - (viewport_x + viewport_w)));

    const float log_per_fb_x = logical_width / static_cast<float>(viewport_w);
    const float log_per_fb_y = logical_height / static_cast<float>(viewport_h);

    out.top = std::max(0.0f, top_fb - margin_top) * log_per_fb_y;
    out.bottom = std::max(0.0f, bottom_fb - margin_bottom) * log_per_fb_y;
    out.left = std::max(0.0f, left_fb - margin_left) * log_per_fb_x;
    out.right = std::max(0.0f, right_fb - margin_right) * log_per_fb_x;
    return out;
}

ViewportLayout ComputeViewportLayout(ViewportScaleMode mode,
                                     float design_w, float design_h,
                                     int fb_w, int fb_h,
                                     float window_w, float window_h,
                                     float fallback_content_scale) {
    ViewportLayout out{};
    out.mode = mode;

    const float safe_win_w = window_w > 0.0f ? window_w : (design_w > 0.0f ? design_w : 1.0f);
    const float safe_win_h = window_h > 0.0f ? window_h : (design_h > 0.0f ? design_h : 1.0f);
    const float safe_cs = fallback_content_scale > 0.0f ? fallback_content_scale : 1.0f;
    const int safe_fb_w = fb_w > 0 ? fb_w : std::max(1, static_cast<int>(std::lround(safe_win_w * safe_cs)));
    const int safe_fb_h = fb_h > 0 ? fb_h : std::max(1, static_cast<int>(std::lround(safe_win_h * safe_cs)));
    const float safe_design_w = design_w > 0.0f ? design_w : safe_win_w;
    const float safe_design_h = design_h > 0.0f ? design_h : safe_win_h;

    out.design_width = safe_design_w;
    out.design_height = safe_design_h;
    out.fb_width = safe_fb_w;
    out.fb_height = safe_fb_h;
    out.window_width = safe_win_w;
    out.window_height = safe_win_h;

    const float fbf_w = static_cast<float>(safe_fb_w);
    const float fbf_h = static_cast<float>(safe_fb_h);

    switch (mode) {
    case ViewportScaleMode::Disabled: {
        out.logical_width = safe_win_w;
        out.logical_height = safe_win_h;
        out.viewport_x = 0;
        out.viewport_y = 0;
        out.viewport_w = safe_fb_w;
        out.viewport_h = safe_fb_h;
        out.pixel_scale = 0.5f * (fbf_w / safe_win_w + fbf_h / safe_win_h);
        if (!(out.pixel_scale > 0.0f)) {
            out.pixel_scale = safe_cs;
        }
        break;
    }
    case ViewportScaleMode::FitLetterbox: {
        const float scale = std::min(fbf_w / safe_design_w, fbf_h / safe_design_h);
        const int vw = std::clamp(static_cast<int>(std::lround(safe_design_w * scale)), 1, safe_fb_w);
        const int vh = std::clamp(static_cast<int>(std::lround(safe_design_h * scale)), 1, safe_fb_h);
        out.logical_width = safe_design_w;
        out.logical_height = safe_design_h;
        out.viewport_w = vw;
        out.viewport_h = vh;
        out.viewport_x = (safe_fb_w - vw) / 2;
        out.viewport_y = (safe_fb_h - vh) / 2;
        out.pixel_scale = scale > 0.0f ? scale : safe_cs;
        break;
    }
    case ViewportScaleMode::Expand: {
        const float scale = std::min(fbf_w / safe_design_w, fbf_h / safe_design_h);
        const float safe_scale = scale > 1e-6f ? scale : 1.0f;
        out.logical_width = fbf_w / safe_scale;
        out.logical_height = fbf_h / safe_scale;
        out.viewport_x = 0;
        out.viewport_y = 0;
        out.viewport_w = safe_fb_w;
        out.viewport_h = safe_fb_h;
        out.pixel_scale = safe_scale;
        break;
    }
    case ViewportScaleMode::Fill: {
        const float scale = std::max(fbf_w / safe_design_w, fbf_h / safe_design_h);
        const int vw = std::max(1, static_cast<int>(std::lround(safe_design_w * scale)));
        const int vh = std::max(1, static_cast<int>(std::lround(safe_design_h * scale)));
        out.logical_width = safe_design_w;
        out.logical_height = safe_design_h;
        out.viewport_w = vw;
        out.viewport_h = vh;
        out.viewport_x = (safe_fb_w - vw) / 2;
        out.viewport_y = (safe_fb_h - vh) / 2;
        out.pixel_scale = scale > 0.0f ? scale : safe_cs;
        break;
    }
    }

    return out;
}

} // namespace fake2d
