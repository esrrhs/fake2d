#include "fake2d/sprite_batch.h"
#include "gl.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace fake2d {

SpriteBatch::SpriteBatch() = default;

SpriteBatch::~SpriteBatch() {
    Shutdown();
}

bool SpriteBatch::Init(size_t max_quads) {
    Shutdown();
    max_quads_ = max_quads;
    vertices_.resize(max_quads_ * 4);
    sorted_vertices_.resize(max_quads_ * 4);
    commands_.reserve(max_quads_);

    const bool legacy = glcaps::legacy_mode;

    if (!legacy) {
        glGenVertexArrays(1, &vao_);
        glBindVertexArray(vao_);
    }

    glGenBuffers(1, &vbo_);
    glBindBuffer(GL_ARRAY_BUFFER, vbo_);
    glBufferData(GL_ARRAY_BUFFER, static_cast<GLsizeiptr>(max_quads_ * 4 * sizeof(Vertex2D)), nullptr, GL_DYNAMIC_DRAW);

    // Setup vertex attributes
    // location 0: vec2 a_pos
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(Vertex2D), reinterpret_cast<const void *>(offsetof(Vertex2D, position)));

    // location 1: vec2 a_uv
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(Vertex2D), reinterpret_cast<const void *>(offsetof(Vertex2D, uv)));

    // location 2: vec4 a_color
    glEnableVertexAttribArray(2);
    glVertexAttribPointer(2, 4, GL_FLOAT, GL_FALSE, sizeof(Vertex2D), reinterpret_cast<const void *>(offsetof(Vertex2D, color)));

    // Generate indices: 6 indices per quad (two triangles: 0-1-2 and 2-3-0)
    std::vector<std::uint32_t> indices(max_quads_ * 6);
    for (size_t i = 0; i < max_quads_; ++i) {
        const auto base_v = static_cast<std::uint32_t>(i * 4);
        indices[i * 6 + 0] = base_v + 0;
        indices[i * 6 + 1] = base_v + 1;
        indices[i * 6 + 2] = base_v + 2;
        indices[i * 6 + 3] = base_v + 2;
        indices[i * 6 + 4] = base_v + 3;
        indices[i * 6 + 5] = base_v + 0;
    }

    glGenBuffers(1, &ibo_);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ibo_);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, static_cast<GLsizeiptr>(indices.size() * sizeof(std::uint32_t)), indices.data(), GL_STATIC_DRAW);

    // ELEMENT_ARRAY_BUFFER is VAO state. Leave the quad VAO before allocating
    // the mesh IBO; otherwise mesh_ibo_ replaces ibo_ on vao_ and every
    // immediate Flush draws with an empty index buffer (clear-colour frames,
    // which is what --shot-min-colors rejects in CI).
    if (!legacy) {
        glBindVertexArray(0);
    }

    // Dynamic mesh IBO (and shared VBO capacity): triangle submit path.
    max_mesh_verts_ = max_quads_ * 4;
    max_mesh_indices_ = max_quads_ * 6;
    mesh_vertices_.resize(max_mesh_verts_);
    mesh_indices_.resize(max_mesh_indices_);
    glGenBuffers(1, &mesh_ibo_);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, mesh_ibo_);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER,
                 static_cast<GLsizeiptr>(max_mesh_indices_ * sizeof(std::uint32_t)),
                 nullptr, GL_DYNAMIC_DRAW);

    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);

    // --- line stream (pos + color, same default shader) ---
    line_vertices_.resize(max_lines_ * 2);
    if (!legacy) {
        glGenVertexArrays(1, &line_vao_);
        glBindVertexArray(line_vao_);
    }
    glGenBuffers(1, &line_vbo_);
    glBindBuffer(GL_ARRAY_BUFFER, line_vbo_);
    glBufferData(GL_ARRAY_BUFFER,
                 static_cast<GLsizeiptr>(max_lines_ * 2 * sizeof(LineVertex)),
                 nullptr, GL_DYNAMIC_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(LineVertex),
                          reinterpret_cast<const void *>(offsetof(LineVertex, position)));
    glDisableVertexAttribArray(1);
    glEnableVertexAttribArray(2);
    glVertexAttribPointer(2, 4, GL_FLOAT, GL_FALSE, sizeof(LineVertex),
                          reinterpret_cast<const void *>(offsetof(LineVertex, color)));
    if (!legacy) {
        glBindVertexArray(0);
    }

    return legacy || vao_ != 0;
}

void SpriteBatch::ConfigureQuadAttribs() {
    // GL2 path: VAOs are unavailable, so the pointers are re-specified on
    // every flush with the vertex buffer bound. GL3 path sets this up once
    // inside the VAO at Init time.
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(Vertex2D), reinterpret_cast<const void *>(offsetof(Vertex2D, position)));
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(Vertex2D), reinterpret_cast<const void *>(offsetof(Vertex2D, uv)));
    glEnableVertexAttribArray(2);
    glVertexAttribPointer(2, 4, GL_FLOAT, GL_FALSE, sizeof(Vertex2D), reinterpret_cast<const void *>(offsetof(Vertex2D, color)));
}

void SpriteBatch::ConfigureLineAttribs() {
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(LineVertex),
                          reinterpret_cast<const void *>(offsetof(LineVertex, position)));
    glDisableVertexAttribArray(1);
    glEnableVertexAttribArray(2);
    glVertexAttribPointer(2, 4, GL_FLOAT, GL_FALSE, sizeof(LineVertex),
                          reinterpret_cast<const void *>(offsetof(LineVertex, color)));
}

void SpriteBatch::Shutdown() {
    if (line_vao_) {
        glDeleteVertexArrays(1, &line_vao_);
        line_vao_ = 0;
    }
    if (line_vbo_) {
        glDeleteBuffers(1, &line_vbo_);
        line_vbo_ = 0;
    }
    if (vao_) {
        glDeleteVertexArrays(1, &vao_);
        vao_ = 0;
    }
    if (vbo_) {
        glDeleteBuffers(1, &vbo_);
        vbo_ = 0;
    }
    if (ibo_) {
        glDeleteBuffers(1, &ibo_);
        ibo_ = 0;
    }
    if (mesh_ibo_) {
        glDeleteBuffers(1, &mesh_ibo_);
        mesh_ibo_ = 0;
    }
    vertices_.clear();
    sorted_vertices_.clear();
    mesh_vertices_.clear();
    mesh_indices_.clear();
    deferred_mesh_vertices_.clear();
    deferred_mesh_indices_.clear();
    line_vertices_.clear();
    commands_.clear();
    mesh_commands_.clear();
    current_quads_ = 0;
    current_mesh_verts_ = 0;
    current_mesh_indices_ = 0;
    current_lines_ = 0;
    current_texture_id_ = 0;
    mesh_texture_id_ = 0;
    in_begin_ = false;
}

void SpriteBatch::Begin(const Mat4 &view_projection, Shader *shader) {
    in_begin_ = true;
    current_view_projection_ = view_projection;
    current_shader_ = shader ? shader : Shader::GetDefault2D();
    current_quads_ = 0;
    current_mesh_verts_ = 0;
    current_mesh_indices_ = 0;
    current_lines_ = 0;
    current_texture_id_ = 0;
    mesh_texture_id_ = 0;
    commands_.clear();
    mesh_commands_.clear();
    deferred_mesh_vertices_.clear();
    deferred_mesh_indices_.clear();
    next_sequence_ = 0;
    current_layer_ = 0;
    current_z_ = 0.0f;
    current_blend_ = BlendMode::Alpha;
    current_text_coverage_ = TextCoverageMode::None;
    pending_text_coverage_ = TextCoverageMode::None;
}

void SpriteBatch::End() {
    if (!in_begin_) return;
    Flush();
    FlushLines();
    in_begin_ = false;
}

TextCoverageMode SpriteBatch::DefaultTextCoverageMode() {
    return glcaps::legacy_mode ? TextCoverageMode::Luminance : TextCoverageMode::Alpha;
}

void SpriteBatch::SetFontContrast(float contrast) {
    if (!std::isfinite(contrast)) {
        return;
    }
    const float clamped = std::clamp(contrast, 0.0f, 1.0f);
    if (clamped != font_contrast_ && in_begin_ && current_quads_ > 0 &&
        pending_text_coverage_ != TextCoverageMode::None) {
        Flush();
    }
    font_contrast_ = clamped;
}

void SpriteBatch::SetSorted(bool sorted) {
    // Switching strategy mid-frame would orphan buffered geometry; flush first.
    if (sorted != sorted_ && in_begin_) {
        Flush();
    }
    sorted_ = sorted;
}

void SpriteBatch::EnsureCapacity(size_t quads_to_add, std::uint32_t texture_id) {
    // Topology switch: pending mesh triangles cannot share the static quad IBO.
    if (current_mesh_indices_ > 0) {
        FlushMesh();
    }
    if (!sorted_ && current_quads_ > 0 &&
        (current_texture_id_ != texture_id || current_blend_ != pending_blend_ ||
         current_text_coverage_ != pending_text_coverage_)) {
        // Immediate mode: a texture, blend-mode or text-coverage switch closes the run.
        FlushImmediate();
    }
    if (current_quads_ + quads_to_add > max_quads_) {
        Flush();
    }
    current_texture_id_ = texture_id;
    pending_blend_ = current_blend_;
    pending_text_coverage_ = current_text_coverage_;
}

void SpriteBatch::RecordCommand(std::uint32_t texture_id) {
    if (sorted_) {
        Command cmd;
        cmd.texture_id = texture_id;
        cmd.sequence = next_sequence_++;
        cmd.vertex_offset = current_quads_ * 4;
        cmd.layer = current_layer_;
        cmd.z = current_z_;
        cmd.blend = current_blend_;
        cmd.text_coverage = current_text_coverage_;
        commands_.push_back(cmd);
    }
}

// Tells the default shader the explicit text-coverage shading mode:
// 0 = not text, 1 = coverage in alpha, 2 = legacy luminance (coverage in rgb).
// Always set (also to 0) so a previous text run never leaks into sprites.
void ApplyTextCoverageUniform(Shader *shader, TextCoverageMode coverage, float font_contrast) {
    if (shader == nullptr || !shader->IsValid()) {
        return;
    }
    shader->SetFloat("u_text_coverage", static_cast<float>(static_cast<std::uint8_t>(coverage)));
    shader->SetFloat("u_font_contrast", font_contrast);
}

void SpriteBatch::ApplyBlend(BlendMode mode) {
    glEnable(GL_BLEND);
    switch (mode) {
        case BlendMode::Additive:
            glBlendFunc(GL_SRC_ALPHA, GL_ONE);
            break;
        case BlendMode::Multiply:
            // src * dst, channel by channel: white is a no-op and black erases
            // to black, which is exactly how a grayscale mask should behave.
            // Note the source RGB drives the result and its alpha does not gate
            // it — modulate the colour, not the opacity, when using this mode.
            glBlendFunc(GL_DST_COLOR, GL_ZERO);
            break;
        case BlendMode::Alpha:
        default:
            // Colour keeps straight src-alpha blending; the destination alpha
            // accumulates as a' = 1 - (1 - a)(1 - src.a) (src factor ONE), so
            // drawing translucent coverage (glyph edges, fades) onto an opaque
            // target leaves its alpha at 1 instead of punching it down to
            // 1 - c + c^2. Otherwise an alpha-enabled canvas/FBO leaks the
            // colour behind it through anti-aliased text.
            glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE,
                                GL_ONE_MINUS_SRC_ALPHA);
            break;
    }
}

void SpriteBatch::Flush() {
    if (sorted_) {
        // Quads and deferred meshes share one sort; always run when either is pending.
        if (current_quads_ > 0 || !mesh_commands_.empty()) {
            FlushSorted();
        }
        FlushMesh();  // immediate stream should be empty in sorted mode
        return;
    }
    if (current_quads_ > 0) {
        FlushImmediate();
    }
    FlushMesh();
}

void SpriteBatch::ApplyClip() const {
    if (!clip_active_) {
        return;
    }
    glEnable(GL_SCISSOR_TEST);
    // Round outward so sub-pixel float error (e.g. DPI/UI scaling) never clips
    // the outer 1px border on the top or right edge.
    const GLint sx0 = static_cast<GLint>(std::floor(clip_.x));
    const GLint sy0 = static_cast<GLint>(std::floor(clip_.y));
    const GLint sx1 = static_cast<GLint>(std::ceil(clip_.x + clip_.width));
    const GLint sy1 = static_cast<GLint>(std::ceil(clip_.y + clip_.height));
    glScissor(sx0, sy0, static_cast<GLsizei>(std::max(0, sx1 - sx0)),
              static_cast<GLsizei>(std::max(0, sy1 - sy0)));
}

void SpriteBatch::ApplyClipUniforms() const {
    if (!current_shader_ || !current_shader_->IsValid()) {
        return;
    }
    if (clip_active_ && clip_radius_ > 0.0f) {
        const float max_r = std::min(clip_rrect_.width, clip_rrect_.height) * 0.5f;
        const float r = std::clamp(clip_radius_, 0.0f, std::max(0.0f, max_r));
        const float cx = clip_rrect_.x + clip_rrect_.width * 0.5f;
        const float cy = clip_rrect_.y + clip_rrect_.height * 0.5f;
        const float hw = std::max(0.0f, clip_rrect_.width * 0.5f - r);
        const float hh = std::max(0.0f, clip_rrect_.height * 0.5f - r);
        current_shader_->SetVec4("u_clip_rrect", Color{cx, cy, hw, hh});
        current_shader_->SetFloat("u_clip_radius", r);
    } else {
        current_shader_->SetFloat("u_clip_radius", 0.0f);
    }
}

void SpriteBatch::RestoreClip() {
    glDisable(GL_SCISSOR_TEST);
}

void SpriteBatch::FlushImmediate() {
    if (current_quads_ == 0 || (!glcaps::legacy_mode && !vao_) || !current_shader_) {
        return;
    }

    ApplyBlend(pending_blend_);

    current_shader_->Bind();
    current_shader_->SetMat4("u_view_projection", current_view_projection_);
    ApplyClipUniforms();

    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, current_texture_id_);
    current_shader_->SetInt("u_texture", 0);
    ApplyTextCoverageUniform(current_shader_, pending_text_coverage_, font_contrast_);

    glBindVertexArray(vao_);
    glBindBuffer(GL_ARRAY_BUFFER, vbo_);
    glBufferData(GL_ARRAY_BUFFER,
                 static_cast<GLsizeiptr>(max_quads_ * 4 * sizeof(Vertex2D)),
                 nullptr, GL_DYNAMIC_DRAW);
    glBufferSubData(GL_ARRAY_BUFFER, 0,
                    static_cast<GLsizeiptr>(current_quads_ * 4 * sizeof(Vertex2D)),
                    vertices_.data());
    if (glcaps::legacy_mode) {
        // No VAO: re-point attributes (element binding is global outside a VAO).
        ConfigureQuadAttribs();
    }
    // Always rebind the static quad IBO. FlushMesh / DrawMeshRange attach
    // mesh_ibo_ to the shared VAO; without this, the next immediate Flush
    // would draw with an empty (or stale mesh) index buffer.
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ibo_);

    ApplyClip();
    glDrawElements(GL_TRIANGLES, static_cast<GLsizei>(current_quads_ * 6), GL_UNSIGNED_INT, nullptr);
    if (clip_active_) {
        RestoreClip();
    }

    glBindVertexArray(0);
    glBindTexture(GL_TEXTURE_2D, 0);

    ++draw_call_count_;
    total_quad_count_ += current_quads_;
    current_quads_ = 0;
}

void SpriteBatch::FlushSorted() {
    if ((!glcaps::legacy_mode && !vao_) || !current_shader_) {
        current_quads_ = 0;
        commands_.clear();
        mesh_commands_.clear();
        deferred_mesh_vertices_.clear();
        deferred_mesh_indices_.clear();
        return;
    }
    if (current_quads_ == 0 && mesh_commands_.empty()) {
        return;
    }

    // Build a unified list so soft-skin triangles sort with quads by the same
    // multi-key order: layer -> z -> blend -> texture -> sequence.
    std::vector<SortItem> items;
    items.reserve(commands_.size() + mesh_commands_.size());
    for (size_t i = 0; i < commands_.size(); ++i) {
        const Command &c = commands_[i];
        SortItem it;
        it.kind = SortItem::Kind::Quad;
        it.index = i;
        it.texture_id = c.texture_id;
        it.sequence = c.sequence;
        it.layer = c.layer;
        it.z = c.z;
        it.blend = c.blend;
        it.text_coverage = c.text_coverage;
        items.push_back(it);
    }
    for (size_t i = 0; i < mesh_commands_.size(); ++i) {
        const MeshCommand &c = mesh_commands_[i];
        SortItem it;
        it.kind = SortItem::Kind::Mesh;
        it.index = i;
        it.texture_id = c.texture_id;
        it.sequence = c.sequence;
        it.layer = c.layer;
        it.z = c.z;
        it.blend = c.blend;
        items.push_back(it);
    }
    std::stable_sort(items.begin(), items.end(), [](const SortItem &a, const SortItem &b) {
        if (a.layer != b.layer) return a.layer < b.layer;
        if (a.z != b.z) return a.z < b.z;
        if (a.blend != b.blend)
            return static_cast<std::uint8_t>(a.blend) < static_cast<std::uint8_t>(b.blend);
        if (a.text_coverage != b.text_coverage)
            return static_cast<std::uint8_t>(a.text_coverage) <
                   static_cast<std::uint8_t>(b.text_coverage);
        if (a.texture_id != b.texture_id) return a.texture_id < b.texture_id;
        return a.sequence < b.sequence;
    });

    // Compact referenced quads into sorted_vertices_ in the order they appear
    // inside the unified list (only quad items). Mesh draws interrupt runs.
    size_t packed_quads = 0;
    std::vector<size_t> quad_pack_index(commands_.size(), static_cast<size_t>(-1));
    for (const SortItem &it : items) {
        if (it.kind != SortItem::Kind::Quad) {
            continue;
        }
        const Command &c = commands_[it.index];
        const Vertex2D *src = &vertices_[c.vertex_offset];
        for (int k = 0; k < 4; ++k) {
            sorted_vertices_[packed_quads * 4 + static_cast<size_t>(k)] = src[k];
        }
        quad_pack_index[it.index] = packed_quads;
        ++packed_quads;
    }

    current_shader_->Bind();
    current_shader_->SetMat4("u_view_projection", current_view_projection_);
    ApplyClipUniforms();
    glActiveTexture(GL_TEXTURE0);

    auto upload_quads = [&]() {
        if (packed_quads == 0) {
            return;
        }
        glBindVertexArray(vao_);
        glBindBuffer(GL_ARRAY_BUFFER, vbo_);
        glBufferSubData(GL_ARRAY_BUFFER, 0,
                        static_cast<GLsizeiptr>(packed_quads * 4 * sizeof(Vertex2D)),
                        sorted_vertices_.data());
        if (glcaps::legacy_mode) {
            ConfigureQuadAttribs();
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ibo_);
        }
    };
    upload_quads();
    bool quads_resident = packed_quads > 0;

    ApplyClip();
    size_t run_start_pack = 0;
    size_t run_count = 0;
    std::uint32_t run_texture = 0;
    BlendMode run_blend = BlendMode::Alpha;
    TextCoverageMode run_text_coverage = TextCoverageMode::None;
    bool run_open = false;

    // Mesh draws overwrite the shared VBO; re-upload packed quads whenever a
    // quad run resumes after a mesh.
    bool quads_on_gpu = quads_resident;
    const auto flush_quad_run = [&]() {
        if (!run_open || run_count == 0) {
            run_open = false;
            run_count = 0;
            return;
        }
        ApplyBlend(run_blend);
        glBindTexture(GL_TEXTURE_2D, run_texture);
        current_shader_->SetInt("u_texture", 0);
        ApplyTextCoverageUniform(current_shader_, run_text_coverage, font_contrast_);
        glBindVertexArray(vao_);
        glBindBuffer(GL_ARRAY_BUFFER, vbo_);
        if (!quads_on_gpu && packed_quads > 0) {
            glBufferSubData(GL_ARRAY_BUFFER, 0,
                            static_cast<GLsizeiptr>(packed_quads * 4 * sizeof(Vertex2D)),
                            sorted_vertices_.data());
            quads_on_gpu = true;
        }
        if (glcaps::legacy_mode) {
            ConfigureQuadAttribs();
        }
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ibo_);
        const auto index_offset = reinterpret_cast<const void *>(
            static_cast<std::uintptr_t>(run_start_pack * 6 * sizeof(std::uint32_t)));
        glDrawElements(GL_TRIANGLES, static_cast<GLsizei>(run_count * 6), GL_UNSIGNED_INT,
                       index_offset);
        ++draw_call_count_;
        run_open = false;
        run_count = 0;
    };

    for (const SortItem &it : items) {
        if (it.kind == SortItem::Kind::Quad) {
            const size_t pack = quad_pack_index[it.index];
            if (!run_open) {
                run_open = true;
                run_start_pack = pack;
                run_count = 1;
                run_texture = it.texture_id;
                run_blend = it.blend;
                run_text_coverage = it.text_coverage;
            } else if (it.texture_id == run_texture && it.blend == run_blend &&
                       it.text_coverage == run_text_coverage &&
                       pack == run_start_pack + run_count) {
                ++run_count;
            } else {
                flush_quad_run();
                run_open = true;
                run_start_pack = pack;
                run_count = 1;
                run_texture = it.texture_id;
                run_blend = it.blend;
                run_text_coverage = it.text_coverage;
            }
            continue;
        }
        flush_quad_run();
        const MeshCommand &mc = mesh_commands_[it.index];
        DrawMeshRange(mc.texture_id, mc.blend,
                      deferred_mesh_vertices_.data() + mc.vert_offset, mc.vert_count,
                      deferred_mesh_indices_.data() + mc.index_offset, mc.index_count);
        quads_on_gpu = false;  // DrawMeshRange clobbered the VBO
    }
    flush_quad_run();
    RestoreClip();

    glBindVertexArray(0);
    glBindTexture(GL_TEXTURE_2D, 0);

    total_quad_count_ += packed_quads;
    commands_.clear();
    mesh_commands_.clear();
    deferred_mesh_vertices_.clear();
    deferred_mesh_indices_.clear();
    current_quads_ = 0;
    next_sequence_ = 0;
}

void SpriteBatch::DrawMeshRange(std::uint32_t texture_id, BlendMode blend,
                                const Vertex2D *verts, size_t vert_count,
                                const std::uint32_t *indices, size_t index_count) {
    if (verts == nullptr || indices == nullptr || vert_count == 0 || index_count < 3 ||
        !mesh_ibo_ || !current_shader_) {
        return;
    }
    // Grow the upload scratch if a single deferred mesh exceeds it.
    if (vert_count > max_mesh_verts_ || index_count > max_mesh_indices_) {
        max_mesh_verts_ = std::max(max_mesh_verts_, vert_count);
        max_mesh_indices_ = std::max(max_mesh_indices_, index_count);
        mesh_vertices_.resize(max_mesh_verts_);
        mesh_indices_.resize(max_mesh_indices_);
        // Meshes share the quad VBO: grow GPU vertex storage as well as the
        // CPU scratch and index buffer before uploading an oversized mesh.
        glBindBuffer(GL_ARRAY_BUFFER, vbo_);
        glBufferData(GL_ARRAY_BUFFER,
                     static_cast<GLsizeiptr>(max_mesh_verts_ * sizeof(Vertex2D)),
                     nullptr, GL_DYNAMIC_DRAW);
        glBindBuffer(GL_ARRAY_BUFFER, 0);
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, mesh_ibo_);
        glBufferData(GL_ELEMENT_ARRAY_BUFFER,
                     static_cast<GLsizeiptr>(max_mesh_indices_ * sizeof(std::uint32_t)),
                     nullptr, GL_DYNAMIC_DRAW);
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
    }
    ApplyBlend(blend);
    current_shader_->Bind();
    current_shader_->SetMat4("u_view_projection", current_view_projection_);
    ApplyClipUniforms();
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, texture_id);
    current_shader_->SetInt("u_texture", 0);
    ApplyTextCoverageUniform(current_shader_, TextCoverageMode::None, font_contrast_);

    glBindVertexArray(vao_);
    glBindBuffer(GL_ARRAY_BUFFER, vbo_);
    glBufferSubData(GL_ARRAY_BUFFER, 0,
                    static_cast<GLsizeiptr>(vert_count * sizeof(Vertex2D)), verts);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, mesh_ibo_);
    glBufferSubData(GL_ELEMENT_ARRAY_BUFFER, 0,
                    static_cast<GLsizeiptr>(index_count * sizeof(std::uint32_t)), indices);
    if (glcaps::legacy_mode) {
        ConfigureQuadAttribs();
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, mesh_ibo_);
    }
    glDrawElements(GL_TRIANGLES, static_cast<GLsizei>(index_count), GL_UNSIGNED_INT,
                   nullptr);
    ++draw_call_count_;
}

void SpriteBatch::DrawQuad(const Rect &dst, const Color &color) {
    const std::uint32_t tex_id = Texture2D::White().Id();
    EnsureCapacity(1, tex_id);

    const size_t v_idx = current_quads_ * 4;
    const float l = dst.x;
    const float t = dst.y;
    const float r = dst.x + dst.width;
    const float b = dst.y + dst.height;

    // Top-left
    vertices_[v_idx + 0] = {{l, t}, {0.0f, 0.0f}, color};
    // Top-right
    vertices_[v_idx + 1] = {{r, t}, {1.0f, 0.0f}, color};
    // Bottom-right
    vertices_[v_idx + 2] = {{r, b}, {1.0f, 1.0f}, color};
    // Bottom-left
    vertices_[v_idx + 3] = {{l, b}, {0.0f, 1.0f}, color};

    RecordCommand(tex_id);
    ++current_quads_;
}

void SpriteBatch::DrawSprite(const Texture2D &texture, const Rect &dst, const Color &tint) {
    DrawSprite(texture, {0.0f, 0.0f, static_cast<float>(texture.Width()), static_cast<float>(texture.Height())}, dst, tint);
}

void SpriteBatch::DrawSprite(const Texture2D &texture, const Rect &src, const Rect &dst, const Color &tint) {
    if (!texture.IsValid()) return;
    EnsureCapacity(1, texture.Id());

    const size_t v_idx = current_quads_ * 4;
    const float l = dst.x;
    const float t = dst.y;
    const float r = dst.x + dst.width;
    const float b = dst.y + dst.height;

    const float tw = static_cast<float>(texture.Width());
    const float th = static_cast<float>(texture.Height());
    const float u0 = src.x / tw;
    const float v0 = src.y / th;
    const float u1 = (src.x + src.width) / tw;
    const float v1 = (src.y + src.height) / th;

    vertices_[v_idx + 0] = {{l, t}, {u0, v0}, tint};
    vertices_[v_idx + 1] = {{r, t}, {u1, v0}, tint};
    vertices_[v_idx + 2] = {{r, b}, {u1, v1}, tint};
    vertices_[v_idx + 3] = {{l, b}, {u0, v1}, tint};

    RecordCommand(texture.Id());
    ++current_quads_;
}

void SpriteBatch::DrawSpriteFlipped(const Texture2D &texture, const Rect &src, const Rect &dst,
                                    bool flip_x, bool flip_y, const Color &tint) {
    if (!texture.IsValid()) return;
    EnsureCapacity(1, texture.Id());

    const size_t v_idx = current_quads_ * 4;
    const float l = dst.x;
    const float t = dst.y;
    const float r = dst.x + dst.width;
    const float b = dst.y + dst.height;

    const float tw = static_cast<float>(texture.Width());
    const float th = static_cast<float>(texture.Height());
    float u0 = src.x / tw;
    float v0 = src.y / th;
    float u1 = (src.x + src.width) / tw;
    float v1 = (src.y + src.height) / th;
    // Mirroring only rewrites UVs — geometry stays put, so flipped sprites
    // keep the exact same footprint and batching key.
    if (flip_x) std::swap(u0, u1);
    if (flip_y) std::swap(v0, v1);

    vertices_[v_idx + 0] = {{l, t}, {u0, v0}, tint};
    vertices_[v_idx + 1] = {{r, t}, {u1, v0}, tint};
    vertices_[v_idx + 2] = {{r, b}, {u1, v1}, tint};
    vertices_[v_idx + 3] = {{l, b}, {u0, v1}, tint};

    RecordCommand(texture.Id());
    ++current_quads_;
}

void SpriteBatch::DrawSpriteRotated(const Texture2D &texture, const Rect &src, const Rect &dst,
                                   float angle_rad, const Vec2 &origin, const Color &tint) {
    if (!texture.IsValid()) return;
    EnsureCapacity(1, texture.Id());

    const size_t v_idx = current_quads_ * 4;
    const float cos_a = std::cos(angle_rad);
    const float sin_a = std::sin(angle_rad);

    auto transform = [&](float lx, float ly) -> Vec2 {
        const float ox = lx - origin.x;
        const float oy = ly - origin.y;
        return {
            origin.x + (ox * cos_a - oy * sin_a) + dst.x,
            origin.y + (ox * sin_a + oy * cos_a) + dst.y
        };
    };

    const float tw = static_cast<float>(texture.Width());
    const float th = static_cast<float>(texture.Height());
    const float u0 = src.x / tw;
    const float v0 = src.y / th;
    const float u1 = (src.x + src.width) / tw;
    const float v1 = (src.y + src.height) / th;

    vertices_[v_idx + 0] = {transform(0.0f, 0.0f), {u0, v0}, tint};
    vertices_[v_idx + 1] = {transform(dst.width, 0.0f), {u1, v0}, tint};
    vertices_[v_idx + 2] = {transform(dst.width, dst.height), {u1, v1}, tint};
    vertices_[v_idx + 3] = {transform(0.0f, dst.height), {u0, v1}, tint};

    RecordCommand(texture.Id());
    ++current_quads_;
}

void SpriteBatch::DrawNineSlice(const Texture2D &texture, const Rect &src, const Rect &dst,
                                float corner_x, float corner_y, const Color &tint) {
    // Corners never exceed half the source; output corners shrink to match
    // tiny destination rects instead of drawing inside-out panels.
    const float cx = std::min(corner_x, src.width * 0.5f);
    const float cy = std::min(corner_y, src.height * 0.5f);
    const float out_cx = std::min(cx, dst.width * 0.5f);
    const float out_cy = std::min(cy, dst.height * 0.5f);

    const float mx = src.x + cx;             // inner (stretchable) source x
    const float my = src.y + cy;
    const float mw = src.width - 2.0f * cx;
    const float mh = src.height - 2.0f * cy;

    const float x0 = dst.x;
    const float x1 = dst.x + out_cx;
    const float x2 = dst.x + dst.width - out_cx;
    const float x3 = dst.x + dst.width;
    const float y0 = dst.y;
    const float y1 = dst.y + out_cy;
    const float y2 = dst.y + dst.height - out_cy;
    const float y3 = dst.y + dst.height;

    // Four fixed-size corners.
    DrawSprite(texture, Rect{src.x, src.y, cx, cy}, Rect{x0, y0, out_cx, out_cy}, tint);
    DrawSprite(texture, Rect{mx + mw, src.y, cx, cy}, Rect{x2, y0, x3 - x2, out_cy}, tint);
    DrawSprite(texture, Rect{src.x, my + mh, cx, cy}, Rect{x0, y2, out_cx, y3 - y2}, tint);
    DrawSprite(texture, Rect{mx + mw, my + mh, cx, cy}, Rect{x2, y2, x3 - x2, y3 - y2}, tint);
    // Stretchable edges.
    if (x2 > x1 && mw > 0.0f) {
        DrawSprite(texture, Rect{mx, src.y, mw, cy}, Rect{x1, y0, x2 - x1, out_cy}, tint);
        DrawSprite(texture, Rect{mx, my + mh, mw, cy}, Rect{x1, y2, x2 - x1, y3 - y2}, tint);
    }
    if (y2 > y1 && mh > 0.0f) {
        DrawSprite(texture, Rect{src.x, my, cx, mh}, Rect{x0, y1, out_cx, y2 - y1}, tint);
        DrawSprite(texture, Rect{mx + mw, my, cx, mh}, Rect{x2, y1, x3 - x2, y2 - y1}, tint);
    }
    // Center.
    if (x2 > x1 && y2 > y1 && mw > 0.0f && mh > 0.0f) {
        DrawSprite(texture, Rect{mx, my, mw, mh}, Rect{x1, y1, x2 - x1, y2 - y1}, tint);
    }
}

void SpriteBatch::DrawVertices(const Texture2D &texture, const Vec2 corners[4], const Vec2 uvs[4],
                               const Color &tint) {
    if (!texture.IsValid()) return;
    EnsureCapacity(1, texture.Id());

    const size_t v_idx = current_quads_ * 4;
    for (size_t i = 0; i < 4; ++i) {
        vertices_[v_idx + i] = {corners[i], uvs[i], tint};
    }

    RecordCommand(texture.Id());
    ++current_quads_;
}

void SpriteBatch::DrawTextVertices(const Texture2D &texture, const Vec2 corners[4],
                                   const Vec2 uvs[4], const Color &tint) {
    const TextCoverageMode prev = current_text_coverage_;
    current_text_coverage_ = DefaultTextCoverageMode();
    DrawVertices(texture, corners, uvs, tint);
    current_text_coverage_ = prev;
}

void SpriteBatch::EnsureMeshCapacity(size_t verts_to_add, size_t indices_to_add,
                                     std::uint32_t texture_id) {
    if (current_quads_ > 0) {
        // Topology switch out of quads.
        if (sorted_) {
            FlushSorted();
        } else {
            FlushImmediate();
        }
    }
    if (current_mesh_indices_ > 0 &&
        (mesh_texture_id_ != texture_id || mesh_blend_ != current_blend_)) {
        FlushMesh();
    }
    if (current_mesh_verts_ + verts_to_add > max_mesh_verts_ ||
        current_mesh_indices_ + indices_to_add > max_mesh_indices_) {
        FlushMesh();
    }
    // A single mesh larger than the buffer: grow once (rare soft-skin sheets).
    if (verts_to_add > max_mesh_verts_ || indices_to_add > max_mesh_indices_) {
        max_mesh_verts_ = std::max(max_mesh_verts_, verts_to_add);
        max_mesh_indices_ = std::max(max_mesh_indices_, indices_to_add);
        mesh_vertices_.resize(max_mesh_verts_);
        mesh_indices_.resize(max_mesh_indices_);
        // Meshes share the quad VBO: grow GPU vertex storage as well as the
        // CPU scratch and index buffer before uploading an oversized mesh.
        glBindBuffer(GL_ARRAY_BUFFER, vbo_);
        glBufferData(GL_ARRAY_BUFFER,
                     static_cast<GLsizeiptr>(max_mesh_verts_ * sizeof(Vertex2D)),
                     nullptr, GL_DYNAMIC_DRAW);
        glBindBuffer(GL_ARRAY_BUFFER, 0);
        if (mesh_ibo_) {
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, mesh_ibo_);
            glBufferData(GL_ELEMENT_ARRAY_BUFFER,
                         static_cast<GLsizeiptr>(max_mesh_indices_ * sizeof(std::uint32_t)),
                         nullptr, GL_DYNAMIC_DRAW);
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
        }
    }
    mesh_texture_id_ = texture_id;
    mesh_blend_ = current_blend_;
}

void SpriteBatch::FlushMesh() {
    if (current_mesh_indices_ == 0 || (!glcaps::legacy_mode && !vao_) ||
        !current_shader_ || !mesh_ibo_) {
        current_mesh_verts_ = 0;
        current_mesh_indices_ = 0;
        return;
    }

    ApplyBlend(mesh_blend_);
    current_shader_->Bind();
    current_shader_->SetMat4("u_view_projection", current_view_projection_);
    ApplyClipUniforms();

    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, mesh_texture_id_);
    current_shader_->SetInt("u_texture", 0);
    ApplyTextCoverageUniform(current_shader_, TextCoverageMode::None, font_contrast_);

    glBindVertexArray(vao_);
    glBindBuffer(GL_ARRAY_BUFFER, vbo_);
    glBufferSubData(GL_ARRAY_BUFFER, 0,
                    static_cast<GLsizeiptr>(current_mesh_verts_ * sizeof(Vertex2D)),
                    mesh_vertices_.data());
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, mesh_ibo_);
    glBufferSubData(GL_ELEMENT_ARRAY_BUFFER, 0,
                    static_cast<GLsizeiptr>(current_mesh_indices_ * sizeof(std::uint32_t)),
                    mesh_indices_.data());
    if (glcaps::legacy_mode) {
        ConfigureQuadAttribs();
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, mesh_ibo_);
    }

    ApplyClip();
    glDrawElements(GL_TRIANGLES, static_cast<GLsizei>(current_mesh_indices_),
                   GL_UNSIGNED_INT, nullptr);
    RestoreClip();

    glBindVertexArray(0);
    glBindTexture(GL_TEXTURE_2D, 0);

    ++draw_call_count_;
    current_mesh_verts_ = 0;
    current_mesh_indices_ = 0;
}

void SpriteBatch::DrawTriangles(const Texture2D &texture, const Vertex2D *verts,
                                size_t vert_count, const std::uint16_t *indices,
                                size_t index_count) {
    if (!texture.IsValid() || verts == nullptr || indices == nullptr ||
        vert_count == 0 || index_count < 3 || (index_count % 3) != 0) {
        return;
    }
    // Validate indices against vert_count so a bad mesh cannot overrun the VBO.
    for (size_t i = 0; i < index_count; ++i) {
        if (static_cast<size_t>(indices[i]) >= vert_count) {
            return;
        }
    }
    // Fallback: if the dynamic mesh IBO never initialised, expand each triangle
    // into a degenerate quad through the legacy static-IBO path (GL2-safe).
    // Those quads already participate in sorted mode via RecordCommand.
    if (!mesh_ibo_) {
        for (size_t t = 0; t + 2 < index_count; t += 3) {
            const Vertex2D &a = verts[indices[t]];
            const Vertex2D &b = verts[indices[t + 1]];
            const Vertex2D &c = verts[indices[t + 2]];
            const Vec2 corners[4] = {a.position, b.position, c.position, c.position};
            const Vec2 uvs[4] = {a.uv, b.uv, c.uv, c.uv};
            DrawVertices(texture, corners, uvs, a.color);
        }
        return;
    }
    // Sorted mode: defer the mesh so FlushSorted can interleave it with quads
    // by (layer, z, blend, texture, sequence). Do not flush pending quads.
    if (sorted_) {
        MeshCommand cmd;
        cmd.texture_id = texture.Id();
        cmd.sequence = next_sequence_++;
        cmd.vert_offset = deferred_mesh_vertices_.size();
        cmd.vert_count = vert_count;
        cmd.index_offset = deferred_mesh_indices_.size();
        cmd.index_count = index_count;
        cmd.layer = current_layer_;
        cmd.z = current_z_;
        cmd.blend = current_blend_;
        const auto base = static_cast<std::uint32_t>(cmd.vert_offset);
        deferred_mesh_vertices_.insert(deferred_mesh_vertices_.end(), verts,
                                       verts + vert_count);
        deferred_mesh_indices_.reserve(deferred_mesh_indices_.size() + index_count);
        for (size_t i = 0; i < index_count; ++i) {
            deferred_mesh_indices_.push_back(base + indices[i]);
        }
        mesh_commands_.push_back(cmd);
        return;
    }
    EnsureMeshCapacity(vert_count, index_count, texture.Id());
    const auto base = static_cast<std::uint32_t>(current_mesh_verts_);
    for (size_t i = 0; i < vert_count; ++i) {
        mesh_vertices_[current_mesh_verts_ + i] = verts[i];
    }
    for (size_t i = 0; i < index_count; ++i) {
        mesh_indices_[current_mesh_indices_ + i] = base + indices[i];
    }
    current_mesh_verts_ += vert_count;
    current_mesh_indices_ += index_count;
}

void SpriteBatch::DrawLine(const Vec2 &a, const Vec2 &b, const Color &color) {
    if (current_lines_ >= max_lines_) {
        FlushLines();
    }
    const size_t idx = current_lines_ * 2;
    line_vertices_[idx + 0] = {a, color};
    line_vertices_[idx + 1] = {b, color};
    ++current_lines_;
}

void SpriteBatch::DrawRectOutline(const Rect &rect, const Color &color) {
    const Vec2 tl{rect.x, rect.y};
    const Vec2 tr{rect.x + rect.width, rect.y};
    const Vec2 br{rect.x + rect.width, rect.y + rect.height};
    const Vec2 bl{rect.x, rect.y + rect.height};
    DrawLine(tl, tr, color);
    DrawLine(tr, br, color);
    DrawLine(br, bl, color);
    DrawLine(bl, tl, color);
}

void SpriteBatch::DrawCircleOutline(const Vec2 &center, float radius, int segments,
                                    const Color &color) {
    if (segments < 3) {
        segments = 3;
    }
    Vec2 prev{center.x + radius, center.y};
    for (int i = 1; i <= segments; ++i) {
        const float angle = 6.2831853f * static_cast<float>(i) / static_cast<float>(segments);
        const Vec2 cur{center.x + std::cos(angle) * radius,
                       center.y + std::sin(angle) * radius};
        DrawLine(prev, cur, color);
        prev = cur;
    }
}

void SpriteBatch::DrawFrame(const Rect &dst, const Color &color, float thickness) {
    if (thickness <= 0.0f || dst.width <= 0.0f || dst.height <= 0.0f) {
        return;
    }
    DrawQuad(Rect{dst.x, dst.y, dst.width, thickness}, color);
    DrawQuad(Rect{dst.x, dst.y + dst.height - thickness, dst.width, thickness}, color);
    DrawQuad(Rect{dst.x, dst.y, thickness, dst.height}, color);
    DrawQuad(Rect{dst.x + dst.width - thickness, dst.y, thickness, dst.height}, color);
}

void SpriteBatch::DrawGradientV(const Rect &dst, const Color &top, const Color &bottom, int steps) {
    if (steps <= 0 || dst.width <= 0.0f || dst.height <= 0.0f) {
        return;
    }
    for (int i = 0; i < steps; ++i) {
        const float t = (static_cast<float>(i) + 0.5f) / static_cast<float>(steps);
        const Color mid{
            top.r + (bottom.r - top.r) * t,
            top.g + (bottom.g - top.g) * t,
            top.b + (bottom.b - top.b) * t,
            top.a + (bottom.a - top.a) * t,
        };
        const float y0 = std::round(dst.y + dst.height * static_cast<float>(i) / static_cast<float>(steps));
        const float y1 = std::round(dst.y + dst.height * static_cast<float>(i + 1) / static_cast<float>(steps));
        if (y1 > y0) {
            DrawQuad(Rect{dst.x, y0, dst.width, y1 - y0}, mid);
        }
    }
}

void SpriteBatch::DrawGradientQuad(const Rect &dst, const Color &tl, const Color &tr, const Color &br,
                                   const Color &bl) {
    const std::uint32_t tex_id = Texture2D::White().Id();
    EnsureCapacity(1, tex_id);

    const size_t v_idx = current_quads_ * 4;
    const float l = dst.x;
    const float t = dst.y;
    const float r = dst.x + dst.width;
    const float b = dst.y + dst.height;

    vertices_[v_idx + 0] = {{l, t}, {0.0f, 0.0f}, tl};
    vertices_[v_idx + 1] = {{r, t}, {1.0f, 0.0f}, tr};
    vertices_[v_idx + 2] = {{r, b}, {1.0f, 1.0f}, br};
    vertices_[v_idx + 3] = {{l, b}, {0.0f, 1.0f}, bl};

    RecordCommand(tex_id);
    ++current_quads_;
}

namespace {
std::vector<Vec2> BuildBatchRoundedContour(const Rect &r, float radius) {
    constexpr float kPiOver2 = 1.57079632679f;
    const float max_r = std::min(r.width, r.height) * 0.5f;
    const float rad = std::clamp(radius, 0.0f, std::max(0.0f, max_r));
    constexpr int kSegs = 6;
    std::vector<Vec2> pts;
    pts.reserve(4 * (kSegs + 1));
    const float cxs[4] = {r.x + r.width - rad, r.x + r.width - rad, r.x + rad, r.x + rad};
    const float cys[4] = {r.y + rad, r.y + r.height - rad, r.y + r.height - rad, r.y + rad};
    const float a0s[4] = {-kPiOver2, 0.0f, kPiOver2, 2.0f * kPiOver2};
    for (int corner = 0; corner < 4; ++corner) {
        for (int s = 0; s <= kSegs; ++s) {
            const float a = a0s[corner] + kPiOver2 * (static_cast<float>(s) / kSegs);
            pts.push_back({cxs[corner] + std::cos(a) * rad, cys[corner] + std::sin(a) * rad});
        }
    }
    return pts;
}

Color LerpBatchColor(const Color &a, const Color &b, float t) {
    const float u = std::clamp(t, 0.0f, 1.0f);
    return {
        a.r + (b.r - a.r) * u,
        a.g + (b.g - a.g) * u,
        a.b + (b.b - a.b) * u,
        a.a + (b.a - a.a) * u,
    };
}
} // namespace

void SpriteBatch::DrawRoundedQuad(const Rect &dst, float radius, const Color &color) {
    if (dst.width <= 0.0f || dst.height <= 0.0f || color.a <= 0.0f) {
        return;
    }
    if (radius <= 0.5f) {
        DrawQuad(dst, color);
        return;
    }
    const auto contour = BuildBatchRoundedContour(dst, radius);
    const size_t n = contour.size();
    std::vector<Vertex2D> verts(n + 1);
    verts[0] = {{dst.x + dst.width * 0.5f, dst.y + dst.height * 0.5f}, {0.5f, 0.5f}, color};
    for (size_t i = 0; i < n; ++i) {
        verts[i + 1] = {contour[i], {0.5f, 0.5f}, color};
    }
    std::vector<std::uint16_t> indices;
    indices.reserve(n * 3);
    for (size_t i = 0; i < n; ++i) {
        indices.push_back(0);
        indices.push_back(static_cast<std::uint16_t>(i + 1));
        indices.push_back(static_cast<std::uint16_t>((i + 1) % n + 1));
    }
    DrawTriangles(Texture2D::White(), verts.data(), verts.size(), indices.data(), indices.size());
}

void SpriteBatch::DrawRoundedGradientQuad(const Rect &dst, float radius, const Color &start_col,
                                          const Color &end_col, bool horizontal) {
    if (dst.width <= 0.0f || dst.height <= 0.0f || (start_col.a <= 0.0f && end_col.a <= 0.0f)) {
        return;
    }
    if (radius <= 0.5f) {
        if (horizontal) {
            DrawGradientQuad(dst, start_col, end_col, end_col, start_col);
        } else {
            DrawGradientQuad(dst, start_col, start_col, end_col, end_col);
        }
        return;
    }
    const auto contour = BuildBatchRoundedContour(dst, radius);
    const size_t n = contour.size();
    std::vector<Vertex2D> verts(n + 1);
    const Color mid = LerpBatchColor(start_col, end_col, 0.5f);
    verts[0] = {{dst.x + dst.width * 0.5f, dst.y + dst.height * 0.5f}, {0.5f, 0.5f}, mid};
    for (size_t i = 0; i < n; ++i) {
        const float t = horizontal
                            ? (dst.width > 0.0f ? (contour[i].x - dst.x) / dst.width : 0.0f)
                            : (dst.height > 0.0f ? (contour[i].y - dst.y) / dst.height : 0.0f);
        verts[i + 1] = {contour[i], {0.5f, 0.5f}, LerpBatchColor(start_col, end_col, t)};
    }
    std::vector<std::uint16_t> indices;
    indices.reserve(n * 3);
    for (size_t i = 0; i < n; ++i) {
        indices.push_back(0);
        indices.push_back(static_cast<std::uint16_t>(i + 1));
        indices.push_back(static_cast<std::uint16_t>((i + 1) % n + 1));
    }
    DrawTriangles(Texture2D::White(), verts.data(), verts.size(), indices.data(), indices.size());
}

void SpriteBatch::DrawRoundedFrame(const Rect &dst, float radius, float thickness, const Color &color) {
    if (dst.width <= 0.0f || dst.height <= 0.0f || thickness <= 0.0f || color.a <= 0.0f) {
        return;
    }
    if (radius <= 0.5f) {
        DrawFrame(dst, color, thickness);
        return;
    }
    const float t = std::min({thickness, dst.width * 0.45f, dst.height * 0.45f});
    const Rect inner_r{dst.x + t, dst.y + t, std::max(0.0f, dst.width - 2.0f * t),
                       std::max(0.0f, dst.height - 2.0f * t)};
    const auto outer = BuildBatchRoundedContour(dst, radius);
    const auto inner = BuildBatchRoundedContour(inner_r, std::max(0.0f, radius - t));
    const size_t n = std::min(outer.size(), inner.size());
    std::vector<Vertex2D> verts(n * 2);
    for (size_t i = 0; i < n; ++i) {
        verts[i * 2] = {outer[i], {0.5f, 0.5f}, color};
        verts[i * 2 + 1] = {inner[i], {0.5f, 0.5f}, color};
    }
    std::vector<std::uint16_t> indices;
    indices.reserve(n * 6);
    for (size_t i = 0; i < n; ++i) {
        const std::uint16_t o0 = static_cast<std::uint16_t>(i * 2);
        const std::uint16_t i0 = static_cast<std::uint16_t>(i * 2 + 1);
        const std::uint16_t o1 = static_cast<std::uint16_t>(((i + 1) % n) * 2);
        const std::uint16_t i1 = static_cast<std::uint16_t>(((i + 1) % n) * 2 + 1);
        indices.push_back(o0);
        indices.push_back(o1);
        indices.push_back(i0);
        indices.push_back(o1);
        indices.push_back(i1);
        indices.push_back(i0);
    }
    DrawTriangles(Texture2D::White(), verts.data(), verts.size(), indices.data(), indices.size());
}

void SpriteBatch::DrawDropShadow(const Rect &dst, float radius, float off_y, float spread, float alpha) {
    if (dst.width <= 0.0f || dst.height <= 0.0f || alpha <= 0.0f) {
        return;
    }
    constexpr int layers = 3;
    for (int l = layers; l >= 1; --l) {
        const float frac = static_cast<float>(l) / static_cast<float>(layers);
        const float ex = spread * frac;
        const Rect sr{dst.x - ex, dst.y + off_y - ex * 0.5f, dst.width + 2.0f * ex, dst.height + 2.0f * ex};
        const Color c{0.0f, 0.0f, 0.0f, alpha * (1.0f - frac * 0.65f) / static_cast<float>(layers)};
        DrawRoundedQuad(sr, radius + ex * 0.5f, c);
    }
}

void SpriteBatch::DrawCircleFilled(const Vec2 &center, float radius, int segments, const Color &color) {
    if (radius <= 0.0f || color.a <= 0.0f) {
        return;
    }
    if (segments < 6) {
        segments = 6;
    }
    std::vector<Vertex2D> verts(static_cast<size_t>(segments) + 1);
    verts[0] = {center, {0.5f, 0.5f}, color};
    for (int i = 0; i < segments; ++i) {
        const float ang = 6.2831853f * static_cast<float>(i) / static_cast<float>(segments);
        verts[static_cast<size_t>(i) + 1] = {
            {center.x + std::cos(ang) * radius, center.y + std::sin(ang) * radius},
            {0.5f, 0.5f},
            color};
    }
    std::vector<std::uint16_t> indices;
    indices.reserve(static_cast<size_t>(segments) * 3);
    for (int i = 0; i < segments; ++i) {
        indices.push_back(0);
        indices.push_back(static_cast<std::uint16_t>(i + 1));
        indices.push_back(static_cast<std::uint16_t>((i + 1) % segments + 1));
    }
    DrawTriangles(Texture2D::White(), verts.data(), verts.size(), indices.data(), indices.size());
}

void SpriteBatch::DrawLineThick(const Vec2 &a, const Vec2 &b, float thickness, const Color &color) {
    if (thickness <= 0.0f || color.a <= 0.0f) {
        return;
    }
    const float dx = b.x - a.x;
    const float dy = b.y - a.y;
    const float len = std::hypot(dx, dy);
    if (len < 1e-4f) {
        return;
    }
    const float hw = thickness * 0.5f;
    const float nx = (-dy / len) * hw;
    const float ny = (dx / len) * hw;
    const Vertex2D verts[4] = {
        {{a.x + nx, a.y + ny}, {0.0f, 0.0f}, color},
        {{b.x + nx, b.y + ny}, {1.0f, 0.0f}, color},
        {{b.x - nx, b.y - ny}, {1.0f, 1.0f}, color},
        {{a.x - nx, a.y - ny}, {0.0f, 1.0f}, color},
    };
    const std::uint16_t indices[6] = {0, 1, 2, 0, 2, 3};
    DrawTriangles(Texture2D::White(), verts, 4, indices, 6);
}

void SpriteBatch::DrawBezierTapered(const Vec2 &p0, const Vec2 &c0, const Vec2 &c1, const Vec2 &p1,
                                    float w0, float w1, const Color &color) {
    const float chord = std::hypot(c0.x - p0.x, c0.y - p0.y) +
                        std::hypot(c1.x - c0.x, c1.y - c0.y) +
                        std::hypot(p1.x - c1.x, p1.y - c1.y);
    const float step_px = std::max(1.2f, std::min(w0, w1) * 0.42f);
    const int k_steps = std::clamp(static_cast<int>(std::ceil(chord / step_px)), 32, 180);
    for (int i = 0; i <= k_steps; ++i) {
        const float t = static_cast<float>(i) / static_cast<float>(k_steps);
        const float mt = 1.0f - t;
        const float mt2 = mt * mt;
        const float t2 = t * t;
        const float px = mt2 * mt * p0.x + 3.0f * mt2 * t * c0.x + 3.0f * mt * t2 * c1.x + t2 * t * p1.x;
        const float py = mt2 * mt * p0.y + 3.0f * mt2 * t * c0.y + 3.0f * mt * t2 * c1.y + t2 * t * p1.y;
        const float w = w0 * mt + w1 * t;
        DrawQuad(Rect{px - w * 0.5f, py - w * 0.5f, w, w}, color);
    }
}

void SpriteBatch::FlushLines() {
    if (current_lines_ == 0 ||
        (!glcaps::legacy_mode && !line_vao_) || !current_shader_) {
        current_lines_ = 0;
        return;
    }

    ApplyBlend(current_blend_);
    current_shader_->Bind();
    current_shader_->SetMat4("u_view_projection", current_view_projection_);
    ApplyClipUniforms();

    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, Texture2D::White().Id());
    current_shader_->SetInt("u_texture", 0);
    ApplyTextCoverageUniform(current_shader_, TextCoverageMode::None, font_contrast_);

    glBindVertexArray(line_vao_);
    glBindBuffer(GL_ARRAY_BUFFER, line_vbo_);
    glBufferSubData(GL_ARRAY_BUFFER, 0,
                    static_cast<GLsizeiptr>(current_lines_ * 2 * sizeof(LineVertex)),
                    line_vertices_.data());
    if (glcaps::legacy_mode) {
        ConfigureLineAttribs();
    }
    ApplyClip();
    glDrawArrays(GL_LINES, 0, static_cast<GLsizei>(current_lines_ * 2));
    if (clip_active_) {
        RestoreClip();
    }
    glBindVertexArray(0);

    ++draw_call_count_;
    current_lines_ = 0;
}


Vec2 SpriteStackLayerOffset(int index, float spacing, float tilt_rad) {
    if (index <= 0) {
        return {0.0f, 0.0f};
    }
    const float lift = static_cast<float>(index) * spacing * std::sin(tilt_rad);
    return {0.0f, -lift};
}

namespace {
constexpr int kMaxSpriteStackLayers = 256;

void DrawOneStackLayer(SpriteBatch &batch, const Texture2D &texture, const Rect &src,
                       const SpriteStackParams &p, int index) {
    if (!texture.IsValid() || src.width <= 0.0f || src.height <= 0.0f) {
        return;
    }
    const float dw = p.width > 0.0f ? p.width : src.width;
    const float dh = p.height > 0.0f ? p.height : src.height;
    const float scale = dw / src.width;
    const Vec2 off = SpriteStackLayerOffset(index, p.spacing * scale, p.tilt_rad);
    const Vec2 origin{dw * 0.5f, dh * 0.5f};
    const Rect dst{p.position.x - origin.x + off.x, p.position.y - origin.y + off.y, dw, dh};
    batch.DrawSpriteRotated(texture, src, dst, p.yaw_rad, origin, p.tint);
}
} // namespace

void SpriteBatch::DrawSpriteStack(const Texture2D &atlas, const Rect *srcs, int count,
                                  const SpriteStackParams &params) {
    if (!atlas.IsValid() || srcs == nullptr || count <= 0 || params.tint.a <= 0.0f) {
        return;
    }
    const int n = count < kMaxSpriteStackLayers ? count : kMaxSpriteStackLayers;
    for (int i = 0; i < n; ++i) {
        DrawOneStackLayer(*this, atlas, srcs[i], params, i);
    }
}

void SpriteBatch::DrawSpriteStack(const Texture2D *const *slices, int count,
                                  const SpriteStackParams &params) {
    if (slices == nullptr || count <= 0 || params.tint.a <= 0.0f) {
        return;
    }
    const int n = count < kMaxSpriteStackLayers ? count : kMaxSpriteStackLayers;
    for (int i = 0; i < n; ++i) {
        const Texture2D *tex = slices[i];
        if (tex == nullptr) {
            continue;
        }
        const Rect src{0.0f, 0.0f, static_cast<float>(tex->Width()),
                       static_cast<float>(tex->Height())};
        DrawOneStackLayer(*this, *tex, src, params, i);
    }
}

} // namespace fake2d
