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

/// Vector and bitmap font renderer backed by FreeType (standard EM sizing,
/// light hinting, stem darkening, 1/4-px subpixel positioning, FT_Stroker
/// outlines), HarfBuzz (OpenType shaping, kerning, ligatures, fallback runs),
/// and a multi-page dynamic physical-pixel glyph atlas submitted into
/// SpriteBatch via its explicit text-coverage path.
///
/// Text is decoded as UTF-8. With a TTF/TTC/OTF loaded, glyphs are shaped by
/// HarfBuzz and rasterized on demand at exact integer physical pixel EM sizes
/// into multi-page 2048x2048 atlases. The public-domain 8x8 fallback font is
/// built in so text rendering works everywhere (including fontless CI).
class Font {
public:
    Font();
    ~Font();

    Font(const Font &) = delete;
    Font &operator=(const Font &) = delete;

    /// Load a TTF/TTC/OTF (first embedded font of a collection) at nominal EM
    /// `pixel_height`. Glyphs are shaped and rasterized on demand, so any
    /// codepoint present in the font can be drawn later (CJK included).
    /// Replaces all fallbacks and resets the dynamic atlas cache.
    bool LoadFromTTF(const std::string &path, float pixel_height);

    /// Append a fallback face: codepoints missing from the primary font are
    /// shaped and rasterized from this face into the same multi-page atlas.
    /// Faces are tried in load order and loaded lazily on first miss.
    bool AddFallback(const std::string &path, float pixel_height);

    /// Drop every fallback face and clear cached physical-pixel tiers.
    void ClearFallbacks();
    [[nodiscard]] std::size_t FaceCount() const;
    /// Path of the i-th face (0 = primary, "" when out of range).
    [[nodiscard]] std::string FacePath(std::size_t index) const;

    /// Registered fallback faces in load order, including faces that are
    /// registered but not read yet (AddFallback is lazy).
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

    /// Release all atlas textures and cached faces (must run while GL is current).
    void Reset();

    /// Configure the per-page atlas dimension (square, clamped to [64, 4096],
    /// default 2048). Takes effect on the next LoadFromTTF or newly allocated page.
    void SetAtlasPageSize(int size);

    [[nodiscard]] bool IsValid() const;
    /// True when a vector font is loaded (FreeType + HarfBuzz active).
    [[nodiscard]] bool HasVectorFont() const;
    [[nodiscard]] std::uint64_t Revision() const { return revision_; }
    [[nodiscard]] float PixelHeight() const { return pixel_height_; }
    [[nodiscard]] float LineHeight() const { return line_height_; }
    /// Primary (page 0) atlas texture, kept for backward compatibility.
    [[nodiscard]] const Texture2D &GetTexture() const;
    /// Number of allocated atlas pages (0 when unloaded, 1..8 when loaded).
    [[nodiscard]] std::size_t AtlasPageCount() const;
    /// Atlas texture for `page` (or an invalid Texture2D when out of range).
    [[nodiscard]] const Texture2D &GetAtlasTexture(std::size_t page) const;

    /// Number of non-base physical pixel heights currently cached in the
    /// dynamic atlas (LRU-bounded). Exposed for diagnostics and tests.
    [[nodiscard]] std::size_t CachedPixelSizeCount() const;
    /// Total cached glyph entries across all atlas pages (diagnostics/tests).
    [[nodiscard]] std::size_t CachedGlyphCount() const;

    /// UTF-8 aware width of a single line, at 1.0 scale (HarfBuzz shaped).
    [[nodiscard]] float MeasureText(std::string_view text, bool kerning = true) const;

    /// Submit glyph quads into the batch. (x, y) is the top-left of the line
    /// box; scale multiplies the nominal EM pixel height. Returns the end pen x.
    /// With snap_pixels the quad origin of every glyph is aligned to the
    /// snap_grid (1/device_scale for physical pixels), and vector glyphs are
    /// rasterized at the exact integer physical pixel EM size (with 1/4-px
    /// horizontal subpixel variants for physical sizes <= 24px).
    float DrawText(SpriteBatch &batch, std::string_view text,
                   float x, float y, float scale = 1.0f,
                   const Color &tint = Color::White(), bool kerning = true,
                   bool snap_pixels = false, float snap_grid = 1.0f) const;

    /// Draw single-line text with an explicit device_scale (physical pixels
    /// per logical unit) for 1:1 physical-pixel rasterization.
    float DrawTextDevice(SpriteBatch &batch, std::string_view text,
                         float x, float y, float scale, float device_scale,
                         const Color &tint = Color::White(), bool kerning = true,
                         bool snap_pixels = true) const;

    /// Draw single-line text with a FreeType FT_Stroker vector outline
    /// (`outline_px` in logical pixels; outline pass first, fill pass on top).
    float DrawTextOutlined(SpriteBatch &batch, std::string_view text,
                           float x, float y, float scale, float outline_px,
                           const Color &outline_color, const Color &fill_color,
                           bool kerning = true, bool snap_pixels = false,
                           float snap_grid = 1.0f) const;

    /// Outlined single-line text with an explicit device_scale.
    float DrawTextOutlinedDevice(SpriteBatch &batch, std::string_view text,
                                 float x, float y, float scale, float device_scale,
                                 float outline_px, const Color &outline_color,
                                 const Color &fill_color, bool kerning = true,
                                 bool snap_pixels = true) const;

    /// Alignment for DrawTextEx: 0 = left, 1 = centered, 2 = right.
    enum TextAlign { AlignLeft = 0, AlignCenter = 1, AlignRight = 2 };

    /// Aligned, wrapped text. (x, y) is the top-left of the layout box
    /// (width = wrap_width); align places each line inside the box.
    float DrawTextEx(SpriteBatch &batch, std::string_view text,
                     float x, float y, float scale, int align, float wrap_width,
                     const Color &tint = Color::White(),
                     bool snap_pixels = false, float snap_grid = 1.0f) const;

    /// Aligned, wrapped text with explicit device_scale for 1:1 physical-pixel
    /// rasterization.
    float DrawTextExDevice(SpriteBatch &batch, std::string_view text,
                           float x, float y, float scale, float device_scale,
                           int align, float wrap_width,
                           const Color &tint = Color::White(),
                           bool snap_pixels = true) const;

    /// Height text would occupy when laid out exactly as DrawTextEx places it
    /// (lines x line height at this scale), without submitting any quads.
    [[nodiscard]] float MeasureTextEx(std::string_view text, float scale,
                                      float wrap_width) const;

    /// Rotated single line: every glyph quad is rotated by angle_rad around
    /// the pen origin (x, y). Returns the end pen x (unrotated).
    float DrawTextRotated(SpriteBatch &batch, std::string_view text,
                          float x, float y, float scale, float angle_rad,
                          const Color &tint = Color::White()) const;

    /// Rotated single line with explicit device_scale for native-size atlas
    /// rasterization.
    float DrawTextRotatedDevice(SpriteBatch &batch, std::string_view text,
                                float x, float y, float scale, float device_scale,
                                float angle_rad,
                                const Color &tint = Color::White()) const;

    struct Glyph {
        Rect atlas;        // pixel rect in the owning atlas page
        Vec2 offset{};     // draw offset from the line origin (top-left box)
        Vec2 size{};       // drawn size at rasterized size
        float advance = 0; // pen advance at rasterized size
        int face = -1;     // face that owns the glyph (-1 = not rasterized)
        int index = 0;     // glyph index inside that face (kerning)
        int page_index = 0; // owning atlas page in multi-page atlas
    };

    /// Cached glyph at base PixelHeight, rasterizing and uploading it on first
    /// use (vector fonts). Public so hosts can lay out custom effects on top
    /// of the shared atlas.
    [[nodiscard]] const Glyph *GetGlyph(char32_t codepoint) const;
    /// Kerning between two glyphs of the same face (0 across faces).
    [[nodiscard]] float KernAdvance(const Glyph *previous, const Glyph *next) const;

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
    mutable std::uint64_t revision_ = 0;
    float pixel_height_ = 0.0f;
    float line_height_ = 0.0f;
};

} // namespace fake2d
