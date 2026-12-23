#include "text_coverage.h"

#include <unordered_set>

namespace fake2d {

namespace {
std::unordered_set<std::uint32_t> &TextCoverageTextures() {
    static std::unordered_set<std::uint32_t> ids;
    return ids;
}
} // namespace

void RegisterTextCoverageTexture(std::uint32_t texture_id) {
    if (texture_id != 0) {
        TextCoverageTextures().insert(texture_id);
    }
}

void UnregisterTextCoverageTexture(std::uint32_t texture_id) {
    if (texture_id != 0) {
        TextCoverageTextures().erase(texture_id);
    }
}

bool IsTextCoverageTexture(std::uint32_t texture_id) {
    return texture_id != 0 && TextCoverageTextures().count(texture_id) != 0;
}

} // namespace fake2d
