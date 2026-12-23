#pragma once

#include <cstdint>

namespace fake2d {

// Registry of glyph-coverage atlas textures (Font's single-channel atlases,
// including the embedded 8x8 fallback). The default 2D shader uses it to apply
// text-only gamma/contrast compensation to glyph coverage without touching
// sprites, UI shapes or render-target blits. Keyed by GL texture name; ids are
// unregistered when the texture is destroyed so a recycled name never matches.
void RegisterTextCoverageTexture(std::uint32_t texture_id);
void UnregisterTextCoverageTexture(std::uint32_t texture_id);
[[nodiscard]] bool IsTextCoverageTexture(std::uint32_t texture_id);

} // namespace fake2d
