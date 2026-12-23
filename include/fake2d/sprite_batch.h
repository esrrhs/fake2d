#pragma once

#include "fake2d/math.h"
#include "fake2d/shader.h"
#include "fake2d/texture.h"

#include <cstddef>
#include <cstdint>
#include <vector>

namespace fake2d {

struct Vertex2D {
    Vec2 position;
    Vec2 uv;
    Color color;
};

struct LineVertex {
    Vec2 position;
    Color color;
};

/// Alpha blending (normal transparency), additive (glow/particles) or
/// multiply (masks). Multiply is what turns an offscreen target into a soft
/// mask: `result = source * destination`, so a grayscale texture drawn over a
/// scene dims it per-channel instead of painting over it — the primitive
/// behind fog-of-war, light maps and silhouette shadows.
enum class BlendMode : std::uint8_t {
    Alpha = 0,
    Additive = 1,
    Multiply = 2,
};

/// Explicit text-coverage shading mode for glyph atlas quads.
/// Ordinary sprites/UI/RT draws default to None; Font's text path sets
/// DefaultTextCoverageMode() (Alpha on GL 3.3+/WebGL2, Luminance on legacy GL 2.1).
enum class TextCoverageMode : std::uint8_t {
    None = 0,
    Alpha = 1,
    Luminance = 2,
};

/// 2.5D sprite stacking parameters.
/// Layer 0 is the ground/bottom slice; later layers are lifted along
/// screen-up (−Y) by `spacing * sin(tilt)` (spacing is in source pixels
/// and scales with the destination size). Every slice is rotated by
/// `yaw_rad` around the destination centre. `position` is the centre of
/// layer 0. `tilt_rad` = 0 is a flat top-down view (slices coincide).
struct SpriteStackParams {
    Vec2 position{};
    float width = 0.0f;
    float height = 0.0f;
    float yaw_rad = 0.0f;
    float tilt_rad = 0.0f;
    float spacing = 1.0f;
    Color tint = Color::White();
};

class SpriteBatch {
public:
    SpriteBatch();
    ~SpriteBatch();

    SpriteBatch(const SpriteBatch &) = delete;
    SpriteBatch &operator=(const SpriteBatch &) = delete;

    bool Init(size_t max_quads = 4096);
    void Shutdown();

    void Begin(const Mat4 &view_projection, Shader *shader = nullptr);
    void End();
    void Flush();

    // --- batching strategy & draw state ------------------------------------
    /// Deferred mode: quads are collected and sorted at Flush by
    /// (layer, z, blend, texture), merging same-texture quads into one draw
    /// call regardless of submission order. The contract: within one
    /// (layer, z) bucket draws must not rely on submission order across
    /// different textures. Default false = immediate submission-order
    /// flushing (exact legacy behavior).
    void SetSorted(bool sorted);
    [[nodiscard]] bool IsSorted() const { return sorted_; }
    /// Tags subsequent draws; only takes part in sorting when sorted mode is
    /// on. Resets to (0, 0, Alpha) on every Begin.
    void SetLayer(int layer) { current_layer_ = layer; }
    void SetZ(float z) { current_z_ = z; }
    void SetBlendMode(BlendMode mode) { current_blend_ = mode; }
    void SetTextCoverageMode(TextCoverageMode mode) { current_text_coverage_ = mode; }
    [[nodiscard]] TextCoverageMode GetTextCoverageMode() const { return current_text_coverage_; }
    [[nodiscard]] static TextCoverageMode DefaultTextCoverageMode();
    /// Configurable text gamma/contrast compensation in [0, 1].
    /// 0 disables compensation (linear FreeType coverage); 0.5 is the default
    /// Slate/Skia-calibrated level; 1.0 applies stronger contrast.
    void SetFontContrast(float contrast);
    [[nodiscard]] float FontContrast() const { return font_contrast_; }

    /// Draw solid color quad.
    void DrawQuad(const Rect &dst, const Color &color);

    /// Draw a solid rectangular border frame inset along each edge.
    void DrawFrame(const Rect &dst, const Color &color, float thickness = 1.0f);

    /// Draw a vertically shaded quad split into `steps` non-overlapping bands.
    void DrawGradientV(const Rect &dst, const Color &top, const Color &bottom, int steps = 8);

    /// Draw a smooth 4-corner interpolated gradient quad in a single batch quad.
    void DrawGradientQuad(const Rect &dst, const Color &tl, const Color &tr, const Color &br,
                          const Color &bl);

    /// Draw a cubic Bezier stroke whose width linearly tapers from `w0` to `w1`.
    void DrawBezierTapered(const Vec2 &p0, const Vec2 &c0, const Vec2 &c1, const Vec2 &p1,
                           float w0, float w1, const Color &color);

    /// Draw entire texture mapped to dst rect.
    void DrawSprite(const Texture2D &texture, const Rect &dst, const Color &tint = Color::White());

    /// Draw sub-region (src) of texture mapped to dst rect.
    void DrawSprite(const Texture2D &texture, const Rect &src, const Rect &dst, const Color &tint = Color::White());

    /// Draw sub-region (src) of texture mapped to dst rect, optionally
    /// mirroring it horizontally (flip_x) and/or vertically (flip_y).
    void DrawSpriteFlipped(const Texture2D &texture, const Rect &src, const Rect &dst,
                           bool flip_x, bool flip_y, const Color &tint = Color::White());

    /// Draw rotated sprite with rotation origin.
    void DrawSpriteRotated(const Texture2D &texture, const Rect &src, const Rect &dst,
                           float angle_rad, const Vec2 &origin, const Color &tint = Color::White());

    /// Rounded rectangle fill, gradient fill, crisp outline frame, and layered drop shadow.
    void DrawRoundedQuad(const Rect &dst, float radius, const Color &color);
    void DrawRoundedGradientQuad(const Rect &dst, float radius, const Color &start_col,
                                 const Color &end_col, bool horizontal = false);
    void DrawRoundedFrame(const Rect &dst, float radius, float thickness, const Color &color);
    void DrawDropShadow(const Rect &dst, float radius, float off_y, float spread, float alpha);
    void DrawCircleFilled(const Vec2 &center, float radius, int segments, const Color &color);
    void DrawLineThick(const Vec2 &a, const Vec2 &b, float thickness, const Color &color);

    /// See SpriteStackParams: draws horizontal slices with yaw and view tilt.
    void DrawSpriteStack(const Texture2D &atlas, const Rect *srcs, int count,
                         const SpriteStackParams &params);
    void DrawSpriteStack(const Texture2D *const *slices, int count,
                         const SpriteStackParams &params);


    /// Low-level: submit a pre-transformed quad. Corners are world-space
    /// positions ordered TL, TR, BR, BL; uvs map the same corners.
    void DrawVertices(const Texture2D &texture, const Vec2 corners[4], const Vec2 uvs[4],
                      const Color &tint = Color::White());

    /// Submit a pre-transformed glyph-atlas quad tagged with the active
    /// platform's explicit TextCoverageMode (Alpha on GL3+/WebGL2, Luminance
    /// on legacy GL2.1), leaving caller text-coverage state restored.
    void DrawTextVertices(const Texture2D &texture, const Vec2 corners[4], const Vec2 uvs[4],
                          const Color &tint = Color::White());

    /// Indexed triangle mesh using the same Vertex2D layout as quads. In
    /// immediate mode, pending quads flush first (topology switch) and
    /// consecutive same-texture/blend meshes coalesce into one draw call. In
    /// sorted mode, meshes are deferred and sorted with quads by
    /// (layer, z, blend, texture, sequence) so soft-skin respects layers.
    /// Region-only paths are unchanged. Indices are 16-bit offsets into
    /// `verts`. Works on GL2 legacy (dynamic element buffer rebound each
    /// flush) and GL3+.
    void DrawTriangles(const Texture2D &texture, const Vertex2D *verts, size_t vert_count,
                       const std::uint16_t *indices, size_t index_count);

    /// Nine-slice panel: the four `corner_x`/`corner_y` source corners keep
    /// their pixel size on screen, the edges stretch along one axis and the
    /// center stretches both — dialog/frame art at any output size without
    /// blur. Drawn as 9 ordinary quads, so batching, sorting and shaders all
    /// behave exactly as for sprites.
    void DrawNineSlice(const Texture2D &texture, const Rect &src, const Rect &dst,
                       float corner_x, float corner_y, const Color &tint = Color::White());

    // --- scissor clipping ----------------------------------------------------
    /// Restrict drawing to a rectangle in GL window coordinates (physical
    /// pixels, bottom-left origin). Applied around every flush; an empty rect
    /// (default) draws unclipped. The host clears it each frame.
    void SetClipRectPhysical(const Rect &rect, float radius_px = 0.0f,
                             const Rect *rrect_phys = nullptr) {
        clip_ = rect;
        clip_rrect_ = rrect_phys ? *rrect_phys : rect;
        clip_radius_ = radius_px > 0.0f ? radius_px : 0.0f;
        clip_active_ = rect.width > 0.0f && rect.height > 0.0f;
    }
    void ClearClipRect() { clip_active_ = false; clip_radius_ = 0.0f; }
    [[nodiscard]] bool ClipActive() const { return clip_active_; }
    [[nodiscard]] const Rect &ClipRect() const { return clip_; }
    [[nodiscard]] const Rect &ClipRRect() const { return clip_rrect_; }
    [[nodiscard]] float ClipRadius() const { return clip_radius_; }
    [[nodiscard]] bool HasPendingDraws() const {
        return current_quads_ > 0 || !commands_.empty() || current_mesh_indices_ > 0 ||
               !mesh_commands_.empty() || current_lines_ > 0;
    }

    // --- line primitives (GL_LINES, flushed after quads at End) ---
    void DrawLine(const Vec2 &a, const Vec2 &b, const Color &color);
    void DrawRectOutline(const Rect &rect, const Color &color);
    /// Polygonal circle outline with `segments` straight edges.
    void DrawCircleOutline(const Vec2 &center, float radius, int segments,
                           const Color &color);
    void FlushLines();

    [[nodiscard]] size_t DrawCallCount() const { return draw_call_count_; }
    [[nodiscard]] size_t QuadCount() const { return total_quad_count_; }
    void ResetStats() { draw_call_count_ = 0; total_quad_count_ = 0; }

private:
    /// One submitted quad with its sort key.
    struct Command {
        std::uint32_t texture_id = 0;
        std::uint32_t sequence = 0; // submission order (stable tiebreak)
        size_t vertex_offset = 0;   // first of 4 vertices in vertices_
        int layer = 0;
        float z = 0.0f;
        BlendMode blend = BlendMode::Alpha;
        TextCoverageMode text_coverage = TextCoverageMode::None;
    };

    /// One deferred indexed mesh (sorted mode only) with the same sort key.
    struct MeshCommand {
        std::uint32_t texture_id = 0;
        std::uint32_t sequence = 0;
        size_t vert_offset = 0;
        size_t vert_count = 0;
        size_t index_offset = 0;
        size_t index_count = 0;
        int layer = 0;
        float z = 0.0f;
        BlendMode blend = BlendMode::Alpha;
    };

    /// Unified sort key entry for FlushSorted (quads and deferred meshes).
    struct SortItem {
        enum class Kind : std::uint8_t { Quad = 0, Mesh = 1 };
        Kind kind = Kind::Quad;
        size_t index = 0;  ///< into commands_ or mesh_commands_
        std::uint32_t texture_id = 0;
        std::uint32_t sequence = 0;
        int layer = 0;
        float z = 0.0f;
        BlendMode blend = BlendMode::Alpha;
        TextCoverageMode text_coverage = TextCoverageMode::None;
    };

    void EnsureCapacity(size_t quads_to_add, std::uint32_t texture_id);
    void RecordCommand(std::uint32_t texture_id);
    void FlushImmediate();
    void FlushSorted();
    void FlushMesh();
    void DrawMeshRange(std::uint32_t texture_id, BlendMode blend,
                       const Vertex2D *verts, size_t vert_count,
                       const std::uint32_t *indices, size_t index_count);
    void EnsureMeshCapacity(size_t verts_to_add, size_t indices_to_add,
                            std::uint32_t texture_id);
    static void ApplyBlend(BlendMode mode);
    /// glEnable(GL_SCISSOR_TEST) + glScissor for the active clip rect.
    void ApplyClip() const;
    void ApplyClipUniforms() const;
    /// glDisable(GL_SCISSOR_TEST).
    static void RestoreClip();
    // GL2 (no-VAO) paths: re-specify the fixed-layout attribute pointers
    // with the matching vertex buffer already bound to GL_ARRAY_BUFFER.
    void ConfigureQuadAttribs();
    void ConfigureLineAttribs();

    std::uint32_t vao_ = 0;
    std::uint32_t vbo_ = 0;
    std::uint32_t ibo_ = 0;

    /// Dynamic triangle mesh stream (separate topology from the static quad IBO).
    /// Immediate mode coalesces into mesh_vertices_/mesh_indices_; sorted mode
    /// records MeshCommands against deferred_mesh_* and flushes in FlushSorted.
    std::uint32_t mesh_ibo_ = 0;
    std::vector<Vertex2D> mesh_vertices_;
    std::vector<std::uint32_t> mesh_indices_;
    size_t max_mesh_verts_ = 0;
    size_t max_mesh_indices_ = 0;
    size_t current_mesh_verts_ = 0;
    size_t current_mesh_indices_ = 0;
    std::uint32_t mesh_texture_id_ = 0;
    BlendMode mesh_blend_ = BlendMode::Alpha;

    std::vector<MeshCommand> mesh_commands_;
    std::vector<Vertex2D> deferred_mesh_vertices_;
    std::vector<std::uint32_t> deferred_mesh_indices_;

    std::uint32_t line_vao_ = 0;
    std::uint32_t line_vbo_ = 0;
    size_t max_lines_ = 2048;
    size_t current_lines_ = 0;
    std::vector<LineVertex> line_vertices_;

    size_t max_quads_ = 4096;
    size_t current_quads_ = 0;
    std::uint32_t current_texture_id_ = 0;

    std::vector<Vertex2D> vertices_;
    std::vector<Vertex2D> sorted_vertices_;
    std::vector<Command> commands_;
    std::uint32_t next_sequence_ = 0;

    bool sorted_ = false;
    int current_layer_ = 0;
    float current_z_ = 0.0f;
    BlendMode current_blend_ = BlendMode::Alpha;
    BlendMode pending_blend_ = BlendMode::Alpha; // blend of the unflushed run
    TextCoverageMode current_text_coverage_ = TextCoverageMode::None;
    TextCoverageMode pending_text_coverage_ = TextCoverageMode::None;
    float font_contrast_ = 0.5f;

    Rect clip_{};
    Rect clip_rrect_{};
    float clip_radius_ = 0.0f;
    bool clip_active_ = false;

    Mat4 current_view_projection_;
    Shader *current_shader_ = nullptr;
    bool in_begin_ = false;

    size_t draw_call_count_ = 0;
    size_t total_quad_count_ = 0;
};

/// Screen-space offset of stack layer `index` (0 = bottom). `tilt_rad` = 0
/// keeps every layer at the origin; `tilt_rad` = π/2 separates layers by
/// `spacing` pixels along screen-up (−Y). Non-positive indices return zero.
Vec2 SpriteStackLayerOffset(int index, float spacing, float tilt_rad);

} // namespace fake2d
