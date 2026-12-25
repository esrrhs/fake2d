#include "fake2d/animation.h"

#include <algorithm>
#include <cmath>

namespace fake2d {

namespace {

float FrameDuration(const AnimFrame &frame, float fps) {
    return frame.duration > 0.0f ? frame.duration : (1.0f / fps);
}

float ClipTotalDuration(const std::array<AnimFrame, AnimationSystem::kMaxFrames> &frames,
                        std::size_t count, float fps) {
    float total = 0.0f;
    for (std::size_t i = 0; i < count; ++i) {
        total += FrameDuration(frames[i], fps);
    }
    return total;
}

std::size_t ResolveFrameIndex(const std::array<AnimFrame, AnimationSystem::kMaxFrames> &frames,
                              std::size_t count, float fps, float time) {
    if (count == 0) {
        return 0;
    }
    float acc = 0.0f;
    for (std::size_t i = 0; i < count; ++i) {
        acc += FrameDuration(frames[i], fps);
        if (time < acc) {
            return i;
        }
    }
    return count - 1;
}

}  // namespace

int AnimationSystem::Create() {
    for (std::size_t i = 0; i < animations_.size(); ++i) {
        if (!animations_[i].used) {
            animations_[i] = Animation{};
            animations_[i].used = true;
            return static_cast<int>(i) + 1;
        }
    }
    return 0;
}

void AnimationSystem::Destroy(int id) {
    if (Animation *a = Get(id)) {
        a->used = false;
    }
}

AnimationSystem::Animation *AnimationSystem::Get(int id) {
    if (id <= 0 || id > static_cast<int>(kMaxAnimations) ||
        !animations_[id - 1].used) {
        return nullptr;
    }
    return &animations_[id - 1];
}

const AnimationSystem::Animation *AnimationSystem::Get(int id) const {
    if (id <= 0 || id > static_cast<int>(kMaxAnimations) ||
        !animations_[id - 1].used) {
        return nullptr;
    }
    return &animations_[id - 1];
}

void AnimationSystem::AddFrame(int id, TextureHandle texture, const Rect &src,
                               float duration_seconds) {
    Animation *a = Get(id);
    if (a == nullptr || a->frame_count >= kMaxFrames) {
        return;
    }
    const float dur = duration_seconds > 0.0f ? duration_seconds : 0.0f;
    a->frames[a->frame_count++] = AnimFrame{texture, src, dur};
}

void AnimationSystem::ClearFrames(int id) {
    if (Animation *a = Get(id)) {
        a->frame_count = 0;
        a->time = 0.0f;
        a->finished = false;
        a->reverse = false;
    }
}

void AnimationSystem::SetFps(int id, float fps) {
    if (Animation *a = Get(id)) {
        a->fps = fps > 0.0f ? fps : 1.0f;
    }
}

void AnimationSystem::SetLoop(int id, bool loop) {
    SetPlaybackMode(id, loop ? PlaybackMode::Loop : PlaybackMode::Once);
}

void AnimationSystem::SetPlaybackMode(int id, PlaybackMode mode) {
    if (Animation *a = Get(id)) {
        a->mode = mode;
        a->reverse = false;
    }
}

PlaybackMode AnimationSystem::GetPlaybackMode(int id) const {
    const Animation *a = Get(id);
    return a != nullptr ? a->mode : PlaybackMode::Loop;
}

void AnimationSystem::SetSpeed(int id, float speed) {
    if (Animation *a = Get(id)) {
        a->speed = speed >= 0.0f ? speed : 0.0f;
    }
}

float AnimationSystem::Speed(int id) const {
    const Animation *a = Get(id);
    return a != nullptr ? a->speed : 0.0f;
}

void AnimationSystem::Play(int id) {
    if (Animation *a = Get(id)) {
        a->playing = true;
        a->finished = false;
        a->reverse = false;
        a->time = 0.0f;
    }
}

void AnimationSystem::Stop(int id) {
    if (Animation *a = Get(id)) {
        a->playing = false;
        a->reverse = false;
        a->time = 0.0f;
    }
}

void AnimationSystem::Pause(int id) {
    if (Animation *a = Get(id)) {
        a->playing = false;
    }
}

void AnimationSystem::Resume(int id) {
    if (Animation *a = Get(id)) {
        if (a->frame_count > 0) {
            a->playing = true;
            a->finished = false;
        }
    }
}

bool AnimationSystem::IsPlaying(int id) const {
    const Animation *a = Get(id);
    return a != nullptr && a->playing;
}

bool AnimationSystem::Finished(int id) const {
    const Animation *a = Get(id);
    return a != nullptr && a->finished;
}

void AnimationSystem::SetFrameIndex(int id, int index) {
    Animation *a = Get(id);
    if (a == nullptr || a->frame_count == 0 || index < 0) {
        return;
    }
    const auto clipped = static_cast<std::size_t>(
        std::min(index, static_cast<int>(a->frame_count) - 1));
    float acc = 0.0f;
    for (std::size_t i = 0; i < clipped; ++i) {
        acc += FrameDuration(a->frames[i], a->fps);
    }
    a->time = acc;
}

int AnimationSystem::FrameIndex(int id) const {
    const Animation *a = Get(id);
    if (a == nullptr || a->frame_count == 0) {
        return -1;
    }
    return static_cast<int>(
        ResolveFrameIndex(a->frames, a->frame_count, a->fps, a->time));
}

void AnimationSystem::Update(float dt) {
    if (dt <= 0.0f) {
        return;
    }
    for (Animation &a : animations_) {
        if (!a.used || !a.playing || a.frame_count == 0 || a.speed <= 0.0f) {
            continue;
        }
        const float step = dt * a.speed;
        const float total = ClipTotalDuration(a.frames, a.frame_count, a.fps);
        if (total <= 0.0f) {
            continue;
        }
        if (a.mode == PlaybackMode::PingPong && a.frame_count > 1) {
            const float last_dur = FrameDuration(a.frames[a.frame_count - 1], a.fps);
            const float max_t = std::max(0.0f, total - last_dur * 0.5f);
            a.time += a.reverse ? -step : step;
            if (a.time >= max_t) {
                a.time = std::max(0.0f, 2.0f * max_t - a.time);
                a.reverse = true;
            } else if (a.time < 0.0f) {
                a.time = std::min(max_t, -a.time);
                a.reverse = false;
            }
            continue;
        }
        a.time += step;
        if (a.time >= total) {
            if (a.mode == PlaybackMode::Loop) {
                a.time = std::fmod(a.time, total);
            } else {
                const float last_dur =
                    FrameDuration(a.frames[a.frame_count - 1], a.fps);
                a.time = std::max(0.0f, total - last_dur);
                a.playing = false;
                a.finished = true;
            }
        }
    }
}

bool AnimationSystem::CurrentFrame(int id, const ResourceManager &resources,
                                   const Texture2D *&out_texture, Rect &out_src) const {
    const Animation *a = Get(id);
    if (a == nullptr || a->frame_count == 0) {
        return false;
    }
    const std::size_t index =
        ResolveFrameIndex(a->frames, a->frame_count, a->fps, a->time);
    const AnimFrame &frame = a->frames[index];
    const Texture2D *texture = resources.GetTexture(frame.texture);
    if (texture == nullptr || !texture->IsValid()) {
        return false;
    }
    out_texture = texture;
    out_src = frame.src;
    return true;
}

void AnimationSystem::Draw(int id, const ResourceManager &resources, SpriteBatch &batch,
                           const Rect &dst, const Color &tint) const {
    const Texture2D *texture = nullptr;
    Rect src;
    if (CurrentFrame(id, resources, texture, src)) {
        batch.DrawSprite(*texture, src, dst, tint);
    }
}

void AnimationSystem::DrawFlipped(int id, const ResourceManager &resources,
                                  SpriteBatch &batch, const Rect &dst,
                                  bool flip_x, bool flip_y, const Color &tint) const {
    const Texture2D *texture = nullptr;
    Rect src;
    if (CurrentFrame(id, resources, texture, src)) {
        batch.DrawSpriteFlipped(*texture, src, dst, flip_x, flip_y, tint);
    }
}

void AnimationSystem::DrawTransformed(int id, const ResourceManager &resources,
                                      SpriteBatch &batch, const Rect &dst,
                                      float rotation_rad, const Vec2 &pivot,
                                      bool flip_x, bool flip_y,
                                      const Color &tint) const {
    const Texture2D *texture = nullptr;
    Rect src;
    if (!CurrentFrame(id, resources, texture, src)) {
        return;
    }
    if (flip_x) {
        src.x += src.width;
        src.width = -src.width;
    }
    if (flip_y) {
        src.y += src.height;
        src.height = -src.height;
    }
    batch.DrawSpriteRotated(*texture, src, dst, rotation_rad, pivot, tint);
}

void AnimationSystem::Clear() {
    animations_ = {};
}

std::size_t AnimationSystem::AnimationCount() const {
    std::size_t count = 0;
    for (const Animation &a : animations_) {
        count += a.used ? 1u : 0u;
    }
    return count;
}

} // namespace fake2d
