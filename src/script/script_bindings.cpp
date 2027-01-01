#include "script_bindings.h"

#include "fake2d/animation.h"
#include "fake2d/app_paths.h"
#include "fake2d/audio.h"
#include "fake2d/demos.h"
#include "fake2d/ease.h"
#include "fake2d/engine.h"
#include "fake2d/i18n.h"
#include "fake2d/log.h"
#include "fake2d/mod.h"
#include "fake2d/particle.h"
#include "fake2d/physics.h"
#include "fake2d/renderer.h"
#include "fake2d/steam.h"
#include "fake2d/tilemap.h"
#include "fake2d/ui.h"
#include "fake2d/web_bridge.h"

#include <cstdint>
#include <cmath>
#include <functional>
#include <vector>
#include <string_view>

#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#endif

namespace fake2d {

namespace {

TextureHandle ResolveTexture(std::int64_t handle) {
    return handle > 0 ? static_cast<TextureHandle>(static_cast<std::uint64_t>(handle)) : kInvalidTextureHandle;
}

BodyId ResolveBody(std::int64_t handle) {
    return static_cast<BodyId>(static_cast<std::uint64_t>(handle));
}

JointId ResolveJoint(std::int64_t handle) {
    return static_cast<JointId>(static_cast<std::uint64_t>(handle));
}

/// First UTF-8 codepoint of `text` (0 for an empty/invalid sequence).
char32_t FirstCodepoint(std::string_view text) {
    if (text.empty()) {
        return 0;
    }
    const auto first = static_cast<unsigned char>(text[0]);
    if (first < 0x80) {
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
        return 0xFFFD;
    }
    if (text.size() <= static_cast<std::size_t>(extra)) {
        return 0xFFFD;
    }
    for (int k = 1; k <= extra; ++k) {
        const auto next = static_cast<unsigned char>(text[static_cast<std::size_t>(k)]);
        if ((next & 0xC0) != 0x80) {
            return 0xFFFD;
        }
        cp = (cp << 6) | (next & 0x3F);
    }
    return cp;
}

/// World point -> body-local point (inverse of the body transform).
Vec2 WorldToLocalPoint(const BodyConfig &cfg, const Vec2 &world) {
    const float dx = world.x - cfg.position.x;
    const float dy = world.y - cfg.position.y;
    const float c = std::cos(cfg.rotation);
    const float s = std::sin(cfg.rotation);
    return {dx * c + dy * s, -dx * s + dy * c};
}

void RegisterPhysicsApi(fakelua::State *state, Engine *engine) {
    auto create_body = [engine](double x, double y, double hw, double hh, double radius) -> std::int64_t {
        BodyConfig cfg;
        cfg.position = {static_cast<float>(x), static_cast<float>(y)};
        cfg.half_extents = {static_cast<float>(hw), static_cast<float>(hh)};
        cfg.radius = static_cast<float>(radius);
        const BodyId id = engine->GetPhysics().CreateBody(cfg);
        return static_cast<std::int64_t>(static_cast<std::uint64_t>(id));
    };

    fakelua::RegisterNativeFunction(
        state, "phys_create_box", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double)>(
            [create_body](fakelua::State *, double x, double y, double hw, double hh) -> std::int64_t {
                return create_body(x, y, hw, hh, 0.0);
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_create_circle", false,
        std::function<std::int64_t(fakelua::State *, double, double, double)>(
            [create_body](fakelua::State *, double x, double y, double radius) -> std::int64_t {
                return create_body(x, y, radius, radius, radius);
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_destroy", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetPhysics().DestroyBody(ResolveBody(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_static", false,
        std::function<void(fakelua::State *, std::int64_t, bool)>(
            [engine](fakelua::State *, std::int64_t id, bool is_static) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->type = is_static ? BodyType::Static : BodyType::Dynamic;
                    if (is_static) {
                        b->velocity = {0.0f, 0.0f};
                        b->angular_velocity = 0.0f;
                    } else {
                        engine->GetPhysics().WakeBody(ResolveBody(id));
                    }
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_sensor", false,
        std::function<void(fakelua::State *, std::int64_t, bool)>(
            [engine](fakelua::State *, std::int64_t id, bool sensor) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->sensor = sensor;
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_restitution", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double r) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->restitution = static_cast<float>(r);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_gravity_scale", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double scale) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->gravity_scale = static_cast<float>(scale);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_pos", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double x, double y) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->position = {static_cast<float>(x), static_cast<float>(y)};
                    engine->GetPhysics().WakeBody(ResolveBody(id));
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_vel", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double vx, double vy) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->velocity = {static_cast<float>(vx), static_cast<float>(vy)};
                    engine->GetPhysics().WakeBody(ResolveBody(id));
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_user", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t user) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->user_id = user;
                }
            }));

    // ---- Rigid-body state: rotation, angular velocity, mass -----------------
    fakelua::RegisterNativeFunction(
        state, "phys_set_rot", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double radians) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->rotation = static_cast<float>(radians);
                    engine->GetPhysics().WakeBody(ResolveBody(id));
                }
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_set_ang_vel", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double omega) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->angular_velocity = static_cast<float>(omega);
                    engine->GetPhysics().WakeBody(ResolveBody(id));
                }
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_set_friction", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double friction) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->friction = static_cast<float>(friction);
                }
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_set_density", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double density) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->density = static_cast<float>(density);
                    engine->GetPhysics().WakeBody(ResolveBody(id));
                }
            }));

    fakelua::RegisterNativeFunction(state, "phys_rot", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                const BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id));
                return b != nullptr ? static_cast<double>(b->rotation) : 0.0;
            }));
    fakelua::RegisterNativeFunction(state, "phys_ang_vel", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                const BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id));
                return b != nullptr ? static_cast<double>(b->angular_velocity) : 0.0;
            }));
    fakelua::RegisterNativeFunction(state, "phys_friction", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                const BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id));
                return b != nullptr ? static_cast<double>(b->friction) : 0.0;
            }));
    fakelua::RegisterNativeFunction(state, "phys_mass", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                return static_cast<double>(engine->GetPhysics().Mass(ResolveBody(id)));
            }));
    fakelua::RegisterNativeFunction(state, "phys_smooth_rot", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                return static_cast<double>(
                    engine->GetPhysics().SmoothRotation(ResolveBody(id)));
            }));

    // Impulses / forces act in world space at a world-space point, so an
    // off-centre hit also spins the body.
    fakelua::RegisterNativeFunction(
        state, "phys_apply_impulse", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double ix, double iy,
                     double px, double py) {
                engine->GetPhysics().ApplyImpulse(
                    ResolveBody(id), {static_cast<float>(ix), static_cast<float>(iy)},
                    {static_cast<float>(px), static_cast<float>(py)});
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_apply_force", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double fx, double fy,
                     double px, double py) {
                engine->GetPhysics().ApplyForce(
                    ResolveBody(id), {static_cast<float>(fx), static_cast<float>(fy)},
                    {static_cast<float>(px), static_cast<float>(py)});
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_apply_torque", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double torque) {
                engine->GetPhysics().ApplyTorque(ResolveBody(id),
                                                 static_cast<float>(torque));
            }));

    // Convex polygon creator: phys_create_poly(x, y, x1, y1, x2, y2, ...).
    // Vararg because the vertex count is the caller's choice (3..8).
    fakelua::RegisterNativeFunction(
        state, "phys_create_poly", 2, true,
        fakelua::NativeFuncCallback(
            [engine](fakelua::State *st, fakelua::CVar *args, int n) -> fakelua::CVar {
                BodyConfig cfg;
                cfg.position = {static_cast<float>(fakelua::inter::CVarToNumber(args[0])),
                                static_cast<float>(fakelua::inter::CVarToNumber(args[1]))};
                Vec2 points[kMaxPolygonVertices];
                int count = 0;
                for (int i = 2; i + 1 < n && count < kMaxPolygonVertices; i += 2) {
                    points[count++] = {
                        static_cast<float>(fakelua::inter::CVarToNumber(args[i])),
                        static_cast<float>(fakelua::inter::CVarToNumber(args[i + 1]))};
                }
                if (count < 3) {
                    return fakelua::inter::NativeToFakeluaInt(st, 0);
                }
                cfg.SetVertices(points, static_cast<std::size_t>(count));
                const BodyId id = engine->GetPhysics().CreateBody(cfg);
                return fakelua::inter::NativeToFakeluaInt(
                    st, static_cast<long long>(static_cast<std::uint64_t>(id)));
            }));

    // World-space vertices for rendering rotated polygons.
    fakelua::RegisterNativeFunction(state, "phys_vertex_count", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                return engine->GetPhysics().WorldVertexCount(ResolveBody(id));
            }));
    const auto vertex_reader = [engine](std::int64_t id, int index, bool x_axis) -> double {
        const Vec2 p = engine->GetPhysics().WorldVertex(ResolveBody(id), static_cast<int>(index));
        return static_cast<double>(x_axis ? p.x : p.y);
    };
    fakelua::RegisterNativeFunction(state, "phys_vertex_x", false,
        std::function<double(fakelua::State *, std::int64_t, std::int64_t)>(
            [vertex_reader](fakelua::State *, std::int64_t id, std::int64_t i) {
                return vertex_reader(id, static_cast<int>(i), true);
            }));
    fakelua::RegisterNativeFunction(state, "phys_vertex_y", false,
        std::function<double(fakelua::State *, std::int64_t, std::int64_t)>(
            [vertex_reader](fakelua::State *, std::int64_t id, std::int64_t i) {
                return vertex_reader(id, static_cast<int>(i), false);
            }));

    // ---- Body modes, damping and sleeping -----------------------------------
    fakelua::RegisterNativeFunction(
        state, "phys_set_kinematic", false,
        std::function<void(fakelua::State *, std::int64_t, bool)>(
            [engine](fakelua::State *, std::int64_t id, bool kinematic) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->type = kinematic ? BodyType::Kinematic : BodyType::Dynamic;
                    engine->GetPhysics().WakeBody(ResolveBody(id));
                }
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_set_damping", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double linear,
                     double angular) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->linear_damping = static_cast<float>(linear);
                    b->angular_damping = static_cast<float>(angular);
                }
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_set_fixed_rot", false,
        std::function<void(fakelua::State *, std::int64_t, bool)>(
            [engine](fakelua::State *, std::int64_t id, bool fixed) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->fixed_rotation = fixed;
                    engine->GetPhysics().WakeBody(ResolveBody(id));
                }
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_wake", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetPhysics().WakeBody(ResolveBody(id));
            }));
    fakelua::RegisterNativeFunction(state, "phys_sleeping", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> bool {
                return engine->GetPhysics().IsSleeping(ResolveBody(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_set_sleep", false,
        std::function<void(fakelua::State *, bool)>(
            [engine](fakelua::State *, bool enabled) {
                engine->GetPhysics().SetSleepEnabled(enabled);
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_set_max_substeps", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t substeps) {
                engine->GetPhysics().SetMaxSubsteps(static_cast<int>(substeps));
            }));
    fakelua::RegisterNativeFunction(state, "phys_substeps", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->GetPhysics().SubstepsLastStep();
            }));

    // ---- Joints -------------------------------------------------------------
    // World-space anchors are converted to each body's local space here, so
    // scripts can name the attachment points directly in world coordinates.
    const auto make_joint = [engine](JointType type, std::int64_t id_a,
                                     std::int64_t id_b, double ax, double ay,
                                     double bx, double by,
                                     double length) -> std::int64_t {
        PhysicsWorld &world = engine->GetPhysics();
        const BodyConfig *a = world.Get(ResolveBody(id_a));
        const BodyConfig *b = world.Get(ResolveBody(id_b));
        if (a == nullptr || b == nullptr) {
            return 0;
        }
        JointConfig cfg;
        cfg.type = type;
        cfg.local_anchor_a = WorldToLocalPoint(
            *a, {static_cast<float>(ax), static_cast<float>(ay)});
        cfg.local_anchor_b = WorldToLocalPoint(
            *b, {static_cast<float>(bx), static_cast<float>(by)});
        cfg.length = static_cast<float>(length);
        const JointId joint =
            world.CreateJoint(cfg, ResolveBody(id_a), ResolveBody(id_b));
        return static_cast<std::int64_t>(static_cast<std::uint64_t>(joint));
    };

    fakelua::RegisterNativeFunction(
        state, "phys_joint_distance", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, std::int64_t,
                                   double, double, double, double)>(
            [make_joint](fakelua::State *, std::int64_t id_a, std::int64_t id_b,
                         double ax, double ay, double bx, double by) {
                return make_joint(JointType::Distance, id_a, id_b, ax, ay, bx,
                                  by, 0.0);
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_joint_rope", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, std::int64_t,
                                   double, double, double, double, double)>(
            [make_joint](fakelua::State *, std::int64_t id_a, std::int64_t id_b,
                         double ax, double ay, double bx, double by,
                         double max_length) {
                return make_joint(JointType::Rope, id_a, id_b, ax, ay, bx, by,
                                  max_length);
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_joint_revolute", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, std::int64_t,
                                   double, double, double, double)>(
            [make_joint](fakelua::State *, std::int64_t id_a, std::int64_t id_b,
                         double ax, double ay, double bx, double by) {
                return make_joint(JointType::Revolute, id_a, id_b, ax, ay, bx,
                                  by, 0.0);
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_joint_weld", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, std::int64_t,
                                   double, double, double, double)>(
            [make_joint](fakelua::State *, std::int64_t id_a, std::int64_t id_b,
                         double ax, double ay, double bx, double by) {
                return make_joint(JointType::Weld, id_a, id_b, ax, ay, bx, by,
                                  0.0);
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_joint_destroy", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetPhysics().DestroyJoint(ResolveJoint(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_joint_motor", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double speed,
                     double max_torque) {
                if (JointConfig *cfg =
                        engine->GetPhysics().GetJoint(ResolveJoint(id))) {
                    cfg->motor_speed = static_cast<float>(speed);
                    cfg->max_motor_torque = static_cast<float>(max_torque);
                    cfg->enable_motor = max_torque > 0.0;
                }
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_joint_limit", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double lower,
                     double upper) {
                if (JointConfig *cfg =
                        engine->GetPhysics().GetJoint(ResolveJoint(id))) {
                    cfg->lower_angle = static_cast<float>(lower);
                    cfg->upper_angle = static_cast<float>(upper);
                    cfg->enable_limit = true;
                }
            }));
    fakelua::RegisterNativeFunction(state, "phys_joint_length", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                return static_cast<double>(
                    engine->GetPhysics().JointDistance(ResolveJoint(id)));
            }));
    fakelua::RegisterNativeFunction(state, "phys_joint_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetPhysics().JointCount());
            }));

    // ---- Collision filtering (category / mask bitmasks) ---------------------
    // Creators with an explicit filter; the plain creators default to
    // category 1 / mask all (collide with everything).
    fakelua::RegisterNativeFunction(
        state, "phys_create_box_cat", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double,
                                   std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, double x, double y, double hw, double hh,
                     std::int64_t category, std::int64_t mask) -> std::int64_t {
                BodyConfig cfg;
                cfg.position = {static_cast<float>(x), static_cast<float>(y)};
                cfg.half_extents = {static_cast<float>(hw), static_cast<float>(hh)};
                cfg.category = static_cast<std::uint16_t>(category);
                cfg.mask = static_cast<std::uint16_t>(mask);
                const BodyId id = engine->GetPhysics().CreateBody(cfg);
                return static_cast<std::int64_t>(static_cast<std::uint64_t>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_create_circle_cat", false,
        std::function<std::int64_t(fakelua::State *, double, double, double,
                                   std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, double x, double y, double radius,
                     std::int64_t category, std::int64_t mask) -> std::int64_t {
                BodyConfig cfg;
                cfg.position = {static_cast<float>(x), static_cast<float>(y)};
                cfg.radius = static_cast<float>(radius);
                cfg.half_extents = {static_cast<float>(radius),
                                    static_cast<float>(radius)};
                cfg.category = static_cast<std::uint16_t>(category);
                cfg.mask = static_cast<std::uint16_t>(mask);
                const BodyId id = engine->GetPhysics().CreateBody(cfg);
                return static_cast<std::int64_t>(static_cast<std::uint64_t>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_category", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t category) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->category = static_cast<std::uint16_t>(category);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_set_mask", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t mask) {
                if (BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id))) {
                    b->mask = static_cast<std::uint16_t>(mask);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_category", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id));
                return b != nullptr ? static_cast<std::int64_t>(b->category) : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_mask", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id));
                return b != nullptr ? static_cast<std::int64_t>(b->mask) : 0;
            }));

    const auto getter = [engine](std::int64_t id, int field) -> double {
        const BodyConfig *b = engine->GetPhysics().Get(ResolveBody(id));
        if (b == nullptr) {
            return 0.0;
        }
        switch (field) {
            case 0: return b->position.x;
            case 1: return b->position.y;
            case 2: return b->velocity.x;
            case 3: return b->velocity.y;
            default: return 0.0;
        }
    };
    fakelua::RegisterNativeFunction(state, "phys_x", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [getter](fakelua::State *, std::int64_t id) { return getter(id, 0); }));
    fakelua::RegisterNativeFunction(state, "phys_y", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [getter](fakelua::State *, std::int64_t id) { return getter(id, 1); }));
    fakelua::RegisterNativeFunction(state, "phys_vx", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [getter](fakelua::State *, std::int64_t id) { return getter(id, 2); }));
    fakelua::RegisterNativeFunction(state, "phys_vy", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [getter](fakelua::State *, std::int64_t id) { return getter(id, 3); }));

    // Interpolated render position (between the last two fixed steps); equals
    // phys_x / phys_y when interpolation is off or the frame ran no step.
    const auto smooth_getter = [engine](std::int64_t id, int field) -> double {
        const Vec2 p = engine->GetPhysics().SmoothPosition(ResolveBody(id));
        return static_cast<double>(field == 0 ? p.x : p.y);
    };
    fakelua::RegisterNativeFunction(state, "phys_smooth_x", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [smooth_getter](fakelua::State *, std::int64_t id) { return smooth_getter(id, 0); }));
    fakelua::RegisterNativeFunction(state, "phys_smooth_y", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [smooth_getter](fakelua::State *, std::int64_t id) { return smooth_getter(id, 1); }));

    fakelua::RegisterNativeFunction(
        state, "phys_gravity", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double gx, double gy) {
                engine->GetPhysics().SetGravity({static_cast<float>(gx), static_cast<float>(gy)});
            }));

    fakelua::RegisterNativeFunction(
        state, "phys_contact_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetPhysics().Contacts().size());
            }));

    const auto contact_user = [engine](std::int64_t index, bool b_side) -> std::int64_t {
        const auto &contacts = engine->GetPhysics().Contacts();
        if (index < 0 || static_cast<std::size_t>(index) >= contacts.size()) {
            return 0;
        }
        return b_side ? contacts[static_cast<std::size_t>(index)].user_b
                      : contacts[static_cast<std::size_t>(index)].user_a;
    };
    fakelua::RegisterNativeFunction(state, "phys_contact_user_a", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [contact_user](fakelua::State *, std::int64_t i) { return contact_user(i, false); }));
    fakelua::RegisterNativeFunction(state, "phys_contact_user_b", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [contact_user](fakelua::State *, std::int64_t i) { return contact_user(i, true); }));

    const auto contact_point = [engine](std::int64_t index, bool x_axis) -> double {
        const auto &contacts = engine->GetPhysics().Contacts();
        if (index < 0 || static_cast<std::size_t>(index) >= contacts.size()) {
            return 0.0;
        }
        const Vec2 &p = contacts[static_cast<std::size_t>(index)].point;
        return static_cast<double>(x_axis ? p.x : p.y);
    };
    fakelua::RegisterNativeFunction(state, "phys_contact_px", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [contact_point](fakelua::State *, std::int64_t i) { return contact_point(i, true); }));
    fakelua::RegisterNativeFunction(state, "phys_contact_py", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [contact_point](fakelua::State *, std::int64_t i) { return contact_point(i, false); }));

    // ---- Queries: ray casts -------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "phys_raycast", false,
        std::function<bool(fakelua::State *, double, double, double, double)>(
            [engine](fakelua::State *, double x1, double y1, double x2, double y2) -> bool {
                return engine->GetPhysics().RayCast(
                    {static_cast<float>(x1), static_cast<float>(y1)},
                    {static_cast<float>(x2), static_cast<float>(y2)});
            }));

    // Masked ray cast: only bodies whose category intersects `mask` are hit
    // (bitmask, e.g. 0x2 = category bit 1 only; 0xFFFF = everything).
    fakelua::RegisterNativeFunction(
        state, "phys_raycast_cat", false,
        std::function<bool(fakelua::State *, double, double, double, double, std::int64_t)>(
            [engine](fakelua::State *, double x1, double y1, double x2, double y2,
                     std::int64_t mask) -> bool {
                return engine->GetPhysics().RayCast(
                    {static_cast<float>(x1), static_cast<float>(y1)},
                    {static_cast<float>(x2), static_cast<float>(y2)},
                    static_cast<std::uint16_t>(mask));
            }));

    const auto ray_reader = [engine](int field) -> double {
        if (!engine->GetPhysics().HasRayHit()) {
            return 0.0;
        }
        const RayHit &hit = engine->GetPhysics().LastRayHit();
        switch (field) {
            case 0: return hit.point.x;
            case 1: return hit.point.y;
            case 2: return hit.normal.x;
            case 3: return hit.normal.y;
            case 4: return hit.distance;
            default: return static_cast<double>(hit.user_id);
        }
    };
    fakelua::RegisterNativeFunction(state, "phys_ray_hit_x", false,
        std::function<double(fakelua::State *)>(
            [ray_reader](fakelua::State *) { return ray_reader(0); }));
    fakelua::RegisterNativeFunction(state, "phys_ray_hit_y", false,
        std::function<double(fakelua::State *)>(
            [ray_reader](fakelua::State *) { return ray_reader(1); }));
    fakelua::RegisterNativeFunction(state, "phys_ray_hit_nx", false,
        std::function<double(fakelua::State *)>(
            [ray_reader](fakelua::State *) { return ray_reader(2); }));
    fakelua::RegisterNativeFunction(state, "phys_ray_hit_ny", false,
        std::function<double(fakelua::State *)>(
            [ray_reader](fakelua::State *) { return ray_reader(3); }));
    fakelua::RegisterNativeFunction(state, "phys_ray_hit_dist", false,
        std::function<double(fakelua::State *)>(
            [ray_reader](fakelua::State *) { return ray_reader(4); }));
    fakelua::RegisterNativeFunction(state, "phys_ray_hit_user", false,
        std::function<std::int64_t(fakelua::State *)>(
            [ray_reader](fakelua::State *) {
                return static_cast<std::int64_t>(ray_reader(5));
            }));

    // ---- Queries: shape overlaps (buffered) ---------------------------------
    fakelua::RegisterNativeFunction(
        state, "phys_overlap_circle", false,
        std::function<std::int64_t(fakelua::State *, double, double, double)>(
            [engine](fakelua::State *, double x, double y, double r) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetPhysics().OverlapCircle(
                    {static_cast<float>(x), static_cast<float>(y)},
                    static_cast<float>(r)));
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_overlap_box", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double)>(
            [engine](fakelua::State *, double x, double y, double hw, double hh) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetPhysics().OverlapBox(
                    {static_cast<float>(x), static_cast<float>(y)},
                    {static_cast<float>(hw), static_cast<float>(hh)}));
            }));

    // Masked overlaps: only bodies whose category intersects `mask` count.
    fakelua::RegisterNativeFunction(
        state, "phys_overlap_circle_cat", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, std::int64_t)>(
            [engine](fakelua::State *, double x, double y, double r,
                     std::int64_t mask) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetPhysics().OverlapCircle(
                    {static_cast<float>(x), static_cast<float>(y)},
                    static_cast<float>(r), static_cast<std::uint16_t>(mask)));
            }));
    fakelua::RegisterNativeFunction(
        state, "phys_overlap_box_cat", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double, std::int64_t)>(
            [engine](fakelua::State *, double x, double y, double hw, double hh,
                     std::int64_t mask) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetPhysics().OverlapBox(
                    {static_cast<float>(x), static_cast<float>(y)},
                    {static_cast<float>(hw), static_cast<float>(hh)},
                    static_cast<std::uint16_t>(mask)));
            }));
    fakelua::RegisterNativeFunction(state, "phys_overlap_id", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t i) -> std::int64_t {
                const BodyId id = i >= 0
                    ? engine->GetPhysics().OverlapBody(static_cast<std::size_t>(i))
                    : kInvalidBody;
                return static_cast<std::int64_t>(static_cast<std::uint64_t>(id));
            }));
    fakelua::RegisterNativeFunction(state, "phys_overlap_user", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t i) -> std::int64_t {
                return i >= 0
                    ? engine->GetPhysics().OverlapUser(static_cast<std::size_t>(i))
                    : 0;
            }));

    // ---- Contact lifecycle: stayed / ended ----------------------------------
    fakelua::RegisterNativeFunction(state, "phys_stay_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetPhysics().StayedContacts().size());
            }));
    fakelua::RegisterNativeFunction(state, "phys_end_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetPhysics().EndedContacts().size());
            }));

    const auto lifecycle_user = [engine](std::int64_t index, bool ended, bool b_side) -> std::int64_t {
        const auto &events = ended ? engine->GetPhysics().EndedContacts()
                                   : engine->GetPhysics().StayedContacts();
        if (index < 0 || static_cast<std::size_t>(index) >= events.size()) {
            return 0;
        }
        return b_side ? events[static_cast<std::size_t>(index)].user_b
                      : events[static_cast<std::size_t>(index)].user_a;
    };
    fakelua::RegisterNativeFunction(state, "phys_stay_user_a", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [lifecycle_user](fakelua::State *, std::int64_t i) {
                return lifecycle_user(i, false, false);
            }));
    fakelua::RegisterNativeFunction(state, "phys_stay_user_b", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [lifecycle_user](fakelua::State *, std::int64_t i) {
                return lifecycle_user(i, false, true);
            }));
    fakelua::RegisterNativeFunction(state, "phys_end_user_a", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [lifecycle_user](fakelua::State *, std::int64_t i) {
                return lifecycle_user(i, true, false);
            }));
    fakelua::RegisterNativeFunction(state, "phys_end_user_b", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [lifecycle_user](fakelua::State *, std::int64_t i) {
                return lifecycle_user(i, true, true);
            }));
}

void RegisterAnimationApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "anim_create", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->GetAnimations().Create();
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_destroy", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetAnimations().Destroy(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_frame", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t,
                           double, double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t tex,
                     double sx, double sy, double sw, double sh) {
                engine->GetAnimations().AddFrame(
                    static_cast<int>(id), ResolveTexture(tex),
                    {static_cast<float>(sx), static_cast<float>(sy),
                     static_cast<float>(sw), static_cast<float>(sh)});
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_fps", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double fps) {
                engine->GetAnimations().SetFps(static_cast<int>(id), static_cast<float>(fps));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_frame_dur", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t,
                           double, double, double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t tex,
                     double sx, double sy, double sw, double sh, double dur) {
                engine->GetAnimations().AddFrame(
                    static_cast<int>(id), ResolveTexture(tex),
                    {static_cast<float>(sx), static_cast<float>(sy),
                     static_cast<float>(sw), static_cast<float>(sh)},
                    static_cast<float>(dur));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_loop", false,
        std::function<void(fakelua::State *, std::int64_t, bool)>(
            [engine](fakelua::State *, std::int64_t id, bool loop) {
                engine->GetAnimations().SetLoop(static_cast<int>(id), loop);
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_mode", false,
        std::function<void(fakelua::State *, std::int64_t, std::string)>(
            [engine](fakelua::State *, std::int64_t id, std::string mode) {
                auto m = fake2d::PlaybackMode::Loop;
                if (mode == "once") {
                    m = fake2d::PlaybackMode::Once;
                } else if (mode == "pingpong") {
                    m = fake2d::PlaybackMode::PingPong;
                }
                engine->GetAnimations().SetPlaybackMode(static_cast<int>(id), m);
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_speed", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double speed) {
                engine->GetAnimations().SetSpeed(static_cast<int>(id), static_cast<float>(speed));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_play", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetAnimations().Play(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_stop", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetAnimations().Stop(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_finished", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                return engine->GetAnimations().Finished(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_pause", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetAnimations().Pause(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_resume", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetAnimations().Resume(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_set_frame", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t index) {
                engine->GetAnimations().SetFrameIndex(
                    static_cast<int>(id), static_cast<int>(index));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_frame_index", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                return engine->GetAnimations().FrameIndex(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_draw", false,
        std::function<void(fakelua::State *, double, double, double, double, double)>(
            [engine](fakelua::State *, double id, double x, double y, double w, double h) {
                // id is double on purpose: anim handles stored in EntityStore
                // slots arrive as floats and a long long param would reject
                // them (FakeluaToNativeLonglong).
                engine->GetAnimations().Draw(
                    static_cast<int>(id), engine->GetResources(),
                    engine->GetRenderer().GetSpriteBatch(),
                    {static_cast<float>(x), static_cast<float>(y),
                     static_cast<float>(w), static_cast<float>(h)});
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_draw_ex", false,
        std::function<void(fakelua::State *, double, double, double, double, double,
                           double, double, double, bool, bool,
                           double, double, double, double)>(
            [engine](fakelua::State *, double id, double x, double y, double w, double h,
                     double rot_rad, double px, double py, bool flip_x, bool flip_y,
                     double r, double g, double b, double a) {
                engine->GetAnimations().DrawTransformed(
                    static_cast<int>(id), engine->GetResources(),
                    engine->GetRenderer().GetSpriteBatch(),
                    {static_cast<float>(x), static_cast<float>(y),
                     static_cast<float>(w), static_cast<float>(h)},
                    static_cast<float>(rot_rad),
                    {static_cast<float>(px), static_cast<float>(py)},
                    flip_x, flip_y,
                    {static_cast<float>(r), static_cast<float>(g),
                     static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "anim_draw_flip", false,
        std::function<void(fakelua::State *, double, double, double, double, double,
                           bool, bool)>(
            [engine](fakelua::State *, double id, double x, double y, double w,
                     double h, bool flip_x, bool flip_y) {
                engine->GetAnimations().DrawFlipped(
                    static_cast<int>(id), engine->GetResources(),
                    engine->GetRenderer().GetSpriteBatch(),
                    {static_cast<float>(x), static_cast<float>(y),
                     static_cast<float>(w), static_cast<float>(h)},
                    flip_x, flip_y);
            }));
}

void RegisterTilemapApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "map_load", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view path) -> std::int64_t {
                return engine->GetTilemaps().Load(std::string(path), engine->GetResources());
            }));

    fakelua::RegisterNativeFunction(
        state, "map_draw", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                if (const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id))) {
                    map->Draw(engine->GetRenderer());
                }
            }));

    // Whole map at a uniform scale with parallax ignored — the minimap bake.
    fakelua::RegisterNativeFunction(
        state, "map_draw_scaled", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double scale) {
                if (const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id))) {
                    map->DrawScaled(engine->GetRenderer(), static_cast<float>(scale));
                }
            }));

    // Cell indices/gids take double on the Lua side: math.floor keeps the
    // float type in FakeLua, so casts happen here at the native boundary.
    fakelua::RegisterNativeFunction(
        state, "map_solid", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double col, double row) {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map != nullptr &&
                       map->SolidAt(static_cast<int>(col), static_cast<int>(row));
            }));

    fakelua::RegisterNativeFunction(
        state, "map_cols", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? map->Cols() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_rows", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? map->Rows() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_tilew", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? map->TileWidth() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_tileh", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? map->TileHeight() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_tile", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double col, double row) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<std::int64_t>(map->TileAt(static_cast<int>(col),
                                                                   static_cast<int>(row)))
                           : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_set_tile", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double col, double row,
                     double gid) {
                if (gid < 0.0) {
                    return;
                }
                if (Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id))) {
                    map->SetTile(static_cast<int>(col), static_cast<int>(row),
                                 static_cast<std::uint32_t>(gid));
                }
            }));

    // `map_anim_*` reads the tile animation clock. The engine advances it
    // once per frame (Tiled semantics: one clock per tile *id*, so every
    // cell using the tile is in lockstep), so a script only ever asks what
    // is playing. Collision deliberately does not follow these: `map_solid`
    // stays on the base gid.
    fakelua::RegisterNativeFunction(
        state, "map_anim_time", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<double>(map->AnimationTime()) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_anim_count", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double gid) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                if (map == nullptr || gid < 0.0) {
                    return 0;
                }
                return map->AnimationFrameCount(static_cast<std::uint32_t>(gid));
            }));

    fakelua::RegisterNativeFunction(
        state, "map_anim_cycle", false,
        std::function<double(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double gid) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                if (map == nullptr || gid < 0.0) {
                    return 0.0;
                }
                return static_cast<double>(map->AnimationCycle(
                    static_cast<std::uint32_t>(gid)));
            }));

    fakelua::RegisterNativeFunction(
        state, "map_anim_index", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double gid) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                if (map == nullptr || gid < 0.0) {
                    return -1;
                }
                return map->AnimationFrameIndex(static_cast<std::uint32_t>(gid));
            }));

    fakelua::RegisterNativeFunction(
        state, "map_anim_gid", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double gid) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                if (map == nullptr || gid < 0.0) {
                    return 0;
                }
                return static_cast<std::int64_t>(
                    map->AnimatedGid(static_cast<std::uint32_t>(gid)));
            }));

    fakelua::RegisterNativeFunction(
        state, "map_anim_reset", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                if (Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id))) {
                    map->ResetAnimation();
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "map_oneway", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double col, double row) {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map != nullptr && map->OneWayAt(static_cast<int>(col),
                                                       static_cast<int>(row));
            }));

    fakelua::RegisterNativeFunction(
        state, "map_slope_dir", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double col,
                     double row) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? map->SlopeDirAt(static_cast<int>(col),
                                             static_cast<int>(row))
                           : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_slope_rise", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double col,
                     double row) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? map->SlopeRiseAt(static_cast<int>(col),
                                              static_cast<int>(row))
                           : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_ground_y", false,
        std::function<double(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double world_x,
                     double reach_y) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<double>(
                                 map->GroundYAt(static_cast<float>(world_x),
                                                static_cast<float>(reach_y)))
                           : -1.0;
            }));

    // ---- grid path finding (A*, Phase 18) ----------------------------------
    // World endpoints snap to cells; results are buffered waypoints.
    fakelua::RegisterNativeFunction(
        state, "map_find_path", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double, double, double,
                           bool)>(
            [engine](fakelua::State *, std::int64_t id, double sx, double sy,
                     double gx, double gy, bool diagonal) {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map != nullptr &&
                       map->FindPath(static_cast<float>(sx), static_cast<float>(sy),
                                     static_cast<float>(gx), static_cast<float>(gy),
                                     diagonal);
            }));

    fakelua::RegisterNativeFunction(
        state, "map_path_count", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<std::int64_t>(map->PathPointCount()) : 0;
            }));

    // Waypoint index is a double: indices usually come from a counter or an
    // EntityStore slot, and FakeLua passes those as floats (same reason
    // anim_draw takes its clip id as double).
    fakelua::RegisterNativeFunction(
        state, "map_path_x", false,
        std::function<double(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double i) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                if (!map || !std::isfinite(i) || i < 0.0) {
                    return 0.0;
                }
                return static_cast<double>(
                    map->PathPointAt(static_cast<std::size_t>(i)).x);
            }));

    fakelua::RegisterNativeFunction(
        state, "map_path_y", false,
        std::function<double(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double i) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                if (!map || !std::isfinite(i) || i < 0.0) {
                    return 0.0;
                }
                return static_cast<double>(
                    map->PathPointAt(static_cast<std::size_t>(i)).y);
            }));

    fakelua::RegisterNativeFunction(
        state, "map_clear_path", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                if (Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id))) {
                    map->ClearPath();
                }
            }));

    // ---- flow fields (integrated cost-to-go, Phase 74) ---------------------
    // One Dijkstra per goal; every unit then steers by local descent instead
    // of paying for its own A*. map_flow_dir buffers its result for the
    // dir_x/dir_y readers, same pattern as the physics raycast.
    fakelua::RegisterNativeFunction(
        state, "map_flow_build", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double,
                           bool)>(
            [engine](fakelua::State *, std::int64_t id, double gx, double gy,
                     bool diagonal) {
                Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map != nullptr &&
                       map->BuildFlowField(static_cast<float>(gx),
                                           static_cast<float>(gy), diagonal);
            }));

    fakelua::RegisterNativeFunction(
        state, "map_flow_clear", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                if (Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id))) {
                    map->ClearFlowField();
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "map_flow_has", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map != nullptr && map->HasFlowField();
            }));

    fakelua::RegisterNativeFunction(
        state, "map_flow_cost", false,
        std::function<double(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double x,
                     double y) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<double>(
                                 map->FlowCostAt(static_cast<float>(x),
                                                 static_cast<float>(y)))
                           : -1.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_flow_dir", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double x, double y) {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                Vec2 dir;
                return map != nullptr &&
                       map->FlowDirection(static_cast<float>(x),
                                          static_cast<float>(y), dir);
            }));

    fakelua::RegisterNativeFunction(
        state, "map_flow_dir_x", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<double>(map->LastFlowDirection().x) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_flow_dir_y", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> double {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<double>(map->LastFlowDirection().y) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_layer_count", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<std::int64_t>(map->Layers().size()) : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_layer_parallax_x", false,
        std::function<double(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double idx) -> double {
                if (!std::isfinite(idx) || idx < 0.0) {
                    return 1.0;
                }
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                const auto i = static_cast<std::size_t>(idx);
                return (map && i < map->Layers().size())
                           ? static_cast<double>(map->Layers()[i].parallax_x)
                           : 1.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_layer_parallax_y", false,
        std::function<double(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double idx) -> double {
                if (!std::isfinite(idx) || idx < 0.0) {
                    return 1.0;
                }
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                const auto i = static_cast<std::size_t>(idx);
                return (map && i < map->Layers().size())
                           ? static_cast<double>(map->Layers()[i].parallax_y)
                           : 1.0;
            }));

    // --- Tiled object layers (objectgroup) --------------------------------
    // Object layers are authored spawn/trigger data: points, rectangles,
    // ellipses and polylines with custom properties. They are never drawn.
    auto get_object = [engine](std::int64_t id, double layer,
                               double index) -> const MapObject * {
        if (!std::isfinite(layer) || layer < 0.0 || !std::isfinite(index) ||
            index < 0.0) {
            return nullptr;
        }
        const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
        if (map == nullptr) {
            return nullptr;
        }
        const auto *objects = map->ObjectsAt(static_cast<std::size_t>(layer));
        if (objects == nullptr) {
            return nullptr;
        }
        const auto i = static_cast<std::size_t>(index);
        return i < objects->size() ? &(*objects)[i] : nullptr;
    };

    fakelua::RegisterNativeFunction(
        state, "map_find_layer", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t,
                                   std::string_view)>(
            [engine](fakelua::State *, std::int64_t id,
                     std::string_view name) -> std::int64_t {
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<std::int64_t>(map->FindLayer(name)) : -1;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_layer_type", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double idx) -> std::int64_t {
                if (!std::isfinite(idx) || idx < 0.0) {
                    return -1;
                }
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                return map ? static_cast<std::int64_t>(
                                 map->LayerTypeAt(static_cast<std::size_t>(idx)))
                           : -1;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_count", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double idx) -> std::int64_t {
                if (!std::isfinite(idx) || idx < 0.0) {
                    return 0;
                }
                const Tilemap *map = engine->GetTilemaps().Get(static_cast<int>(id));
                const auto *objects =
                    map ? map->ObjectsAt(static_cast<std::size_t>(idx)) : nullptr;
                return objects ? static_cast<std::int64_t>(objects->size()) : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_id", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> std::int64_t {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<std::int64_t>(obj->id) : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_name", false,
        std::function<std::string_view(fakelua::State *, std::int64_t, double,
                                       double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> std::string_view {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? std::string_view{obj->name} : std::string_view{};
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_class", false,
        std::function<std::string_view(fakelua::State *, std::int64_t, double,
                                       double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> std::string_view {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? std::string_view{obj->class_name} : std::string_view{};
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_x", false,
        std::function<double(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> double {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<double>(obj->x) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_y", false,
        std::function<double(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> double {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<double>(obj->y) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_w", false,
        std::function<double(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> double {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<double>(obj->width) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_h", false,
        std::function<double(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> double {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<double>(obj->height) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_rotation", false,
        std::function<double(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> double {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<double>(obj->rotation) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_visible", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) {
                const MapObject *obj = get_object(id, layer, index);
                // A bad reference reads as invisible so callers skip it.
                return obj != nullptr && obj->visible;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_shape", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> std::int64_t {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<std::int64_t>(obj->shape) : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_point_count", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, double, double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index) -> std::int64_t {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? static_cast<std::int64_t>(obj->points.size()) : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_point_x", false,
        std::function<double(fakelua::State *, std::int64_t, double, double,
                             double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index, double point) -> double {
                const MapObject *obj = get_object(id, layer, index);
                if (obj == nullptr || point < 0.0) {
                    return 0.0;
                }
                const auto p = static_cast<std::size_t>(point);
                return p < obj->points.size()
                           ? static_cast<double>(obj->points[p].x)
                           : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_point_y", false,
        std::function<double(fakelua::State *, std::int64_t, double, double,
                             double)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index, double point) -> double {
                const MapObject *obj = get_object(id, layer, index);
                if (obj == nullptr || point < 0.0) {
                    return 0.0;
                }
                const auto p = static_cast<std::size_t>(point);
                return p < obj->points.size()
                           ? static_cast<double>(obj->points[p].y)
                           : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_has_prop", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double,
                           std::string_view)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index, std::string_view key) {
                const MapObject *obj = get_object(id, layer, index);
                return obj != nullptr && obj->HasProperty(key);
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_prop_bool", false,
        std::function<bool(fakelua::State *, std::int64_t, double, double,
                           std::string_view)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index, std::string_view key) {
                const MapObject *obj = get_object(id, layer, index);
                return obj != nullptr && obj->PropBool(key);
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_prop_num", false,
        std::function<double(fakelua::State *, std::int64_t, double, double,
                             std::string_view)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index, std::string_view key) -> double {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? obj->PropNum(key) : 0.0;
            }));

    fakelua::RegisterNativeFunction(
        state, "map_obj_prop_str", false,
        std::function<std::string_view(fakelua::State *, std::int64_t, double,
                                       double, std::string_view)>(
            [get_object](fakelua::State *, std::int64_t id, double layer,
                         double index, std::string_view key)
                -> std::string_view {
                const MapObject *obj = get_object(id, layer, index);
                return obj ? obj->PropStr(key) : std::string_view{};
            }));
}

void RegisterUiApi(fakelua::State *state, Engine *engine) {
    // Optional arguments are parsed here instead of relying on missing numeric
    // arguments becoming zero in the typed native-function adapter.
    struct Args {
        fakelua::State *state;
        fakelua::CVar *values;
        int count;
        float N(int i, float fallback = 0) const {
            return i < count ? static_cast<float>(fakelua::inter::CVarToNumber(values[i], fallback))
                             : fallback;
        }
        std::int64_t I(int i) const {
            return i < count ? static_cast<std::int64_t>(fakelua::inter::CVarToNumber(values[i], 0))
                             : 0;
        }
        std::string S(int i, const char *fallback = "") const {
            return i < count ? fakelua::inter::CVarToString(values[i], fallback) : fallback;
        }
        bool B(int i) const { return i < count && fakelua::inter::CVarToBool(values[i], false); }
        bool IsStr(int i) const {
            return i < count && (values[i].type_ == 4 || values[i].type_ == 5);
        }
        bool IsBool(int i) const { return i < count && values[i].type_ == 1; }
        UISize SizeSpec(int i, UISize fallback = UISize::Auto()) const {
            if (i >= count) return fallback;
            if (IsStr(i)) {
                const std::string str = S(i);
                if (str.empty() || str == "auto" || str == "hug") return UISize::Auto();
                if (str == "grow" || str == "fill") return UISize::Grow(1.0f);
                if (str.rfind("grow:", 0) == 0) {
                    const float w = static_cast<float>(std::atof(str.substr(5).c_str()));
                    return UISize::Grow(w > 0.0f ? w : 1.0f);
                }
                if (str.back() == '%') {
                    const float p = static_cast<float>(std::atof(str.substr(0, str.size() - 1).c_str()));
                    return UISize::Percent(p * 0.01f);
                }
                const float px = static_cast<float>(std::atof(str.c_str()));
                return px > 0.0f ? UISize::Fixed(px) : UISize::Auto();
            }
            const float v = N(i);
            if (v < 0.0f) return UISize::Grow(-v);
            if (v == 0.0f) return UISize::Auto();
            return UISize::Fixed(v);
        }
        UIAxisAlign AxisAlign(int i, UIAxisAlign fallback) const {
            if (i >= count) return fallback;
            const std::string str = S(i);
            if (str == "start" || str == "left" || str == "top") return UIAxisAlign::Start;
            if (str == "center") return UIAxisAlign::Center;
            if (str == "end" || str == "right" || str == "bottom") return UIAxisAlign::End;
            if (str == "stretch" || str == "fill") return UIAxisAlign::Stretch;
            if (str == "baseline") return UIAxisAlign::Baseline;
            if (str == "space_between" || str == "between") return UIAxisAlign::SpaceBetween;
            if (str == "space_around" || str == "around") return UIAxisAlign::SpaceAround;
            if (str == "space_evenly" || str == "evenly") return UIAxisAlign::SpaceEvenly;
            return fallback;
        }
        UIScrollDir ScrollDir(int i) const {
            if (i >= count) return UIScrollDir::Vertical;
            const std::string str = S(i);
            if (str == "h" || str == "horizontal") return UIScrollDir::Horizontal;
            if (str == "both" || str == "hv" || str == "xy") return UIScrollDir::Both;
            return UIScrollDir::Vertical;
        }
        Color C(int i) const { return {N(i, 1), N(i + 1, 1), N(i + 2, 1), N(i + 3, 1)}; }
        fakelua::CVar Nil() const { return fakelua::inter::NativeToFakeluaNil(state); }
        fakelua::CVar Number(float n) const {
            return fakelua::inter::NativeToFakeluaDouble(state, n);
        }
        fakelua::CVar Bool(bool b) const { return fakelua::inter::NativeToFakeluaBool(state, b); }
        fakelua::CVar String(std::string_view s) const {
            return fakelua::inter::NativeToFakeluaStringView(state, s);
        }
    };
    const auto add = [state, engine](const char *name, int required,
                                     std::function<fakelua::CVar(UISystem &, const Args &)> call) {
        fakelua::RegisterNativeFunction(
            state, name, required, true,
            fakelua::NativeFuncCallback(
                [engine, call](fakelua::State *st, fakelua::CVar *v, int n) {
                    return call(engine->GetUI(), Args{st, v, n});
                }));
    };
    add("ui_password", 1, [](UISystem &ui, const Args &a) {
        const std::size_t mc = (a.count > 1 && a.N(1) > 0) ? static_cast<std::size_t>(a.N(1)) : 128;
        return a.Bool(ui.TextPassword(a.S(0), mc));
    });
    add("ui_undo", 1, [](UISystem &ui, const Args &a) { return a.Bool(ui.Undo(a.S(0))); });
    add("ui_redo", 1, [](UISystem &ui, const Args &a) { return a.Bool(ui.Redo(a.S(0))); });
    add("ui_selection", 2, [](UISystem &ui, const Args &a) {
        return a.Number(static_cast<float>(ui.Selection(a.S(0), a.B(1))));
    });
    add("ui_vlist_id", 2, [](UISystem &ui, const Args &a) {
        return a.String(ui.VariableListID(a.S(0), static_cast<int>(a.N(1))));
    });
    add("ui_vlist_height", 2, [](UISystem &ui, const Args &a) {
        return a.Number(ui.VariableListHeight(a.S(0), a.S(1)));
    });
    add("ui_vlist_measured", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.VariableListMeasured(a.S(0), a.S(1)));
    });
    add("ui_frame_stat", 1, [](UISystem &ui, const Args &a) {
        const auto &s = ui.Stats();
        const auto name = a.S(0);
        double result = 0;
        if (name == "nodes")
            result = s.nodes;
        else if (name == "visible")
            result = s.visible;
        else if (name == "draw_commands")
            result = s.draw_commands;
        else if (name == "tree_steps")
            result = s.tree_steps;
        else if (name == "measured_rows")
            result = s.measured_rows;
        else if (name == "rich_batches")
            result = s.rich_batches;
        else if (name == "rich_glyphs")
            result = s.rich_glyphs;
        else if (name == "premeasured_rows")
            result = s.premeasured_rows;
        else if (name == "layout_ms")
            result = s.layout_ms;
        else if (name == "interaction_ms")
            result = s.interaction_ms;
        return a.Number(static_cast<float>(result));
    });
    add("ui_vlist_configure", 2, [](UISystem &ui, const Args &a) {
        std::vector<std::string> ids;
        const std::string csv = a.S(1);
        std::size_t from = 0;
        if (!csv.empty() && (csv.front() == ',' || csv.back() == ','))
            return a.Bool(false);
        while (from < csv.size()) {
            auto to = csv.find(',', from);
            ids.push_back(csv.substr(from, to - from));
            if (to == std::string::npos)
                break;
            from = to + 1;
        }
        return a.Bool(ui.ConfigureVariableList(a.S(0), ids, a.N(2, 24), a.S(3)));
    });
    add("ui_vlist_text", 3, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.SetVariableRowText(a.S(0), a.S(1), a.S(2), a.N(3), a.N(4)));
    });
    add("ui_vlist_budget", 1, [](UISystem &ui, const Args &a) {
        const float rows = a.N(0);
        if (std::isfinite(rows))
            ui.SetVariableMeasureBudget(static_cast<std::size_t>(std::clamp(rows, 0.0f, 4096.0f)));
        return a.Nil();
    });
    add("ui_vlist_invalidate", 1, [](UISystem &ui, const Args &a) {
        ui.InvalidateVariableList(a.S(0), a.S(1));
        return a.Nil();
    });
    add("ui_vlist_begin", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.VariableListBegin(a.S(0), a.N(1), a.B(2)));
    });
    add("ui_vlist_next", 0, [](UISystem &ui, const Args &a) {
        return a.Number(static_cast<float>(ui.VariableListNext()));
    });
    add("ui_vlist_row_end", 0,
        [](UISystem &ui, const Args &a) { return a.Number(ui.VariableListRowEnd()); });
    add("ui_vlist_end", 0, [](UISystem &ui, const Args &a) {
        ui.VariableListEnd();
        return a.Nil();
    });
    add("ui_vlist_total", 1,
        [](UISystem &ui, const Args &a) { return a.Number(ui.VariableListTotal(a.S(0))); });
    add("ui_vlist_anchor", 1,
        [](UISystem &ui, const Args &a) { return a.String(ui.VariableListAnchor(a.S(0))); });
    add("ui_layout_end", 0, [](UISystem &ui, const Args &a) { return a.Bool(ui.EndLayout()); });
    add("ui_list_view", 1, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.ListView(a.S(0), a.count >= 2 ? a.SizeSpec(1, UISize::Grow()) : UISize::Grow()));
    });
    add("ui_list_view_begin", 1,
        [](UISystem &ui, const Args &a) { return a.Bool(ui.ListViewBegin(a.S(0))); });
    add("ui_list_view_end", 0,
        [](UISystem &ui, const Args &a) { return a.Bool(ui.ListViewEnd()); });
    add("ui_begin", 0, [](UISystem &ui, const Args &a) { return a.Bool(ui.BeginFrameUI()); });
    add("ui_end", 0, [](UISystem &ui, const Args &a) { return a.Bool(ui.EndFrameUI()); });
    add("ui_clicked", 1, [](UISystem &ui, const Args &a) { return a.Bool(ui.Clicked(a.S(0))); });
    add("ui_result", 1,
        [](UISystem &ui, const Args &a) { return a.Number(ui.ResultNumber(a.S(0), a.N(1))); });
    add("ui_activated", 0,
        [](UISystem &ui, const Args &a) { return a.String(ui.ActivatedWidget()); });
    add("ui_link_clicked", 0,
        [](UISystem &ui, const Args &a) { return a.String(ui.ClickedLink()); });
    add("ui_widget_rect", 2, [](UISystem &ui, const Args &a) {
        const auto r = ui.WidgetRect(a.S(0));
        const auto f = a.S(1);
        return a.Number(f == "x"   ? r.x
                        : f == "y" ? r.y
                        : f == "w" ? r.width
                        : f == "h" ? r.height
                                   : 0);
    });
    add("ui_constrain", 2, [](UISystem &ui, const Args &a) {
        ui.Constrain(a.N(0), a.N(1), a.N(2), a.N(3, 1e9f));
        return a.Nil();
    });
    add("ui_splitter", 2, [](UISystem &ui, const Args &a) {
        return a.Number(ui.Splitter(a.S(0), a.N(1), a.N(2, 24.0f)));
    });
    add("ui_scale", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.SetScale(a.N(0), a.N(1), a.S(2, "contain")));
    });
    add("ui_scale_get", 0, [](UISystem &ui, const Args &a) { return a.Number(ui.Scale()); });
    add("ui_remember", 1, [](UISystem &ui, const Args &a) {
        ui.Remember(a.S(0));
        return a.Nil();
    });
    add("ui_rect", 2, [](UISystem &ui, const Args &a) {
        const Rect r = ui.NamedRect(a.S(0));
        const auto f = a.S(1);
        return a.Number(f == "x"   ? r.x
                        : f == "y" ? r.y
                        : f == "w" ? r.width
                        : f == "h" ? r.height
                                   : 0);
    });
    add("ui_theme_metric", 1,
        [](UISystem &ui, const Args &a) { return a.Number(ui.ThemeMetric(a.S(0))); });
    add("ui_set_theme_metric", 2,
        [](UISystem &ui, const Args &a) { return a.Bool(ui.SetThemeMetric(a.S(0), a.N(1))); });
    add("ui_theme_color", 2, [](UISystem &ui, const Args &a) {
        const Color c = ui.ThemeColor(a.S(0));
        const auto f = a.S(1);
        return a.Number(f == "r" ? c.r : f == "g" ? c.g : f == "b" ? c.b : f == "a" ? c.a : 0);
    });
    add("ui_set_theme_color", 5,
        [](UISystem &ui, const Args &a) { return a.Bool(ui.SetThemeColor(a.S(0), a.C(1))); });
    add("ui_panel_slice", 7, [engine](UISystem &ui, const Args &a) {
        ui.SetPanelSlice(engine->GetResources().GetTexture(ResolveTexture(a.I(0))),
                         {a.N(1), a.N(2), a.N(3), a.N(4)}, a.N(5), a.N(6));
        return a.Nil();
    });
    add("ui_disabled_begin", 0, [](UISystem &ui, const Args &a) {
        ui.DisabledBegin(a.count == 0 || a.B(0));
        return a.Nil();
    });
    add("ui_disabled_end", 0, [](UISystem &ui, const Args &a) {
        ui.DisabledEnd();
        return a.Nil();
    });
    add("ui_image", 5, [engine](UISystem &ui, const Args &a) {
        const Color tint = a.count >= 9 ? a.C(5) : Color::White();
        ui.Image(engine->GetResources().GetTexture(ResolveTexture(a.I(0))),
                 {a.N(1), a.N(2), a.N(3), a.N(4)}, tint);
        return a.Nil();
    });
    add("ui_image_button", 6, [engine](UISystem &ui, const Args &a) {
        return a.Bool(ui.ImageButton(a.S(0),
                                     engine->GetResources().GetTexture(ResolveTexture(a.I(1))),
                                     {a.N(2), a.N(3), a.N(4), a.N(5)}, a.S(6)));
    });
    add("ui_rich_icon", 6, [engine](UISystem &ui, const Args &a) {
        ui.SetRichIcon(a.S(0), engine->GetResources().GetTexture(ResolveTexture(a.I(1))),
                       {a.N(2), a.N(3), a.N(4), a.N(5)});
        return a.Nil();
    });
    add("ui_rich_text", 1,
        [](UISystem &ui, const Args &a) { return a.String(ui.RichText(a.S(0), a.N(1))); });
    add("ui_text_area", 1, [](UISystem &ui, const Args &a) {
        const std::size_t mc = (a.count > 1 && a.N(1) > 0) ? static_cast<std::size_t>(a.N(1)) : 4096;
        return a.Bool(ui.TextArea(a.S(0), mc));
    });
    add("ui_modal_open", 1, [](UISystem &ui, const Args &a) {
        ui.OpenModal(a.S(0));
        return a.Nil();
    });
    add("ui_modal_close", 0, [](UISystem &ui, const Args &a) {
        ui.CloseModal();
        return a.Nil();
    });
    add("ui_modal_begin", 1, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.ModalBegin(a.S(0), a.SizeSpec(1, UISize::Auto()), a.SizeSpec(2, UISize::Auto())));
    });
    add("ui_modal_end", 0, [](UISystem &ui, const Args &a) {
        ui.ModalEnd();
        return a.Nil();
    });
    add("ui_popup_close", 0, [](UISystem &ui, const Args &a) {
        ui.ClosePopup();
        return a.Nil();
    });
    add("ui_set_scroll_offset", 2, [](UISystem &ui, const Args &a) {
        ui.SetScrollOffset(a.S(0), a.N(1));
        return a.Nil();
    });
    add("ui_popup_open", 3, [](UISystem &ui, const Args &a) {
        ui.OpenPopup(a.S(0), a.N(1), a.N(2));
        return a.Nil();
    });
    add("ui_context_menu", 1,
        [](UISystem &ui, const Args &a) { return a.Bool(ui.ContextMenu(a.S(0))); });
    add("ui_popup", 3, [](UISystem &ui, const Args &a) {
        std::vector<std::string> items;
        for (int i = 3; i < a.count; ++i)
            items.push_back(a.S(i));
        return a.Number(static_cast<float>(ui.Popup(a.S(0), items, a.N(1), a.N(2))));
    });
    add("ui_focus", 0, [](UISystem &ui, const Args &a) { return a.String(ui.FocusedWidget()); });
    add("ui_list_begin", 4, [](UISystem &ui, const Args &a) {
        return a.Number(static_cast<float>(
            ui.ListBegin(a.S(0), a.N(1), static_cast<int>(a.N(2)), a.N(3)).first));
    });
    add("ui_list_count", 0,
        [](UISystem &ui, const Args &a) { return a.Number(static_cast<float>(ui.ListCount())); });
    add("ui_list_end", 0, [](UISystem &ui, const Args &a) {
        ui.ListEnd();
        return a.Nil();
    });
    add("ui_tween", 4, [](UISystem &ui, const Args &a) {
        return a.Number(ui.Tween(a.S(0), a.N(1), a.N(2), a.N(3), a.S(4, "linear")));
    });
    add("ui_set_page", 2, [](UISystem &ui, const Args &a) {
        ui.SetPage(a.S(0), static_cast<int>(a.N(1)));
        return a.Nil();
    });
    add("ui_page", 1,
        [](UISystem &ui, const Args &a) { return a.Number(static_cast<float>(ui.Page(a.S(0)))); });
    add("ui_page_begin", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.PageBegin(a.S(0), static_cast<int>(a.N(1))));
    });
    add("ui_page_end", 0, [](UISystem &ui, const Args &a) {
        ui.PageEnd();
        return a.Nil();
    });

    add("ui_text", 1, [](UISystem &ui, const Args &a) {
        const std::string mode = a.S(2, "wrap");
        const auto overflow = mode == "ellipsis" ? UITextOverflow::Ellipsis :
            mode == "shrink" ? UITextOverflow::Shrink : mode == "clip" ? UITextOverflow::Clip : UITextOverflow::Wrap;
        return a.Number(
            ui.Text(a.S(0), a.N(1, 0), overflow, static_cast<int>(a.N(3)), a.C(4), a.N(8, 0.35f)));
    });
    add("ui_scroll_end", 0, [](UISystem &ui, const Args &a) { ui.ScrollBoxEnd(); return a.Number(0.0f); });
    add("ui_scroll_content_h", 1, [](UISystem &ui, const Args &a) { return a.Number(ui.ScrollContentHeight(a.S(0))); });
    add("ui_scroll_offset", 1, [](UISystem &ui, const Args &a) { return a.Number(ui.ScrollOffset(a.S(0))); });
    add("ui_layout_token", 1, [](UISystem &ui, const Args &a) { return a.Number(ui.LayoutToken(a.S(0))); });
    add("ui_set_layout_token", 2, [](UISystem &ui, const Args &a) { return a.Bool(ui.SetLayoutToken(a.S(0), a.N(1))); });
    add("ui_set_audit", 1, [](UISystem &ui, const Args &a) { ui.SetAudit(a.B(0)); return a.Nil(); });
    add("ui_overflow_count", 0, [](UISystem &ui, const Args &a) { return a.Number(static_cast<float>(ui.OverflowCount())); });
    add("ui_panel", 0, [](UISystem &ui, const Args &a) {
        if (a.count == 0)
            ui.ThemedPanel();
        else
            ui.Panel(a.C(0));
        return a.Nil();
    });
    add("ui_button", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.Button(a.S(0), a.S(1), a.N(2, 0)));
    });
    add("ui_slider", 4, [](UISystem &ui, const Args &a) {
        return a.Number(ui.Slider(a.S(0), a.N(1), a.N(2), a.N(3)));
    });
    add("ui_checkbox", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.Checkbox(a.S(0), a.B(1), a.S(2), a.N(3, 0)));
    });
    add("ui_text_input", 1, [](UISystem &ui, const Args &a) {
        const std::size_t mc = (a.count > 1 && a.N(1) > 0) ? static_cast<std::size_t>(a.N(1)) : 24;
        return a.Bool(ui.TextInput(a.S(0), mc));
    });
    add("ui_text_get", 1, [](UISystem &ui, const Args &a) { return a.String(ui.TextValue(a.S(0))); });
    add("ui_text_set", 2, [](UISystem &ui, const Args &a) { ui.SetTextValue(a.S(0), a.S(1)); return a.Nil(); });
    add("ui_bar", 1, [](UISystem &ui, const Args &a) {
        const Color col = a.count >= 5 ? a.C(1) : Color{0.80f, 0.66f, 0.38f, 1.0f};
        ui.ProgressBar(a.N(0), col);
        return a.Nil();
    });
    add("ui_radio", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.RadioButton(a.S(0), a.B(1), a.S(2), a.N(3, 0)));
    });
    add("ui_combo", 3, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.ComboBegin(a.S(0), a.S(1), a.B(2), a.N(3, 0)));
    });
    add("ui_combo_item", 3, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.ComboItem(a.S(0), a.S(1), a.B(2), a.N(3, 0)));
    });
    add("ui_window", 2,
        [](UISystem &ui, const Args &a) { return a.Bool(ui.Window(a.S(0), a.S(1), a.N(2, 0))); });
    add("ui_tab", 3, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.Tab(a.S(0), a.S(1), a.B(2), a.N(3, 0)));
    });
    add("ui_tree", 3, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.Tree(a.S(0), a.S(1), a.B(2), a.N(3, 0)));
    });
    add("ui_tip", 1, [](UISystem &ui, const Args &a) { ui.Tip(a.S(0)); return a.Nil(); });
    add("ui_tip_draw", 0, [](UISystem &ui, const Args &a) { ui.DrawTooltip(); return a.Nil(); });
    add("ui_set_tip_delay", 1, [](UISystem &ui, const Args &a) { ui.SetTipDelay(a.N(0)); return a.Nil(); });
    add("ui_hovered", 1, [](UISystem &ui, const Args &a) { return a.Bool(ui.IsHovered(a.S(0))); });
    add("ui_text_focused", 0, [](UISystem &ui, const Args &a) { return a.String(ui.FocusedTextInput()); });
    add("ui_set_origin", 2, [](UISystem &ui, const Args &a) { ui.SetWorldOrigin({a.N(0), a.N(1)}); return a.Nil(); });

    // Two-Pass Auto-Layout APIs
    add("ui_root_begin", 4, [](UISystem &ui, const Args &a) {
        ui.RootBegin(a.N(0), a.N(1), a.SizeSpec(2, UISize::Auto()), a.SizeSpec(3, UISize::Auto()),
                     a.N(4, 0.0f), a.count <= 5 || a.B(5));
        return a.Nil();
    });
    add("ui_root_anchor", 4, [](UISystem &ui, const Args &a) {
        ui.RootAnchorBegin(a.S(0), a.S(1), a.SizeSpec(2, UISize::Auto()), a.SizeSpec(3, UISize::Auto()),
                           a.N(4, 0.0f), a.N(5, 0.0f), a.N(6, 0.0f),
                           a.count <= 7 || a.B(7), a.count <= 8 || a.B(8));
        return a.Nil();
    });
    add("ui_root_end", 0, [](UISystem &ui, const Args &a) { ui.RootEnd(); return a.Nil(); });
    add("ui_vstack", 0, [](UISystem &ui, const Args &a) {
        ui.VStackBegin(a.count > 0 ? a.N(0) : -1.0f, a.N(1, 0.0f),
                       a.AxisAlign(2, UIAxisAlign::Stretch));
        return a.Nil();
    });
    add("ui_vstack_end", 0, [](UISystem &ui, const Args &a) { ui.StackEnd(); return a.Nil(); });
    add("ui_hstack", 0, [](UISystem &ui, const Args &a) {
        ui.HStackBegin(a.count > 0 ? a.N(0) : -1.0f, a.N(1, 0.0f),
                       a.AxisAlign(2, UIAxisAlign::Center));
        return a.Nil();
    });
    add("ui_hstack_end", 0, [](UISystem &ui, const Args &a) { ui.StackEnd(); return a.Nil(); });
    add("ui_card", 0, [](UISystem &ui, const Args &a) {
        const float pad = a.count > 0 ? a.N(0) : -1.0f;
        const float gap = a.count > 1 ? a.N(1) : -1.0f;
        if (a.count >= 6) {
            const Color brd = a.count >= 10 ? a.C(6) : ui.ThemeColor("border");
            ui.CardBegin(a.C(2), brd, pad, gap);
        } else {
            ui.CardBegin(pad, gap);
        }
        return a.Nil();
    });
    add("ui_card_end", 0, [](UISystem &ui, const Args &a) { ui.CardEnd(); return a.Nil(); });
    add("ui_table_begin", 3, [](UISystem &ui, const Args &a) {
        std::vector<UISize> cols;
        for (int i = 3; i < a.count; ++i) cols.push_back(a.SizeSpec(i, UISize::Auto()));
        ui.TableBegin(a.S(0), cols, a.N(1), a.N(2));
        return a.Nil();
    });
    add("ui_table_col_limits", 3, [](UISystem &ui, const Args &a) {
        if (a.N(0) >= 0) ui.TableColLimits(static_cast<std::size_t>(a.N(0)), a.N(1), a.N(2));
        return a.Nil();
    });
    add("ui_table_row", 0, [](UISystem &ui, const Args &a) {
        ui.TableRowBegin(a.AxisAlign(0, UIAxisAlign::Center));
        return a.Nil();
    });
    add("ui_table_row_end", 0, [](UISystem &ui, const Args &a) { ui.TableRowEnd(); return a.Nil(); });
    add("ui_cell", 0, [](UISystem &ui, const Args &a) { ui.TableCellBegin(a.N(0, 0.0f)); return a.Nil(); });
    add("ui_cell_end", 0, [](UISystem &ui, const Args &a) { ui.TableCellEnd(); return a.Nil(); });
    add("ui_table_end", 0, [](UISystem &ui, const Args &a) { ui.TableEnd(); return a.Nil(); });
    add("ui_scroll", 1, [](UISystem &ui, const Args &a) {
        ui.ScrollBoxBegin(a.S(0), a.count > 1 ? a.SizeSpec(1, UISize::Grow()) : UISize::Grow());
        return a.Nil();
    });
    add("ui_flow", 0, [](UISystem &ui, const Args &a) {
        ui.FlowBoxBegin(a.count > 0 ? a.N(0) : -1.0f, a.count > 1 ? a.N(1) : -1.0f);
        return a.Nil();
    });
    add("ui_flow_end", 0, [](UISystem &ui, const Args &a) { ui.FlowBoxEnd(); return a.Nil(); });
    add("ui_canvas", 0, [](UISystem &ui, const Args &a) {
        ui.CanvasBegin(a.SizeSpec(0, UISize::Auto()), a.SizeSpec(1, UISize::Auto()), a.N(2, 0.0f));
        return a.Nil();
    });
    add("ui_canvas_end", 0, [](UISystem &ui, const Args &a) { ui.CanvasEnd(); return a.Nil(); });
    add("ui_spacer", 0, [](UISystem &ui, const Args &a) {
        ui.Spacer(a.count > 0 ? a.N(0) : -1.0f);
        return a.Nil();
    });
    add("ui_divider", 0, [](UISystem &ui, const Args &a) {
        const Color c = a.count >= 4 ? a.C(0) : ui.ThemeColor("border");
        const float th = a.count >= 5 ? a.N(4) : (a.count == 1 ? a.N(0) : 1.0f);
        ui.Divider(c, th);
        return a.Nil();
    });
    add("ui_next_size", 2, [](UISystem &ui, const Args &a) {
        ui.NextSize(a.SizeSpec(0, UISize::Auto()), a.SizeSpec(1, UISize::Auto()));
        return a.Nil();
    });
    add("ui_next_width", 1, [](UISystem &ui, const Args &a) {
        ui.NextWidth(a.SizeSpec(0, UISize::Auto()));
        return a.Nil();
    });
    add("ui_next_height", 1, [](UISystem &ui, const Args &a) {
        ui.NextHeight(a.SizeSpec(0, UISize::Auto()));
        return a.Nil();
    });
    add("ui_next_grow", 0, [](UISystem &ui, const Args &a) {
        ui.NextGrow(a.count > 0 ? a.N(0) : 1.0f);
        return a.Nil();
    });
    add("ui_next_align", 1, [](UISystem &ui, const Args &a) {
        ui.NextAlign(a.AxisAlign(0, UIAxisAlign::Center));
        return a.Nil();
    });
    add("ui_next_main_align", 1, [](UISystem &ui, const Args &a) {
        ui.NextMainAlign(a.AxisAlign(0, UIAxisAlign::Start));
        return a.Nil();
    });
    add("ui_next_pad", 4, [](UISystem &ui, const Args &a) {
        ui.NextPad(a.N(0), a.N(1), a.N(2), a.N(3));
        return a.Nil();
    });
    add("ui_next_shrink", 0, [](UISystem &ui, const Args &a) {
        ui.NextShrink(a.count > 0 ? a.N(0) : 1.0f);
        return a.Nil();
    });
    add("ui_next_aspect", 1, [](UISystem &ui, const Args &a) {
        ui.NextAspect(a.N(0));
        return a.Nil();
    });
    add("ui_next_span", 1, [](UISystem &ui, const Args &a) {
        ui.NextSpan(a.count > 0 ? static_cast<int>(a.I(0)) : 1);
        return a.Nil();
    });
    add("ui_next_margin", 1, [](UISystem &ui, const Args &a) {
        const float l = a.N(0);
        const float t = a.count > 1 ? a.N(1) : l;
        const float r = a.count > 2 ? a.N(2) : l;
        const float b = a.count > 3 ? a.N(3) : t;
        ui.NextMargin(l, t, r, b);
        return a.Nil();
    });
    add("ui_next_bg", 4, [](UISystem &ui, const Args &a) {
        ui.NextBg(a.C(0), a.count > 4 ? a.N(4) : 0.0f);
        return a.Nil();
    });
    add("ui_next_border", 4, [](UISystem &ui, const Args &a) {
        ui.NextBorder(a.C(0), a.count > 4 ? a.N(4) : 1.0f);
        return a.Nil();
    });
    add("ui_next_radius", 1, [](UISystem &ui, const Args &a) {
        ui.NextRadius(a.N(0));
        return a.Nil();
    });
    add("ui_next_shadow", 0, [](UISystem &ui, const Args &a) {
        ui.NextShadow(a.N(0, 4.0f), a.N(1, 6.0f), a.N(2, 0.35f));
        return a.Nil();
    });
    add("ui_next_alpha", 1, [](UISystem &ui, const Args &a) {
        ui.NextAlpha(a.N(0, 1.0f));
        return a.Nil();
    });
    add("ui_next_anim", 1, [](UISystem &ui, const Args &a) {
        ui.NextTransition(a.S(0), a.N(1, 0.18f));
        return a.Nil();
    });
    add("ui_zstack", 0, [](UISystem &ui, const Args &a) {
        ui.ZStackBegin(a.N(0, 0.0f));
        return a.Nil();
    });
    add("ui_zstack_end", 0, [](UISystem &ui, const Args &a) { ui.ZStackEnd(); return a.Nil(); });
    add("ui_overlay", 0, [](UISystem &ui, const Args &a) {
        ui.OverlayBegin(a.S(0, "right"), a.S(1, "top"), a.N(2, 0.0f), a.N(3, 0.0f));
        return a.Nil();
    });
    add("ui_overlay_end", 0, [](UISystem &ui, const Args &a) { ui.OverlayEnd(); return a.Nil(); });
    add("ui_anchor_to", 1, [](UISystem &ui, const Args &a) {
        ui.AnchorToBegin(a.S(0), a.S(1, "bottom_start"), a.N(2, 4.0f),
                         a.SizeSpec(3, UISize::Auto()), a.SizeSpec(4, UISize::Auto()));
        return a.Nil();
    });
    add("ui_anchor_to_end", 0, [](UISystem &ui, const Args &a) { ui.AnchorToEnd(); return a.Nil(); });
    add("ui_grid_begin", 1, [](UISystem &ui, const Args &a) {
        ui.GridBegin(a.N(0), a.N(1, -1.0f), a.N(2, -1.0f), a.N(3, 0.0f));
        return a.Nil();
    });
    add("ui_grid_end", 0, [](UISystem &ui, const Args &a) { ui.GridEnd(); return a.Nil(); });
    add("ui_scroll_xy", 1, [](UISystem &ui, const Args &a) {
        ui.ScrollBoxBegin(a.S(0), a.SizeSpec(1, UISize::Grow()), a.SizeSpec(2, UISize::Grow()),
                          a.ScrollDir(3));
        return a.Nil();
    });
    add("ui_scroll_x", 1, [](UISystem &ui, const Args &a) {
        return a.Number(ui.ScrollOffsetX(a.S(0)));
    });
    add("ui_scroll_content_w", 1, [](UISystem &ui, const Args &a) {
        return a.Number(ui.ScrollContentWidth(a.S(0)));
    });
    add("ui_set_scroll_x", 2, [](UISystem &ui, const Args &a) {
        ui.SetScrollOffsetX(a.S(0), a.N(1));
        return a.Nil();
    });
    add("ui_virtual_begin", 3, [](UISystem &ui, const Args &a) {
        const int tot = a.count > 1 ? static_cast<int>(a.I(1)) : 0;
        const int ov = a.count > 3 ? static_cast<int>(a.I(3)) : 1;
        const auto vr = ui.VirtualBegin(a.S(0), tot, a.N(2, 24.0f), ov);
        return a.Number(static_cast<float>(vr.count));
    });
    add("ui_virtual_first", 0, [](UISystem &ui, const Args &a) {
        return a.Number(static_cast<float>(ui.LastVirtualRange().first));
    });
    add("ui_virtual_end", 0, [](UISystem &ui, const Args &a) { ui.VirtualEnd(); return a.Nil(); });
    add("ui_cache_begin", 2, [](UISystem &ui, const Args &a) {
        const std::uint64_t h = a.count > 1 ? static_cast<std::uint64_t>(a.I(1)) : 0;
        return a.Bool(ui.CachedSubtreeBegin(a.S(0), h));
    });
    add("ui_cache_end", 0, [](UISystem &ui, const Args &a) { ui.CachedSubtreeEnd(); return a.Nil(); });
    add("ui_push_id", 1, [](UISystem &ui, const Args &a) { ui.PushID(a.S(0)); return a.Nil(); });
    add("ui_pop_id", 0, [](UISystem &ui, const Args &a) { ui.PopID(); return a.Nil(); });
    add("ui_focus_scope_begin", 1, [](UISystem &ui, const Args &a) {
        ui.FocusScopeBegin(a.S(0), a.count <= 1 || a.B(1));
        return a.Nil();
    });
    add("ui_focus_scope_end", 0, [](UISystem &ui, const Args &a) { ui.FocusScopeEnd(); return a.Nil(); });
    add("ui_inspector", 0, [](UISystem &ui, const Args &a) {
        if (a.count > 0) ui.SetInspector(a.B(0));
        else ui.ToggleInspector();
        return a.Bool(ui.IsInspectorEnabled());
    });
    add("ui_ime_rect", 1, [](UISystem &ui, const Args &a) {
        const Rect r = ui.ImeCursorRect();
        const std::string f = a.S(0);
        return a.Number(f == "x" ? r.x : f == "y" ? r.y : f == "w" ? r.width : f == "h" ? r.height : 0.0f);
    });
    add("ui_remember_box", 1, [](UISystem &ui, const Args &a) {
        ui.RememberBox(a.S(0));
        return a.Nil();
    });
    add("ui_named", 2, [](UISystem &ui, const Args &a) {
        const Rect r = ui.NamedRect(a.S(0));
        const std::string f = a.S(1);
        return a.Number(f == "x" ? r.x : f == "y" ? r.y : f == "w" ? r.width : f == "h" ? r.height : 0.0f);
    });
    add("ui_align_begin", 1, [](UISystem &ui, const Args &a) {
        ui.BeginAlignGroup(a.S(0), a.S(1, "top|height|no_overlap"));
        return a.Nil();
    });
    add("ui_align_end", 0, [](UISystem &ui, const Args &a) { ui.EndAlignGroup(); return a.Nil(); });
    add("ui_in_auto", 0, [](UISystem &ui, const Args &a) { return a.Bool(ui.InAutoLayout()); });
    add("ui_fill_rect", 8, [](UISystem &ui, const Args &a) {
        const Color brd = a.count >= 12 ? a.C(8) : Color::Clear();
        ui.FillRect(a.N(0), a.N(1), a.N(2), a.N(3), a.C(4), brd);
        return a.Nil();
    });
    add("ui_btn", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.Button(a.S(0), a.S(1), a.N(2, 0)));
    });
    add("ui_pbar", 1, [](UISystem &ui, const Args &a) {
        const Color col = a.count >= 5 ? a.C(1) : Color{0.80f, 0.66f, 0.38f, 1.0f};
        ui.ProgressBar(a.N(0), col);
        return a.Nil();
    });
    add("ui_token", 1, [](UISystem &ui, const Args &a) { return a.Number(ui.LayoutToken(a.S(0))); });
    add("ui_set_token", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.SetLayoutToken(a.S(0), a.N(1)));
    });
    add("ui_logical_w", 0, [](UISystem &ui, const Args &a) { return a.Number(ui.LogicalWidth()); });
    add("ui_logical_h", 0, [](UISystem &ui, const Args &a) { return a.Number(ui.LogicalHeight()); });
    add("ui_grid_cols_begin", 1, [](UISystem &ui, const Args &a) {
        ui.GridColumnsBegin(a.I(0), a.N(1, -1.0f), a.N(2, -1.0f), a.N(3, 0.0f));
        return a.Nil();
    });
    add("ui_next_row_span", 1, [](UISystem &ui, const Args &a) {
        ui.NextRowSpan(a.I(0));
        return a.Nil();
    });
    add("ui_next_gradient", 8, [](UISystem &ui, const Args &a) {
        ui.NextGradient(a.C(0), a.C(4), a.B(8));
        return a.Nil();
    });
    add("ui_next_blur", 0, [](UISystem &ui, const Args &a) {
        ui.NextBackdropBlur(a.N(0, 4.0f));
        return a.Nil();
    });
    add("ui_next_clip", 0, [](UISystem &ui, const Args &a) {
        ui.NextClip(a.count <= 0 || a.B(0));
        return a.Nil();
    });
    add("ui_next_dir", 1, [](UISystem &ui, const Args &a) {
        ui.NextDirection(a.S(0) == "rtl" ? UILayoutDirection::RTL : UILayoutDirection::LTR);
        return a.Nil();
    });
    add("ui_dir_begin", 1, [](UISystem &ui, const Args &a) {
        ui.LayoutDirectionBegin(a.S(0) == "rtl" ? UILayoutDirection::RTL : UILayoutDirection::LTR);
        return a.Nil();
    });
    add("ui_dir_end", 0, [](UISystem &ui, const Args &a) { ui.LayoutDirectionEnd(); return a.Nil(); });
    add("ui_safe_area_begin", 0, [](UISystem &ui, const Args &a) {
        ui.SafeAreaBegin(a.N(0, 0.0f));
        return a.Nil();
    });
    add("ui_safe_area_end", 0, [](UISystem &ui, const Args &a) { ui.SafeAreaEnd(); return a.Nil(); });
    add("ui_set_safe_area", 4, [](UISystem &ui, const Args &a) {
        ui.SetSafeAreaInsets(a.N(0), a.N(1), a.N(2), a.N(3));
        return a.Nil();
    });
    add("ui_next_placeholder", 1, [](UISystem &ui, const Args &a) {
        ui.NextPlaceholder(a.S(0));
        return a.Nil();
    });
    add("ui_next_tooltip", 1, [](UISystem &ui, const Args &a) {
        ui.NextTooltip(a.S(0));
        return a.Nil();
    });
    add("ui_next_semantics", 1, [](UISystem &ui, const Args &a) {
        ui.NextSemantics(a.S(0), a.S(1), a.S(2), a.S(3));
        return a.Nil();
    });
    add("ui_next_visible", 1, [](UISystem &ui, const Args &a) { ui.NextVisible(a.B(0)); return a.Nil(); });
    add("ui_next_enabled", 1, [](UISystem &ui, const Args &a) { ui.NextEnabled(a.B(0)); return a.Nil(); });
    add("ui_focus_request", 1, [](UISystem &ui, const Args &a) { ui.RequestFocus(a.S(0)); return a.Nil(); });
    add("ui_focus_clear", 0, [](UISystem &ui, const Args &a) { ui.ClearFocus(); return a.Nil(); });
    add("ui_scroll_to", 1, [](UISystem &ui, const Args &a) {
        ui.ScrollToWidget(a.S(0), a.count <= 1 || a.B(1));
        return a.Nil();
    });
    add("ui_drag_source", 3, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.DragSourceBegin(a.S(0), a.S(1), a.S(2)));
    });
    add("ui_drag_source_end", 0, [](UISystem &ui, const Args &a) { ui.DragSourceEnd(); return a.Nil(); });
    add("ui_drag_preview", 0, [](UISystem &ui, const Args &a) { return a.Bool(ui.DragPreviewBegin()); });
    add("ui_drag_preview_end", 0, [](UISystem &ui, const Args &a) { ui.DragPreviewEnd(); return a.Nil(); });
    add("ui_drop_target", 1, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.DropTargetBegin(a.S(0), a.S(1)));
    });
    add("ui_drop_target_end", 0, [](UISystem &ui, const Args &a) { ui.DropTargetEnd(); return a.Nil(); });
    add("ui_is_dragging", 0, [](UISystem &ui, const Args &a) { return a.Bool(ui.IsDragging()); });
    add("ui_drag_type", 0, [](UISystem &ui, const Args &a) { return a.String(ui.ActiveDragType()); });
    add("ui_drag_payload", 0, [](UISystem &ui, const Args &a) { return a.String(ui.ActiveDragPayload()); });
    add("ui_is_drop_hovered", 1, [](UISystem &ui, const Args &a) { return a.Bool(ui.IsDropHovered(a.S(0))); });
    add("ui_drop_payload", 1, [](UISystem &ui, const Args &a) { return a.String(ui.DroppedPayload(a.S(0))); });
    add("ui_menubar_begin", 0, [](UISystem &ui, const Args &a) { ui.MenuBarBegin(); return a.Nil(); });
    add("ui_menubar_end", 0, [](UISystem &ui, const Args &a) { ui.MenuBarEnd(); return a.Nil(); });
    add("ui_menu_begin", 2, [](UISystem &ui, const Args &a) { return a.Bool(ui.MenuBegin(a.S(0), a.S(1))); });
    add("ui_menu_end", 0, [](UISystem &ui, const Args &a) { ui.MenuEnd(); return a.Nil(); });
    add("ui_menu_item", 2, [](UISystem &ui, const Args &a) {
        return a.Bool(ui.MenuItem(a.S(0), a.S(1), a.S(2), a.B(3)));
    });
    add("ui_menu_separator", 0, [](UISystem &ui, const Args &a) { ui.MenuSeparator(); return a.Nil(); });
    add("ui_cursor_shape", 0, [](UISystem &ui, const Args &a) {
        return a.Number(static_cast<float>(ui.DesiredCursorShape()));
    });
    add("ui_pinch_delta", 0, [](UISystem &ui, const Args &a) { return a.Number(ui.PinchDelta()); });
    add("ui_semantic_json", 0, [](UISystem &ui, const Args &a) { return a.String(ui.SemanticJson()); });
}

void RegisterLineApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "draw_line", false,
        std::function<void(fakelua::State *, double, double, double, double,
                           double, double, double, double)>(
            [engine](fakelua::State *, double x1, double y1, double x2, double y2,
                     double r, double g, double b, double a) {
                engine->GetRenderer().DrawLine(
                    static_cast<float>(x1), static_cast<float>(y1),
                    static_cast<float>(x2), static_cast<float>(y2),
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_rect_outline", false,
        std::function<void(fakelua::State *, double, double, double, double,
                           double, double, double, double)>(
            [engine](fakelua::State *, double x, double y, double w, double h,
                     double r, double g, double b, double a) {
                engine->GetRenderer().DrawRectOutline(
                    {static_cast<float>(x), static_cast<float>(y),
                     static_cast<float>(w), static_cast<float>(h)},
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_circle_outline", false,
        std::function<void(fakelua::State *, double, double, double, std::int64_t,
                           double, double, double, double)>(
            [engine](fakelua::State *, double cx, double cy, double radius,
                     std::int64_t segments, double r, double g, double b, double a) {
                engine->GetRenderer().DrawCircleOutline(
                    static_cast<float>(cx), static_cast<float>(cy),
                    static_cast<float>(radius), static_cast<int>(segments),
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)});
            }));
}

void RegisterTextApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "draw_text", false,
        std::function<double(fakelua::State *, std::string_view, double, double, double,
                             double, double, double, double)>(
            [engine](fakelua::State *, std::string_view text, double x, double y, double scale,
                     double r, double g, double b, double a) -> double {
                return static_cast<double>(engine->GetRenderer().DrawText(
                    text, static_cast<float>(x), static_cast<float>(y), static_cast<float>(scale),
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)}));
            }));

    fakelua::RegisterNativeFunction(
        state, "text_width", false,
        std::function<double(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view text, double scale) -> double {
                return static_cast<double>(
                    engine->GetRenderer().MeasureText(text, static_cast<float>(scale)));
            }));

    // Replace the UI font with a TTF/OTF (UTF-8 + on-demand CJK glyph cache).
    fakelua::RegisterNativeFunction(
        state, "font_load", false,
        std::function<bool(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view path, double pixel_height) -> bool {
                return engine->GetRenderer().LoadFont(
                    std::string(path), static_cast<float>(pixel_height));
            }));

    fakelua::RegisterNativeFunction(
        state, "text_line_height", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double {
                return static_cast<double>(engine->GetRenderer().TextLineHeight());
            }));

    // Fallback faces: glyphs missing from the primary font are found here.
    fakelua::RegisterNativeFunction(
        state, "font_add_fallback", false,
        std::function<bool(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view path, double pixel_height) {
                return engine->GetRenderer().AddFallbackFont(
                    std::string(path), static_cast<float>(pixel_height));
            }));
    fakelua::RegisterNativeFunction(
        state, "font_clear_fallbacks", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) {
                engine->GetRenderer().ClearFallbackFonts();
            }));
    fakelua::RegisterNativeFunction(
        state, "font_face_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetRenderer().FontFaceCount());
            }));
    fakelua::RegisterNativeFunction(
        state, "font_face_path", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                return engine->GetRenderer().FontFacePath(
                    static_cast<std::size_t>(index));
            }));
    fakelua::RegisterNativeFunction(
        state, "font_has_glyph", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view text) -> bool {
                return engine->GetRenderer().HasGlyph(FirstCodepoint(text));
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_text_rotated", false,
        std::function<double(fakelua::State *, std::string_view, double, double,
                             double, double, double, double, double, double)>(
            [engine](fakelua::State *, std::string_view text, double x, double y,
                     double scale, double angle, double r, double g, double b,
                     double a) -> double {
                return static_cast<double>(engine->GetRenderer().DrawTextRotated(
                    text, static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(scale), static_cast<float>(angle),
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)}));
            }));

    // Shrink-to-fit single line: scale drops until the text fits max_w.
    fakelua::RegisterNativeFunction(
        state, "draw_text_shadow", false,
        std::function<double(fakelua::State *, std::string_view, double, double,
                             double, double, double, double, double, double,
                             double, double, double, double, double)>(
            [engine](fakelua::State *, std::string_view text, double x, double y,
                     double scale, double dx, double dy, double sr, double sg,
                     double sb, double sa, double r, double g, double b,
                     double a) -> double {
                return static_cast<double>(engine->GetRenderer().DrawTextShadow(
                    text, static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(scale), static_cast<float>(dx),
                    static_cast<float>(dy),
                    Color{static_cast<float>(sr), static_cast<float>(sg),
                          static_cast<float>(sb), static_cast<float>(sa)},
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)}));
            }));
    fakelua::RegisterNativeFunction(
        state, "draw_text_outline", false,
        std::function<double(fakelua::State *, std::string_view, double, double,
                             double, double, double, double, double, double,
                             double, double, double, double)>(
            [engine](fakelua::State *, std::string_view text, double x, double y,
                     double scale, double thickness, double or_, double og,
                     double ob, double oa, double r, double g, double b,
                     double a) -> double {
                return static_cast<double>(engine->GetRenderer().DrawTextOutline(
                    text, static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(scale), static_cast<float>(thickness),
                    Color{static_cast<float>(or_), static_cast<float>(og),
                          static_cast<float>(ob), static_cast<float>(oa)},
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)}));
            }));

    // Shrink-to-fit single line: scale drops until the text fits max_w.
    fakelua::RegisterNativeFunction(
        state, "draw_text_fit", false,
        std::function<double(fakelua::State *, std::string_view, double, double,
                             double, double, double, double, double, double,
                             double)>(
            [engine](fakelua::State *, std::string_view text, double x, double y,
                     double max_w, double scale, double min_scale, double r,
                     double g, double b, double a) -> double {
                return static_cast<double>(engine->GetRenderer().DrawTextFit(
                    text, static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(max_w), static_cast<float>(scale),
                    static_cast<float>(min_scale),
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)}));
            }));

    // Aligned, word-wrapped text. align: 0 left / 1 center / 2 right; the box
    // top-left is (x, y) and its width is wrap_w (0 = single line, aligned
    // around x). Returns the y just below the last line.
    fakelua::RegisterNativeFunction(
        state, "draw_text_ex", false,
        std::function<double(fakelua::State *, std::string_view, double, double, double,
                             double, double, double, double, std::int64_t, double)>(
            [engine](fakelua::State *, std::string_view text, double x, double y, double scale,
                     double r, double g, double b, double a, std::int64_t align,
                     double wrap_w) -> double {
                return static_cast<double>(engine->GetRenderer().DrawTextEx(
                    text, static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(scale), static_cast<int>(align),
                    static_cast<float>(wrap_w),
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)}));
            }));

    // Nine-slice panel: corners keep their source pixel size, edges/center
    // stretch (dialog frames at any size without blur).
    const auto nine_slice = [engine](fakelua::State *, std::int64_t handle, double sx,
                                     double sy, double sw,
                                     double sh, double dx, double dy, double dw, double dh,
                                     double cx, double cy, double r, double g, double b,
                                     double a) {
        const Texture2D *texture =
            engine->GetResources().GetTexture(ResolveTexture(handle));
        if (texture) {
            engine->GetRenderer().DrawNineSlice(
                *texture,
                Rect{static_cast<float>(sx), static_cast<float>(sy),
                     static_cast<float>(sw), static_cast<float>(sh)},
                Rect{static_cast<float>(dx), static_cast<float>(dy),
                     static_cast<float>(dw), static_cast<float>(dh)},
                static_cast<float>(cx), static_cast<float>(cy),
                Color{static_cast<float>(r), static_cast<float>(g),
                      static_cast<float>(b), static_cast<float>(a)});
        }
    };
    fakelua::RegisterNativeFunction(
        state, "draw_nine_slice", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double, double, double, double, double,
                           double, double)>(nine_slice));
    // Untinted convenience overload.
    fakelua::RegisterNativeFunction(
        state, "draw_nine_slice_white", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double, double, double)>(
            [nine_slice](fakelua::State *s, std::int64_t handle, double sx, double sy,
                         double sw, double sh, double dx, double dy, double dw, double dh,
                         double cx, double cy) {
                nine_slice(s, handle, sx, sy, sw, sh, dx, dy, dw, dh, cx, cy,
                           1.0, 1.0, 1.0, 1.0);
            }));

    // Scissor clip in logical points (top-left origin); cleared each frame.
    fakelua::RegisterNativeFunction(
        state, "draw_set_clip", false,
        std::function<void(fakelua::State *, double, double, double, double)>(
            [engine](fakelua::State *, double x, double y, double w, double h) {
                engine->GetRenderer().SetClipRect(Rect{
                    static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(w), static_cast<float>(h)});
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_clear_clip", false,
        std::function<void(fakelua::State *)>([engine](fakelua::State *) {
            engine->GetRenderer().ClearClipRect();
        }));

    // ---- offscreen render targets (Phase 19) --------------------------------
    // Render into a target with rt_begin / rt_end, then blit it with rt_draw.
    // Inside a target, (0,0) is the target's own top-left and 1 unit = 1
    // pixel; rt_clear resets the bound surface (the screen when none is).
    fakelua::RegisterNativeFunction(
        state, "rt_create", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t w, std::int64_t h) -> std::int64_t {
                return engine->GetRenderer().GetRenderTargets().Create(
                    static_cast<int>(w), static_cast<int>(h));
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_destroy", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                Renderer &r = engine->GetRenderer();
                // Destroying the bound surface would leave drawing pointed at
                // a deleted FBO; leave the target first.
                if (r.ActiveRenderTarget() == static_cast<int>(id)) {
                    r.EndRenderTarget();
                }
                r.GetRenderTargets().Destroy(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_valid", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                const RenderTarget *t =
                    engine->GetRenderer().GetRenderTargets().Get(static_cast<int>(id));
                return t != nullptr && t->IsValid();
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_width", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const RenderTarget *t =
                    engine->GetRenderer().GetRenderTargets().Get(static_cast<int>(id));
                return t != nullptr ? t->Width() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_height", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                const RenderTarget *t =
                    engine->GetRenderer().GetRenderTargets().Get(static_cast<int>(id));
                return t != nullptr ? t->Height() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_begin", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                return engine->GetRenderer().BeginRenderTarget(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_end", false,
        std::function<void(fakelua::State *)>([engine](fakelua::State *) {
            engine->GetRenderer().EndRenderTarget();
        }));

    fakelua::RegisterNativeFunction(
        state, "rt_clear", false,
        std::function<void(fakelua::State *, double, double, double, double)>(
            [engine](fakelua::State *, double r, double g, double b, double a) {
                engine->GetRenderer().ClearActiveTarget(Color{
                    static_cast<float>(r), static_cast<float>(g),
                    static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_draw", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double x, double y, double w,
                     double h) {
                engine->GetRenderer().DrawRenderTarget(
                    static_cast<int>(id), static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(w), static_cast<float>(h));
            }));

    // Post-processing present: blit a target across the whole of whatever is
    // being drawn into (the screen, or another target for a ping-pong pass)
    // through a shader. id 0 = the window (never presentable), shader 0 =
    // no override.
    fakelua::RegisterNativeFunction(
        state, "rt_present", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t shader) {
                Shader *program = shader == 0 ? nullptr
                                              : engine->GetRenderer().GetShader(
                                                    static_cast<int>(shader));
                engine->GetRenderer().PresentRenderTarget(static_cast<int>(id),
                                                          program);
            }));

    // --- multi-pass chains (Phase 24) --------------------------------------
    // One ping-pong pass: src -> dst through an optional shader. Refuses
    // src == dst (a surface cannot be sampled while it is being drawn into),
    // the window as either side, and any nesting.
    fakelua::RegisterNativeFunction(
        state, "rt_copy", false,
        std::function<bool(fakelua::State *, std::int64_t, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t src, std::int64_t dst,
                     std::int64_t shader) -> bool {
                Shader *program = shader == 0 ? nullptr
                                              : engine->GetRenderer().GetShader(
                                                    static_cast<int>(shader));
                return engine->GetRenderer().CopyRenderTarget(
                    static_cast<int>(src), static_cast<int>(dst), program);
            }));

    // Reallocate a target at a new size (contents lost). Half- and quarter
    // resolution passes are why this exists.
    fakelua::RegisterNativeFunction(
        state, "rt_resize", false,
        std::function<bool(fakelua::State *, std::int64_t, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t w,
                     std::int64_t h) -> bool {
                return engine->GetRenderer().ResizeRenderTarget(
                    static_cast<int>(id), static_cast<int>(w), static_cast<int>(h));
            }));

    // Point the bound target's canvas camera at a world offset: whole-world
    // draws (map_draw) then render the camera's view into the target, which
    // is what a post-processing pass needs. Returns false when no target is
    // bound.
    fakelua::RegisterNativeFunction(
        state, "rt_camera", false,
        std::function<bool(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double x, double y) -> bool {
                return engine->GetRenderer().SetTargetCamera(
                    static_cast<float>(x), static_cast<float>(y));
            }));

    fakelua::RegisterNativeFunction(
        state, "rt_active", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->GetRenderer().ActiveRenderTarget();
            }));

    // --- mask sampling (Phase 26) ------------------------------------------
    // Read one pixel back out of a target as a single scalar — the query side
    // of an exploration mask, so "has this point been revealed?" is gameplay
    // state rather than pixels nobody can inspect. Returns -1 for anything
    // that is not a real sample (unknown id, out-of-bounds coordinates), which
    // keeps "0 = unexplored" from being confused with "no such target".
    fakelua::RegisterNativeFunction(
        state, "rt_sample", false,
        std::function<double(fakelua::State *, std::int64_t, std::int64_t,
                             std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t x,
                     std::int64_t y) -> double {
                const fake2d::RenderTarget *target =
                    engine->GetRenderer().GetRenderTargets().Get(static_cast<int>(id));
                if (target == nullptr) {
                    return -1.0;
                }
                fake2d::Color px{};
                if (!target->ReadPixel(static_cast<int>(x), static_cast<int>(y), px)) {
                    return -1.0;
                }
                return static_cast<double>(px.r * 0.299f + px.g * 0.587f +
                                           px.b * 0.114f);
            }));
}

void RegisterAudioApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "audio_play", false,
        std::function<void(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view name, double volume) {
                engine->GetAudio().Play(name, static_cast<float>(volume));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_play_pitched", false,
        std::function<void(fakelua::State *, std::string_view, double, double)>(
            [engine](fakelua::State *, std::string_view name, double volume,
                     double pitch) {
                engine->GetAudio().PlayPitched(name, static_cast<float>(volume),
                                               static_cast<float>(pitch));
            }));
    fakelua::RegisterNativeFunction(
        state, "audio_loop", false,
        std::function<void(fakelua::State *, std::string_view, double, double)>(
            [engine](fakelua::State *, std::string_view name, double volume,
                     double pitch) {
                engine->GetAudio().PlayLoop(name, static_cast<float>(volume),
                                            static_cast<float>(pitch));
            }));
    fakelua::RegisterNativeFunction(
        state, "audio_stop", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view name) {
                engine->GetAudio().StopClip(name);
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_enabled", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->GetAudio().IsEnabled(); }));

    // `fade` > 0 cross-fades: the incoming track ramps up while the outgoing
    // one ramps down, so switching never clicks. 0 cuts over.
    fakelua::RegisterNativeFunction(
        state, "audio_music", false,
        std::function<void(fakelua::State *, std::string_view, double, double)>(
            [engine](fakelua::State *, std::string_view name, double volume,
                     double fade) {
                engine->GetAudio().PlayMusic(name, static_cast<float>(volume),
                                             static_cast<float>(fade));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_music_stop", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double fade) {
                engine->GetAudio().StopMusic(static_cast<float>(fade));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_music_fade", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double volume, double seconds) {
                engine->GetAudio().FadeMusicTo(static_cast<float>(volume),
                                               static_cast<float>(seconds));
            }));

    // --- mixing (Phase 22) ---------------------------------------------------
    // Bus ids: 0 master, 1 sfx, 2 music. Every voice is multiplied by its
    // own bus and by master, so effective = voice * bus * master.
    fakelua::RegisterNativeFunction(
        state, "audio_bus_set", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t bus, double volume) {
                engine->GetAudio().SetBusVolume(static_cast<AudioBus>(bus),
                                                static_cast<float>(volume));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_bus_get", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t bus) -> double {
                return engine->GetAudio().BusVolume(static_cast<AudioBus>(bus));
            }));

    // Pause freezes the mix: silence out, and neither cursors nor fades
    // advance, so resuming picks up exactly where it stopped.
    fakelua::RegisterNativeFunction(
        state, "audio_pause", false,
        std::function<void(fakelua::State *, bool)>(
            [engine](fakelua::State *, bool paused) {
                engine->GetAudio().SetPaused(paused);
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_paused", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->GetAudio().IsPaused(); }));

    fakelua::RegisterNativeFunction(
        state, "audio_music_playing", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) {
                return engine->GetAudio().IsMusicPlaying();
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_music_name", false,
        std::function<std::string(fakelua::State *)>(
            [engine](fakelua::State *) -> std::string {
                return std::string(engine->GetAudio().MusicName());
            }));

    // Loudest sample of the last mixed block — drives VU meters. Reads 0
    // when no device is consuming the mixer (headless).
    fakelua::RegisterNativeFunction(
        state, "audio_peak", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double {
                return engine->GetAudio().Peak();
            }));

    // --- positional audio (Phase 23) ---------------------------------------
    // `audio_play_at` places a one-shot in the world; it is panned left/right
    // and attenuated by distance against the listener, and re-evaluated on
    // every audio_listener call, so sounds follow you as you walk past.
    fakelua::RegisterNativeFunction(
        state, "audio_play_at", false,
        std::function<void(fakelua::State *, std::string_view, double, double, double)>(
            [engine](fakelua::State *, std::string_view name, double volume,
                     double x, double y) {
                engine->GetAudio().PlayAt(name, static_cast<float>(volume),
                                          static_cast<float>(x),
                                          static_cast<float>(y));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_listener", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double x, double y) {
                engine->GetAudio().SetListener(static_cast<float>(x),
                                               static_cast<float>(y));
            }));

    // Distance at which a placed voice goes silent (twice it reaches full
    // stereo separation). <= 0 is ignored.
    fakelua::RegisterNativeFunction(
        state, "audio_range", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double max_distance) {
                engine->GetAudio().SetListenerRange(static_cast<float>(max_distance));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_peak_l", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double {
                return engine->GetAudio().PeakLeft();
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_peak_r", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double {
                return engine->GetAudio().PeakRight();
            }));

    // --- decoded files & streamed tracks (Phase 29) -------------------------
    // `audio_load_file` decodes the whole file (WAV/FLAC/MP3/OGG-Vorbis,
    // whatever miniaudio reads) into a clip; `audio_stream` registers the same
    // file without decoding it and reads it in windows as it plays, which is
    // what a long music track wants. Both are played by the existing
    // `audio_music` / `audio_play` — a stream is a clip whose samples arrive
    // on demand.
    fakelua::RegisterNativeFunction(
        state, "audio_load_file", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view name, std::string_view path) {
                return engine->GetAudio().AddClipFile(name, std::string(path));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_stream", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view name, std::string_view path) {
                return engine->GetAudio().AddStream(name, std::string(path));
            }));

    fakelua::RegisterNativeFunction(
        state, "audio_clip_len", false,
        std::function<double(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view name) -> double {
                return engine->GetAudio().ClipDuration(name);
            }));

    // Frames currently buffered: the whole clip for a decoded file, one window
    // for a stream — the tell that a track is really being streamed.
    fakelua::RegisterNativeFunction(
        state, "audio_clip_cached", false,
        std::function<double(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view name) -> double {
                return static_cast<double>(engine->GetAudio().ResidentFrames(name));
            }));
}

void RegisterParticleApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "part_create", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetParticles().CreateEmitter());
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_lifetime", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double lo, double hi) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->lifetime_min = static_cast<float>(lo);
                    cfg->lifetime_max = static_cast<float>(hi);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_speed", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double lo, double hi) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->speed_min = static_cast<float>(lo);
                    cfg->speed_max = static_cast<float>(hi);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_direction", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double angle, double spread) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->angle = static_cast<float>(angle);
                    cfg->spread = static_cast<float>(spread);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_size", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double start, double end) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->start_size = static_cast<float>(start);
                    cfg->end_size = static_cast<float>(end);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_color", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double r, double g, double b,
                     double a_start, double a_end) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->color = Color{static_cast<float>(r), static_cast<float>(g),
                                       static_cast<float>(b), 1.0f};
                    cfg->start_alpha = static_cast<float>(a_start);
                    cfg->end_alpha = static_cast<float>(a_end);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_gravity", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double gx, double gy) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->gravity = {static_cast<float>(gx), static_cast<float>(gy)};
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_drag", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double drag) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->drag = static_cast<float>(drag);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_set_spin", false,
        std::function<void(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double spin) {
                if (ParticleConfig *cfg = engine->GetParticles().Config(static_cast<int>(id))) {
                    cfg->spin = static_cast<float>(spin);
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "part_emit", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t count, double x, double y) {
                engine->GetParticles().Emit(static_cast<int>(id), static_cast<int>(count),
                                            {static_cast<float>(x), static_cast<float>(y)});
            }));

    fakelua::RegisterNativeFunction(
        state, "part_draw", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) {
                engine->GetParticles().Draw(engine->GetRenderer().GetSpriteBatch());
            }));
}

void RegisterDrawApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "draw_quad", false,
        std::function<void(fakelua::State *, double, double, double, double, double, double, double, double)>(
            [engine](fakelua::State *, double x, double y, double w, double h,
                     double r, double g, double b, double a) {
                engine->GetRenderer().DrawQuad(
                    static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(w), static_cast<float>(h),
                    Color{static_cast<float>(r), static_cast<float>(g), static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_quad_rgb", false,
        std::function<void(fakelua::State *, double, double, double, double, double, double, double)>(
            [engine](fakelua::State *, double x, double y, double w, double h,
                     double r, double g, double b) {
                engine->GetRenderer().DrawQuad(
                    static_cast<float>(x), static_cast<float>(y),
                    static_cast<float>(w), static_cast<float>(h),
                    Color{static_cast<float>(r), static_cast<float>(g), static_cast<float>(b), 1.0f});
            }));
}

void RegisterBatchApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "batch_set_sorted", false,
        std::function<void(fakelua::State *, bool)>(
            [engine](fakelua::State *, bool sorted) {
                engine->GetRenderer().SetSortedBatch(sorted);
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_set_layer", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t layer) {
                engine->GetRenderer().SetDrawLayer(static_cast<int>(layer));
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_set_z", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double z) {
                engine->GetRenderer().SetDrawZ(static_cast<float>(z));
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_set_blend", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t mode) {
                // 0 alpha (normal transparency), 1 additive (glow), 2 multiply
                // (masks: result = source * destination). Anything else falls
                // back to alpha rather than picking a random GL state.
                engine->GetRenderer().SetBlendMode(
                    mode == 1 ? BlendMode::Additive
                              : (mode == 2 ? BlendMode::Multiply : BlendMode::Alpha));
            }));
}

void RegisterCameraApi(fakelua::State *state, Engine *engine) {
    Camera2D &camera = engine->GetRenderer().GetCamera();

    fakelua::RegisterNativeFunction(
        state, "camera_set_position", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double x, double y) {
                engine->GetRenderer().GetCamera().SetPosition(static_cast<float>(x), static_cast<float>(y));
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_move", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double dx, double dy) {
                engine->GetRenderer().GetCamera().Move(static_cast<float>(dx), static_cast<float>(dy));
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_set_zoom", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double zoom) {
                engine->GetRenderer().GetCamera().SetZoom(static_cast<float>(zoom));
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_set_rotation", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double radians) {
                engine->GetRenderer().GetCamera().SetRotation(static_cast<float>(radians));
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_x", false,
        std::function<double(fakelua::State *)>(
            [&camera](fakelua::State *) { return static_cast<double>(camera.Position().x); }));

    fakelua::RegisterNativeFunction(
        state, "camera_y", false,
        std::function<double(fakelua::State *)>(
            [&camera](fakelua::State *) { return static_cast<double>(camera.Position().y); }));

    fakelua::RegisterNativeFunction(
        state, "camera_zoom", false,
        std::function<double(fakelua::State *)>(
            [&camera](fakelua::State *) { return static_cast<double>(camera.Zoom()); }));

    fakelua::RegisterNativeFunction(
        state, "camera_rotation", false,
        std::function<double(fakelua::State *)>(
            [&camera](fakelua::State *) { return static_cast<double>(camera.Rotation()); }));

    fakelua::RegisterNativeFunction(
        state, "camera_screen_to_world_x", false,
        std::function<double(fakelua::State *, double, double)>(
            [&camera](fakelua::State *, double sx, double sy) {
                return static_cast<double>(camera.ScreenToWorld({static_cast<float>(sx), static_cast<float>(sy)}).x);
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_screen_to_world_y", false,
        std::function<double(fakelua::State *, double, double)>(
            [&camera](fakelua::State *, double sx, double sy) {
                return static_cast<double>(camera.ScreenToWorld({static_cast<float>(sx), static_cast<float>(sy)}).y);
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_world_to_screen_x", false,
        std::function<double(fakelua::State *, double, double)>(
            [&camera](fakelua::State *, double wx, double wy) {
                return static_cast<double>(camera.WorldToScreen({static_cast<float>(wx), static_cast<float>(wy)}).x);
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_world_to_screen_y", false,
        std::function<double(fakelua::State *, double, double)>(
            [&camera](fakelua::State *, double wx, double wy) {
                return static_cast<double>(camera.WorldToScreen({static_cast<float>(wx), static_cast<float>(wy)}).y);
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_shake", false,
        std::function<void(fakelua::State *, double)>(
            [&camera](fakelua::State *, double trauma) {
                camera.AddTrauma(static_cast<float>(trauma));
            }));

    // ---- Follow / bounds (Phase 16) ---------------------------------------
    // world rectangle the view may never leave; the camera centre is clamped
    // (or centred when the level is smaller than the view on that axis).
    fakelua::RegisterNativeFunction(
        state, "camera_set_bounds", false,
        std::function<void(fakelua::State *, double, double, double, double)>(
            [&camera](fakelua::State *, double x, double y, double w, double h) {
                camera.SetBounds(static_cast<float>(x), static_cast<float>(y),
                                 static_cast<float>(w), static_cast<float>(h));
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_clear_bounds", false,
        std::function<void(fakelua::State *)>([&camera](fakelua::State *) {
            camera.ClearBounds();
        }));

    fakelua::RegisterNativeFunction(
        state, "camera_deadzone", false,
        std::function<void(fakelua::State *, double, double)>(
            [&camera](fakelua::State *, double hw, double hh) {
                camera.SetDeadzone(static_cast<float>(hw), static_cast<float>(hh));
            }));

    // SMB-style scroll lock: while following, the camera never moves left.
    fakelua::RegisterNativeFunction(
        state, "camera_forward_only", false,
        std::function<void(fakelua::State *, bool)>(
            [&camera](fakelua::State *, bool enabled) {
                camera.SetForwardOnlyX(enabled);
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_smoothing", false,
        std::function<void(fakelua::State *, double)>(
            [&camera](fakelua::State *, double rate) {
                camera.SetFollowSmoothing(static_cast<float>(rate));
            }));

    // Smooth follow of a world point (deadzone + smoothing + bounds). The
    // engine supplies the frame delta, so scripts just pass the target.
    fakelua::RegisterNativeFunction(
        state, "camera_follow", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine, &camera](fakelua::State *, double x, double y) {
                camera.Follow(static_cast<float>(x), static_cast<float>(y),
                              static_cast<float>(engine->DeltaTime()));
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_snap", false,
        std::function<void(fakelua::State *, double, double)>(
            [&camera](fakelua::State *, double x, double y) {
                camera.SnapTo({static_cast<float>(x), static_cast<float>(y)});
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_viewport_w", false,
        std::function<double(fakelua::State *)>(
            [&camera](fakelua::State *) {
                return static_cast<double>(camera.ViewportWidth());
            }));

    fakelua::RegisterNativeFunction(
        state, "camera_viewport_h", false,
        std::function<double(fakelua::State *)>(
            [&camera](fakelua::State *) {
                return static_cast<double>(camera.ViewportHeight());
            }));
}

void RegisterSpriteApi(fakelua::State *state, Engine *engine) {
    auto *resources = &engine->GetResources();
    auto *renderer = &engine->GetRenderer();

    fakelua::RegisterNativeFunction(
        state, "sprite_load", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [resources](fakelua::State *, std::string_view path) -> std::int64_t {
                const TextureHandle handle = resources->LoadTexture(std::string(path));
                return handle == kInvalidTextureHandle
                           ? 0
                           : static_cast<std::int64_t>(static_cast<std::uint64_t>(handle));
            }));

    // Pixel-art load: nearest filtering keeps 16x32 sprites crisp when scaled
    // up 3-4x (the default sprite_load is linear, which blurs them).
    fakelua::RegisterNativeFunction(
        state, "sprite_load_nearest", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [resources](fakelua::State *, std::string_view path) -> std::int64_t {
                const TextureHandle handle = resources->LoadTexture(
                    std::string(path), TextureFilter::Nearest);
                return handle == kInvalidTextureHandle
                           ? 0
                           : static_cast<std::int64_t>(static_cast<std::uint64_t>(handle));
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_free", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [resources](fakelua::State *, std::int64_t handle) {
                resources->Release(ResolveTexture(handle));
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_width", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [resources](fakelua::State *, std::int64_t handle) -> std::int64_t {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                return texture ? texture->Width() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_height", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [resources](fakelua::State *, std::int64_t handle) -> std::int64_t {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                return texture ? texture->Height() : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle, double x, double y, double w, double h) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (texture) {
                    renderer->DrawSprite(*texture, static_cast<float>(x), static_cast<float>(y),
                                         static_cast<float>(w), static_cast<float>(h));
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw_tinted", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle, double x, double y, double w, double h,
                                  double r, double g, double b, double a) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (texture) {
                    renderer->DrawSprite(*texture, static_cast<float>(x), static_cast<float>(y),
                                         static_cast<float>(w), static_cast<float>(h),
                                         Color{static_cast<float>(r), static_cast<float>(g),
                                               static_cast<float>(b), static_cast<float>(a)});
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw_region", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle,
                                  double sx, double sy, double sw, double sh,
                                  double dx, double dy, double dw, double dh) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (texture) {
                    renderer->DrawSprite(*texture,
                                         {static_cast<float>(sx), static_cast<float>(sy),
                                          static_cast<float>(sw), static_cast<float>(sh)},
                                         {static_cast<float>(dx), static_cast<float>(dy),
                                          static_cast<float>(dw), static_cast<float>(dh)});
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw_rotated", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle,
                                  double sx, double sy, double sw, double sh,
                                  double dx, double dy, double dw, double dh,
                                  double angle_rad, double ox, double oy) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (texture) {
                    renderer->DrawSpriteRotated(*texture,
                                                {static_cast<float>(sx), static_cast<float>(sy),
                                                 static_cast<float>(sw), static_cast<float>(sh)},
                                                {static_cast<float>(dx), static_cast<float>(dy),
                                                 static_cast<float>(dw), static_cast<float>(dh)},
                                                static_cast<float>(angle_rad),
                                                {static_cast<float>(ox), static_cast<float>(oy)});
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw_rotated_tinted", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double, double, double, double,
                           double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle,
                                  double sx, double sy, double sw, double sh,
                                  double dx, double dy, double dw, double dh,
                                  double angle_rad, double ox, double oy,
                                  double r, double g, double b, double a) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (texture) {
                    renderer->DrawSpriteRotated(*texture,
                                                {static_cast<float>(sx), static_cast<float>(sy),
                                                 static_cast<float>(sw), static_cast<float>(sh)},
                                                {static_cast<float>(dx), static_cast<float>(dy),
                                                 static_cast<float>(dw), static_cast<float>(dh)},
                                                static_cast<float>(angle_rad),
                                                {static_cast<float>(ox), static_cast<float>(oy)},
                                                Color{static_cast<float>(r), static_cast<float>(g),
                                                      static_cast<float>(b), static_cast<float>(a)});
                }
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw_stack", false,
        std::function<void(fakelua::State *, std::int64_t,
                           double, double, double, double,
                           double, double, double,
                           double, double, double, double,
                           double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle,
                                  double sx, double sy, double sw, double sh,
                                  double count, double stride_x, double stride_y,
                                  double x, double y, double w, double h,
                                  double yaw, double tilt, double spacing) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (!texture) {
                    return;
                }
                int n = static_cast<int>(count);
                if (n > 256) {
                    n = 256;
                }
                if (n <= 0) {
                    return;
                }
                std::vector<Rect> srcs(static_cast<std::size_t>(n));
                for (int i = 0; i < n; ++i) {
                    srcs[static_cast<std::size_t>(i)] = {
                        static_cast<float>(sx + stride_x * i),
                        static_cast<float>(sy + stride_y * i),
                        static_cast<float>(sw), static_cast<float>(sh)};
                }
                SpriteStackParams params;
                params.position = {static_cast<float>(x), static_cast<float>(y)};
                params.width = static_cast<float>(w);
                params.height = static_cast<float>(h);
                params.yaw_rad = static_cast<float>(yaw);
                params.tilt_rad = static_cast<float>(tilt);
                params.spacing = static_cast<float>(spacing);
                renderer->DrawSpriteStack(*texture, srcs.data(), n, params);
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw_stack_tinted", false,
        std::function<void(fakelua::State *, std::int64_t,
                           double, double, double, double,
                           double, double, double,
                           double, double, double, double,
                           double, double, double,
                           double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle,
                                  double sx, double sy, double sw, double sh,
                                  double count, double stride_x, double stride_y,
                                  double x, double y, double w, double h,
                                  double yaw, double tilt, double spacing,
                                  double r, double g, double b, double a) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (!texture) {
                    return;
                }
                int n = static_cast<int>(count);
                if (n > 256) {
                    n = 256;
                }
                if (n <= 0) {
                    return;
                }
                std::vector<Rect> srcs(static_cast<std::size_t>(n));
                for (int i = 0; i < n; ++i) {
                    srcs[static_cast<std::size_t>(i)] = {
                        static_cast<float>(sx + stride_x * i),
                        static_cast<float>(sy + stride_y * i),
                        static_cast<float>(sw), static_cast<float>(sh)};
                }
                SpriteStackParams params;
                params.position = {static_cast<float>(x), static_cast<float>(y)};
                params.width = static_cast<float>(w);
                params.height = static_cast<float>(h);
                params.yaw_rad = static_cast<float>(yaw);
                params.tilt_rad = static_cast<float>(tilt);
                params.spacing = static_cast<float>(spacing);
                params.tint = Color{static_cast<float>(r), static_cast<float>(g),
                                    static_cast<float>(b), static_cast<float>(a)};
                renderer->DrawSpriteStack(*texture, srcs.data(), n, params);
            }));

    // Free-corner textured quad: the building block of script-side deform
    // meshes (Live2D-style layered portraits). Corners are screen-space and
    // ordered TL, TR, BR, BL of the source rectangle, so a grid of these
    // quads bends, compresses and shears a layer per vertex.
    fakelua::RegisterNativeFunction(
        state, "sprite_draw_corners", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double, double, double, double,
                           double, double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle, double sx,
                                  double sy, double sw, double sh, double x0,
                                  double y0, double x1, double y1, double x2,
                                  double y2, double x3, double y3, double r,
                                  double g, double b, double a) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (!texture || a <= 0.0) {
                    return;
                }
                const float tw = static_cast<float>(texture->Width());
                const float th = static_cast<float>(texture->Height());
                if (tw <= 0.0f || th <= 0.0f) {
                    return;
                }
                if (sw <= 0.0 || sh <= 0.0) {
                    sx = 0.0;
                    sy = 0.0;
                    sw = tw;
                    sh = th;
                }
                const Vec2 corners[4] = {
                    {static_cast<float>(x0), static_cast<float>(y0)},
                    {static_cast<float>(x1), static_cast<float>(y1)},
                    {static_cast<float>(x2), static_cast<float>(y2)},
                    {static_cast<float>(x3), static_cast<float>(y3)},
                };
                const float u0 = static_cast<float>(sx) / tw;
                const float v0 = static_cast<float>(sy) / th;
                const float u1 = static_cast<float>(sx + sw) / tw;
                const float v1 = static_cast<float>(sy + sh) / th;
                const Vec2 uvs[4] = {{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}};
                renderer->GetSpriteBatch().DrawVertices(
                    *texture, corners, uvs,
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "sprite_draw_flip", false,
        std::function<void(fakelua::State *, std::int64_t, double, double, double, double,
                           double, double, double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle,
                                  double sx, double sy, double sw, double sh,
                                  double dx, double dy, double dw, double dh,
                                  double flip_x, double flip_y) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (texture) {
                    renderer->DrawSpriteFlipped(
                        *texture,
                        {static_cast<float>(sx), static_cast<float>(sy),
                         static_cast<float>(sw), static_cast<float>(sh)},
                        {static_cast<float>(dx), static_cast<float>(dy),
                         static_cast<float>(dw), static_cast<float>(dh)},
                        flip_x != 0.0, flip_y != 0.0);
                }
            }));

    // Mirrored + tinted region: palette swaps and hit flashes on pixel sprites.
    fakelua::RegisterNativeFunction(
        state, "sprite_draw_flip_tinted", false,
        std::function<void(fakelua::State *, std::int64_t,
                           double, double, double, double,
                           double, double, double, double,
                           double, double,
                           double, double, double, double)>(
            [resources, renderer](fakelua::State *, std::int64_t handle,
                                  double sx, double sy, double sw, double sh,
                                  double dx, double dy, double dw, double dh,
                                  double flip_x, double flip_y,
                                  double r, double g, double b, double a) {
                const Texture2D *texture = resources->GetTexture(ResolveTexture(handle));
                if (texture) {
                    renderer->DrawSpriteFlipped(
                        *texture,
                        {static_cast<float>(sx), static_cast<float>(sy),
                         static_cast<float>(sw), static_cast<float>(sh)},
                        {static_cast<float>(dx), static_cast<float>(dy),
                         static_cast<float>(dw), static_cast<float>(dh)},
                        flip_x != 0.0, flip_y != 0.0,
                        Color{static_cast<float>(r), static_cast<float>(g),
                              static_cast<float>(b), static_cast<float>(a)});
                }
            }));
}

void RegisterInputApi(fakelua::State *state, Engine *engine) {
    const Input *input = &engine->GetInput();

    // `--ai`. A demo that already knows how to play itself switches its
    // attract policy on when this reads true; demos that do not are driven by
    // the host, which holds real keys through the Input AI overlay and never
    // asks them anything.
    fakelua::RegisterNativeFunction(
        state, "ai_mode", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->AiInput(); }));

    fakelua::RegisterNativeFunction(
        state, "input_key_down", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [input](fakelua::State *, std::string_view key) { return input->KeyDown(key); }));

    fakelua::RegisterNativeFunction(
        state, "input_key_pressed", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [input](fakelua::State *, std::string_view key) { return input->KeyPressed(key); }));

    fakelua::RegisterNativeFunction(
        state, "input_key_released", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [input](fakelua::State *, std::string_view key) { return input->KeyReleased(key); }));

    // Action mapping: bind keys to names once, then query the action. Rebinding
    // is input_actions_clear() + input_bind() from a settings screen.
    fakelua::RegisterNativeFunction(
        state, "input_bind", false,
        std::function<void(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view action,
                     std::string_view key) {
                engine->GetInput().BindAction(action, key);
            }));
    fakelua::RegisterNativeFunction(
        state, "input_actions_clear", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view action) {
                engine->GetInput().ClearActions(action);
            }));
    fakelua::RegisterNativeFunction(
        state, "input_action_down", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [input](fakelua::State *, std::string_view action) {
                return input->ActionDown(action);
            }));
    fakelua::RegisterNativeFunction(
        state, "input_action_pressed", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [input](fakelua::State *, std::string_view action) {
                return input->ActionPressed(action);
            }));
    fakelua::RegisterNativeFunction(
        state, "input_action_released", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [input](fakelua::State *, std::string_view action) {
                return input->ActionReleased(action);
            }));

    fakelua::RegisterNativeFunction(
        state, "input_mouse_x", false,
        std::function<double(fakelua::State *)>(
            [input](fakelua::State *) { return static_cast<double>(input->MousePosition().x); }));

    fakelua::RegisterNativeFunction(
        state, "input_mouse_y", false,
        std::function<double(fakelua::State *)>(
            [input](fakelua::State *) { return static_cast<double>(input->MousePosition().y); }));

    // Per-frame movement of the cursor. This is what a drag needs: a window,
    // a scrollbar or a node editor all move by the delta, not to the position.
    fakelua::RegisterNativeFunction(
        state, "input_mouse_dx", false,
        std::function<double(fakelua::State *)>(
            [input](fakelua::State *) { return static_cast<double>(input->MouseDelta().x); }));

    fakelua::RegisterNativeFunction(
        state, "input_mouse_dy", false,
        std::function<double(fakelua::State *)>(
            [input](fakelua::State *) { return static_cast<double>(input->MouseDelta().y); }));

    fakelua::RegisterNativeFunction(
        state, "input_mouse_down", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t button) { return input->MouseDown(button); }));

    fakelua::RegisterNativeFunction(
        state, "input_mouse_pressed", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t button) { return input->MousePressed(button); }));

    fakelua::RegisterNativeFunction(
        state, "input_mouse_wheel", false,
        std::function<double(fakelua::State *)>(
            [input](fakelua::State *) { return input->MouseWheel(); }));

    // Touch input (multi-touch contacts in logical viewport coordinates).
    fakelua::RegisterNativeFunction(
        state, "input_is_touch_device", false,
        std::function<bool(fakelua::State *)>(
            [input](fakelua::State *) { return input->IsTouchDevice(); }));
    // The browser page can provide its own touch controls, replacing in-game ones.
    fakelua::RegisterNativeFunction(
        state, "input_has_external_touch_controls", false,
        std::function<bool(fakelua::State *)>([](fakelua::State *) {
#if defined(__EMSCRIPTEN__)
            // clang-format off
            return MAIN_THREAD_EM_ASM_INT({
                var pad = document.getElementById('touch-pad');
                return pad && pad.classList.contains('visible') ? 1 : 0;
            }) != 0;
            // clang-format on
#else
            return false;
#endif
        }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [input](fakelua::State *) -> std::int64_t { return input->TouchCount(); }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_pressed", false,
        std::function<bool(fakelua::State *)>(
            [input](fakelua::State *) { return input->TouchPressed(); }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_released", false,
        std::function<bool(fakelua::State *)>(
            [input](fakelua::State *) { return input->TouchReleased(); }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_id", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t idx) -> std::int64_t {
                const auto &ts = input->Touches();
                return (idx >= 1 && static_cast<std::size_t>(idx) <= ts.size())
                           ? ts[static_cast<std::size_t>(idx - 1)].id
                           : -1;
            }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_x", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t idx) -> double {
                const auto &ts = input->Touches();
                return (idx >= 1 && static_cast<std::size_t>(idx) <= ts.size())
                           ? static_cast<double>(ts[static_cast<std::size_t>(idx - 1)].x)
                           : 0.0;
            }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_y", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t idx) -> double {
                const auto &ts = input->Touches();
                return (idx >= 1 && static_cast<std::size_t>(idx) <= ts.size())
                           ? static_cast<double>(ts[static_cast<std::size_t>(idx - 1)].y)
                           : 0.0;
            }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_dx", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t idx) -> double {
                const auto &ts = input->Touches();
                return (idx >= 1 && static_cast<std::size_t>(idx) <= ts.size())
                           ? static_cast<double>(ts[static_cast<std::size_t>(idx - 1)].dx)
                           : 0.0;
            }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_dy", false,
        std::function<double(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t idx) -> double {
                const auto &ts = input->Touches();
                return (idx >= 1 && static_cast<std::size_t>(idx) <= ts.size())
                           ? static_cast<double>(ts[static_cast<std::size_t>(idx - 1)].dy)
                           : 0.0;
            }));
    fakelua::RegisterNativeFunction(
        state, "input_touch_phase", false,
        std::function<std::string(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t idx) -> std::string {
                const auto &ts = input->Touches();
                return (idx >= 1 && static_cast<std::size_t>(idx) <= ts.size())
                           ? std::string(TouchPhaseName(ts[static_cast<std::size_t>(idx - 1)].phase))
                           : std::string();
            }));

    fakelua::RegisterNativeFunction(
        state, "input_pad_connected", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t pad) {
                return input->GamepadConnected(static_cast<int>(pad));
            }));

    fakelua::RegisterNativeFunction(
        state, "input_pad_down", false,
        std::function<bool(fakelua::State *, std::int64_t, std::string_view)>(
            [input](fakelua::State *, std::int64_t pad, std::string_view button) {
                return input->GamepadButtonDown(static_cast<int>(pad), button);
            }));

    fakelua::RegisterNativeFunction(
        state, "input_pad_pressed", false,
        std::function<bool(fakelua::State *, std::int64_t, std::string_view)>(
            [input](fakelua::State *, std::int64_t pad, std::string_view button) {
                return input->GamepadButtonPressed(static_cast<int>(pad), button);
            }));

    fakelua::RegisterNativeFunction(
        state, "input_pad_released", false,
        std::function<bool(fakelua::State *, std::int64_t, std::string_view)>(
            [input](fakelua::State *, std::int64_t pad, std::string_view button) {
                return input->GamepadButtonReleased(static_cast<int>(pad), button);
            }));

    fakelua::RegisterNativeFunction(
        state, "input_pad_axis", false,
        std::function<double(fakelua::State *, std::int64_t, std::string_view)>(
            [input](fakelua::State *, std::int64_t pad, std::string_view axis) -> double {
                return static_cast<double>(input->GamepadAxis(static_cast<int>(pad), axis));
            }));

    fakelua::RegisterNativeFunction(
        state, "input_pad_name", false,
        std::function<std::string(fakelua::State *, std::int64_t)>(
            [input](fakelua::State *, std::int64_t pad) -> std::string {
                return std::string(input->GamepadName(static_cast<int>(pad)));
            }));
}

void RegisterTimeApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "time_delta", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->DeltaTime(); }));

    fakelua::RegisterNativeFunction(
        state, "time_elapsed", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->TimeElapsed(); }));

    fakelua::RegisterNativeFunction(
        state, "time_frame", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) { return static_cast<std::int64_t>(engine->FrameIndex()); }));

    // Fixed-step introspection: the physics step actually simulated, how many
    // steps ran this frame, and the render interpolation factor.
    fakelua::RegisterNativeFunction(
        state, "time_sim_dt", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->PhysicsDt(); }));

    fakelua::RegisterNativeFunction(
        state, "time_steps", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<std::int64_t>(engine->PhysicsStepsLastFrame());
            }));

    fakelua::RegisterNativeFunction(
        state, "time_alpha", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->InterpAlpha(); }));

    // Gameplay time control: a global speed multiplier plus a freezeframe
    // primitive. Both feed the `dt` scripts already receive, so no game needs
    // to scale its own clocks.
    fakelua::RegisterNativeFunction(
        state, "time_set_scale", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double scale) {
                engine->SetTimeScale(static_cast<float>(scale));
            }));

    fakelua::RegisterNativeFunction(
        state, "time_get_scale", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->TimeScale());
            }));

    fakelua::RegisterNativeFunction(
        state, "time_hitstop", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double seconds) {
                engine->Hitstop(static_cast<float>(seconds));
            }));
}

void RegisterStorageApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "storage_load", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot) {
                return engine->GetSaves().LoadSlot(slot, engine->SaveDir());
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_save", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot) {
                return engine->GetSaves().SaveSlot(slot, engine->SaveDir());
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_set_num", false,
        std::function<void(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view key, double v) {
                engine->GetSaves().SetNumber(key, v);
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_set_str", false,
        std::function<void(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view key, std::string_view v) {
                engine->GetSaves().SetString(key, v);
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_get_num", false,
        std::function<double(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view key, double fallback) -> double {
                return engine->GetSaves().GetNumber(key, fallback);
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_get_str", false,
        std::function<std::string(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view key,
                     std::string_view fallback) -> std::string {
                return engine->GetSaves().GetString(key, fallback);
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_has", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view key) {
                return engine->GetSaves().Has(key);
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_delete", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view key) {
                engine->GetSaves().Erase(key);
            }));

    fakelua::RegisterNativeFunction(
        state, "storage_reset", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->GetSaves().Reset(); }));

    // ---- binary save containers (v2) --------------------------------------
    fakelua::RegisterNativeFunction(
        state, "storage_blob_write", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view,
                           std::string_view, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view slot, std::string_view dir,
                     std::string_view payload, std::string_view header,
                     double version) -> bool {
                return engine->GetSaves().SaveBlob(
                    slot, dir, payload, header,
                    static_cast<std::uint32_t>(version));
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_blob_read", false,
        std::function<std::string(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot,
                     std::string_view dir) -> std::string {
                std::string payload;
                SaveStore::BlobInfo info;
                if (!engine->GetSaves().LoadBlob(slot, dir, payload, info)) {
                    return {};
                }
                return payload;
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_blob_version", false,
        std::function<double(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot,
                     std::string_view dir) -> double {
                SaveStore::BlobInfo info;
                return engine->GetSaves().ReadBlobInfo(slot, dir, info)
                           ? static_cast<double>(info.game_version)
                           : 0.0;
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_blob_header", false,
        std::function<std::string(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot,
                     std::string_view dir) -> std::string {
                SaveStore::BlobInfo info;
                return engine->GetSaves().ReadBlobInfo(slot, dir, info) ? info.header
                                                                        : std::string{};
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_blob_size", false,
        std::function<double(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot,
                     std::string_view dir) -> double {
                SaveStore::BlobInfo info;
                return engine->GetSaves().ReadBlobInfo(slot, dir, info)
                           ? static_cast<double>(info.payload_bytes)
                           : 0.0;
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_blob_backup_used", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot,
                     std::string_view dir) -> bool {
                SaveStore::BlobInfo info;
                return engine->GetSaves().ReadBlobInfo(slot, dir, info) &&
                       info.restored_from_backup;
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_dir", false,
        std::function<std::string(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->SaveDir(); }));
    fakelua::RegisterNativeFunction(
        state, "storage_slot_count", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view dir) -> std::int64_t {
                return static_cast<std::int64_t>(SaveStore::ListSlots(dir).size());
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_slot_name", false,
        std::function<std::string(fakelua::State *, std::string_view, double)>(
            [](fakelua::State *, std::string_view dir, double index) -> std::string {
                const auto slots = SaveStore::ListSlots(dir);
                if (index < 0 || static_cast<std::size_t>(index) >= slots.size()) {
                    return {};
                }
                return slots[static_cast<std::size_t>(index)];
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_slot_delete", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [](fakelua::State *, std::string_view slot, std::string_view dir) {
                return SaveStore::DeleteSlot(slot, dir);
            }));
    fakelua::RegisterNativeFunction(
        state, "storage_slot_rename", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view,
                           std::string_view)>(
            [](fakelua::State *, std::string_view from, std::string_view to,
               std::string_view dir) {
                return SaveStore::RenameSlot(from, to, dir);
            }));
}

void RegisterI18nApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "i18n_load", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view dir,
                     std::string_view default_code) -> bool {
                return engine->GetI18n().LoadDirectory(std::string(dir), default_code);
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_add_file", false,
        std::function<std::int64_t(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view code,
                     std::string_view path) -> std::int64_t {
                return engine->GetI18n().LoadFile(std::string(path), code);
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_set_language", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view code) -> bool {
                return engine->GetI18n().SetLanguage(code);
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_language", false,
        std::function<std::string(fakelua::State *)>(
            [engine](fakelua::State *) -> std::string {
                return engine->GetI18n().Language();
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_is_cjk", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->GetI18n().IsCjk(); }));
    fakelua::RegisterNativeFunction(
        state, "i18n_t", false,
        std::function<std::string(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view key) -> std::string {
                return std::string(engine->GetI18n().Translate(key));
            }));
    // Segmented fallback: dictionary longest-match for CJK source text that
    // only partially exists in the active pack (see I18n::TranslateSegmented).
    fakelua::RegisterNativeFunction(
        state, "i18n_t_seg", false,
        std::function<std::string(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view key) -> std::string {
                return engine->GetI18n().TranslateSegmented(key);
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_has", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view key) -> bool {
                return engine->GetI18n().Has(key);
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_language_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetI18n().LanguageCount());
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_language_code", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                const I18n::LanguagePack *language =
                    engine->GetI18n().GetLanguage(static_cast<std::size_t>(index));
                return language != nullptr ? language->code : std::string{};
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_language_name", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                const I18n::LanguagePack *language =
                    engine->GetI18n().GetLanguage(static_cast<std::size_t>(index));
                return language != nullptr ? language->name : std::string{};
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_entry_count", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view code) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetI18n().EntryCount(code));
            }));
    // Missing-key diagnostics: report untranslated source strings.
    fakelua::RegisterNativeFunction(
        state, "i18n_missing_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetI18n().MissingCount());
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_missing_key", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                return std::string(engine->GetI18n().MissingKey(
                    static_cast<std::size_t>(index)));
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_clear_missing", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->GetI18n().ClearMissing(); }));
    fakelua::RegisterNativeFunction(
        state, "i18n_set_track_missing", false,
        std::function<void(fakelua::State *, bool)>(
            [engine](fakelua::State *, bool track) {
                engine->GetI18n().SetTrackMissing(track);
            }));
    // Format-string safety: mismatched printf conversions are dropped at
    // load time instead of crashing at the caller (see I18n::FormatSignature).
    fakelua::RegisterNativeFunction(
        state, "i18n_set_format_guard", false,
        std::function<void(fakelua::State *, bool)>(
            [engine](fakelua::State *, bool guard) {
                engine->GetI18n().SetFormatGuard(guard);
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_format_guard", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->GetI18n().FormatGuard(); }));
    fakelua::RegisterNativeFunction(
        state, "i18n_format_signature", false,
        std::function<std::string(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view text) -> std::string {
                return I18n::FormatSignature(text);
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_rejected_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetI18n().RejectedCount());
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_rejected_key", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                return std::string(engine->GetI18n().RejectedKey(
                    static_cast<std::size_t>(index)));
            }));
    fakelua::RegisterNativeFunction(
        state, "i18n_clear_rejected", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->GetI18n().ClearRejected(); }));
}

void RegisterPlatformApi(fakelua::State *state, Engine *engine) {
    (void)engine;
    fakelua::RegisterNativeFunction(
        state, "paths_resource_root", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return AppPaths::ResourceRoot(); }));
    fakelua::RegisterNativeFunction(
        state, "paths_user_dir", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return AppPaths::UserDir(); }));
    fakelua::RegisterNativeFunction(
        state, "paths_saves_dir", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return AppPaths::SavesDir(); }));
    fakelua::RegisterNativeFunction(
        state, "paths_logs_dir", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return AppPaths::LogsDir(); }));
    fakelua::RegisterNativeFunction(
        state, "paths_config_path", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return AppPaths::ConfigPath(); }));
    fakelua::RegisterNativeFunction(
        state, "paths_mods_dir", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return AppPaths::UserModsDir(); }));
    fakelua::RegisterNativeFunction(
        state, "paths_resolve", false,
        std::function<std::string(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view relative) {
                return AppPaths::Resolve(relative);
            }));
    fakelua::RegisterNativeFunction(
        state, "paths_set_resource_root", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view dir) {
                AppPaths::SetResourceRoot(std::string(dir));
            }));
    fakelua::RegisterNativeFunction(
        state, "paths_set_user_dir", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view dir) {
                AppPaths::SetUserDir(std::string(dir));
            }));
    fakelua::RegisterNativeFunction(
        state, "paths_ensure_dir", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view dir) {
                return AppPaths::EnsureDir(std::string(dir));
            }));

    // ---- Steamworks (no-op stub unless built with FAKE2D_WITH_STEAM) ------
    fakelua::RegisterNativeFunction(
        state, "steam_init", false,
        std::function<bool(fakelua::State *, double)>(
            [](fakelua::State *, double app_id) {
                return steam::Init(static_cast<std::uint32_t>(app_id));
            }));
    fakelua::RegisterNativeFunction(
        state, "steam_available", false,
        std::function<bool(fakelua::State *)>(
            [](fakelua::State *) { return steam::Available(); }));
    fakelua::RegisterNativeFunction(
        state, "steam_shutdown", false,
        std::function<void(fakelua::State *)>(
            [](fakelua::State *) { steam::Shutdown(); }));
    fakelua::RegisterNativeFunction(
        state, "steam_tick", false,
        std::function<void(fakelua::State *)>(
            [](fakelua::State *) { steam::Tick(); }));
    fakelua::RegisterNativeFunction(
        state, "steam_unlock", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view id) {
                steam::UnlockAchievement(id);
            }));
    fakelua::RegisterNativeFunction(
        state, "steam_rich", false,
        std::function<void(fakelua::State *, std::string_view, std::string_view)>(
            [](fakelua::State *, std::string_view key, std::string_view value) {
                steam::SetRichPresence(key, value);
            }));
    fakelua::RegisterNativeFunction(
        state, "steam_language", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return steam::Language(); }));
    fakelua::RegisterNativeFunction(
        state, "steam_cloud_enabled", false,
        std::function<bool(fakelua::State *)>(
            [](fakelua::State *) { return steam::CloudEnabled(); }));
    fakelua::RegisterNativeFunction(
        state, "steam_set_cloud", false,
        std::function<void(fakelua::State *, bool)>(
            [](fakelua::State *, bool enabled) { steam::SetCloudEnabled(enabled); }));
    fakelua::RegisterNativeFunction(
        state, "steam_backend", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return std::string(steam::BackendName()); }));
    fakelua::RegisterNativeFunction(
        state, "steam_restart_if_necessary", false,
        std::function<bool(fakelua::State *, double)>(
            [](fakelua::State *, double app_id) {
                return steam::RestartAppIfNecessary(
                    static_cast<std::uint32_t>(app_id));
            }));

    // ---- achievements: local mirror + Steam sync --------------------------
    fakelua::RegisterNativeFunction(
        state, "ach_unlock", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view id) {
                return engine->GetAchievements().Unlock(id);
            }));
    fakelua::RegisterNativeFunction(
        state, "ach_unlocked", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view id) {
                return engine->GetAchievements().IsUnlocked(id);
            }));
    fakelua::RegisterNativeFunction(
        state, "ach_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetAchievements().Count());
            }));
    fakelua::RegisterNativeFunction(
        state, "ach_id", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                return engine->GetAchievements().IdAt(
                    static_cast<std::size_t>(index));
            }));
    fakelua::RegisterNativeFunction(
        state, "ach_sync", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->GetAchievements().SyncToSteam(); }));
    fakelua::RegisterNativeFunction(
        state, "ach_clear", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->GetAchievements().Clear(); }));
    fakelua::RegisterNativeFunction(
        state, "ach_path", false,
        std::function<std::string(fakelua::State *)>(
            [engine](fakelua::State *) {
                return engine->GetAchievements().Path();
            }));
    fakelua::RegisterNativeFunction(
        state, "ach_set_path", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view path) {
                engine->GetAchievements().SetPath(std::string(path));
            }));
}

void RegisterModApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "mods_scan", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view dir) -> std::int64_t {
                engine->GetMods().Scan({std::string(dir)});
                return static_cast<std::int64_t>(engine->GetMods().Count());
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_scan_more", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view dir) -> std::int64_t {
                engine->GetMods().ScanMore({std::string(dir)});
                return static_cast<std::int64_t>(engine->GetMods().Count());
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_clear", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->GetMods().Clear(); }));
    fakelua::RegisterNativeFunction(
        state, "mods_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetMods().Count());
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_active_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->GetMods().ActiveCount());
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_active_name", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                return engine->GetMods().ActiveName(static_cast<std::size_t>(index));
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_name", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                const auto &mods = engine->GetMods().Mods();
                return index >= 0 && static_cast<std::size_t>(index) < mods.size()
                           ? mods[static_cast<std::size_t>(index)].name
                           : std::string{};
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_version", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                const auto &mods = engine->GetMods().Mods();
                return index >= 0 && static_cast<std::size_t>(index) < mods.size()
                           ? mods[static_cast<std::size_t>(index)].version
                           : std::string{};
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_path", false,
        std::function<std::string(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::string {
                const auto &mods = engine->GetMods().Mods();
                return index >= 0 && static_cast<std::size_t>(index) < mods.size()
                           ? mods[static_cast<std::size_t>(index)].path
                           : std::string{};
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_order", false,
        std::function<double(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> double {
                const auto &mods = engine->GetMods().Mods();
                return index >= 0 && static_cast<std::size_t>(index) < mods.size()
                           ? static_cast<double>(
                                 mods[static_cast<std::size_t>(index)].load_order)
                           : 0.0;
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_enabled", false,
        std::function<bool(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> bool {
                const auto &mods = engine->GetMods().Mods();
                return index >= 0 && static_cast<std::size_t>(index) < mods.size() &&
                       mods[static_cast<std::size_t>(index)].enabled;
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_set_enabled", false,
        std::function<bool(fakelua::State *, std::string_view, bool)>(
            [engine](fakelua::State *, std::string_view name, bool enabled) {
                return engine->GetMods().SetEnabled(name, enabled);
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_base_dir", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view dir) {
                engine->GetMods().SetBaseDir(std::string(dir));
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_resolve", false,
        std::function<std::string(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view relative) {
                return engine->GetMods().Resolve(relative);
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_load_lang", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetMods().LoadLanguages(engine->GetI18n()));
            }));
    fakelua::RegisterNativeFunction(
        state, "mods_report", false,
        std::function<std::string(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->GetMods().Report(); }));
}

void RegisterUtilityApi(fakelua::State *state, Engine *engine) {
    // ---- deterministic random ----
    fakelua::RegisterNativeFunction(
        state, "rng_seed", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double seed) {
                engine->GetRandom().Seed(static_cast<std::uint64_t>(seed));
            }));
    fakelua::RegisterNativeFunction(
        state, "rng_state", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double {
                return static_cast<double>(engine->GetRandom().State());
            }));
    fakelua::RegisterNativeFunction(
        state, "rng_float", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double {
                return static_cast<double>(engine->GetRandom().Float01());
            }));
    fakelua::RegisterNativeFunction(
        state, "rng_range", false,
        std::function<double(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double lo, double hi) -> double {
                return static_cast<double>(engine->GetRandom().Range(
                    static_cast<float>(lo), static_cast<float>(hi)));
            }));
    fakelua::RegisterNativeFunction(
        state, "rng_int", false,
        std::function<std::int64_t(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double lo, double hi) -> std::int64_t {
                return engine->GetRandom().Int(
                    static_cast<std::int64_t>(std::llround(lo)),
                    static_cast<std::int64_t>(std::llround(hi)));
            }));
    fakelua::RegisterNativeFunction(
        state, "rng_chance", false,
        std::function<bool(fakelua::State *, double)>(
            [engine](fakelua::State *, double p) -> bool {
                return engine->GetRandom().Chance(static_cast<float>(p));
            }));
    // Combined world/state digest (RNG + physics poses + entities + camera).
    // Returns the full 64-bit value as a signed integer so Lua can compare
    // bit-identical hashes without double mantissa loss.
    fakelua::RegisterNativeFunction(
        state, "world_hash", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->WorldHash().combined);
            }));

    // ---- easing / interpolation ----
    fakelua::RegisterNativeFunction(
        state, "ease", false,
        std::function<double(fakelua::State *, std::string_view, double)>(
            [](fakelua::State *, std::string_view name, double t) -> double {
                return static_cast<double>(
                    fake2d::ease::ByName(name, static_cast<float>(t)));
            }));
    fakelua::RegisterNativeFunction(
        state, "lerp", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [](fakelua::State *, double from, double to, double t) -> double {
                return static_cast<double>(fake2d::ease::Lerp(
                    static_cast<float>(from), static_cast<float>(to),
                    static_cast<float>(t)));
            }));
    fakelua::RegisterNativeFunction(
        state, "clamp01", false,
        std::function<double(fakelua::State *, double)>(
            [](fakelua::State *, double t) -> double {
                return static_cast<double>(
                    fake2d::ease::Clamp01(static_cast<float>(t)));
            }));
    fakelua::RegisterNativeFunction(
        state, "smoothstep", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [](fakelua::State *, double from, double to, double t) -> double {
                return static_cast<double>(fake2d::ease::SmoothStep(
                    static_cast<float>(from), static_cast<float>(to),
                    static_cast<float>(t)));
            }));
    fakelua::RegisterNativeFunction(
        state, "approach", false,
        std::function<double(fakelua::State *, double, double, double, double)>(
            [](fakelua::State *, double current, double target, double rate,
               double dt) -> double {
                return static_cast<double>(fake2d::ease::Approach(
                    static_cast<float>(current), static_cast<float>(target),
                    static_cast<float>(rate), static_cast<float>(dt)));
            }));

    // ---- runtime stats ----
    fakelua::RegisterNativeFunction(
        state, "stats_fps", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double { return engine->Fps(); }));
    fakelua::RegisterNativeFunction(
        state, "stats_frame_ms", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) -> double { return engine->FrameMs(); }));
    fakelua::RegisterNativeFunction(
        state, "stats_draw_calls", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetRenderer().DrawCallCount());
            }));
}

void RegisterLogApi(fakelua::State *state) {
    fakelua::RegisterNativeFunction(
        state, "log_info", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view text) { log::Info(text); }));
    fakelua::RegisterNativeFunction(
        state, "log_warn", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view text) { log::Warn(text); }));
    fakelua::RegisterNativeFunction(
        state, "log_error", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view text) { log::Error(text); }));
    fakelua::RegisterNativeFunction(
        state, "log_active", false,
        std::function<bool(fakelua::State *)>(
            [](fakelua::State *) { return log::Active(); }));
    fakelua::RegisterNativeFunction(
        state, "log_path", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) { return log::Path(); }));
}

void RegisterEntityApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "ent_create", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t tag) -> std::int64_t {
                return static_cast<std::int64_t>(
                    engine->GetEntities().Create(static_cast<std::int64_t>(tag)));
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_destroy", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetEntities().Destroy(static_cast<EntityStore::Id>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_clear", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->GetEntities().Clear(); }));

    fakelua::RegisterNativeFunction(
        state, "ent_active", false,
        std::function<bool(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                return engine->GetEntities().Active(static_cast<EntityStore::Id>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_tag", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) -> std::int64_t {
                return engine->GetEntities().Tag(static_cast<EntityStore::Id>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_set_tag", false,
        std::function<void(fakelua::State *, std::int64_t, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::int64_t tag) {
                engine->GetEntities().SetTag(static_cast<EntityStore::Id>(id), tag);
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_num", false,
        std::function<double(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double slot) -> double {
                if (!std::isfinite(slot) || slot < 0.0) {
                    return 0.0;
                }
                return engine->GetEntities().GetNumber(
                    static_cast<EntityStore::Id>(id), static_cast<std::size_t>(slot));
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_set_num", false,
        std::function<void(fakelua::State *, std::int64_t, double, double)>(
            [engine](fakelua::State *, std::int64_t id, double slot, double v) {
                if (!std::isfinite(slot) || slot < 0.0) {
                    return;
                }
                engine->GetEntities().SetNumber(static_cast<EntityStore::Id>(id),
                                                static_cast<std::size_t>(slot), v);
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_str", false,
        std::function<std::string(fakelua::State *, std::int64_t, double)>(
            [engine](fakelua::State *, std::int64_t id, double slot) -> std::string {
                if (!std::isfinite(slot) || slot < 0.0) {
                    return {};
                }
                return engine->GetEntities().GetString(
                    static_cast<EntityStore::Id>(id), static_cast<std::size_t>(slot));
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_set_str", false,
        std::function<void(fakelua::State *, std::int64_t, double, std::string_view)>(
            [engine](fakelua::State *, std::int64_t id, double slot,
                     std::string_view v) {
                if (!std::isfinite(slot) || slot < 0.0) {
                    return;
                }
                engine->GetEntities().SetString(static_cast<EntityStore::Id>(id),
                                                static_cast<std::size_t>(slot), v);
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_count", false,
        std::function<std::int64_t(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t tag) -> std::int64_t {
                auto &store = engine->GetEntities();
                return tag < 0 ? static_cast<std::int64_t>(store.Count())
                               : static_cast<std::int64_t>(
                                     store.CountWithTag(static_cast<std::int64_t>(tag)));
            }));

    fakelua::RegisterNativeFunction(
        state, "ent_at", false,
        std::function<std::int64_t(fakelua::State *, double, std::int64_t)>(
            [engine](fakelua::State *, double index, std::int64_t tag) -> std::int64_t {
                if (!std::isfinite(index) || index < 0.0) {
                    return 0;
                }
                auto &store = engine->GetEntities();
                const auto idx = static_cast<std::size_t>(index);
                const auto id = tag < 0
                                    ? store.At(idx)
                                    : store.AtWithTag(idx, static_cast<std::int64_t>(tag));
                return static_cast<std::int64_t>(id);
            }));

    // Snapshot / restore: the entity database as one text blob, either handed
    // back to the script or stored through the v2 save container.
    fakelua::RegisterNativeFunction(
        state, "ent_snapshot", false,
        std::function<std::string(fakelua::State *)>(
            [engine](fakelua::State *) {
                return engine->GetEntities().Serialize();
            }));
    fakelua::RegisterNativeFunction(
        state, "ent_restore", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view data) {
                return engine->GetEntities().Deserialize(data);
            }));
    fakelua::RegisterNativeFunction(
        state, "ent_save", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot,
                     std::string_view dir) {
                return engine->GetSaves().SaveBlob(
                    slot, dir, engine->GetEntities().Serialize(), "entities", 1);
            }));
    fakelua::RegisterNativeFunction(
        state, "ent_load", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view slot,
                     std::string_view dir) {
                std::string payload;
                SaveStore::BlobInfo info;
                if (!engine->GetSaves().LoadBlob(slot, dir, payload, info)) {
                    return false;
                }
                return engine->GetEntities().Deserialize(payload);
            }));
}

void RegisterShaderApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "shader_load", false,
        std::function<std::int64_t(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view vs, std::string_view fs) -> std::int64_t {
                return engine->GetRenderer().LoadShaderFromFile(std::string(vs), std::string(fs));
            }));

    fakelua::RegisterNativeFunction(
        state, "shader_destroy", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetRenderer().DestroyShader(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "shader_set_float", false,
        std::function<void(fakelua::State *, std::int64_t, std::string_view, double)>(
            [engine](fakelua::State *, std::int64_t id, std::string_view name, double v) {
                engine->GetRenderer().SetShaderFloat(static_cast<int>(id), name,
                                                     static_cast<float>(v));
            }));

    fakelua::RegisterNativeFunction(
        state, "shader_set_int", false,
        std::function<void(fakelua::State *, std::int64_t, std::string_view, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id, std::string_view name,
                     std::int64_t v) {
                engine->GetRenderer().SetShaderInt(static_cast<int>(id), name,
                                                   static_cast<int>(v));
            }));

    fakelua::RegisterNativeFunction(
        state, "shader_set_vec2", false,
        std::function<void(fakelua::State *, std::int64_t, std::string_view, double,
                           double)>(
            [engine](fakelua::State *, std::int64_t id, std::string_view name,
                     double x, double y) {
                engine->GetRenderer().SetShaderVec2(static_cast<int>(id), name,
                                                    static_cast<float>(x),
                                                    static_cast<float>(y));
            }));

    fakelua::RegisterNativeFunction(
        state, "shader_set_vec4", false,
        std::function<void(fakelua::State *, std::int64_t, std::string_view, double,
                           double, double, double)>(
            [engine](fakelua::State *, std::int64_t id, std::string_view name,
                     double r, double g, double b, double a) {
                engine->GetRenderer().SetShaderVec4(
                    static_cast<int>(id), name,
                    fake2d::Color{static_cast<float>(r), static_cast<float>(g),
                                  static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "shader_set_vec2", false,
        std::function<void(fakelua::State *, std::int64_t, std::string_view, double, double)>(
            [engine](fakelua::State *, std::int64_t id, std::string_view name, double x,
                     double y) {
                engine->GetRenderer().SetShaderVec2(static_cast<int>(id), name,
                                                    static_cast<float>(x),
                                                    static_cast<float>(y));
            }));

    fakelua::RegisterNativeFunction(
        state, "shader_set_vec4", false,
        std::function<void(fakelua::State *, std::int64_t, std::string_view, double, double,
                           double, double)>(
            [engine](fakelua::State *, std::int64_t id, std::string_view name, double r,
                     double g, double b, double a) {
                engine->GetRenderer().SetShaderVec4(
                    static_cast<int>(id), name,
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)});
            }));

    fakelua::RegisterNativeFunction(
        state, "draw_use_shader", false,
        std::function<void(fakelua::State *, std::int64_t)>(
            [engine](fakelua::State *, std::int64_t id) {
                engine->GetRenderer().UseShaderById(static_cast<int>(id));
            }));
}

/// Lighting: moving light sources whose pools and projected shadows react to
/// the scene's own geometry. Ids are 1-based, 0 means "no such light".
void RegisterLightingApi(fakelua::State *state, Engine *engine) {
    auto lights = [engine]() -> LightSystem & { return engine->GetRenderer().Lights(); };

    fakelua::RegisterNativeFunction(
        state, "light_create", false,
        std::function<std::int64_t(fakelua::State *)>(
            [lights](fakelua::State *) -> std::int64_t {
                return lights().AddLight();
            }));

    fakelua::RegisterNativeFunction(
        state, "light_destroy", false,
        std::function<void(fakelua::State *, double)>(
            [lights](fakelua::State *, double id) {
                lights().RemoveLight(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "light_valid", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [lights](fakelua::State *, double id) -> std::int64_t {
                return lights().HasLight(static_cast<int>(id)) ? 1 : 0;
            }));

    fakelua::RegisterNativeFunction(
        state, "light_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [lights](fakelua::State *) -> std::int64_t {
                return lights().LightCount();
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_position", false,
        std::function<void(fakelua::State *, double, double, double)>(
            [lights](fakelua::State *, double id, double x, double y) {
                lights().SetLightPosition(static_cast<int>(id), static_cast<float>(x),
                                          static_cast<float>(y));
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_radius", false,
        std::function<void(fakelua::State *, double, double)>(
            [lights](fakelua::State *, double id, double radius) {
                lights().SetLightRadius(static_cast<int>(id), static_cast<float>(radius));
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_color", false,
        std::function<void(fakelua::State *, double, double, double, double, double)>(
            [lights](fakelua::State *, double id, double r, double g, double b,
                     double intensity) {
                lights().SetLightColor(static_cast<int>(id), static_cast<float>(r),
                                       static_cast<float>(g), static_cast<float>(b),
                                       static_cast<float>(intensity));
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_shadows", false,
        std::function<void(fakelua::State *, double, double)>(
            [lights](fakelua::State *, double id, double on) {
                lights().SetLightShadows(static_cast<int>(id), on != 0.0);
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_enabled", false,
        std::function<void(fakelua::State *, double, double)>(
            [lights](fakelua::State *, double id, double on) {
                lights().SetLightEnabled(static_cast<int>(id), on != 0.0);
            }));

    // --- shadow casters ----------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "occluder_add_rect", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double)>(
            [lights](fakelua::State *, double x, double y, double w,
                     double h) -> std::int64_t {
                const Vec2 box[4] = {{static_cast<float>(x), static_cast<float>(y)},
                                     {static_cast<float>(x + w), static_cast<float>(y)},
                                     {static_cast<float>(x + w), static_cast<float>(y + h)},
                                     {static_cast<float>(x), static_cast<float>(y + h)}};
                return lights().AddOccluder(box, 4);
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_set_rect", false,
        std::function<void(fakelua::State *, double, double, double, double, double)>(
            [lights](fakelua::State *, double id, double x, double y, double w,
                     double h) {
                lights().SetOccluderRect(static_cast<int>(id), static_cast<float>(x),
                                         static_cast<float>(y), static_cast<float>(w),
                                         static_cast<float>(h));
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_add_poly", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double, double,
                                   double, double, double)>(
            [lights](fakelua::State *, double x1, double y1, double x2, double y2, double x3,
                     double y3, double x4, double y4) -> std::int64_t {
                const Vec2 poly[4] = {{static_cast<float>(x1), static_cast<float>(y1)},
                                      {static_cast<float>(x2), static_cast<float>(y2)},
                                      {static_cast<float>(x3), static_cast<float>(y3)},
                                      {static_cast<float>(x4), static_cast<float>(y4)}};
                return lights().AddOccluder(poly, 4);
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_add_body", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [lights](fakelua::State *, double body) -> std::int64_t {
                return lights().AddBodyOccluder(static_cast<std::int64_t>(body));
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_set_poly", false,
        std::function<void(fakelua::State *, double, double, double, double, double, double,
                           double, double, double)>(
            [lights](fakelua::State *, double id, double x1, double y1, double x2, double y2,
                     double x3, double y3, double x4, double y4) {
                const Vec2 poly[4] = {{static_cast<float>(x1), static_cast<float>(y1)},
                                      {static_cast<float>(x2), static_cast<float>(y2)},
                                      {static_cast<float>(x3), static_cast<float>(y3)},
                                      {static_cast<float>(x4), static_cast<float>(y4)}};
                lights().SetOccluderPoly(static_cast<int>(id), poly, 4);
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_destroy", false,
        std::function<void(fakelua::State *, double)>(
            [lights](fakelua::State *, double id) {
                lights().RemoveOccluder(static_cast<int>(id));
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_set_enabled", false,
        std::function<void(fakelua::State *, double, double)>(
            [lights](fakelua::State *, double id, double on) {
                lights().SetOccluderEnabled(static_cast<int>(id), on != 0.0);
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [lights](fakelua::State *) -> std::int64_t {
                return lights().OccluderCount();
            }));

    fakelua::RegisterNativeFunction(
        state, "occluder_sync_bodies", false,
        std::function<void(fakelua::State *)>(
            [engine, lights](fakelua::State *) {
                lights().SyncBodyOccluders(engine->GetPhysics());
            }));

    // --- look and the pass -------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "light_set_ambient", false,
        std::function<void(fakelua::State *, double, double, double, double)>(
            [lights](fakelua::State *, double r, double g, double b, double a) {
                lights().SetAmbient(static_cast<float>(r), static_cast<float>(g),
                                    static_cast<float>(b), static_cast<float>(a));
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_shadow_darkness", false,
        std::function<void(fakelua::State *, double)>(
            [lights](fakelua::State *, double keep) {
                lights().SetShadowDarkness(static_cast<float>(keep));
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_core", false,
        std::function<void(fakelua::State *, double, double)>(
            [lights](fakelua::State *, double scale, double intensity) {
                lights().SetCore(static_cast<float>(scale), static_cast<float>(intensity));
            }));

    fakelua::RegisterNativeFunction(
        state, "light_set_on", false,
        std::function<void(fakelua::State *, double)>(
            [lights](fakelua::State *, double on) { lights().SetEnabled(on != 0.0); }));

    fakelua::RegisterNativeFunction(
        state, "light_render", false,
        std::function<void(fakelua::State *)>(
            [lights](fakelua::State *) { lights().Render(); }));

    // 1 lights, 2 visible, 3 casting, 4 occluders, 5 shadow quads,
    // 6 budget-clipped, 7 draw calls.
    fakelua::RegisterNativeFunction(
        state, "light_stat", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [lights](fakelua::State *, double which) -> std::int64_t {
                const LightSystem::Stats s = lights().GetStats();
                switch (static_cast<int>(which)) {
                    case 1: return s.lights;
                    case 2: return s.visible_lights;
                    case 3: return s.shadow_lights;
                    case 4: return s.occluders;
                    case 5: return s.shadow_quads;
                    case 6: return s.budget_clipped;
                    case 7: return s.draw_calls;
                    default: return 0;
                }
            }));
}

/// Skeletal animation bindings.
///
/// Names follow the engine's habit: `skel_*` for the instance, `skel_load` /
/// `skel_asset_*` for the rig, and slot/bone access by *name* everywhere a
/// human would rather not count indices. Angles are degrees.
void RegisterSkeletonApi(fakelua::State *state, Engine *engine) {
    auto skels = [engine]() -> SkeletonSystem & { return engine->GetSkeletons(); };
    auto draw = [engine](int id, double x, double y, double s, double facing,
                         double r, double g, double b, double a, bool bones) {
        const Vec2 pos{static_cast<float>(x), static_cast<float>(y)};
        const Color tint{static_cast<float>(r), static_cast<float>(g),
                         static_cast<float>(b), static_cast<float>(a)};
        auto &sys = engine->GetSkeletons();
        if (bones) {
            sys.DrawBones(engine->GetRenderer(), id, pos, static_cast<float>(s),
                          static_cast<float>(facing), tint);
        } else {
            sys.Draw(engine->GetRenderer(), id, pos, static_cast<float>(s),
                     static_cast<float>(facing), tint);
        }
    };

    // --- rigs ---------------------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "skel_load", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [skels, engine](fakelua::State *, std::string_view path) -> std::int64_t {
                std::string error;
                const int id = skels().LoadAsset(engine->GetResources(),
                                                 std::string(path), &error);
                if (id == SkeletonSystem::kInvalid) {
                    log::Error("skel_load: " + error);
                }
                return id;
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_asset_destroy", false,
        std::function<void(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) {
                skels().RemoveAsset(static_cast<int>(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_asset_valid", false,
        std::function<bool(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) {
                return skels().HasAsset(static_cast<int>(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_clip_exists", false,
        std::function<bool(fakelua::State *, double, std::string_view)>(
            [skels](fakelua::State *, double asset, std::string_view clip) {
                return skels().ClipExists(static_cast<int>(asset), std::string(clip));
            }));

    // --- instances ----------------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "skel_create", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [skels](fakelua::State *, double asset) -> std::int64_t {
                return skels().Create(static_cast<int>(asset));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_destroy", false,
        std::function<void(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { skels().Destroy(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_valid", false,
        std::function<bool(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().Has(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [skels](fakelua::State *) -> std::int64_t { return skels().InstanceCount(); }));

    fakelua::RegisterNativeFunction(
        state, "skel_play", false,
        std::function<bool(fakelua::State *, double, std::string_view, double)>(
            [skels](fakelua::State *, double id, std::string_view clip, double mix) {
                return skels().Play(static_cast<int>(id), std::string(clip),
                                    static_cast<float>(mix));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_play_index", false,
        std::function<bool(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double index, double mix) {
                return skels().PlayIndex(static_cast<int>(id), static_cast<int>(index),
                                         static_cast<float>(mix));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_set_clip", false,
        std::function<bool(fakelua::State *, double, std::string_view)>(
            [skels](fakelua::State *, double id, std::string_view clip) {
                return skels().SetClip(static_cast<int>(id), std::string(clip));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_pause", false,
        std::function<void(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { skels().Pause(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_resume", false,
        std::function<void(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { skels().Resume(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_playing", false,
        std::function<bool(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().IsPlaying(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_finished", false,
        std::function<bool(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().Finished(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_set_speed", false,
        std::function<void(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double s) {
                skels().SetSpeed(static_cast<int>(id), static_cast<float>(s));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_speed", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().Speed(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_set_time", false,
        std::function<void(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double t) {
                skels().SetTime(static_cast<int>(id), static_cast<float>(t));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_time", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().Time(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_duration", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().Duration(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_set_mix", false,
        std::function<void(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double s) {
                skels().SetMix(static_cast<int>(id), static_cast<float>(s));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_set_weight", false,
        std::function<void(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double w) {
                skels().SetPoseWeight(static_cast<int>(id), static_cast<float>(w));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_weight", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().PoseWeight(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_clip_count", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) -> std::int64_t {
                return skels().ClipCount(static_cast<int>(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_clip_index", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) -> std::int64_t {
                return skels().ClipIndex(static_cast<int>(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_clip_name", false,
        std::function<std::string(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { return skels().ClipName(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_clip_name_at", false,
        std::function<std::string(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double index) {
                const SkeletonSystem *sys = &skels();
                const SkeletonSystem::Asset *asset =
                    sys->GetAsset(sys->AssetOf(static_cast<int>(id)));
                const int i = static_cast<int>(index) - 1;
                if (asset == nullptr || i < 0 ||
                    static_cast<size_t>(i) >= asset->clips.size()) {
                    return std::string{};
                }
                return asset->clips[static_cast<size_t>(i)].name;
            }));

    // --- bones --------------------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "skel_bone_count", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) -> std::int64_t {
                return skels().BoneCount(static_cast<int>(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bone_index", false,
        std::function<std::int64_t(fakelua::State *, double, std::string_view)>(
            [skels](fakelua::State *, double id, std::string_view name) -> std::int64_t {
                return skels().BoneIndex(static_cast<int>(id), std::string(name));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bone_name", false,
        std::function<std::string(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double bone) {
                return skels().BoneName(static_cast<int>(id), static_cast<int>(bone));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bone_parent", false,
        std::function<std::int64_t(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double bone) -> std::int64_t {
                return skels().BoneParent(static_cast<int>(id), static_cast<int>(bone));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bone_x", false,
        std::function<double(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double bone) {
                return skels().BonePosition(static_cast<int>(id), static_cast<int>(bone)).x;
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bone_y", false,
        std::function<double(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double bone) {
                return skels().BonePosition(static_cast<int>(id), static_cast<int>(bone)).y;
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bone_rot", false,
        std::function<double(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double bone) {
                return skels().BoneRotation(static_cast<int>(id), static_cast<int>(bone));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bone_length", false,
        std::function<double(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double bone) {
                return skels().BoneLength(static_cast<int>(id), static_cast<int>(bone));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_set_bone", false,
        std::function<bool(fakelua::State *, double, std::string_view, double, double,
                           double, double, double)>(
            [skels](fakelua::State *, double id, std::string_view bone, double x, double y,
                    double rot, double sx, double sy) {
                return skels().SetBoneByName(static_cast<int>(id), std::string(bone),
                                             static_cast<float>(x), static_cast<float>(y),
                                             static_cast<float>(rot), static_cast<float>(sx),
                                             static_cast<float>(sy));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_reset_bone", false,
        std::function<bool(fakelua::State *, double, std::string_view)>(
            [skels](fakelua::State *, double id, std::string_view bone) {
                const int index = skels().BoneIndex(static_cast<int>(id), std::string(bone));
                return index >= 0 && skels().ResetBone(static_cast<int>(id), index);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_reset_pose", false,
        std::function<void(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) { skels().ResetPose(static_cast<int>(id)); }));
    fakelua::RegisterNativeFunction(
        state, "skel_ik", false,
        std::function<bool(fakelua::State *, double, std::string_view, std::string_view,
                           std::string_view, double, double, double)>(
            [skels](fakelua::State *, double id, std::string_view root, std::string_view mid,
                    std::string_view tip, double x, double y, double bend) {
                return skels().SolveTwoBoneByName(
                    static_cast<int>(id), std::string(root), std::string(mid),
                    std::string(tip), Vec2{static_cast<float>(x), static_cast<float>(y)},
                    static_cast<float>(bend));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_aim", false,
        std::function<bool(fakelua::State *, double, std::string_view, double, double)>(
            [skels](fakelua::State *, double id, std::string_view bone, double x, double y) {
                return skels().AimBoneByName(
                    static_cast<int>(id), std::string(bone),
                    Vec2{static_cast<float>(x), static_cast<float>(y)});
            }));

    // --- slots and skins ----------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "skel_slot_count", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) -> std::int64_t {
                return skels().SlotCount(static_cast<int>(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_slot_index", false,
        std::function<std::int64_t(fakelua::State *, double, std::string_view)>(
            [skels](fakelua::State *, double id, std::string_view name) -> std::int64_t {
                return skels().SlotIndex(static_cast<int>(id), std::string(name));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_slot_name", false,
        std::function<std::string(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double slot) {
                return skels().SlotName(static_cast<int>(id), static_cast<int>(slot));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_slot_color", false,
        std::function<bool(fakelua::State *, double, std::string_view, double, double,
                           double, double)>(
            [skels](fakelua::State *, double id, std::string_view slot, double r, double g,
                    double b, double a) {
                const int index = skels().SlotIndex(static_cast<int>(id), std::string(slot));
                return index >= 0 && skels().SetSlotColor(
                    static_cast<int>(id), index,
                    Color{static_cast<float>(r), static_cast<float>(g),
                          static_cast<float>(b), static_cast<float>(a)});
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_slot_visible", false,
        std::function<bool(fakelua::State *, double, std::string_view, bool)>(
            [skels](fakelua::State *, double id, std::string_view slot, bool on) {
                const int index = skels().SlotIndex(static_cast<int>(id), std::string(slot));
                return index >= 0 && skels().SetSlotVisible(static_cast<int>(id), index, on);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_slot_attach", false,
        std::function<bool(fakelua::State *, double, std::string_view, std::string_view)>(
            [skels](fakelua::State *, double id, std::string_view slot,
                    std::string_view attachment) {
                const int index = skels().SlotIndex(static_cast<int>(id), std::string(slot));
                return index >= 0 && skels().SetSlotAttachment(static_cast<int>(id), index,
                                                               std::string(attachment));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_skin", false,
        std::function<std::int64_t(fakelua::State *, double, std::string_view)>(
            [skels](fakelua::State *, double id, std::string_view skin) -> std::int64_t {
                return skels().SetSkin(static_cast<int>(id), std::string(skin));
            }));

    // --- mesh / soft-skin ---------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "skel_mesh", false,
        std::function<bool(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double att) {
                return skels().AttachmentIsMesh(static_cast<int>(id),
                                                static_cast<int>(att));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_vertex_count", false,
        std::function<std::int64_t(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double att) -> std::int64_t {
                return skels().MeshVertexCount(static_cast<int>(id),
                                               static_cast<int>(att));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_triangle_count", false,
        std::function<std::int64_t(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double att) -> std::int64_t {
                return skels().MeshTriangleCount(static_cast<int>(id),
                                                 static_cast<int>(att));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_weight_count", false,
        std::function<std::int64_t(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double vertex)
                -> std::int64_t {
                return skels().MeshWeightCount(static_cast<int>(id),
                                               static_cast<int>(att),
                                               static_cast<int>(vertex));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_weight_bone", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double vertex,
                    double wi) -> std::int64_t {
                int bone = -1;
                float w = 0.0f;
                if (!skels().MeshWeight(static_cast<int>(id), static_cast<int>(att),
                                        static_cast<int>(vertex), static_cast<int>(wi),
                                        bone, w)) {
                    return -1;
                }
                return bone;
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_weight", false,
        std::function<double(fakelua::State *, double, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double vertex,
                    double wi) {
                int bone = -1;
                float w = 0.0f;
                if (!skels().MeshWeight(static_cast<int>(id), static_cast<int>(att),
                                        static_cast<int>(vertex), static_cast<int>(wi),
                                        bone, w)) {
                    return 0.0;
                }
                return static_cast<double>(w);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_bind_x", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double vertex) {
                return static_cast<double>(skels().MeshBindVertex(static_cast<int>(id), static_cast<int>(att), static_cast<int>(vertex)).x);  // float promoted via std::function<double>
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_bind_y", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double vertex) {
                return static_cast<double>(skels().MeshBindVertex(static_cast<int>(id), static_cast<int>(att), static_cast<int>(vertex)).y);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_x", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double vertex) {
                fake2d::Vec2 p{};
                if (!skels().MeshVertexWorld(static_cast<int>(id), static_cast<int>(att),
                                             static_cast<int>(vertex), p)) {
                    return 0.0;
                }
                return static_cast<double>(p.x);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_y", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double vertex) {
                fake2d::Vec2 p{};
                if (!skels().MeshVertexWorld(static_cast<int>(id), static_cast<int>(att),
                                             static_cast<int>(vertex), p)) {
                    return 0.0;
                }
                return static_cast<double>(p.y);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_mesh_deform", false,
        std::function<bool(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double time) {
                return skels().SampleDeformAt(static_cast<int>(id),
                                              static_cast<int>(att),
                                              static_cast<float>(time));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_hull_count", false,
        std::function<std::int64_t(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double att) -> std::int64_t {
                return skels().MeshHullCount(static_cast<int>(id),
                                             static_cast<int>(att));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_hull_x", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double hi) {
                fake2d::Vec2 p{};
                if (!skels().MeshHullVertex(static_cast<int>(id), static_cast<int>(att),
                                            static_cast<int>(hi), p)) {
                    return 0.0;
                }
                return static_cast<double>(p.x);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_hull_y", false,
        std::function<double(fakelua::State *, double, double, double)>(
            [skels](fakelua::State *, double id, double att, double hi) {
                fake2d::Vec2 p{};
                if (!skels().MeshHullVertex(static_cast<int>(id), static_cast<int>(att),
                                            static_cast<int>(hi), p)) {
                    return 0.0;
                }
                return static_cast<double>(p.y);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bounds_x", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) {
                fake2d::Rect r{};
                if (!skels().Bounds(static_cast<int>(id), r)) {
                    return 0.0;
                }
                return static_cast<double>(r.x);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bounds_y", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) {
                fake2d::Rect r{};
                if (!skels().Bounds(static_cast<int>(id), r)) {
                    return 0.0;
                }
                return static_cast<double>(r.y);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bounds_w", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) {
                fake2d::Rect r{};
                if (!skels().Bounds(static_cast<int>(id), r)) {
                    return 0.0;
                }
                return static_cast<double>(r.width);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_bounds_h", false,
        std::function<double(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) {
                fake2d::Rect r{};
                if (!skels().Bounds(static_cast<int>(id), r)) {
                    return 0.0;
                }
                return static_cast<double>(r.height);
            }));
    /// Push a mesh hull into a light occluder under the same root as skel_draw.
    /// Returns how many hull verts were written (0 on failure / empty).
    fakelua::RegisterNativeFunction(
        state, "skel_sync_occluder", false,
        std::function<std::int64_t(fakelua::State *, double, double, double, double,
                                   double, double, double)>(
            [skels, engine](fakelua::State *, double id, double occ, double att,
                            double x, double y, double scale,
                            double facing) -> std::int64_t {
                fake2d::Vec2 hull[fake2d::LightSystem::kMaxOccluderVerts];
                const int n = skels().MeshHullWorld(
                    static_cast<int>(id), static_cast<int>(att),
                    fake2d::Vec2{static_cast<float>(x), static_cast<float>(y)},
                    static_cast<float>(scale), static_cast<float>(facing), hull,
                    fake2d::LightSystem::kMaxOccluderVerts);
                if (n < 3) {
                    return 0;
                }
                engine->GetRenderer().Lights().SetOccluderPoly(static_cast<int>(occ),
                                                               hull, n);
                return n;
            }));

    // --- drawing ------------------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "skel_draw", false,
        std::function<void(fakelua::State *, double, double, double, double, double,
                           double, double, double, double)>(
            [draw](fakelua::State *, double id, double x, double y, double s, double facing,
                   double r, double g, double b, double a) {
                draw(static_cast<int>(id), x, y, s, facing, r, g, b, a, false);
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_draw_ex", false,
        std::function<void(fakelua::State *, double, double, double, double, double,
                           double, double, double, double, double)>(
            [engine](fakelua::State *, double id, double x, double y, double rot_deg,
                     double sx, double sy, double r, double g, double b, double a) {
                engine->GetSkeletons().DrawTransformed(
                    engine->GetRenderer(), static_cast<int>(id),
                    {static_cast<float>(x), static_cast<float>(y)},
                    static_cast<float>(rot_deg), static_cast<float>(sx),
                    static_cast<float>(sy),
                    {static_cast<float>(r), static_cast<float>(g),
                     static_cast<float>(b), static_cast<float>(a)});
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_draw_bones", false,
        std::function<void(fakelua::State *, double, double, double, double, double,
                           double, double, double, double)>(
            [draw](fakelua::State *, double id, double x, double y, double s, double facing,
                   double r, double g, double b, double a) {
                draw(static_cast<int>(id), x, y, s, facing, r, g, b, a, true);
            }));

    // --- events and stats ---------------------------------------------------
    fakelua::RegisterNativeFunction(
        state, "skel_event_count", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [skels](fakelua::State *, double id) -> std::int64_t {
                return skels().EventCount(static_cast<int>(id));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_event_name", false,
        std::function<std::string(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double index) {
                return skels().EventName(static_cast<int>(id), static_cast<int>(index));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_event_data", false,
        std::function<double(fakelua::State *, double, double)>(
            [skels](fakelua::State *, double id, double index) {
                return skels().EventData(static_cast<int>(id), static_cast<int>(index));
            }));
    fakelua::RegisterNativeFunction(
        state, "skel_stat", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [skels](fakelua::State *, double which) -> std::int64_t {
                const SkeletonSystem::Stats s = skels().GetStats();
                switch (static_cast<int>(which)) {
                    case 1: return s.assets;
                    case 2: return s.instances;
                    case 3: return s.bones_posed;
                    case 4: return s.slots_drawn;
                    case 5: return s.draw_calls;
                    case 6: return s.events_fired;
                    case 7: return s.clips;
                    default: return 0;
                }
            }));
}


void RegisterWindowApi(fakelua::State *state, Engine *engine) {
    fakelua::RegisterNativeFunction(
        state, "window_quit", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->RequestQuit(); }));

    // Demo launcher. The catalogue lives in fake2d/demos.h and is the same one
    // the command line parses, so the menu can only ever offer a demo the host
    // knows how to start.
    fakelua::RegisterNativeFunction(
        state, "app_launch", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view demo) {
                engine->RequestRelaunch(demo);
            }));

    fakelua::RegisterNativeFunction(
        state, "demo_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(kDemoCount);
            }));

    fakelua::RegisterNativeFunction(
        state, "demo_flag", false,
        std::function<std::string(fakelua::State *, double)>(
            [](fakelua::State *, double index) -> std::string {
                if (index < 0 || static_cast<std::size_t>(index) >= kDemoCount) {
                    return {};
                }
                return kDemos[static_cast<std::size_t>(index)].flag;
            }));

    fakelua::RegisterNativeFunction(
        state, "demo_script", false,
        std::function<std::string(fakelua::State *, double)>(
            [](fakelua::State *, double index) -> std::string {
                if (index < 0 || static_cast<std::size_t>(index) >= kDemoCount) {
                    return {};
                }
                return kDemos[static_cast<std::size_t>(index)].script;
            }));

    fakelua::RegisterNativeFunction(
        state, "demo_category", false,
        std::function<std::string(fakelua::State *, double)>(
            [](fakelua::State *, double index) -> std::string {
                if (index < 0 || static_cast<std::size_t>(index) >= kDemoCount) {
                    return {};
                }
                return kDemos[static_cast<std::size_t>(index)].category;
            }));

    fakelua::RegisterNativeFunction(
        state, "window_set_title", false,
        std::function<void(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view title) { engine->SetWindowTitle(title); }));

    fakelua::RegisterNativeFunction(
        state, "window_set_fullscreen", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double fullscreen) {
                engine->SetFullscreen(fullscreen != 0.0);
            }));

    fakelua::RegisterNativeFunction(
        state, "window_fullscreen", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->IsFullscreen(); }));

    fakelua::RegisterNativeFunction(
        state, "window_width", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->WindowWidth();
            }));
    fakelua::RegisterNativeFunction(
        state, "window_height", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->WindowHeight();
            }));

    // Responsive viewport scaling & safe-area insets.
    fakelua::RegisterNativeFunction(
        state, "viewport_set_mode", false,
        std::function<bool(fakelua::State *, std::string)>(
            [engine](fakelua::State *, std::string mode_str) {
                ViewportScaleMode m = ViewportScaleMode::FitLetterbox;
                if (!ParseViewportScaleMode(mode_str, m)) {
                    return false;
                }
                engine->SetViewportScaleMode(m);
                return true;
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_mode", false,
        std::function<std::string(fakelua::State *)>(
            [engine](fakelua::State *) {
                return std::string(ViewportScaleModeName(engine->GetViewportScaleMode()));
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_set_design_size", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double w, double h) {
                engine->SetDesignResolution(static_cast<int>(std::llround(w)),
                                            static_cast<int>(std::llround(h)));
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_design_w", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetViewportLayout().design_width);
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_design_h", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetViewportLayout().design_height);
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_logical_w", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetViewportLayout().logical_width);
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_logical_h", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetViewportLayout().logical_height);
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_scale", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetViewportLayout().pixel_scale);
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_x", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->GetViewportLayout().viewport_x;
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_y", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->GetViewportLayout().viewport_y;
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_w", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->GetViewportLayout().viewport_w;
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_h", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return engine->GetViewportLayout().viewport_h;
            }));
    fakelua::RegisterNativeFunction(
        state, "viewport_set_letterbox_color", false,
        std::function<void(fakelua::State *, double, double, double, double)>(
            [engine](fakelua::State *, double r, double g, double b, double a) {
                engine->SetLetterboxColor(Color{static_cast<float>(r), static_cast<float>(g),
                                                static_cast<float>(b), static_cast<float>(a)});
            }));
    fakelua::RegisterNativeFunction(
        state, "safe_area_top", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetSafeAreaInsets().top);
            }));
    fakelua::RegisterNativeFunction(
        state, "safe_area_right", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetSafeAreaInsets().right);
            }));
    fakelua::RegisterNativeFunction(
        state, "safe_area_bottom", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetSafeAreaInsets().bottom);
            }));
    fakelua::RegisterNativeFunction(
        state, "safe_area_left", false,
        std::function<double(fakelua::State *)>(
            [engine](fakelua::State *) {
                return static_cast<double>(engine->GetSafeAreaInsets().left);
            }));
    fakelua::RegisterNativeFunction(
        state, "window_set_size", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double width, double height) {
                engine->SetWindowSize(static_cast<int>(std::llround(width)),
                                      static_cast<int>(std::llround(height)));
            }));
    fakelua::RegisterNativeFunction(
        state, "window_resizable", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->WindowResizable(); }));
    fakelua::RegisterNativeFunction(
        state, "window_set_resizable", false,
        std::function<void(fakelua::State *, bool)>(
            [engine](fakelua::State *, bool resizable) {
                engine->SetWindowResizable(resizable);
            }));
    fakelua::RegisterNativeFunction(
        state, "window_set_min_size", false,
        std::function<void(fakelua::State *, double, double)>(
            [engine](fakelua::State *, double width, double height) {
                engine->SetMinWindowSize(static_cast<int>(std::llround(width)),
                                         static_cast<int>(std::llround(height)));
            }));
    fakelua::RegisterNativeFunction(
        state, "window_cursor", false,
        std::function<void(fakelua::State *, double)>(
            [engine](fakelua::State *, double shape) {
                engine->SetCursorShape(static_cast<int>(std::llround(shape)));
            }));

    fakelua::RegisterNativeFunction(
        state, "window_set_vsync", false,
        std::function<void(fakelua::State *, bool)>(
            [engine](fakelua::State *, bool on) { engine->SetVSync(on); }));
    fakelua::RegisterNativeFunction(
        state, "window_vsync", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->VSync(); }));
    fakelua::RegisterNativeFunction(
        state, "window_focused", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->WindowFocused(); }));
    fakelua::RegisterNativeFunction(
        state, "window_pump", false,
        std::function<void(fakelua::State *)>(
            [engine](fakelua::State *) { engine->PumpWindowFrame(); }));
    fakelua::RegisterNativeFunction(
        state, "window_video_mode_count", false,
        std::function<std::int64_t(fakelua::State *)>(
            [engine](fakelua::State *) -> std::int64_t {
                return static_cast<std::int64_t>(engine->VideoModes().size());
            }));
    fakelua::RegisterNativeFunction(
        state, "window_video_mode_w", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::int64_t {
                const auto modes = engine->VideoModes();
                const auto i = static_cast<std::size_t>(std::llround(index));
                return i < modes.size() ? modes[i].width : 0;
            }));
    fakelua::RegisterNativeFunction(
        state, "window_video_mode_h", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::int64_t {
                const auto modes = engine->VideoModes();
                const auto i = static_cast<std::size_t>(std::llround(index));
                return i < modes.size() ? modes[i].height : 0;
            }));
    fakelua::RegisterNativeFunction(
        state, "window_video_mode_hz", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [engine](fakelua::State *, double index) -> std::int64_t {
                const auto modes = engine->VideoModes();
                const auto i = static_cast<std::size_t>(std::llround(index));
                return i < modes.size() ? modes[i].refresh_hz : 0;
            }));
    // Icon: pass a flat RGBA byte string (length must be w*h*4).
    fakelua::RegisterNativeFunction(
        state, "window_set_icon", false,
        std::function<bool(fakelua::State *, std::string_view, double, double)>(
            [engine](fakelua::State *, std::string_view rgba, double w, double h) {
                const int width = static_cast<int>(std::llround(w));
                const int height = static_cast<int>(std::llround(h));
                if (width <= 0 || height <= 0) {
                    return false;
                }
                const std::size_t need = static_cast<std::size_t>(width) *
                                         static_cast<std::size_t>(height) * 4u;
                if (rgba.size() < need) {
                    return false;
                }
                engine->SetWindowIcon(reinterpret_cast<const unsigned char *>(rgba.data()),
                                      width, height);
                return true;
            }));

    // Typed settings + key bindings
    fakelua::RegisterNativeFunction(
        state, "settings_load", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->GetSettings().LoadConfig(); }));
    fakelua::RegisterNativeFunction(
        state, "settings_save", false,
        std::function<bool(fakelua::State *)>(
            [engine](fakelua::State *) { return engine->GetSettings().SaveConfig(); }));
    fakelua::RegisterNativeFunction(
        state, "settings_set_bool", false,
        std::function<void(fakelua::State *, std::string_view, bool)>(
            [engine](fakelua::State *, std::string_view key, bool v) {
                engine->GetSettings().SetBool(key, v);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_get_bool", false,
        std::function<bool(fakelua::State *, std::string_view, bool)>(
            [engine](fakelua::State *, std::string_view key, bool fb) {
                return engine->GetSettings().GetBool(key, fb);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_set_int", false,
        std::function<void(fakelua::State *, std::string_view, double, double, double)>(
            [engine](fakelua::State *, std::string_view key, double v, double lo, double hi) {
                engine->GetSettings().SetInt(key, static_cast<int>(std::llround(v)),
                                             static_cast<int>(std::llround(lo)),
                                             static_cast<int>(std::llround(hi)));
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_get_int", false,
        std::function<std::int64_t(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view key, double fb) -> std::int64_t {
                return engine->GetSettings().GetInt(key, static_cast<int>(std::llround(fb)));
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_set_float", false,
        std::function<void(fakelua::State *, std::string_view, double, double, double)>(
            [engine](fakelua::State *, std::string_view key, double v, double lo, double hi) {
                engine->GetSettings().SetFloat(key, v, lo, hi);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_get_float", false,
        std::function<double(fakelua::State *, std::string_view, double)>(
            [engine](fakelua::State *, std::string_view key, double fb) {
                return engine->GetSettings().GetFloat(key, fb);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_set_str", false,
        std::function<void(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view key, std::string_view v) {
                engine->GetSettings().SetString(key, v);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_get_str", false,
        std::function<std::string(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view key, std::string_view fb) {
                return engine->GetSettings().GetString(key, fb);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_bind", false,
        std::function<void(fakelua::State *, std::string_view, std::string_view)>(
            [engine](fakelua::State *, std::string_view action, std::string_view key) {
                engine->GetSettings().SetBinding(action, key);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_binding", false,
        std::function<std::string(fakelua::State *, std::string_view)>(
            [engine](fakelua::State *, std::string_view action) {
                return engine->GetSettings().GetBinding(action);
            }));
    fakelua::RegisterNativeFunction(
        state, "settings_apply_bindings", false,
        std::function<void(fakelua::State *)>([engine](fakelua::State *) {
            engine->GetSettings().ApplyBindings(engine->GetInput());
        }));
    fakelua::RegisterNativeFunction(
        state, "settings_clear_bindings", false,
        std::function<void(fakelua::State *)>([engine](fakelua::State *) {
            engine->GetSettings().ClearBinding();
        }));
}


void RegisterWebBridgeApi(fakelua::State *state) {
    // ---- WebSocket (browser WebSocket on Web, no-op stubs on native) -------
    fakelua::RegisterNativeFunction(
        state, "ws_connect", false,
        std::function<std::int64_t(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view url) -> std::int64_t {
                return web_bridge::WsConnect(url);
            }));
    fakelua::RegisterNativeFunction(
        state, "ws_send", false,
        std::function<bool(fakelua::State *, double, std::string_view)>(
            [](fakelua::State *, double handle, std::string_view text) -> bool {
                return web_bridge::WsSend(static_cast<std::int64_t>(std::llround(handle)), text);
            }));
    fakelua::RegisterNativeFunction(
        state, "ws_poll", false,
        std::function<std::string(fakelua::State *, double)>(
            [](fakelua::State *, double handle) -> std::string {
                return web_bridge::WsPoll(static_cast<std::int64_t>(std::llround(handle)));
            }));
    fakelua::RegisterNativeFunction(
        state, "ws_poll_event", false,
        std::function<std::string(fakelua::State *, double)>(
            [](fakelua::State *, double handle) -> std::string {
                return web_bridge::WsPollEvent(static_cast<std::int64_t>(std::llround(handle)));
            }));
    fakelua::RegisterNativeFunction(
        state, "ws_pending_count", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [](fakelua::State *, double handle) -> std::int64_t {
                return web_bridge::WsPendingCount(static_cast<std::int64_t>(std::llround(handle)));
            }));
    fakelua::RegisterNativeFunction(
        state, "ws_state", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [](fakelua::State *, double handle) -> std::int64_t {
                return web_bridge::WsState(static_cast<std::int64_t>(std::llround(handle)));
            }));
    fakelua::RegisterNativeFunction(
        state, "ws_close", false,
        std::function<void(fakelua::State *, double)>(
            [](fakelua::State *, double handle) {
                web_bridge::WsClose(static_cast<std::int64_t>(std::llround(handle)));
            }));
    fakelua::RegisterNativeFunction(
        state, "ws_set_keepalive", false,
        std::function<bool(fakelua::State *, double, double, std::string_view)>(
            [](fakelua::State *, double handle, double interval_ms,
               std::string_view payload) -> bool {
                return web_bridge::WsSetKeepalive(
                    static_cast<std::int64_t>(std::llround(handle)),
                    static_cast<std::int64_t>(std::llround(interval_ms)), payload);
            }));

    // ---- Browser location & localStorage (no-op stubs on native) -----------
    fakelua::RegisterNativeFunction(
        state, "web_is_browser", false,
        std::function<bool(fakelua::State *)>(
            [](fakelua::State *) -> bool { return web_bridge::IsBrowser(); }));
    fakelua::RegisterNativeFunction(
        state, "web_get_href", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) -> std::string { return web_bridge::GetHref(); }));
    fakelua::RegisterNativeFunction(
        state, "web_get_protocol", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) -> std::string { return web_bridge::GetProtocol(); }));
    fakelua::RegisterNativeFunction(
        state, "web_get_host", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) -> std::string { return web_bridge::GetHost(); }));
    fakelua::RegisterNativeFunction(
        state, "web_get_hostname", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) -> std::string { return web_bridge::GetHostname(); }));
    fakelua::RegisterNativeFunction(
        state, "web_get_pathname", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) -> std::string { return web_bridge::GetPathname(); }));
    fakelua::RegisterNativeFunction(
        state, "web_get_search", false,
        std::function<std::string(fakelua::State *)>(
            [](fakelua::State *) -> std::string { return web_bridge::GetSearch(); }));
    fakelua::RegisterNativeFunction(
        state, "web_storage_get", false,
        std::function<std::string(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view key) -> std::string {
                return web_bridge::StorageGet(key);
            }));
    fakelua::RegisterNativeFunction(
        state, "web_storage_has", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view key) -> bool {
                return web_bridge::StorageHas(key);
            }));
    fakelua::RegisterNativeFunction(
        state, "web_storage_set", false,
        std::function<bool(fakelua::State *, std::string_view, std::string_view)>(
            [](fakelua::State *, std::string_view key, std::string_view value) -> bool {
                return web_bridge::StorageSet(key, value);
            }));
    fakelua::RegisterNativeFunction(
        state, "web_storage_remove", false,
        std::function<bool(fakelua::State *, std::string_view)>(
            [](fakelua::State *, std::string_view key) -> bool {
                return web_bridge::StorageRemove(key);
            }));
}

void RegisterDebugApi(fakelua::State *state) {
    fakelua::RegisterNativeFunction(
        state, "log_number", false,
        std::function<void(fakelua::State *, double)>(
            [](fakelua::State *, double value) { std::fprintf(stderr, "[script] %g\n", value); }));

    // Numeric slot readers (ent_num, math.floor results) hand back a float;
    // handle-based APIs such as phys_destroy / phys_joint_destroy need an
    // integer type, so scripts convert explicitly instead of failing on a
    // type mismatch deep inside a native call.
    fakelua::RegisterNativeFunction(
        state, "to_int", false,
        std::function<std::int64_t(fakelua::State *, double)>(
            [](fakelua::State *, double value) -> std::int64_t {
                return static_cast<std::int64_t>(std::llround(value));
            }));
}

} // namespace

void RegisterScriptApi(fakelua::State *state, Engine *engine) {
    if (!state || !engine) {
        return;
    }
    RegisterDrawApi(state, engine);
    RegisterBatchApi(state, engine);
    RegisterLineApi(state, engine);
    RegisterTextApi(state, engine);
    RegisterCameraApi(state, engine);
    RegisterSpriteApi(state, engine);
    RegisterInputApi(state, engine);
    RegisterTimeApi(state, engine);
    RegisterAudioApi(state, engine);
    RegisterParticleApi(state, engine);
    RegisterPhysicsApi(state, engine);
    RegisterAnimationApi(state, engine);
    RegisterTilemapApi(state, engine);
    RegisterUiApi(state, engine);
    RegisterStorageApi(state, engine);
    RegisterI18nApi(state, engine);
    RegisterPlatformApi(state, engine);
    RegisterModApi(state, engine);
    RegisterLogApi(state);
    RegisterUtilityApi(state, engine);
    RegisterEntityApi(state, engine);
    RegisterShaderApi(state, engine);
    RegisterWindowApi(state, engine);
    RegisterLightingApi(state, engine);
    RegisterSkeletonApi(state, engine);
    RegisterWebBridgeApi(state);
    RegisterDebugApi(state);
}

} // namespace fake2d
