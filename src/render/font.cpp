#include "fake2d/font.h"
#include "text_coverage.h"

#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_MODULE_H

#include <hb.h>
#include <hb-ot.h>

// font8x8 is a plain C table whose 0x80..0xFF rows trip C++ narrowing
// diagnostics (an error by default in C++11 aggregate initialization).
#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wc++11-narrowing"
#elif defined(__GNUC__)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wnarrowing"
#endif
#include <font8x8/font8x8_basic.h>
#if defined(__clang__)
#pragma clang diagnostic pop
#elif defined(__GNUC__)
#pragma GCC diagnostic pop
#endif

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <memory>
#include <unordered_map>
#include <utility>
#include <vector>

namespace fake2d {

namespace {

constexpr int kFirstChar = 32;  // printable ASCII starts at space
constexpr int kCharCount = 95;  // space .. tilde
// 2048^2 single-channel dynamic atlas holds ~3k-5k glyphs across active
// physical pixel sizes; resets safely after flushing SpriteBatch if full.
constexpr int kAtlasWidth = 2048;
constexpr int kAtlasHeight = 2048;
constexpr int kPackPad = 1;
constexpr int kMinPhysicalPx = 8;
constexpr int kMaxPhysicalPx = 192;
constexpr std::size_t kMaxCachedSizes = 24;

std::vector<unsigned char> ReadFileOrEmpty(const std::string &path) {
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        return {};
    }
    return {std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>()};
}

/// Decode one UTF-8 codepoint at `i`, advancing past it. Invalid sequences
/// yield U+FFFD and consume one byte so the caller always makes progress.
char32_t DecodeUtf8(std::string_view text, std::size_t &i) {
    if (i >= text.size()) {
        return 0;
    }
    const auto first = static_cast<unsigned char>(text[i]);
    if (first < 0x80) {
        ++i;
        return first;
    }
    int extra = 0;
    char32_t cp = 0;
    if ((first & 0xE0) == 0xC0) {
        extra = 1;
        cp = first & 0x1F;
    } else if ((first & 0xF0) == 0xE0) {
        extra = 2;
        cp = first & 0x0F;
    } else if ((first & 0xF8) == 0xF0) {
        extra = 3;
        cp = first & 0x07;
    } else {
        ++i;
        return 0xFFFD;
    }
    if (i + static_cast<std::size_t>(extra) >= text.size()) {
        i = text.size();
        return 0xFFFD;
    }
    for (int k = 1; k <= extra; ++k) {
        const auto next = static_cast<unsigned char>(text[i + static_cast<std::size_t>(k)]);
        if ((next & 0xC0) != 0x80) {
            ++i;
            return 0xFFFD;
        }
        cp = (cp << 6) | (next & 0x3F);
    }
    i += static_cast<std::size_t>(extra) + 1;
    return cp;
}

/// Scripts that may break a line between any two characters (no spaces).
bool IsCjk(char32_t cp) {
    return (cp >= 0x2E80 && cp <= 0x9FFF)   // CJK radicals .. unified ideographs
           || (cp >= 0x3400 && cp <= 0x4DBF) // extension A
           || (cp >= 0xF900 && cp <= 0xFAFF) // compatibility ideographs
           || (cp >= 0xFF00 && cp <= 0xFFEF) // full-width forms / punctuation
           || (cp >= 0x3000 && cp <= 0x303F) // CJK symbols and punctuation
           || (cp >= 0x3040 && cp <= 0x30FF); // hiragana / katakana
}

bool IsSpace(char32_t cp) {
    return cp == ' ' || cp == '\t' || cp == '\r';
}

/// Punctuation that must not start a wrapped line (CJK 禁则处理).
bool NoLineStart(char32_t cp) {
    switch (cp) {
        case U',': case U'.': case U'!': case U'?': case U':': case U';':
        case U')': case U']': case U'}':
        case 0x3001: case 0x3002: case 0xFF0C: case 0xFF0E: case 0xFF01:
        case 0xFF1F: case 0xFF1A: case 0xFF1B: case 0xFF09: case 0x3011:
        case 0xFF3D: case 0xFF5D: case 0x3009: case 0x300B: case 0x300D:
        case 0x300F: case 0x3015: case 0x3017: case 0x2019: case 0x201D:
        case 0x2026: case 0x2025: case 0x00B7: case 0x30FB: case 0xFF0F:
        case 0xFE50: case 0xFE52:
            return true;
        default:
            return false;
    }
}

/// Punctuation that must not end a wrapped line (an opening bracket/text).
bool NoLineEnd(char32_t cp) {
    switch (cp) {
        case U'(': case U'[': case U'{':
        case 0x3008: case 0x300A: case 0x300C: case 0x300E: case 0x3010:
        case 0x3014: case 0x3016: case 0xFF08: case 0xFF3B: case 0xFF5B:
        case 0x2018: case 0x201C: case 0xFE51: case 0xFE53:
            return true;
        default:
            return false;
    }
}

bool IsCombiningOrJoiner(char32_t cp) {
    return (cp >= 0x0300 && cp <= 0x036F) || cp == 0x200C || cp == 0x200D ||
           (cp >= 0xFE00 && cp <= 0xFE0F);
}

int ClampPhysicalPx(float target_px) {
    if (!(target_px > 0.0f) || !std::isfinite(target_px)) {
        return kMinPhysicalPx;
    }
    const long rounded = std::lround(target_px);
    return static_cast<int>(std::clamp<long>(rounded, kMinPhysicalPx, kMaxPhysicalPx));
}

struct AtlasKey {
    int face = 0;
    int pixel_size = 0;
    std::uint32_t glyph_id = 0;
    bool operator==(const AtlasKey &o) const = default;
};

struct AtlasKeyHash {
    std::size_t operator()(const AtlasKey &k) const noexcept {
        std::size_t h = std::hash<int>{}(k.face);
        h ^= std::hash<int>{}(k.pixel_size) + 0x9e3779b9u + (h << 6) + (h >> 2);
        h ^= std::hash<std::uint32_t>{}(k.glyph_id) + 0x9e3779b9u + (h << 6) + (h >> 2);
        return h;
    }
};

struct ShapedGlyph {
    int face = 0;
    int face_px = 0;
    std::uint32_t glyph_id = 0;
    float x_advance = 0.0f;
    float x_offset = 0.0f;
    float y_offset = 0.0f;
};

/// One parsed vector font face (primary or fallback) backed by FreeType + HarfBuzz.
struct FaceData {
    std::vector<unsigned char> data;
    FT_Face ft_face = nullptr;
    hb_blob_t *hb_blob = nullptr;
    hb_face_t *hb_face = nullptr;
    std::unordered_map<int, hb_font_t *> hb_fonts;
    int current_ft_px = 0;
    int em_span = 1;
    float ascent_ratio = 0.8f;
    float ascent_px = 0.0f;
    float line_height = 0.0f;
    float pixel_height = 0.0f;
    std::string path;

    FaceData() = default;
    FaceData(const FaceData &) = delete;
    FaceData &operator=(const FaceData &) = delete;

    FaceData(FaceData &&other) noexcept
        : data(std::move(other.data)),
          ft_face(std::exchange(other.ft_face, nullptr)),
          hb_blob(std::exchange(other.hb_blob, nullptr)),
          hb_face(std::exchange(other.hb_face, nullptr)),
          hb_fonts(std::move(other.hb_fonts)),
          current_ft_px(other.current_ft_px),
          em_span(other.em_span),
          ascent_ratio(other.ascent_ratio),
          ascent_px(other.ascent_px),
          line_height(other.line_height),
          pixel_height(other.pixel_height),
          path(std::move(other.path)) {}

    FaceData &operator=(FaceData &&other) noexcept {
        if (this != &other) {
            Destroy();
            data = std::move(other.data);
            ft_face = std::exchange(other.ft_face, nullptr);
            hb_blob = std::exchange(other.hb_blob, nullptr);
            hb_face = std::exchange(other.hb_face, nullptr);
            hb_fonts = std::move(other.hb_fonts);
            current_ft_px = other.current_ft_px;
            em_span = other.em_span;
            ascent_ratio = other.ascent_ratio;
            ascent_px = other.ascent_px;
            line_height = other.line_height;
            pixel_height = other.pixel_height;
            path = std::move(other.path);
        }
        return *this;
    }

    ~FaceData() { Destroy(); }

    void Destroy() {
        for (auto &kv : hb_fonts) {
            if (kv.second != nullptr) {
                hb_font_destroy(kv.second);
            }
        }
        hb_fonts.clear();
        if (hb_face != nullptr) {
            hb_face_destroy(hb_face);
            hb_face = nullptr;
        }
        if (hb_blob != nullptr) {
            hb_blob_destroy(hb_blob);
            hb_blob = nullptr;
        }
        if (ft_face != nullptr) {
            FT_Done_Face(ft_face);
            ft_face = nullptr;
        }
        current_ft_px = 0;
    }

    bool SetFreeTypePixelHeight(int px) {
        if (ft_face == nullptr || px <= 0) {
            return false;
        }
        if (current_ft_px == px) {
            return true;
        }
        // REAL_DIM scales (ascender - descender) to `px`, matching the
        // historical stbtt_ScaleForPixelHeight sizing across all demos/UI.
        FT_Size_RequestRec req{};
        req.type = FT_SIZE_REQUEST_TYPE_REAL_DIM;
        req.width = 0;
        req.height = static_cast<FT_Long>(px) * 64;
        req.horiResolution = 0;
        req.vertResolution = 0;
        if (FT_Request_Size(ft_face, &req) != 0) {
            return false;
        }
        current_ft_px = px;
        return true;
    }

    hb_font_t *GetHbFont(int px) {
        auto it = hb_fonts.find(px);
        if (it != hb_fonts.end()) {
            return it->second;
        }
        hb_font_t *font = hb_font_create(hb_face);
        hb_ot_font_set_funcs(font);
        const double upem = static_cast<double>(ft_face->units_per_EM);
        const double span = static_cast<double>(em_span);
        const int scale_26_6 =
            static_cast<int>(std::lround(64.0 * static_cast<double>(px) * upem / span));
        hb_font_set_scale(font, scale_26_6, scale_26_6);
        const unsigned int ppem = static_cast<unsigned int>(
            std::max<long>(1, std::lround(static_cast<double>(px) * upem / span)));
        hb_font_set_ppem(font, ppem, ppem);
        hb_fonts.emplace(px, font);
        return font;
    }

    void EvictHbFont(int px) {
        auto it = hb_fonts.find(px);
        if (it != hb_fonts.end()) {
            hb_font_destroy(it->second);
            hb_fonts.erase(it);
        }
    }
};

bool LoadFaceFile(FT_Library ft_lib, const std::string &path, float pixel_height,
                  FaceData &face) {
    if (ft_lib == nullptr || !(pixel_height > 0.0f) || !std::isfinite(pixel_height)) {
        return false;
    }
    std::vector<unsigned char> bytes = ReadFileOrEmpty(path);
    if (bytes.empty()) {
        return false;
    }
    FT_Face ft_face = nullptr;
    if (FT_New_Memory_Face(ft_lib, bytes.data(),
                           static_cast<FT_Long>(bytes.size()), 0, &ft_face) != 0) {
        return false;
    }
    FT_Select_Charmap(ft_face, FT_ENCODING_UNICODE);

    hb_blob_t *blob = hb_blob_create(
        reinterpret_cast<const char *>(bytes.data()),
        static_cast<unsigned int>(bytes.size()),
        HB_MEMORY_MODE_READONLY, nullptr, nullptr);
    hb_face_t *hb_face = hb_face_create(blob, 0);

    face.Destroy();
    face.data = std::move(bytes);
    face.ft_face = ft_face;
    face.hb_blob = blob;
    face.hb_face = hb_face;
    face.em_span = static_cast<int>(ft_face->ascender) - static_cast<int>(ft_face->descender);
    if (face.em_span <= 0) {
        face.em_span = ft_face->units_per_EM > 0 ? static_cast<int>(ft_face->units_per_EM) : 1000;
    }
    face.ascent_ratio = static_cast<float>(ft_face->ascender) / static_cast<float>(face.em_span);
    face.ascent_px = pixel_height * face.ascent_ratio;
    face.line_height = pixel_height;
    face.pixel_height = pixel_height;
    face.path = path;
    return true;
}

} // namespace

struct Font::Impl {
    FT_Library ft_lib = nullptr;
    hb_buffer_t *hb_buf = nullptr;
    std::vector<FaceData> faces;
    // Lazy fallback registry: AddFallback records the path without reading a
    // 40-80MB CJK face until a missing codepoint actually needs it.
    std::vector<std::pair<std::string, float>> pending_fallbacks;
    bool has_font = false;
    // Base-size codepoint cache (also holds the embedded 8x8 bitmap glyphs).
    std::unordered_map<char32_t, Glyph> codepoint_glyphs;
    // Dynamic physical-pixel atlas keyed by (face, pixel_size, glyph_id).
    std::unordered_map<AtlasKey, Glyph, AtlasKeyHash> atlas_glyphs;
    // Non-base physical pixel sizes cached in LRU order (capped at kMaxCachedSizes).
    std::vector<int> cached_sizes_lru;
    int atlas_w = 0;
    int atlas_h = 0;
    int next_x = kPackPad;
    int next_y = kPackPad;
    int shelf_h = 0;

    Impl() {
        if (FT_Init_FreeType(&ft_lib) == 0 && ft_lib != nullptr) {
            // Enable stem darkening on CFF (.otf) and the autofitter (used by
            // FT_LOAD_TARGET_LIGHT for .ttf) so thin strokes stay crisp and
            // saturated at UI sizes without fattening dark-background text.
            FT_Bool no_darkening = 0;
            FT_Property_Set(ft_lib, "cff", "no-stem-darkening", &no_darkening);
            FT_Property_Set(ft_lib, "autofitter", "no-stem-darkening", &no_darkening);
            FT_Int darken_params[8] = {
                500, 350,
                1000, 350,
                1667, 250,
                2333, 0
            };
            FT_Property_Set(ft_lib, "cff", "darken-params", darken_params);
            FT_Property_Set(ft_lib, "autofitter", "darken-params", darken_params);
        }
        hb_buf = hb_buffer_create();
    }

    ~Impl() {
        faces.clear();
        if (hb_buf != nullptr) {
            hb_buffer_destroy(hb_buf);
            hb_buf = nullptr;
        }
        if (ft_lib != nullptr) {
            FT_Done_FreeType(ft_lib);
            ft_lib = nullptr;
        }
    }

    void ClearDynamicCaches() {
        for (FaceData &face : faces) {
            for (int sz : cached_sizes_lru) {
                face.EvictHbFont(sz);
            }
        }
        cached_sizes_lru.clear();
        atlas_glyphs.clear();
    }

    void TouchPhysicalSize(int raster_px, int base_px) {
        if (raster_px == base_px) {
            return;
        }
        auto it = std::find(cached_sizes_lru.begin(), cached_sizes_lru.end(), raster_px);
        if (it != cached_sizes_lru.end()) {
            cached_sizes_lru.erase(it);
            cached_sizes_lru.push_back(raster_px);
            return;
        }
        if (cached_sizes_lru.size() >= kMaxCachedSizes) {
            const int evicted = cached_sizes_lru.front();
            cached_sizes_lru.erase(cached_sizes_lru.begin());
            for (FaceData &face : faces) {
                face.EvictHbFont(evicted);
            }
            for (auto git = atlas_glyphs.begin(); git != atlas_glyphs.end();) {
                if (git->first.pixel_size == evicted) {
                    git = atlas_glyphs.erase(git);
                } else {
                    ++git;
                }
            }
        }
        cached_sizes_lru.push_back(raster_px);
    }

    void LoadPendingFallbacks() {
        if (pending_fallbacks.empty()) {
            return;
        }
        for (const auto &pf : pending_fallbacks) {
            FaceData fb;
            if (LoadFaceFile(ft_lib, pf.first, pf.second, fb)) {
                faces.push_back(std::move(fb));
            }
        }
        pending_fallbacks.clear();
        for (auto it = codepoint_glyphs.begin(); it != codepoint_glyphs.end();) {
            if (it->second.face < 0) {
                it = codepoint_glyphs.erase(it);
            } else {
                ++it;
            }
        }
    }

    int FindFaceForCodepoint(char32_t cp) {
        for (std::size_t fi = 0; fi < faces.size(); ++fi) {
            if (FT_Get_Char_Index(faces[fi].ft_face, static_cast<FT_ULong>(cp)) != 0) {
                return static_cast<int>(fi);
            }
        }
        if (!pending_fallbacks.empty()) {
            const std::size_t before = faces.size();
            LoadPendingFallbacks();
            for (std::size_t fi = before; fi < faces.size(); ++fi) {
                if (FT_Get_Char_Index(faces[fi].ft_face, static_cast<FT_ULong>(cp)) != 0) {
                    return static_cast<int>(fi);
                }
            }
        }
        return -1;
    }

    int FaceRasterPx(int face_idx, int primary_px) const {
        if (face_idx <= 0 || static_cast<std::size_t>(face_idx) >= faces.size() ||
            !(faces[0].pixel_height > 0.0f)) {
            return primary_px;
        }
        const float ratio = faces[static_cast<std::size_t>(face_idx)].pixel_height /
                            faces[0].pixel_height;
        return ClampPhysicalPx(static_cast<float>(primary_px) * ratio);
    }

    void ShapeText(std::string_view text, int raster_px, bool kerning,
                   std::vector<ShapedGlyph> &out) {
        out.clear();
        if (!has_font || faces.empty() || text.empty() || hb_buf == nullptr) {
            return;
        }
        struct Run {
            std::size_t start = 0;
            std::size_t len = 0;
            int face = -1;
        };
        std::vector<Run> runs;
        std::size_t i = 0;
        while (i < text.size()) {
            const std::size_t cp_start = i;
            const char32_t cp = DecodeUtf8(text, i);
            const std::size_t cp_len = i - cp_start;
            if (cp == '\n') {
                continue;
            }
            int face = -1;
            if (IsCombiningOrJoiner(cp) && !runs.empty() && runs.back().face >= 0) {
                const int prev = runs.back().face;
                if (FT_Get_Char_Index(faces[static_cast<std::size_t>(prev)].ft_face,
                                      static_cast<FT_ULong>(cp)) != 0) {
                    face = prev;
                }
            }
            if (face < 0) {
                face = FindFaceForCodepoint(cp);
            }
            if (face < 0) {
                continue;
            }
            if (!runs.empty() && runs.back().face == face &&
                runs.back().start + runs.back().len == cp_start) {
                runs.back().len += cp_len;
            } else {
                runs.push_back({cp_start, cp_len, face});
            }
        }

        const hb_feature_t no_kern{HB_TAG('k', 'e', 'r', 'n'), 0, 0, ~0u};
        for (const Run &run : runs) {
            const int face_px = FaceRasterPx(run.face, raster_px);
            hb_font_t *hb_font = faces[static_cast<std::size_t>(run.face)].GetHbFont(face_px);
            hb_buffer_clear_contents(hb_buf);
            hb_buffer_add_utf8(hb_buf, text.data() + run.start,
                               static_cast<int>(run.len), 0, static_cast<int>(run.len));
            hb_buffer_guess_segment_properties(hb_buf);
            hb_shape(hb_font, hb_buf, kerning ? nullptr : &no_kern, kerning ? 0u : 1u);

            unsigned int count = 0;
            const hb_glyph_info_t *infos = hb_buffer_get_glyph_infos(hb_buf, &count);
            const hb_glyph_position_t *pos = hb_buffer_get_glyph_positions(hb_buf, &count);
            out.reserve(out.size() + count);
            for (unsigned int g = 0; g < count; ++g) {
                out.push_back({
                    run.face,
                    face_px,
                    infos[g].codepoint,
                    static_cast<float>(pos[g].x_advance) / 64.0f,
                    static_cast<float>(pos[g].x_offset) / 64.0f,
                    static_cast<float>(pos[g].y_offset) / 64.0f,
                });
            }
        }
    }

    const Glyph *RasterizeGlyph(const Font &owner, int face_idx, int face_px,
                                int primary_px, std::uint32_t glyph_id,
                                SpriteBatch *batch) {
        const AtlasKey key{face_idx, face_px, glyph_id};
        auto cached = atlas_glyphs.find(key);
        if (cached != atlas_glyphs.end()) {
            return &cached->second;
        }
        if (face_idx < 0 || static_cast<std::size_t>(face_idx) >= faces.size()) {
            return nullptr;
        }
        FaceData &face = faces[static_cast<std::size_t>(face_idx)];
        if (!face.SetFreeTypePixelHeight(face_px)) {
            return nullptr;
        }

        Glyph glyph;
        glyph.face = face_idx;
        glyph.index = static_cast<int>(glyph_id);

        if (FT_Load_Glyph(face.ft_face, glyph_id,
                          FT_LOAD_DEFAULT | FT_LOAD_TARGET_LIGHT) != 0) {
            return &atlas_glyphs.emplace(key, glyph).first->second;
        }
        FT_GlyphSlot slot = face.ft_face->glyph;
        glyph.advance = static_cast<float>(slot->advance.x) / 64.0f;

        if (FT_Render_Glyph(slot, FT_RENDER_MODE_LIGHT) != 0) {
            return &atlas_glyphs.emplace(key, glyph).first->second;
        }

        const FT_Bitmap &bm = slot->bitmap;
        const int w = static_cast<int>(bm.width);
        const int h = static_cast<int>(bm.rows);
        if (w > 0 && h > 0 && atlas_w > 0 && bm.buffer != nullptr) {
            // Shelf packer: left-to-right rows, then a new row. If the atlas
            // fills up, flush any pending SpriteBatch quads and reset cleanly.
            if (next_x + w + kPackPad > atlas_w) {
                next_x = kPackPad;
                next_y += shelf_h + kPackPad;
                shelf_h = 0;
            }
            if (next_y + h + kPackPad > atlas_h) {
                if (batch != nullptr) {
                    batch->Flush();
                }
                const std::vector<std::uint8_t> zeroed(
                    static_cast<std::size_t>(atlas_w) * static_cast<std::size_t>(atlas_h), 0);
                if (owner.CreateAtlasTexture(atlas_w, atlas_h, zeroed.data())) {
                    atlas_glyphs.clear();
                    codepoint_glyphs.clear();
                    next_x = kPackPad;
                    next_y = kPackPad;
                    shelf_h = 0;
                    ++owner.revision_;
                }
            }
            if (next_y + h + kPackPad <= atlas_h) {
                const int px = next_x;
                const int py = next_y;
                next_x += w + kPackPad;
                if (h > shelf_h) {
                    shelf_h = h;
                }

                std::vector<std::uint8_t> pixels(
                    static_cast<std::size_t>(w) * static_cast<std::size_t>(h), 0);
                const int pitch = bm.pitch;
                for (int row = 0; row < h; ++row) {
                    const std::uint8_t *src =
                        pitch >= 0
                            ? (bm.buffer + static_cast<std::size_t>(row) * static_cast<std::size_t>(pitch))
                            : (bm.buffer + static_cast<std::size_t>(h - 1 - row) * static_cast<std::size_t>(-pitch));
                    std::uint8_t *dst = pixels.data() + static_cast<std::size_t>(row) * static_cast<std::size_t>(w);
                    if (bm.pixel_mode == FT_PIXEL_MODE_MONO) {
                        for (int col = 0; col < w; ++col) {
                            dst[col] = (src[col >> 3] & (0x80u >> (col & 7))) ? 255u : 0u;
                        }
                    } else {
                        std::memcpy(dst, src, static_cast<std::size_t>(w));
                    }
                }

                const float baseline_y = static_cast<float>(primary_px) * faces[0].ascent_ratio;
                if (owner.texture_.UpdateRegion(px, py, w, h, pixels.data(), 1)) {
                    glyph.atlas = {static_cast<float>(px), static_cast<float>(py),
                                   static_cast<float>(w), static_cast<float>(h)};
                    glyph.offset = {static_cast<float>(slot->bitmap_left),
                                    baseline_y - static_cast<float>(slot->bitmap_top)};
                    glyph.size = {static_cast<float>(w), static_cast<float>(h)};
                }
            }
        }
        return &atlas_glyphs.emplace(key, glyph).first->second;
    }
};

Font::Font() : impl_(std::make_unique<Impl>()) {}

Font::~Font() = default;

bool Font::CreateAtlasTexture(int width, int height, const std::uint8_t *coverage) const {
    // Single-channel coverage atlas (1B/px on desktop GL; RGBA8 on WebGL2):
    // SetSwizzleRAsAlpha samples as (1,1,1,cov).
    if (!texture_.Create(width, height, coverage, 1, TextureFilter::Linear,
                         TextureWrap::Clamp)) {
        return false;
    }
    texture_.SetSwizzleRAsAlpha();
    // Mark the atlas so the default shader applies text gamma compensation.
    RegisterTextCoverageTexture(texture_.Id());
    return true;
}

const Font::Glyph *Font::GetGlyph(char32_t codepoint) const {
    if (!impl_) {
        return nullptr;
    }
    const auto cached = impl_->codepoint_glyphs.find(codepoint);
    if (cached != impl_->codepoint_glyphs.end()) {
        return &cached->second;
    }
    if (!impl_->has_font || impl_->faces.empty()) {
        return nullptr;
    }
    const int face_idx = impl_->FindFaceForCodepoint(codepoint);
    if (face_idx < 0) {
        Glyph missing;
        missing.face = -1;
        return &impl_->codepoint_glyphs.emplace(codepoint, missing).first->second;
    }
    const int base_px = ClampPhysicalPx(pixel_height_);
    const int face_px = impl_->FaceRasterPx(face_idx, base_px);
    const std::uint32_t gid = FT_Get_Char_Index(
        impl_->faces[static_cast<std::size_t>(face_idx)].ft_face,
        static_cast<FT_ULong>(codepoint));
    const Glyph *atlas_g = impl_->RasterizeGlyph(*this, face_idx, face_px, base_px, gid, nullptr);
    if (atlas_g == nullptr) {
        return nullptr;
    }
    return &impl_->codepoint_glyphs.emplace(codepoint, *atlas_g).first->second;
}

float Font::KernAdvance(const Glyph *previous, const Glyph *next) const {
    if (previous == nullptr || next == nullptr || previous->face < 0 ||
        next->face < 0 || previous->face != next->face || !impl_) {
        return 0.0f;
    }
    if (static_cast<std::size_t>(previous->face) >= impl_->faces.size()) {
        return 0.0f;
    }
    FaceData &face = impl_->faces[static_cast<std::size_t>(previous->face)];
    const int base_px = ClampPhysicalPx(pixel_height_);
    const int face_px = impl_->FaceRasterPx(previous->face, base_px);
    if (!face.SetFreeTypePixelHeight(face_px)) {
        return 0.0f;
    }
    FT_Vector delta{};
    if (FT_Get_Kerning(face.ft_face, static_cast<FT_UInt>(previous->index),
                       static_cast<FT_UInt>(next->index), FT_KERNING_UNFITTED, &delta) != 0) {
        return 0.0f;
    }
    return static_cast<float>(delta.x) / 64.0f;
}

bool Font::LoadFromTTF(const std::string &path, float pixel_height) {
    if (!impl_ || impl_->ft_lib == nullptr) {
        return false;
    }
    // Parse into locals first: a failed load must leave the live font untouched.
    FaceData primary;
    if (!LoadFaceFile(impl_->ft_lib, path, pixel_height, primary)) {
        return false;
    }

    const std::vector<std::uint8_t> zeroed(
        static_cast<std::size_t>(kAtlasWidth) * static_cast<std::size_t>(kAtlasHeight), 0);
    if (!CreateAtlasTexture(kAtlasWidth, kAtlasHeight, zeroed.data())) {
        return false;
    }

    impl_->ClearDynamicCaches();
    impl_->faces.clear();
    impl_->pending_fallbacks.clear();
    impl_->faces.push_back(std::move(primary));
    impl_->has_font = true;
    impl_->codepoint_glyphs.clear();
    impl_->codepoint_glyphs.reserve(512);
    impl_->atlas_glyphs.reserve(1024);
    impl_->atlas_w = kAtlasWidth;
    impl_->atlas_h = kAtlasHeight;
    impl_->next_x = kPackPad;
    impl_->next_y = kPackPad;
    impl_->shelf_h = 0;

    pixel_height_ = pixel_height;
    line_height_ = impl_->faces.front().line_height;
    ++revision_;
    return true;
}

bool Font::AddFallback(const std::string &path, float pixel_height) {
    if (!impl_ || !impl_->has_font || impl_->faces.empty()) {
        return false;
    }
    for (const FaceData &face : impl_->faces) {
        if (face.path == path) {
            return true;
        }
    }
    for (const auto &pending : impl_->pending_fallbacks) {
        if (pending.first == path) {
            return true;
        }
    }
    if (!std::filesystem::exists(path)) {
        return false;
    }
    impl_->pending_fallbacks.emplace_back(path, pixel_height);
    ++revision_;
    return true;
}

void Font::ClearFallbacks() {
    ++revision_;
    if (!impl_) {
        return;
    }
    impl_->ClearDynamicCaches();
    if (impl_->faces.size() <= 1 && impl_->pending_fallbacks.empty()) {
        return;
    }
    for (auto it = impl_->codepoint_glyphs.begin(); it != impl_->codepoint_glyphs.end();) {
        if (it->second.face > 0) {
            it = impl_->codepoint_glyphs.erase(it);
        } else {
            ++it;
        }
    }
    impl_->faces.resize(1);
    impl_->pending_fallbacks.clear();
}

std::size_t Font::FaceCount() const {
    return impl_ ? impl_->faces.size() : 0;
}

std::string Font::FacePath(std::size_t index) const {
    return impl_ && index < impl_->faces.size() ? impl_->faces[index].path
                                                : std::string{};
}

std::size_t Font::FallbackCount() const {
    if (!impl_ || !impl_->has_font || impl_->faces.empty()) {
        return 0;
    }
    return (impl_->faces.size() - 1) + impl_->pending_fallbacks.size();
}

std::string Font::FallbackPath(std::size_t index) const {
    if (index >= FallbackCount()) {
        return {};
    }
    const std::size_t loaded = impl_->faces.size() - 1;
    if (index < loaded) {
        return impl_->faces[index + 1].path;
    }
    return impl_->pending_fallbacks[index - loaded].first;
}

float Font::FallbackPixelHeight(std::size_t index) const {
    if (index >= FallbackCount()) {
        return 0.0f;
    }
    const std::size_t loaded = impl_->faces.size() - 1;
    if (index < loaded) {
        return impl_->faces[index + 1].pixel_height;
    }
    return impl_->pending_fallbacks[index - loaded].second;
}

bool Font::HasGlyph(char32_t codepoint) const {
    if (!impl_ || !impl_->has_font) {
        return codepoint < 128; // embedded bitmap font is ASCII-only
    }
    return impl_->FindFaceForCodepoint(codepoint) >= 0;
}

std::size_t Font::CachedPixelSizeCount() const {
    return impl_ ? impl_->cached_sizes_lru.size() : 0;
}

bool Font::LoadFallback() {
    constexpr int kGlyph = 8;
    constexpr int kCols = 16;
    constexpr int kRows = 6; // 96 chars fit a 16x6 grid of 8x8 cells
    const int w = kCols * kGlyph;
    const int h = kRows * kGlyph;
    std::vector<std::uint8_t> atlas(static_cast<std::size_t>(w) * static_cast<std::size_t>(h), 0);

    impl_->ClearDynamicCaches();
    impl_->has_font = false;
    impl_->faces.clear();
    impl_->pending_fallbacks.clear();
    impl_->atlas_w = w;
    impl_->atlas_h = h;
    impl_->codepoint_glyphs.clear();

    for (int i = 0; i < kCharCount; ++i) {
        const auto c = static_cast<unsigned char>(kFirstChar + i);
        const int col = i % kCols;
        const int row = i / kCols;

        for (int py = 0; py < kGlyph; ++py) {
            const std::uint8_t bits = static_cast<std::uint8_t>(font8x8_basic[c][py]);
            for (int px = 0; px < kGlyph; ++px) {
                if ((bits >> px) & 1) {
                    const int x = col * kGlyph + px;
                    const int y = row * kGlyph + py;
                    atlas[(static_cast<std::size_t>(y) * static_cast<std::size_t>(w) +
                           static_cast<std::size_t>(x))] = 255;
                }
            }
        }

        Glyph glyph;
        glyph.atlas = {static_cast<float>(col * kGlyph),
                       static_cast<float>(row * kGlyph),
                       static_cast<float>(kGlyph), static_cast<float>(kGlyph)};
        glyph.offset = {0.0f, 0.0f};
        glyph.size = {static_cast<float>(kGlyph), static_cast<float>(kGlyph)};
        glyph.advance = static_cast<float>(kGlyph);
        glyph.face = -1;
        impl_->codepoint_glyphs[static_cast<char32_t>(c)] = glyph;
    }

    pixel_height_ = static_cast<float>(kGlyph);
    line_height_ = static_cast<float>(kGlyph);
    if (!CreateAtlasTexture(w, h, atlas.data())) {
        impl_->codepoint_glyphs.clear();
        return false;
    }
    ++revision_;
    return true;
}

bool Font::LoadDefault(float pixel_height) {
    static const char *kCandidates[] = {
        // Linux
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        // macOS
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/Menlo.ttc",
        // Windows
        "C:\\Windows\\Fonts\\arial.ttf",
    };
    for (const char *path : kCandidates) {
        if (std::filesystem::exists(path) && LoadFromTTF(path, pixel_height)) {
            return true;
        }
    }
    std::fprintf(stderr,
                 "fake2d: no system font found, using the embedded 8x8 fallback font\n");
    return LoadFallback();
}

void Font::Reset() {
    ++revision_;
    texture_.Destroy();
    if (impl_) {
        impl_->ClearDynamicCaches();
        impl_->codepoint_glyphs.clear();
        impl_->faces.clear();
        impl_->pending_fallbacks.clear();
        impl_->has_font = false;
        impl_->atlas_w = 0;
        impl_->atlas_h = 0;
        impl_->next_x = kPackPad;
        impl_->next_y = kPackPad;
        impl_->shelf_h = 0;
    }
    pixel_height_ = 0.0f;
    line_height_ = 0.0f;
}

bool Font::HasVectorFont() const {
    return impl_ && impl_->has_font;
}

float Font::MeasureText(std::string_view text, bool kerning) const {
    if (!impl_ || text.empty()) {
        return 0.0f;
    }
    if (!impl_->has_font) {
        float width = 0.0f;
        std::size_t i = 0;
        while (i < text.size()) {
            const char32_t cp = DecodeUtf8(text, i);
            if (cp == '\n') {
                continue;
            }
            if (const Glyph *glyph = GetGlyph(cp)) {
                width += glyph->advance;
            }
        }
        return width;
    }
    const int base_px = ClampPhysicalPx(pixel_height_);
    std::vector<ShapedGlyph> shaped;
    impl_->ShapeText(text, base_px, kerning, shaped);
    const float scale = pixel_height_ / static_cast<float>(base_px);
    float width = 0.0f;
    for (const ShapedGlyph &sg : shaped) {
        width += sg.x_advance * scale;
    }
    return width;
}

float Font::DrawText(SpriteBatch &batch, std::string_view text,
                     float x, float y, float scale, const Color &tint, bool kerning,
                     bool snap_pixels, float snap_grid) const {
    const float device = (snap_pixels && snap_grid > 0.0f && std::isfinite(snap_grid))
                             ? (1.0f / snap_grid)
                             : 1.0f;
    return DrawTextDevice(batch, text, x, y, scale, device, tint, kerning, snap_pixels);
}

float Font::DrawTextDevice(SpriteBatch &batch, std::string_view text,
                           float x, float y, float scale, float device_scale,
                           const Color &tint, bool kerning, bool snap_pixels) const {
    if (!texture_.IsValid() || !impl_ || text.empty() || !(scale > 0.0f)) {
        return x;
    }
    const float eff_device =
        (device_scale > 0.0f && std::isfinite(device_scale)) ? device_scale : 1.0f;
    const float snap_step = snap_pixels ? (1.0f / eff_device) : 0.0f;

    if (!impl_->has_font) {
        const float atlas_w = static_cast<float>(texture_.Width());
        const float atlas_h = static_cast<float>(texture_.Height());
        float pen_x = x;
        std::size_t i = 0;
        while (i < text.size()) {
            const char32_t cp = DecodeUtf8(text, i);
            if (cp == '\n') {
                continue;
            }
            const Glyph *glyph = GetGlyph(cp);
            if (!glyph) {
                continue;
            }
            if (glyph->atlas.width > 0.0f && glyph->atlas.height > 0.0f) {
                float gx = pen_x + glyph->offset.x * scale;
                float gy = y + glyph->offset.y * scale;
                if (snap_step > 0.0f) {
                    gx = std::round(gx / snap_step) * snap_step;
                    gy = std::round(gy / snap_step) * snap_step;
                }
                const float gw = glyph->size.x * scale;
                const float gh = glyph->size.y * scale;
                const Vec2 corners[4] = {{gx, gy}, {gx + gw, gy},
                                         {gx + gw, gy + gh}, {gx, gy + gh}};
                const Rect &a = glyph->atlas;
                const Vec2 uvs[4] = {
                    {a.x / atlas_w, a.y / atlas_h},
                    {(a.x + a.width) / atlas_w, a.y / atlas_h},
                    {(a.x + a.width) / atlas_w, (a.y + a.height) / atlas_h},
                    {a.x / atlas_w, (a.y + a.height) / atlas_h},
                };
                batch.DrawVertices(texture_, corners, uvs, tint);
            }
            pen_x += glyph->advance * scale;
        }
        return pen_x;
    }

    const int base_px = ClampPhysicalPx(pixel_height_);
    const float target_px = pixel_height_ * scale * eff_device;
    const int raster_px = ClampPhysicalPx(target_px);
    impl_->TouchPhysicalSize(raster_px, base_px);

    std::vector<ShapedGlyph> shaped;
    impl_->ShapeText(text, raster_px, kerning, shaped);

    const float logical_from_raster = (pixel_height_ * scale) / static_cast<float>(raster_px);
    // When target_px is within the clamp range, map each glyph bitmap 1:1 to
    // physical framebuffer pixels so zero bilinear resampling occurs.
    const bool exact_1x1 = std::fabs(target_px - static_cast<float>(raster_px)) <= 0.55f;
    const float quad_scale = exact_1x1 ? (1.0f / eff_device) : logical_from_raster;

    float pen_x = x;
    for (const ShapedGlyph &sg : shaped) {
        const Glyph *glyph = impl_->RasterizeGlyph(*this, sg.face, sg.face_px,
                                                   raster_px, sg.glyph_id, &batch);
        if (glyph != nullptr && glyph->atlas.width > 0.0f && glyph->atlas.height > 0.0f) {
            const float atlas_w = static_cast<float>(texture_.Width());
            const float atlas_h = static_cast<float>(texture_.Height());
            float gx = pen_x + sg.x_offset * logical_from_raster + glyph->offset.x * quad_scale;
            float gy = y - sg.y_offset * logical_from_raster + glyph->offset.y * quad_scale;
            if (snap_step > 0.0f) {
                gx = std::round(gx / snap_step) * snap_step;
                gy = std::round(gy / snap_step) * snap_step;
            }
            const float gw = glyph->size.x * quad_scale;
            const float gh = glyph->size.y * quad_scale;
            const Vec2 corners[4] = {{gx, gy}, {gx + gw, gy},
                                     {gx + gw, gy + gh}, {gx, gy + gh}};
            const Rect &a = glyph->atlas;
            const Vec2 uvs[4] = {
                {a.x / atlas_w, a.y / atlas_h},
                {(a.x + a.width) / atlas_w, a.y / atlas_h},
                {(a.x + a.width) / atlas_w, (a.y + a.height) / atlas_h},
                {a.x / atlas_w, (a.y + a.height) / atlas_h},
            };
            batch.DrawVertices(texture_, corners, uvs, tint);
        }
        pen_x += sg.x_advance * logical_from_raster;
    }
    return pen_x;
}

float Font::DrawTextRotated(SpriteBatch &batch, std::string_view text,
                            float x, float y, float scale, float angle_rad,
                            const Color &tint) const {
    return DrawTextRotatedDevice(batch, text, x, y, scale, 1.0f, angle_rad, tint);
}

float Font::DrawTextRotatedDevice(SpriteBatch &batch, std::string_view text,
                                  float x, float y, float scale, float device_scale,
                                  float angle_rad, const Color &tint) const {
    if (!texture_.IsValid() || !impl_ || text.empty() || !(scale > 0.0f)) {
        return x;
    }
    const float c = std::cos(angle_rad);
    const float s = std::sin(angle_rad);
    auto rotate = [&](float px, float py) {
        const float dx = px - x;
        const float dy = py - y;
        return Vec2{x + dx * c - dy * s, y + dx * s + dy * c};
    };

    if (!impl_->has_font) {
        const float atlas_w = static_cast<float>(texture_.Width());
        const float atlas_h = static_cast<float>(texture_.Height());
        float pen_x = x;
        std::size_t i = 0;
        while (i < text.size()) {
            const char32_t cp = DecodeUtf8(text, i);
            if (cp == '\n') {
                continue;
            }
            const Glyph *glyph = GetGlyph(cp);
            if (!glyph) {
                continue;
            }
            if (glyph->atlas.width > 0.0f && glyph->atlas.height > 0.0f) {
                const float gx0 = pen_x + glyph->offset.x * scale;
                const float gy0 = y + glyph->offset.y * scale;
                const float gx1 = gx0 + glyph->size.x * scale;
                const float gy1 = gy0 + glyph->size.y * scale;
                const Vec2 corners[4] = {rotate(gx0, gy0), rotate(gx1, gy0),
                                         rotate(gx1, gy1), rotate(gx0, gy1)};
                const Rect &a = glyph->atlas;
                const Vec2 uvs[4] = {
                    {a.x / atlas_w, a.y / atlas_h},
                    {(a.x + a.width) / atlas_w, a.y / atlas_h},
                    {(a.x + a.width) / atlas_w, (a.y + a.height) / atlas_h},
                    {a.x / atlas_w, (a.y + a.height) / atlas_h},
                };
                batch.DrawVertices(texture_, corners, uvs, tint);
            }
            pen_x += glyph->advance * scale;
        }
        return pen_x;
    }

    const float eff_device =
        (device_scale > 0.0f && std::isfinite(device_scale)) ? device_scale : 1.0f;
    const int base_px = ClampPhysicalPx(pixel_height_);
    const int raster_px = ClampPhysicalPx(pixel_height_ * scale * eff_device);
    impl_->TouchPhysicalSize(raster_px, base_px);

    std::vector<ShapedGlyph> shaped;
    impl_->ShapeText(text, raster_px, true, shaped);
    const float logical_from_raster = (pixel_height_ * scale) / static_cast<float>(raster_px);

    float pen_x = x;
    for (const ShapedGlyph &sg : shaped) {
        const Glyph *glyph = impl_->RasterizeGlyph(*this, sg.face, sg.face_px,
                                                   raster_px, sg.glyph_id, &batch);
        if (glyph != nullptr && glyph->atlas.width > 0.0f && glyph->atlas.height > 0.0f) {
            const float atlas_w = static_cast<float>(texture_.Width());
            const float atlas_h = static_cast<float>(texture_.Height());
            const float gx0 = pen_x + (sg.x_offset + glyph->offset.x) * logical_from_raster;
            const float gy0 = y + (-sg.y_offset + glyph->offset.y) * logical_from_raster;
            const float gx1 = gx0 + glyph->size.x * logical_from_raster;
            const float gy1 = gy0 + glyph->size.y * logical_from_raster;
            const Vec2 corners[4] = {rotate(gx0, gy0), rotate(gx1, gy0),
                                     rotate(gx1, gy1), rotate(gx0, gy1)};
            const Rect &a = glyph->atlas;
            const Vec2 uvs[4] = {
                {a.x / atlas_w, a.y / atlas_h},
                {(a.x + a.width) / atlas_w, a.y / atlas_h},
                {(a.x + a.width) / atlas_w, (a.y + a.height) / atlas_h},
                {a.x / atlas_w, (a.y + a.height) / atlas_h},
            };
            batch.DrawVertices(texture_, corners, uvs, tint);
        }
        pen_x += sg.x_advance * logical_from_raster;
    }
    return pen_x;
}

float Font::DrawTextEx(SpriteBatch &batch, std::string_view text,
                       float x, float y, float scale, int align, float wrap_width,
                       const Color &tint, bool snap_pixels, float snap_grid) const {
    const float device = (snap_pixels && snap_grid > 0.0f && std::isfinite(snap_grid))
                             ? (1.0f / snap_grid)
                             : 1.0f;
    return DrawTextExDevice(batch, text, x, y, scale, device, align, wrap_width,
                            tint, snap_pixels);
}

float Font::DrawTextExDevice(SpriteBatch &batch, std::string_view text,
                             float x, float y, float scale, float device_scale,
                             int align, float wrap_width,
                             const Color &tint, bool snap_pixels) const {
    if (!texture_.IsValid()) {
        return y;
    }

    if (wrap_width <= 0.0f) {
        const float w = MeasureText(text) * scale;
        float ox = 0.0f;
        if (align == AlignCenter) {
            ox = -w * 0.5f;
        } else if (align == AlignRight) {
            ox = -w;
        }
        DrawTextDevice(batch, text, x + ox, y, scale, device_scale, tint, true, snap_pixels);
        return y + line_height_ * scale;
    }

    const float lh = line_height_ * scale;
    const std::size_t n = text.size();
    float pen_y = y;
    std::size_t i = 0;

    while (i <= n) {
        if (i == n) {
            break;
        }

        std::size_t line_start = i;
        std::size_t line_end = i;
        float line_w = 0.0f;
        bool has_content = false;
        bool hit_newline = false;
        char32_t previous_content = 0;

        std::size_t scan = i;
        while (scan < n) {
            std::size_t cursor = scan;
            const char32_t cp = DecodeUtf8(text, cursor);
            if (cp == '\n') {
                hit_newline = true;
                scan = cursor;
                break;
            }

            std::size_t cluster_end = cursor;
            const bool space = IsSpace(cp);
            if (!space && !IsCjk(cp)) {
                while (cursor < n) {
                    std::size_t next = cursor;
                    const char32_t ncp = DecodeUtf8(text, next);
                    if (ncp == '\n' || IsSpace(ncp) || IsCjk(ncp)) {
                        break;
                    }
                    cursor = next;
                }
                cluster_end = cursor;
            }

            float cluster_w = MeasureText(text.substr(scan, cluster_end - scan)) * scale;

            if (!space && !IsCjk(cp) && cluster_w > wrap_width) {
                const std::size_t word_end = cursor;
                cursor = scan;
                DecodeUtf8(text, cursor);
                cluster_end = cursor;
                cluster_w = MeasureText(text.substr(scan, cluster_end - scan)) * scale;
                while (cursor < word_end) {
                    const std::size_t save = cursor;
                    DecodeUtf8(text, cursor);
                    const float candidate = MeasureText(text.substr(scan, cursor - scan)) * scale;
                    if (candidate > wrap_width) {
                        cursor = save;
                        break;
                    }
                    cluster_end = cursor;
                    cluster_w = candidate;
                }
            }

            const bool can_break =
                !NoLineStart(cp) && !NoLineEnd(previous_content);
            if (has_content && !space && can_break &&
                line_w + cluster_w > wrap_width) {
                line_end = scan;
                break;
            }
            if (!has_content && space) {
                line_start = cluster_end;
                line_end = cluster_end;
                scan = cluster_end;
                continue;
            }
            line_w += cluster_w;
            line_end = cluster_end;
            has_content = true;
            if (!space) {
                previous_content = cp;
            }
            scan = cluster_end;
        }

        std::string_view line = text.substr(line_start, line_end - line_start);
        while (!line.empty() &&
               (line.back() == ' ' || line.back() == '\t' || line.back() == '\r')) {
            line.remove_suffix(1);
        }

        if (!line.empty()) {
            const float w = MeasureText(line) * scale;
            float ox = 0.0f;
            if (align == AlignCenter) {
                ox = (wrap_width - w) * 0.5f;
            } else if (align == AlignRight) {
                ox = wrap_width - w;
            }
            DrawTextDevice(batch, line, x + ox, pen_y, scale, device_scale, tint, true, snap_pixels);
        }
        pen_y += lh;

        i = scan;
        if (hit_newline) {
            i = scan;
        } else if (i == line_start && !has_content) {
            ++i;
        }
    }
    return pen_y;
}

float Font::MeasureTextEx(std::string_view text, float scale, float wrap_width) const {
    if (!texture_.IsValid()) {
        return 0.0f;
    }
    const float lh = line_height_ * scale;
    if (wrap_width <= 0.0f) {
        return lh;
    }
    const std::size_t n = text.size();
    float pen_y = 0.0f;
    std::size_t i = 0;

    while (i < n) {
        std::size_t line_start = i;
        std::size_t line_end = i;
        float line_w = 0.0f;
        bool has_content = false;
        bool hit_newline = false;
        char32_t previous_content = 0;

        std::size_t scan = i;
        while (scan < n) {
            std::size_t cursor = scan;
            const char32_t cp = DecodeUtf8(text, cursor);
            if (cp == '\n') {
                hit_newline = true;
                scan = cursor;
                break;
            }

            std::size_t cluster_end = cursor;
            const bool space = IsSpace(cp);
            if (!space && !IsCjk(cp)) {
                while (cursor < n) {
                    std::size_t next = cursor;
                    const char32_t ncp = DecodeUtf8(text, next);
                    if (ncp == '\n' || IsSpace(ncp) || IsCjk(ncp)) {
                        break;
                    }
                    cursor = next;
                }
                cluster_end = cursor;
            }

            float cluster_w = MeasureText(text.substr(scan, cluster_end - scan)) * scale;

            if (!space && !IsCjk(cp) && cluster_w > wrap_width) {
                const std::size_t word_end = cursor;
                cursor = scan;
                DecodeUtf8(text, cursor);
                cluster_end = cursor;
                cluster_w = MeasureText(text.substr(scan, cluster_end - scan)) * scale;
                while (cursor < word_end) {
                    const std::size_t save = cursor;
                    DecodeUtf8(text, cursor);
                    const float candidate = MeasureText(text.substr(scan, cursor - scan)) * scale;
                    if (candidate > wrap_width) {
                        cursor = save;
                        break;
                    }
                    cluster_end = cursor;
                    cluster_w = candidate;
                }
            }

            const bool can_break =
                !NoLineStart(cp) && !NoLineEnd(previous_content);
            if (has_content && !space && can_break &&
                line_w + cluster_w > wrap_width) {
                line_end = scan;
                break;
            }
            if (!has_content && space) {
                line_start = cluster_end;
                line_end = cluster_end;
                scan = cluster_end;
                continue;
            }
            line_w += cluster_w;
            line_end = cluster_end;
            has_content = true;
            if (!space) {
                previous_content = cp;
            }
            scan = cluster_end;
        }

        pen_y += lh;

        i = scan;
        if (hit_newline) {
            i = scan;
        } else if (i == line_start && !has_content) {
            ++i;
        }
    }
    return pen_y;
}

} // namespace fake2d
