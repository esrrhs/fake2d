#include "fake2d/texture.h"
#include "gl.h"
#include "text_coverage.h"

#if defined(__GNUC__) || defined(__clang__)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-function"
#pragma GCC diagnostic ignored "-Wunused-parameter"
#endif
#define STB_IMAGE_IMPLEMENTATION
#include "stb/stb_image.h"
#if defined(__GNUC__) || defined(__clang__)
#pragma GCC diagnostic pop
#endif

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

namespace fake2d {

namespace {

Texture2D &WhiteTexture() {
    static Texture2D texture;
    return texture;
}

// gl3.h ships core-profile enums only; legacy contexts still accept the
// classic luminance format (0x1909).
constexpr GLenum kLegacyLuminance = 0x1909;

GLenum ToGLFilter(TextureFilter f) {
    switch (f) {
        case TextureFilter::Nearest: return GL_NEAREST;
        case TextureFilter::Linear:  return GL_LINEAR;
    }
    return GL_LINEAR;
}

GLenum ToGLWrap(TextureWrap w) {
    switch (w) {
        case TextureWrap::Clamp:  return GL_CLAMP_TO_EDGE;
        case TextureWrap::Repeat: return GL_REPEAT;
    }
    return GL_CLAMP_TO_EDGE;
}

} // namespace

bool Texture2D::UpdateRegion(int x, int y, int width, int height,
                             const std::uint8_t *data, int channels) {
    if (!IsValid() || data == nullptr || x < 0 || y < 0 || width <= 0 ||
        height <= 0 || x + width > width_ || y + height > height_) {
        return false;
    }
    GLenum format = GL_RGBA;
    if (channels == 1) {
        format = glcaps::legacy_mode ? kLegacyLuminance : GL_RED;
    } else if (channels == 3) {
        format = GL_RGB;
    }
    glBindTexture(GL_TEXTURE_2D, id_);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
#if defined(__EMSCRIPTEN__)
    // The texture was created as RGBA8 (see Create): a GL_RED sub-upload into
    // an RGBA8 texture is GL_INVALID_OPERATION on WebGL2, and lazily
    // rasterized TTF glyphs arrive through this path. Expand like Create().
    std::vector<std::uint8_t> expanded_mask;
    if (channels == 1) {
        const std::size_t pixels = static_cast<std::size_t>(width) *
                                    static_cast<std::size_t>(height);
        expanded_mask.resize(pixels * 4);
        for (std::size_t i = 0; i < pixels; ++i) {
            expanded_mask[i * 4 + 0] = 255;
            expanded_mask[i * 4 + 1] = 255;
            expanded_mask[i * 4 + 2] = 255;
            expanded_mask[i * 4 + 3] = data[i];
        }
        glTexSubImage2D(GL_TEXTURE_2D, 0, x, y, width, height, GL_RGBA,
                        GL_UNSIGNED_BYTE, expanded_mask.data());
        return true;
    }
#endif
    glTexSubImage2D(GL_TEXTURE_2D, 0, x, y, width, height, format,
                    GL_UNSIGNED_BYTE, data);
    return true;
}

Texture2D::Texture2D() = default;

Texture2D::~Texture2D() {
    Destroy();
}

Texture2D::Texture2D(Texture2D &&other) noexcept
    : id_(other.id_),
      width_(other.width_),
      height_(other.height_),
      channels_(other.channels_) {
    other.id_ = 0;
    other.width_ = 0;
    other.height_ = 0;
    other.channels_ = 0;
}

Texture2D &Texture2D::operator=(Texture2D &&other) noexcept {
    if (this != &other) {
        Destroy();
        id_ = other.id_;
        width_ = other.width_;
        height_ = other.height_;
        channels_ = other.channels_;
        other.id_ = 0;
        other.width_ = 0;
        other.height_ = 0;
        other.channels_ = 0;
    }
    return *this;
}

bool Texture2D::Create(int width, int height, const std::uint8_t *data, int channels,
                       TextureFilter filter, TextureWrap wrap) {
    Destroy();

    width_ = width;
    height_ = height;
    channels_ = channels;

    GLenum internal_format = GL_RGBA8;
    GLenum format = GL_RGBA;
    const std::uint8_t *upload_data = data;
#if defined(__EMSCRIPTEN__)
    // WebGL2 removes texture swizzle (GL_TEXTURE_SWIZZLE_RGBA) and the
    // GL_RED/R8 mask path samples as (cov,0,0,1). Expand a one-channel
    // coverage mask on the CPU to (255,255,255,cov) RGBA — the same texel
    // value SetSwizzleRAsAlpha() synthesizes on desktop GL. Font/atlas masks
    // are small, so the 4x upload memory is negligible.
    std::vector<std::uint8_t> expanded_mask;
    if (channels == 1) {
        internal_format = GL_RGBA8;
        format = GL_RGBA;
        if (data != nullptr) {
            const std::size_t pixels = static_cast<std::size_t>(width) *
                                        static_cast<std::size_t>(height);
            expanded_mask.resize(pixels * 4);
            for (std::size_t i = 0; i < pixels; ++i) {
                expanded_mask[i * 4 + 0] = 255;
                expanded_mask[i * 4 + 1] = 255;
                expanded_mask[i * 4 + 2] = 255;
                expanded_mask[i * 4 + 3] = data[i];
            }
            upload_data = expanded_mask.data();
        }
    } else
#endif
    if (channels == 1) {
        if (glcaps::legacy_mode) {
            // GL_R8/GL_RED are 3.0-core; legacy contexts take luminance.
            // The default shader multiplies texel.rgb by the tint, so the
            // coverage value landing in rgb is what the mask math expects.
            internal_format = kLegacyLuminance;
            format = kLegacyLuminance;
        } else {
            internal_format = GL_R8;
            format = GL_RED;
        }
    } else if (channels == 3) {
        internal_format = GL_RGB8;
        format = GL_RGB;
    } else if (channels == 4) {
        internal_format = GL_RGBA8;
        format = GL_RGBA;
    }

    glGenTextures(1, &id_);
    glBindTexture(GL_TEXTURE_2D, id_);

    const GLenum gl_filter = ToGLFilter(filter);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, gl_filter);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, gl_filter);

    GLenum gl_wrap = ToGLWrap(wrap);
    // Legacy NPOT textures only honor CLAMP_TO_EDGE wrap (no mipmaps); REPEAT
    // on a non-power-of-two size would sample black.
    if (glcaps::legacy_mode && gl_wrap == GL_REPEAT &&
        ((width & (width - 1)) != 0 || (height & (height - 1)) != 0)) {
        gl_wrap = GL_CLAMP_TO_EDGE;
    }
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, gl_wrap);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, gl_wrap);

    glTexImage2D(GL_TEXTURE_2D, 0, internal_format, width, height, 0, format, GL_UNSIGNED_BYTE, upload_data);
    glBindTexture(GL_TEXTURE_2D, 0);

    return id_ != 0;
}

bool Texture2D::LoadFromFile(std::string_view file_path, TextureFilter filter, TextureWrap wrap) {
    const std::string path(file_path);
    stbi_set_flip_vertically_on_load(0);
    int w = 0, h = 0, ch = 0;
    std::uint8_t *pixels = stbi_load(path.c_str(), &w, &h, &ch, 4);
    if (!pixels) {
        std::fprintf(stderr, "fake2d: Failed to load texture file '%s': %s\n", path.c_str(), stbi_failure_reason());
        return false;
    }

    const bool ok = Create(w, h, pixels, 4, filter, wrap);
    stbi_image_free(pixels);
    return ok;
}

void Texture2D::SetSwizzleRAsAlpha() {
    if (!IsValid() || channels_ != 1) {
        return;
    }
    if (glcaps::legacy_mode) {
        return;   // luminance 纹理原生采样 (cov,cov,cov,1)，走宿主既有的 mask 语义
    }
#if defined(__EMSCRIPTEN__)
    // WebGL2 has no swizzle state; the mask was expanded to RGBA at upload.
    return;
#else
    glBindTexture(GL_TEXTURE_2D, id_);
    // 采样 (1,1,1,cov)：tint 上色、覆盖度进 alpha —— 与白底 RGBA 图集的采样结果一致。
    const GLint swizzle[4] = {GL_ONE, GL_ONE, GL_ONE, GL_RED};
    glTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_SWIZZLE_RGBA, swizzle);
#endif
}

void Texture2D::Destroy() {
    if (id_) {
        UnregisterTextCoverageTexture(id_);
        glDeleteTextures(1, &id_);
        id_ = 0;
        width_ = 0;
        height_ = 0;
        channels_ = 0;
    }
}

void Texture2D::Bind(std::uint32_t slot) const {
    if (id_) {
        glActiveTexture(GL_TEXTURE0 + slot);
        glBindTexture(GL_TEXTURE_2D, id_);
    }
}

void Texture2D::Unbind() const {
    glBindTexture(GL_TEXTURE_2D, 0);
}

const Texture2D &Texture2D::White() {
    Texture2D &white_tex = WhiteTexture();
    if (!white_tex.IsValid()) {
        const std::uint8_t white_pixel[4] = {0xFF, 0xFF, 0xFF, 0xFF};
        white_tex.Create(1, 1, white_pixel, 4, TextureFilter::Nearest, TextureWrap::Clamp);
    }
    return white_tex;
}

void Texture2D::ReleaseWhite() {
    WhiteTexture().Destroy();
}

} // namespace fake2d
