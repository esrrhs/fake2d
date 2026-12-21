#pragma once

#include <string>
#include <string_view>

namespace fake2d {

/// Rewrites a desktop GLSL source ("#version 330 core", or no #version) into
/// GLSL ES 3.00 for WebGL2: the #version line becomes "#version 300 es" and
/// default precision qualifiers are inserted right after it. Sources without a
/// #version line get the directive and precision lines prepended. The rest of
/// the source is preserved byte for byte, so line numbers in compiler logs
/// shift by a constant two lines when a #version line was present.
///
/// Defined for every platform (not only Emscripten) so native unit tests can
/// pin the rewrite; the renderer only calls it when glcaps::gles_mode is set.
std::string UpgradeToGlslEs300(std::string_view src);

}  // namespace fake2d
