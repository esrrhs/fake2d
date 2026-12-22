#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <string_view>

#include "fake2d/math.h"
#include "fake2d/sprite_batch.h"
#include "fake2d/texture.h"

#if defined(_WIN32) && defined(DrawText)
// wingdi.h DrawText macro (windows.h may precede this header); Font owns it.
#undef DrawText
#endif
#if defined(_WIN32) && defined(DrawTextEx)
// ... and DrawTextEx -> DrawTextExA/W, which masks the aligned-text API.
#undef DrawTextEx
#endif
// wingdi.h GetObject -> GetObjectA/W masks fakelua::NativeObject::GetObject.
// Not gated on _WIN32 so the compat test can inject the same macro.
#ifdef GetObject
#undef GetObject
#endif
// windef.h leaves these as empty macros (16-bit near/far pointers). They
// break identifiers such as `auto near =` and `Vec2 far` once windows.h
// has been included. Not gated on _WIN32 so the compat test can inject
// the same macros on Linux/macOS.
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

namespace fake2d {

/// Bitmap font rasterized into a single glyph atlas; glyph quads are
/// submitted straight into the SpriteBatch so one string is one draw call.
///
/// Text is decoded as UTF-8. With a TTF/OTF loaded, glyphs are rasterized on
/// demand into a 1024x1024 atlas — no codepoint range has to be preloaded, so
/// CJK, Cyrillic, Greek and emoji-bearing fonts work out of the box (missing
/// codepoints are skipped). The public-domain 8x8 fallback font is built in,
/// so text rendering works everywhere (including fontless CI containers).
class Font {
public:
    Font();
    ~Font();

    Font(const Font &) = delete;
    Font &operator=(const Font &) = delete;

    /// Rasterize a TTF/TTC/OTF (first embedded font of a collection) at
    /// pixel_height. Glyphs are cached on demand, so any codepoint present in
    /// the font can be drawn later (CJK included). Replaces all fallbacks.
    bool LoadFromTTF(const std::string &path, float pixel_height);

    /// Append a fallback face: codepoints missing from the primary font are
    /// rasterized from this one into the same atlas. Faces are tried in load
    /// order. Returns false when the file is not a usable vector font (the
    /// primary must be a vector font for fallbacks to make sense).
    bool AddFallback(const std::string &path, float pixel_height);

    /// Drop every fallback face (cached glyphs stay valid).
    void ClearFallbacks();
    [[nodiscard]] std::size_t FaceCount() const;
    /// Path of the i-th face (0 = primary, "" when out of range).
    [[nodiscard]] std::string FacePath(std::size_t index) const;

    /// Registered fallback faces in load order, including faces that are
    /// registered but not read yet (AddFallback is lazy). Lets hosts rebuild
    /// the same fallback chain for another rasterization size.
    [[nodiscard]] std::size_t FallbackCount() const;
    [[nodiscard]] std::string FallbackPath(std::size_t index) const;
    /// Pixel height the i-th fallback was registered with (0 out of range).
    [[nodiscard]] float FallbackPixelHeight(std::size_t index) const;

    /// Whether any loaded face can render this codepoint.
    [[nodiscard]] bool HasGlyph(char32_t codepoint) const;

    /// Build the atlas from the embedded 8x8 ASCII font (native 8px size).
    bool LoadFallback();

    /// Try a list of common system font paths, then the embedded fallback.
    bool LoadDefault(float pixel_height = 32.0f);

    /// Release the atlas texture (must run while a GL context is current).
    void Reset();

    [[nodiscard]] bool IsValid() const { return texture_.IsValid(); }
    /// True when a vector font is loaded (on-demand glyphs available).
    [[nodiscard]] bool HasVectorFont() const;
    [[nodiscard]] std::uint64_t Revision() const { return revision_; }
    [[nodiscard]] float PixelHeight() const { return pixel_height_; }
    [[nodiscard]] float LineHeight() const { return line_height_; }
    [[nodiscard]] const Texture2D &GetTexture() const { return texture_; }

    /// UTF-8 aware width of a single line, at 1.0 scale.
    [[nodiscard]] float MeasureText(std::string_view text, bool kerning = true) const;

    /// Submit glyph quads into the batch. (x, y) is the top-left of the line
    /// box; scale multiplies the rasterized pixel height. Returns the end pen x.
    /// With snap_pixels the quad origin of every glyph is rounded to the
    /// device-pixel grid: fractional pen positions would otherwise be
    /// bilinear-sampled into blur at small sizes. Advances stay unrounded so
    /// measure() and draw() agree; only the emitted quads move.
    /// snap_grid is the snap step in the same units as (x, y): 1 rounds to
    /// whole units; 1/device_scale rounds to the physical pixel grid.
    float DrawText(SpriteBatch &batch, std::string_view text,
                   float x, float y, float scale = 1.0f,
                   const Color &tint = Color::White(), bool kerning = true,
                   bool snap_pixels = false, float snap_grid = 1.0f) const;

    /// Alignment for DrawTextEx: 0 = left, 1 = centered, 2 = right.
    enum TextAlign { AlignLeft = 0, AlignCenter = 1, AlignRight = 2 };

    /// Aligned, wrapped text. (x, y) is the top-left of the layout box
    /// (width = wrap_width); align places each line inside the box. Latin
    /// words wrap at spaces; CJK runs wrap between characters. A single word
    /// longer than wrap_width still occupies its own line. Returns the y just
    /// below the last line (next line's top). See DrawText for snap_pixels.
    float DrawTextEx(SpriteBatch &batch, std::string_view text,
                     float x, float y, float scale, int align, float wrap_width,
                     const Color &tint = Color::White(),
                     bool snap_pixels = false, float snap_grid = 1.0f) const;

    /// Height text would occupy when laid out exactly as DrawTextEx places it
    /// (lines × line height at this scale), without submitting any quads.
    /// Pass the same scale/wrap_width as the matching DrawTextEx call.
    [[nodiscard]] float MeasureTextEx(std::string_view text, float scale,
                                      float wrap_width) const;

    /// Rotated single line: every glyph quad is rotated by angle_rad around
    /// the pen origin (x, y). Returns the end pen x (unrotated).
    float DrawTextRotated(SpriteBatch &batch, std::string_view text,
                          float x, float y, float scale, float angle_rad,
                          const Color &tint = Color::White()) const;

    struct Glyph {
        Rect atlas;        // pixel rect in the atlas
        Vec2 offset{};     // draw offset from the line origin (top-left box)
        Vec2 size{};       // drawn size at PixelHeight
        float advance = 0; // pen advance at PixelHeight
        int face = -1;     // face that owns the glyph (-1 = not rasterized)
        int index = 0;     // glyph index inside that face (kerning)
    };

    /// Cached glyph, rasterizing and uploading it on first use (vector fonts).
    /// Public so hosts can lay out custom effects (letter spacing, custom
    /// pivots) on top of the shared atlas instead of rasterizing their own.
    [[nodiscard]] const Glyph *GetGlyph(char32_t codepoint) const;
    /// Kerning between two glyphs of the same face (0 across faces).
    [[nodiscard]] float KernAdvance(const Glyph *previous, const Glyph *next) const;

private:
    bool CreateAtlasTexture(int width, int height, const std::uint8_t *rgba);

    struct Impl;
    std::unique_ptr<Impl> impl_;
    // Mutable: GetGlyph() rasterizes and uploads glyph regions even from
    // const measure/draw calls.
    mutable Texture2D texture_;
    std::uint64_t revision_ = 0;
    float pixel_height_ = 0.0f;
    float line_height_ = 0.0f;
};

} // namespace fake2d
