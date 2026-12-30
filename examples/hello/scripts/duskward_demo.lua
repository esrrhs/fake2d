-- DUSKWARD: Atmospheric Jointed Physics & Skeletal Platformer Sandbox.
--
-- Original twilight-lantern physics platformer showcasing:
--   * Multi-bone SkeletonSystem character rig (duskward_walker.json) with
--     natural walk/run cadence & hysteresis, hand-on-rope swing, horizontal
--     freestyle swim, eye-blink slot tracks, and dynamic lantern lighting.
--   * Twilight cave overhang + cliff chasm with hanging rope (must swing
--     across; falling into the abyss triggers death & auto-respawn).
--   * Contextual 2nd action button (GRAB) shown only near rope or crate.
--   * High stone step after the chasm with a push/pull crate puzzle.
--   * Lowland sunken river basin with buoyancy physics & swimming.
--   * Destination black hole vortex that completes & resets the entire level.
--
-- Controls: A/D or Arrows move, Shift run, Space/W/Up jump,
--           E grab rope / hold E to pull crate, K sever/ragdoll, R reset.
-- Touch: left 360-degree joystick + right JUMP button (+ contextual GRAB).
-- Headless self-checks: DUSKWARD_TEST=1 / LIMBO_TEST=1 tests water buoyancy &
-- sever tethers; DUSKWARD_TEST=2 / LIMBO_TEST=2 drives right and logs
-- "duskward: walk PASS".

local WORLD_W = 3160.0
local GROUND_Y = 490.0
local CHASM_X0 = 920.0
local CHASM_X1 = 1250.0
local STEP_X0 = 1660.0
local STEP_X1 = 1920.0
local STEP_Y = 352.0
local WATER_X0 = 2020.0
local WATER_X1 = 2560.0
local WATER_Y = 485.0
local RIVER_BED_Y = 585.0
local FAR_SHORE_X0 = 2610.0
local FAR_SHORE_Y = 465.0
local PORTAL_X = 2890.0
local PORTAL_Y = 412.0
local PORTAL_R = 46.0

local SPAWN_X = 260.0
local SPAWN_Y = 452.0
local ROPE_AX = 1085.0
local ROPE_AY = 128.0
local ROPE_NODES = 9
local ROPE_SEG_LEN = 28.0
local ROPE_GRAB_R = 96.0
local CRATE_SPAWN_X = 1435.0
local CRATE_HX = 26.0
local CRATE_HY = 26.0
local CRATE_GRAB_DIST = 54.0

local TAG_ROPE = 1
local TAG_PLANK = 2
local TAG_PROP = 3
local TAG_STATIC = 4

local CAT_HERO = 8
local MASK_NOT_HERO = 0xFFFF - CAT_HERO

local MAX_WALK = 145.0
local MAX_RUN = 255.0
local RUN_ENTER_SPEED = 175.0
local RUN_EXIT_SPEED = 150.0
local COYOTE_MAX = 0.10
local JUMP_BUF_MAX = 0.12
-- Distance from the alive hero body's centre to the soles of its boots.
local FOOT_OFF = 38.0
local HERO_HALF_W = 9.0
-- Ground speed at which walk / run clips play at 1.0x (natural cadence).
local WALK_STRIDE_SPEED = 155.0
local RUN_STRIDE_SPEED = 225.0
local WIN_DUR = 1.25
local CLIFF_RESPAWN_DUR = 1.15

-- Solid terrain blocks defining the entire level silhouette:
-- Start glade -> (open cliff chasm 920..1250) -> lower terrace -> high step
-- -> west bank steps -> sunken riverbed -> east bank steps -> far shore.
local TERRAIN_RECTS = {
    {x0 = -60.0,  x1 = 920.0,  top = 490.0, bot = 960.0, kind = "ground"},
    {x0 = 1250.0, x1 = 1660.0, top = 490.0, bot = 960.0, kind = "ground"},
    {x0 = 1660.0, x1 = 1920.0, top = 352.0, bot = 960.0, kind = "step"},
    {x0 = 1920.0, x1 = 1970.0, top = 415.0, bot = 960.0, kind = "bank"},
    {x0 = 1970.0, x1 = 2020.0, top = 475.0, bot = 960.0, kind = "bank"},
    {x0 = 2020.0, x1 = 2070.0, top = 535.0, bot = 960.0, kind = "bank"},
    {x0 = 2020.0, x1 = 2560.0, top = 585.0, bot = 960.0, kind = "riverbed"},
    {x0 = 2510.0, x1 = 2560.0, top = 535.0, bot = 960.0, kind = "bank"},
    {x0 = 2560.0, x1 = 2610.0, top = 495.0, bot = 960.0, kind = "bank"},
    {x0 = 2610.0, x1 = 3220.0, top = 465.0, bot = 960.0, kind = "shore"}
}

-- Cave ceiling rock formations overhanging the chasm so the rope mounts to rock.
local CAVE_CEILING_PIECES = {
    {x = 790.0,  w = 130.0, bot = 152.0},
    {x = 895.0,  w = 150.0, bot = 134.0},
    {x = 1015.0, w = 155.0, bot = 130.0},
    {x = 1140.0, w = 150.0, bot = 136.0},
    {x = 1260.0, w = 145.0, bot = 148.0},
    {x = 1370.0, w = 90.0,  bot = 118.0}
}

local CAVE_STALACTITES = {
    {x = 855.0,  w = 24.0, h = 44.0, y = 144.0},
    {x = 945.0,  w = 20.0, h = 38.0, y = 132.0},
    {x = 1025.0, w = 18.0, h = 30.0, y = 128.0},
    {x = 1145.0, w = 22.0, h = 36.0, y = 134.0},
    {x = 1225.0, w = 26.0, h = 46.0, y = 138.0},
    {x = 1315.0, w = 20.0, h = 34.0, y = 144.0}
}

-- Static scenery layouts (constant tables; never mutated).
local FAR_TREES = {
    {x = 70.0, s = 0.85}, {x = 240.0, s = 1.05}, {x = 430.0, s = 0.78},
    {x = 640.0, s = 1.12}, {x = 1540.0, s = 0.90}, {x = 1800.0, s = 1.02},
    {x = 2120.0, s = 0.84}, {x = 2420.0, s = 0.96}, {x = 2740.0, s = 1.10},
    {x = 3010.0, s = 0.92}
}

local MID_TREES = {
    {x = 120.0, s = 0.95}, {x = 360.0, s = 1.08}, {x = 610.0, s = 0.88},
    {x = 1490.0, s = 0.92}, {x = 2690.0, s = 1.04}, {x = 3040.0, s = 0.94}
}

local RUINS = {
    {x = 180.0, s = 0.92, y = 490.0},
    {x = 680.0, s = 0.96, y = 490.0},
    {x = 1800.0, s = 0.85, y = 352.0},
    {x = 2730.0, s = 0.94, y = 465.0}
}

local SHRINE_LANTERNS = {
    {x = 155.0, y = 438.0, gy = 490.0},
    {x = 540.0, y = 438.0, gy = 490.0},
    {x = 875.0, y = 438.0, gy = 490.0},
    {x = 1300.0, y = 438.0, gy = 490.0},
    {x = 1715.0, y = 300.0, gy = 352.0},
    {x = 2655.0, y = 413.0, gy = 465.0}
}

local LIGHT_SHAFTS = {
    {x = 220.0, w = 135.0, a = 0.085},
    {x = 620.0, w = 160.0, a = 0.075},
    {x = 1510.0, w = 155.0, a = 0.075},
    {x = 2280.0, w = 190.0, a = 0.070},
    {x = 2790.0, w = 150.0, a = 0.080}
}

local FIREFLIES = {
    {x = 190.0, y = 380.0, r = 24.0, sp = 1.1, ph = 0.3},
    {x = 390.0, y = 340.0, r = 30.0, sp = 0.9, ph = 1.7},
    {x = 650.0, y = 390.0, r = 22.0, sp = 1.3, ph = 2.9},
    {x = 1360.0, y = 370.0, r = 26.0, sp = 1.0, ph = 0.9},
    {x = 1780.0, y = 270.0, r = 24.0, sp = 1.15, ph = 2.1},
    {x = 2160.0, y = 430.0, r = 30.0, sp = 0.95, ph = 4.1},
    {x = 2410.0, y = 435.0, r = 28.0, sp = 1.1, ph = 1.4},
    {x = 2720.0, y = 380.0, r = 26.0, sp = 0.9, ph = 3.2}
}

-- Ragdoll fallback geometry specs (shown cleanly after SEVER / ragdoll mode)
local TORSO_SPEC = {
    {0.0, -10.0, 16.0, 12.0},
    {0.0, 1.0, 13.0, 12.0},
    {0.0, 11.5, 14.0, 10.0}
}
local ARM_SPEC = {
    {0.0, 0.0, 6.5, 20.0}
}
local LEG_SPEC = {
    {0.0, 0.0, 8.0, 22.0}
}
local HEAD_SPEC = {
    {0.0, 0.0, 16.5, 17.5}
}

local S = new_global_obj("duskward_demo", "state")

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function reset_state()
    S.brick_tex = 0
    S.ball_tex = 0
    S.bg_tex = 0
    S.ground_tex = 0
    S.tree_tex = 0
    S.ruin_tex = 0
    S.white_tex = 0
    S.rope_tex = 0
    S.water_tex = 0
    S.glow_tex = 0
    S.circle_tex = 0
    S.skel_asset = 0
    S.skel_hero = 0
    S.lantern_bone = -1
    S.inited = false
    S.statics_built = false
    S.rope_anchor = 0
    S.hd_head = 0
    S.hd_torso = 0
    S.hd_arm_l = 0
    S.hd_arm_r = 0
    S.hd_leg_l = 0
    S.hd_leg_r = 0
    S.j_neck = 0
    S.j_shoulder_l = 0
    S.j_shoulder_r = 0
    S.j_hip_l = 0
    S.j_hip_r = 0
    S.j_grab = 0
    S.rope_tip = 0
    S.rope_prev = 0
    S.p_crate = 0
    S.p_ball = 0
    S.p_wood = 0
    S.p_stone = 0
    S.alive = 1
    S.death_reason = ""
    S.respawn_t = 0.0
    S.win_t = 0.0
    S.grabbed = 0
    S.crate_grabbed = 0
    S.crate_side = 1.0
    S.frame = 0
    S.time = 0.0
    S.auto = 0
    S.gait_phase = 0.0
    S.gait_amp = 0.0
    S.leg_spread = 0.0
    S.walk_speed = 0.0
    S.face = 1.0
    S.coyote_t = 0.0
    S.jump_buf_t = 0.0
    S.was_grounded = 1
    S.squash_t = 0.0
    S.cur_clip = "idle"
    S.run_hold_t = 0.0
    S.splash_t = 0.0
    S.splash_x = 0.0
    S.cam_x = SPAWN_X
    S.cam_y = 270.0
    S.vw = 960.0
    S.vh = 540.0
    S.sat = 0.0
    S.sar = 0.0
    S.sab = 0.0
    S.sal = 0.0
    S.portrait = 0
    S.show_touch = 0
    -- Per-frame touch button states
    S.t_jump = 0
    S.t_jump_prev = 0
    S.t_rope = 0
    S.t_rope_prev = 0
    S.t_sever_prev = 0
    S.t_reset_prev = 0
    -- Bound finger ids. Browser touch identifiers may be 0, so nil = unbound.
    S.stick_touch_id = nil
    S.jump_touch_id = nil
    S.rope_touch_id = nil
    S.mouse_role = nil
    S.stick_active = 0
    S.stick_axis = 0.0
    S.stick_dx = 0.0
    S.stick_dy = 0.0
    S.knob_dx = 0.0
    S.knob_dy = 0.0
    S.lantern_wx = SPAWN_X + 14.0
    S.lantern_wy = SPAWN_Y - 6.0
    -- Alive platformer controller state
    S.on_ground = 1
    S.support_y = GROUND_Y
    S.prev_feet = GROUND_Y
    S.lean = 0.0
    S.swim_kick_t = 0.0
end

local function add_entity(tag, body, joint)
    local e = ent_create(tag)
    ent_set_num(e, 0, body)
    ent_set_num(e, 1, joint)
    return e
end

local function init_assets()
    S.brick_tex = sprite_load("assets/art/wood_plank.png")
    S.ball_tex = sprite_load("assets/ball.png")
    S.bg_tex = sprite_load("assets/art/duskward_bg.png")
    S.ground_tex = sprite_load("assets/art/duskward_ground.png")
    S.tree_tex = sprite_load("assets/art/duskward_tree.png")
    S.ruin_tex = sprite_load("assets/art/duskward_ruin.png")
    S.white_tex = sprite_load("assets/white.png")
    S.rope_tex = sprite_load("assets/art/duskward_rope.png")
    S.water_tex = sprite_load("assets/art/duskward_water.png")
    S.glow_tex = sprite_load("assets/art/glow.png")
    -- Anti-aliased white disc (shared with Slingshot Siege) for round touch controls.
    S.circle_tex = sprite_load("assets/art/slingshot_circle.png")
    S.skel_asset = skel_load("assets/skeleton/duskward_walker.json")
    if S.skel_asset ~= 0 then
        S.skel_hero = skel_create(S.skel_asset)
        skel_set_mix(S.skel_hero, 0.14)
        skel_set_clip(S.skel_hero, "idle")
        S.lantern_bone = skel_bone_index(S.skel_hero, "lantern")
    end
end

local function create_statics()
    if not S.statics_built then
        S.statics_built = true
        for i = 1, #TERRAIN_RECTS do
            local r = TERRAIN_RECTS[i]
            local cx = (r.x0 + r.x1) * 0.5
            local cy = (r.top + r.bot) * 0.5
            local hx = (r.x1 - r.x0) * 0.5
            local hy = (r.bot - r.top) * 0.5
            local b = phys_create_box(cx, cy, hx, hy)
            phys_set_static(b, true)
            phys_set_friction(b, 0.85)
            phys_set_restitution(b, 0.0)
        end
    end
    if S.rope_anchor == 0 then
        S.rope_anchor = phys_create_circle(ROPE_AX, ROPE_AY, 6.0)
        phys_set_static(S.rope_anchor, true)
    end
end

local function make_part(kind, x, y, hx, hy, density)
    local b = 0
    if kind == 0 then
        b = phys_create_circle_cat(x, y, hx, CAT_HERO, MASK_NOT_HERO)
    else
        b = phys_create_box_cat(x, y, hx, hy, CAT_HERO, MASK_NOT_HERO)
    end
    phys_set_density(b, density)
    phys_set_friction(b, 0.75)
    phys_set_restitution(b, 0.02)
    return b
end

local function set_limbs_sensor(sensor)
    local parts = {S.hd_head, S.hd_arm_l, S.hd_arm_r, S.hd_leg_l, S.hd_leg_r}
    for i = 1, 5 do
        if parts[i] ~= 0 then
            phys_set_sensor(parts[i], sensor)
        end
    end
end

local function build_ragdoll()
    local x = SPAWN_X
    local y = SPAWN_Y
    S.hd_head = make_part(0, x, y - 24.0, 8.0, 8.0, 0.5)
    S.hd_torso = make_part(1, x, y, 8.0, 16.0, 0.7)
    S.hd_arm_l = make_part(1, x - 9.0, y + 1.0, 4.0, 10.0, 0.45)
    S.hd_arm_r = make_part(1, x + 9.0, y + 1.0, 4.0, 10.0, 0.45)
    S.hd_leg_l = make_part(1, x - 5.5, y + 27.0, 4.0, 11.0, 0.5)
    S.hd_leg_r = make_part(1, x + 5.5, y + 27.0, 4.0, 11.0, 0.5)

    S.j_neck = phys_joint_revolute(S.hd_torso, S.hd_head, x, y - 16.0, x, y - 16.0)
    S.j_shoulder_l = phys_joint_revolute(S.hd_torso, S.hd_arm_l,
                                         x - 9.0, y - 10.0, x - 9.0, y - 10.0)
    S.j_shoulder_r = phys_joint_revolute(S.hd_torso, S.hd_arm_r,
                                         x + 9.0, y - 10.0, x + 9.0, y - 10.0)
    S.j_hip_l = phys_joint_revolute(S.hd_torso, S.hd_leg_l,
                                    x - 5.5, y + 16.0, x - 5.5, y + 16.0)
    S.j_hip_r = phys_joint_revolute(S.hd_torso, S.hd_leg_r,
                                    x + 5.5, y + 16.0, x + 5.5, y + 16.0)

    phys_joint_limit(S.j_neck, -0.16, 0.16)
    phys_joint_limit(S.j_shoulder_l, -0.8, 0.8)
    phys_joint_limit(S.j_shoulder_r, -0.8, 0.8)
    phys_joint_limit(S.j_hip_l, -1.1, 1.1)
    phys_joint_limit(S.j_hip_r, -1.1, 1.1)
    phys_joint_motor(S.j_neck, 0.0, 400000.0)

    phys_set_damping(S.hd_arm_l, 0.0, 2.0)
    phys_set_damping(S.hd_arm_r, 0.0, 2.0)
    phys_set_damping(S.hd_leg_l, 0.0, 2.0)
    phys_set_damping(S.hd_leg_r, 0.0, 2.0)

    phys_set_fixed_rot(S.hd_torso, true)
    phys_set_rot(S.hd_torso, 0.0)
    phys_set_ang_vel(S.hd_torso, 0.0)
    phys_set_friction(S.hd_torso, 0.0)
    set_limbs_sensor(true)
end

local function build_rope()
    local prev = S.rope_anchor
    S.rope_tip = 0
    S.rope_prev = S.rope_anchor
    for i = 0, ROPE_NODES - 1 do
        local r = 5.0
        if i == ROPE_NODES - 1 then
            r = 9.0
        end
        local b = phys_create_circle(ROPE_AX, ROPE_AY + ROPE_SEG_LEN * (i + 1), r)
        phys_set_density(b, 0.45)
        phys_set_friction(b, 0.5)
        phys_set_restitution(b, 0.05)
        local ax = phys_x(prev)
        local ay = phys_y(prev)
        local j = phys_joint_distance(prev, b, ax, ay, phys_x(b), phys_y(b))
        add_entity(TAG_ROPE, b, j)
        S.rope_prev = prev
        prev = b
    end
    S.rope_tip = prev
end

local function add_prop(kind, x, y, sx, sy, density, buoy, shade, fixed_rot)
    local b = 0
    if kind == 0 then
        b = phys_create_circle(x, y, sx)
    else
        b = phys_create_box(x, y, sx, sy)
    end
    phys_set_density(b, density)
    phys_set_friction(b, 0.36)
    phys_set_restitution(b, 0.06)
    if fixed_rot then
        phys_set_fixed_rot(b, true)
    end
    local e = add_entity(TAG_PROP, b, 0)
    ent_set_num(e, 2, kind)
    ent_set_num(e, 3, sx)
    ent_set_num(e, 4, sy)
    ent_set_num(e, 5, buoy)
    ent_set_num(e, 6, shade)
    return b
end

local function destroy_entities(tag)
    local n = ent_count(tag)
    for i = 0, n - 1 do
        local e = ent_at(i, tag)
        local b = to_int(ent_num(e, 0))
        if b ~= 0 then
            phys_destroy(b)
        end
    end
end

local function reset_scene()
    if S.j_neck ~= 0 then phys_joint_destroy(S.j_neck); S.j_neck = 0 end
    if S.j_shoulder_l ~= 0 then phys_joint_destroy(S.j_shoulder_l); S.j_shoulder_l = 0 end
    if S.j_shoulder_r ~= 0 then phys_joint_destroy(S.j_shoulder_r); S.j_shoulder_r = 0 end
    if S.j_hip_l ~= 0 then phys_joint_destroy(S.j_hip_l); S.j_hip_l = 0 end
    if S.j_hip_r ~= 0 then phys_joint_destroy(S.j_hip_r); S.j_hip_r = 0 end
    if S.j_grab ~= 0 then phys_joint_destroy(S.j_grab); S.j_grab = 0 end

    if S.hd_head ~= 0 then phys_destroy(S.hd_head); S.hd_head = 0 end
    if S.hd_torso ~= 0 then phys_destroy(S.hd_torso); S.hd_torso = 0 end
    if S.hd_arm_l ~= 0 then phys_destroy(S.hd_arm_l); S.hd_arm_l = 0 end
    if S.hd_arm_r ~= 0 then phys_destroy(S.hd_arm_r); S.hd_arm_r = 0 end
    if S.hd_leg_l ~= 0 then phys_destroy(S.hd_leg_l); S.hd_leg_l = 0 end
    if S.hd_leg_r ~= 0 then phys_destroy(S.hd_leg_r); S.hd_leg_r = 0 end

    destroy_entities(TAG_ROPE)
    destroy_entities(TAG_PLANK)
    destroy_entities(TAG_PROP)
    ent_clear()

    create_statics()
    build_ragdoll()
    build_rope()

    -- Push/pull crate on the lower stone terrace before the high step.
    S.p_crate = add_prop(1, CRATE_SPAWN_X, GROUND_Y - CRATE_HY - 1.0,
                         CRATE_HX, CRATE_HY, 0.55, 1.4, 0.56, true)

    -- Buoyant props floating in the lowland sunken river.
    S.p_ball = add_prop(0, 2170.0, WATER_Y - 12.0, 14.0, 14.0, 0.25, 4.2, 0.90, false)
    S.p_wood = add_prop(1, 2320.0, WATER_Y - 10.0, 28.0, 11.0, 0.48, 2.3, 0.52, false)
    S.p_stone = add_prop(1, 2440.0, RIVER_BED_Y - 22.0, 16.0, 16.0, 2.40, 0.45, 0.36, false)

    S.alive = 1
    S.death_reason = ""
    S.respawn_t = 0.0
    S.win_t = 0.0
    S.grabbed = 0
    S.crate_grabbed = 0
    S.crate_side = 1.0
    S.gait_phase = 0.0
    S.gait_amp = 0.0
    S.leg_spread = 0.0
    S.walk_speed = 0.0
    S.face = 1.0
    S.coyote_t = COYOTE_MAX
    S.jump_buf_t = 0.0
    S.was_grounded = 1
    S.squash_t = 0.0
    S.run_hold_t = 0.0
    S.cur_clip = "idle"
    S.on_ground = 1
    S.support_y = GROUND_Y
    S.prev_feet = GROUND_Y
    S.lean = 0.0
    S.swim_kick_t = 0.0
    S.splash_t = 0.0
    if S.skel_hero ~= 0 then
        skel_set_clip(S.skel_hero, "idle")
        skel_set_speed(S.skel_hero, 1.0)
    end
    S.cam_x = SPAWN_X + 72.0
    S.cam_y = 270.0
end

local function release_rope()
    if S.j_grab ~= 0 then
        phys_joint_destroy(S.j_grab)
        S.j_grab = 0
    end
    S.grabbed = 0
end

local function release_crate()
    S.crate_grabbed = 0
end

local function sever_hero(reason)
    if S.alive == 0 then
        return
    end
    S.alive = 0
    S.death_reason = reason or "sever"
    if S.death_reason == "cliff" then
        S.respawn_t = CLIFF_RESPAWN_DUR
    else
        S.respawn_t = 0.0
    end
    release_rope()
    release_crate()
    if S.j_neck ~= 0 then phys_joint_destroy(S.j_neck); S.j_neck = 0 end
    if S.j_shoulder_l ~= 0 then phys_joint_destroy(S.j_shoulder_l); S.j_shoulder_l = 0 end
    if S.j_shoulder_r ~= 0 then phys_joint_destroy(S.j_shoulder_r); S.j_shoulder_r = 0 end
    if S.j_hip_l ~= 0 then phys_joint_destroy(S.j_hip_l); S.j_hip_l = 0 end
    if S.j_hip_r ~= 0 then phys_joint_destroy(S.j_hip_r); S.j_hip_r = 0 end

    local tx = phys_x(S.hd_torso)
    local ty = phys_y(S.hd_torso)
    local tvx = phys_vx(S.hd_torso)
    local tvy = phys_vy(S.hd_torso)
    set_limbs_sensor(false)
    phys_set_fixed_rot(S.hd_torso, false)
    local parts = {S.hd_head, S.hd_arm_l, S.hd_arm_r, S.hd_leg_l, S.hd_leg_r}
    local offs = {{0.0, -24.0}, {-9.0, 1.0}, {9.0, 1.0}, {-5.5, 27.0}, {5.5, 27.0}}
    for i = 1, 5 do
        local b = parts[i]
        if b ~= 0 then
            local bx = tx + offs[i][1]
            local by = ty + offs[i][2]
            phys_set_pos(b, bx, by)
            phys_set_rot(b, 0.0)
            phys_set_vel(b, tvx, tvy)
            phys_set_ang_vel(b, 0.0)
            phys_wake(b)
            phys_joint_rope(S.hd_torso, b, tx, ty, bx, by, 48.0)
            phys_apply_impulse(b, (bx - tx) * 9.0, (by - ty) * 9.0 - 95.0, bx, by)
        end
    end
    phys_wake(S.hd_torso)
    camera_shake(0.38)
    audio_play("brick", 0.7)
end

local function in_water()
    if S.hd_torso == 0 then
        return false
    end
    local x = phys_x(S.hd_torso)
    local y = phys_y(S.hd_torso)
    return x >= WATER_X0 - 6.0 and x <= WATER_X1 + 6.0 and y > WATER_Y - 10.0
end

-- Highest walkable surface (smallest y) under the hero: terrain blocks + crate/prop tops.
-- Returns 9999.0 over the open cliff chasm (920..1250).
local function find_support(x, feet, prev_feet, vy)
    local best = 9999.0
    local function consider(top, inside, allow_step_up)
        if not inside or top >= best then
            return
        end
        local from_above = prev_feet <= top + 8.0 or feet <= top + 8.0
        if from_above and feet >= top - 10.0 and vy >= -30.0 then
            best = top
        elseif S.on_ground == 1 and math.abs(feet - top) <= (allow_step_up and 36.0 or 10.0) then
            best = top
        elseif in_water() and feet >= top - 12.0 and feet <= top + 28.0 then
            best = top
        end
    end

    for i = 1, #TERRAIN_RECTS do
        local r = TERRAIN_RECTS[i]
        local inside = (x + HERO_HALF_W * 0.65 >= r.x0) and (x - HERO_HALF_W * 0.65 <= r.x1)
        consider(r.top, inside, r.kind == "bank" or r.kind == "shore")
    end

    local n = ent_count(TAG_PROP)
    for i = 0, n - 1 do
        local e = ent_at(i, TAG_PROP)
        local b = to_int(ent_num(e, 0))
        if b ~= 0 and ent_num(e, 2) ~= 0.0 then
            local px = phys_x(b)
            local sx = ent_num(e, 3)
            local sy = ent_num(e, 4)
            local top = phys_y(b) - sy
            consider(top, math.abs(x - px) <= sx + HERO_HALF_W * 0.6, false)
        end
    end
    return best
end

local function grounded()
    return S.alive == 1 and S.on_ground == 1 and S.grabbed == 0
end

local function teleport_hero(nx, ny)
    if S.hd_torso == 0 then
        return
    end
    local dx = nx - phys_x(S.hd_torso)
    local dy = ny - phys_y(S.hd_torso)
    local parts = {S.hd_head, S.hd_torso, S.hd_arm_l, S.hd_arm_r, S.hd_leg_l, S.hd_leg_r}
    for i = 1, 6 do
        local b = parts[i]
        if b ~= 0 then
            phys_set_pos(b, phys_x(b) + dx, phys_y(b) + dy)
        end
    end
end

local function sync_limbs_velocity()
    if S.alive == 0 or S.hd_torso == 0 then
        return
    end
    local vx = phys_vx(S.hd_torso)
    local vy = phys_vy(S.hd_torso)
    local parts = {S.hd_head, S.hd_arm_l, S.hd_arm_r, S.hd_leg_l, S.hd_leg_r}
    for i = 1, 5 do
        if parts[i] ~= 0 then
            phys_set_vel(parts[i], vx, vy)
        end
    end
end

local function resolve_support()
    if S.alive == 0 or S.hd_torso == 0 or S.win_t > 0.0 then
        return
    end
    local x = phys_x(S.hd_torso)
    local y = phys_y(S.hd_torso)
    local vy = phys_vy(S.hd_torso)
    local feet = y + FOOT_OFF
    if S.grabbed == 1 then
        S.on_ground = 0
        S.prev_feet = feet
        return
    end
    local support = find_support(x, feet, S.prev_feet, vy)
    S.support_y = support
    local swimming = in_water() and support > WATER_Y + 18.0
    if swimming then
        -- Water: buoyancy carries the hero near the surface; only stop at riverbed/bank.
        if support < 9000.0 and feet >= support - 1.0 and vy >= 0.0 then
            phys_set_pos(S.hd_torso, x, support - FOOT_OFF)
            phys_set_vel(S.hd_torso, phys_vx(S.hd_torso), 0.0)
            S.on_ground = 1
        else
            S.on_ground = 0
        end
    elseif support < 9000.0 and vy >= -30.0 and feet >= support - 3.0 and
           (S.prev_feet <= support + 8.0 or feet <= support + 24.0 or S.on_ground == 1) then
        phys_set_pos(S.hd_torso, x, support - FOOT_OFF)
        if vy > 0.0 then
            phys_set_vel(S.hd_torso, phys_vx(S.hd_torso), 0.0)
        end
        S.on_ground = 1
    else
        S.on_ground = 0
    end
    phys_set_rot(S.hd_torso, 0.0)
    phys_set_ang_vel(S.hd_torso, 0.0)
    S.prev_feet = phys_y(S.hd_torso) + FOOT_OFF
    sync_limbs_velocity()
end

local function near_rope()
    if S.hd_torso == 0 or S.rope_tip == 0 then
        return false
    end
    local hx = phys_x(S.hd_torso)
    local hy = phys_y(S.hd_torso) - 14.0
    local n = ent_count(TAG_ROPE)
    local first = math.max(0, n - 3)
    for i = first, n - 1 do
        local e = ent_at(i, TAG_ROPE)
        local b = to_int(ent_num(e, 0))
        if b ~= 0 then
            local dx = hx - phys_x(b)
            local dy = hy - phys_y(b)
            if (dx * dx + dy * dy) <= (ROPE_GRAB_R * ROPE_GRAB_R) then
                return true
            end
        end
    end
    return false
end

local function near_crate()
    if S.hd_torso == 0 or S.p_crate == 0 or S.grabbed == 1 then
        return false
    end
    if S.on_ground == 0 then
        return false
    end
    local hx = phys_x(S.hd_torso)
    local hy = phys_y(S.hd_torso)
    local cx = phys_x(S.p_crate)
    local cy = phys_y(S.p_crate)
    return math.abs(hx - cx) <= CRATE_GRAB_DIST and math.abs(hy - cy) <= 36.0
end

local function show_grab_button()
    if S.alive == 0 or S.win_t > 0.0 then
        return false
    end
    return S.grabbed == 1 or near_rope() or S.crate_grabbed == 1 or near_crate()
end

local function approach(v, target, max_delta)
    if v < target then
        return math.min(target, v + max_delta)
    end
    return math.max(target, v - max_delta)
end

-- S.drive_analog: nil for digital keyboard input, otherwise the joystick axis in [-1, 1].
local function drive(dir, sprint, dt)
    local analog = S.drive_analog
    if dt <= 0.0 or S.hd_torso == 0 or S.alive == 0 or S.win_t > 0.0 then
        return
    end
    local vx = phys_vx(S.hd_torso)
    local vy = phys_vy(S.hd_torso)
    local push = dir
    if analog ~= nil then
        push = analog
    end
    if S.grabbed == 1 then
        if push ~= 0.0 then
            S.face = push > 0.0 and 1.0 or -1.0
            phys_apply_force(S.hd_torso, push * 165000.0, 0.0, phys_x(S.hd_torso), phys_y(S.hd_torso))
            if S.rope_tip ~= 0 then
                phys_apply_force(S.rope_tip, push * 75000.0, 0.0, phys_x(S.rope_tip), phys_y(S.rope_tip))
            end
        end
        return
    end

    -- Pulling / pushing the crate while holding GRAB / E.
    if S.crate_grabbed == 1 and S.p_crate ~= 0 then
        local pull_spd = 105.0
        local target = push * pull_spd
        vx = approach(vx, target, 1800.0 * dt)
        local cx = phys_x(S.p_crate)
        local cy = phys_y(S.p_crate)
        local hx = phys_x(S.hd_torso)
        -- Prevent driving crate through the high stone step wall.
        if vx > 0.0 and cx >= STEP_X0 - CRATE_HX - 1.5 then
            vx = 0.0
        end
        phys_set_vel(S.hd_torso, vx, vy)
        phys_set_vel(S.p_crate, vx, phys_vy(S.p_crate))
        phys_wake(S.p_crate)
        S.face = cx >= hx and 1.0 or -1.0
        S.lean = 0.0
        return
    end

    local max_spd = sprint and MAX_RUN or MAX_WALK
    local target = dir * max_spd
    if analog ~= nil then
        target = analog * MAX_RUN
    end
    local rate
    if in_water() and S.on_ground == 0 then
        target = dir * 135.0
        if analog ~= nil then
            target = analog * 135.0
        end
        rate = 560.0
    elseif S.on_ground == 1 then
        if push == 0.0 then
            rate = 2600.0
        elseif push * vx < -5.0 then
            rate = 3400.0
        else
            rate = 1900.0
        end
    else
        if push == 0.0 then
            rate = 420.0
        elseif push * vx < -5.0 then
            rate = 1700.0
        else
            rate = 1100.0
        end
    end
    vx = approach(vx, target, rate * dt)
    phys_set_vel(S.hd_torso, vx, vy)

    -- Smooth crate push assist when walking straight into the puzzle crate.
    if S.on_ground == 1 and S.p_crate ~= 0 and push ~= 0.0 then
        local hx = phys_x(S.hd_torso)
        local hy = phys_y(S.hd_torso)
        local cx = phys_x(S.p_crate)
        local cy = phys_y(S.p_crate)
        local dx = cx - hx
        if math.abs(hy - cy) <= 32.0 and math.abs(dx) <= (CRATE_HX + HERO_HALF_W + 7.0) and dx * push > 0.0 then
            local push_vx = clamp(vx * 0.72, -100.0, 100.0)
            if push_vx > 0.0 and cx >= STEP_X0 - CRATE_HX - 1.5 then
                push_vx = 0.0
            end
            phys_set_vel(S.p_crate, push_vx, phys_vy(S.p_crate))
            phys_wake(S.p_crate)
        end
    end

    if push ~= 0.0 then
        S.face = push > 0.0 and 1.0 or -1.0
    end

    if S.on_ground == 1 and math.abs(vx) > 15.0 then
        if math.abs(vx) > S.walk_speed then
            S.walk_speed = math.abs(vx)
        end
        S.gait_phase = S.gait_phase + dt * (5.2 + math.abs(vx) * 0.022)
        local spread = 1.12 * math.abs(math.sin(S.gait_phase))
        if spread > S.leg_spread then
            S.leg_spread = spread
        end
    end

    local want_lean = clamp(vx / MAX_RUN, -1.0, 1.0) * 8.0
    if S.on_ground == 0 and S.grabbed == 0 then
        want_lean = want_lean * 0.6
    end
    S.lean = S.lean + (want_lean - S.lean) * clamp(dt * 12.0, 0.0, 1.0)
end

local function do_jump(launch_dir)
    if S.hd_torso == 0 or S.win_t > 0.0 then
        return
    end
    release_crate()
    local vx = phys_vx(S.hd_torso)
    local vy_jump = -445.0
    if S.grabbed == 1 then
        release_rope()
        vy_jump = -410.0
        vx = vx + launch_dir * 135.0
    elseif in_water() and S.on_ground == 0 then
        vy_jump = -265.0
        S.swim_kick_t = 0.3
    end
    phys_set_vel(S.hd_torso, vx, vy_jump)
    sync_limbs_velocity()
    S.on_ground = 0
    S.coyote_t = 0.0
    S.jump_buf_t = 0.0
    S.squash_t = -0.18
    audio_play("jump", 0.5)
end

local function toggle_rope()
    if S.alive == 0 or S.hd_torso == 0 or S.rope_tip == 0 or S.win_t > 0.0 then
        return
    end
    if S.grabbed == 1 then
        release_rope()
        return
    end
    if near_rope() then
        local rx = phys_x(S.rope_tip)
        local ry = phys_y(S.rope_tip)
        -- Snap hero (and jointed limbs) cleanly beneath the rope tip so both hands grip the rope directly.
        local hang_y = ry + 54.0
        teleport_hero(rx, hang_y)
        phys_set_vel(S.hd_torso, phys_vx(S.hd_torso) * 0.75, phys_vy(S.hd_torso) * 0.35)
        sync_limbs_velocity()
        S.j_grab = phys_joint_distance(S.hd_torso, S.rope_tip, rx, ry, rx, ry)
        S.grabbed = 1
        S.on_ground = 0
        audio_play("coin", 0.45)
    end
end

local function ui_scale()
    if S.portrait == 1 then
        return 2.3
    end
    return 1.0
end

local function touch_pad_layout()
    local u = ui_scale()
    local portrait = (S.portrait == 1)
    local base_r = (portrait and 50.0 or 60.0) * u
    local stick_cx = S.sal + base_r + (portrait and 30.0 or 40.0) * u
    local stick_cy = S.vh - S.sab - base_r - (portrait and 40.0 or 30.0) * u
    local jump_r = (portrait and 35.0 or 40.0) * u
    local jump_cx = S.vw - S.sar - jump_r - (portrait and 22.0 or 32.0) * u
    local jump_cy = S.vh - S.sab - jump_r - (portrait and 30.0 or 24.0) * u
    local rope_r = jump_r * 0.76
    local rope_cx = jump_cx - jump_r * 1.02 - rope_r * 0.62
    local rope_cy = jump_cy - jump_r * 1.00 - rope_r * 0.70
    return stick_cx, stick_cy, base_r, jump_cx, jump_cy, jump_r, rope_cx, rope_cy, rope_r
end

local function hud_button_rects()
    local u = ui_scale()
    local top_y = S.sat + 10.0 * u
    local bh = 28.0 * u
    local bw_r = 66.0 * u
    local bw_s = 66.0 * u
    local rx = S.vw - S.sar - bw_r - 12.0 * u
    local sx = rx - bw_s - 8.0 * u
    return top_y, bh, sx, bw_s, rx, bw_r
end

local function hit_circle(px, py, cx, cy, r)
    local dx = px - cx
    local dy = py - cy
    return (dx * dx + dy * dy) <= (r * r)
end

local function hit_rect(px, py, rx, ry, rw, rh)
    return px >= rx and px <= rx + rw and py >= ry and py <= ry + rh
end

local STICK_DEADZONE = 0.12

local function stick_follow(px, py, cx, cy, max_travel)
    local dx = px - cx
    local dy = py - cy
    local len = math.sqrt(dx * dx + dy * dy)
    if len > max_travel and len > 0.0 then
        dx = dx * max_travel / len
        dy = dy * max_travel / len
    end
    S.stick_dx = dx
    S.stick_dy = dy
    local raw = clamp(dx / max_travel, -1.0, 1.0)
    local mag = math.abs(raw)
    if mag <= STICK_DEADZONE then
        S.stick_axis = 0.0
    else
        local scaled = (mag - STICK_DEADZONE) / (1.0 - STICK_DEADZONE)
        S.stick_axis = raw < 0.0 and -scaled or scaled
    end
    S.stick_active = 1
end

local function poll_pointer_controls()
    S.t_jump = 0
    S.t_rope = 0
    local sever_down = 0
    local reset_down = 0
    local rope_pressed = 0
    local jump_pressed = 0

    local stick_cx, stick_cy, base_r, jump_cx, jump_cy, jump_r, rope_cx, rope_cy, rope_r =
        touch_pad_layout()
    local max_travel = base_r * 0.72
    local h_y, h_h, s_x, s_w, r_x, r_w = hud_button_rects()
    local touch_ui = S.show_touch == 1
    local grab_visible = show_grab_button()

    local function role_at(px, py)
        if hit_rect(px, py, s_x, h_y, s_w, h_h) then
            return "sever"
        end
        if hit_rect(px, py, r_x, h_y, r_w, h_h) then
            return "reset"
        end
        if touch_ui then
            if hit_circle(px, py, jump_cx, jump_cy, jump_r + 10.0) then
                return "jump"
            end
            if grab_visible and hit_circle(px, py, rope_cx, rope_cy, rope_r + 10.0) then
                return "rope"
            end
            if hit_circle(px, py, stick_cx, stick_cy, base_r * 1.5) then
                return "stick"
            end
        end
        return nil
    end

    local stick_px, stick_py = nil, nil
    local tc = input_touch_count()
    if tc > 0 then
        S.show_touch = 1
        touch_ui = true
        S.mouse_role = nil
        local alive = {}
        for i = 1, tc do
            alive[input_touch_id(i)] = i
        end
        if S.stick_touch_id ~= nil and alive[S.stick_touch_id] == nil then
            S.stick_touch_id = nil
        end
        if S.jump_touch_id ~= nil and alive[S.jump_touch_id] == nil then
            S.jump_touch_id = nil
        end
        if S.rope_touch_id ~= nil and alive[S.rope_touch_id] == nil then
            S.rope_touch_id = nil
        end
        for i = 1, tc do
            local id = input_touch_id(i)
            local px = input_touch_x(i)
            local py = input_touch_y(i)
            local bound = (S.stick_touch_id ~= nil and id == S.stick_touch_id)
                or (S.jump_touch_id ~= nil and id == S.jump_touch_id)
                or (S.rope_touch_id ~= nil and id == S.rope_touch_id)
            if not bound and input_touch_phase(i) == "began" then
                local role = role_at(px, py)
                if role == "stick" and S.stick_touch_id == nil then
                    S.stick_touch_id = id
                elseif role == "jump" and S.jump_touch_id == nil then
                    S.jump_touch_id = id
                    jump_pressed = 1
                elseif role == "rope" and S.rope_touch_id == nil then
                    S.rope_touch_id = id
                    rope_pressed = 1
                end
            end
            if hit_rect(px, py, s_x, h_y, s_w, h_h) then
                sever_down = 1
            elseif hit_rect(px, py, r_x, h_y, r_w, h_h) then
                reset_down = 1
            end
        end
        if S.stick_touch_id ~= nil then
            local i = alive[S.stick_touch_id]
            stick_px = input_touch_x(i)
            stick_py = input_touch_y(i)
        end
        if S.jump_touch_id ~= nil then
            S.t_jump = 1
        end
        if S.rope_touch_id ~= nil then
            S.t_rope = 1
        end
    else
        S.stick_touch_id = nil
        S.jump_touch_id = nil
        S.rope_touch_id = nil
        local mx = input_mouse_x()
        local my = input_mouse_y()
        if input_mouse_down(0) then
            if S.mouse_role == nil and input_mouse_pressed(0) then
                S.mouse_role = role_at(mx, my) or "none"
                if S.mouse_role == "jump" then
                    jump_pressed = 1
                elseif S.mouse_role == "rope" then
                    rope_pressed = 1
                end
            end
            if S.mouse_role == "stick" then
                stick_px = mx
                stick_py = my
            elseif S.mouse_role == "jump" then
                S.t_jump = 1
            elseif S.mouse_role == "rope" then
                S.t_rope = 1
            end
            if hit_rect(mx, my, s_x, h_y, s_w, h_h) then
                sever_down = 1
            elseif hit_rect(mx, my, r_x, h_y, r_w, h_h) then
                reset_down = 1
            end
        else
            S.mouse_role = nil
        end
    end

    if stick_px ~= nil then
        stick_follow(stick_px, stick_py, stick_cx, stick_cy, max_travel)
    else
        S.stick_active = 0
        S.stick_axis = 0.0
        S.stick_dx = 0.0
        S.stick_dy = 0.0
    end

    if S.t_jump == 1 and S.t_jump_prev == 0 then
        jump_pressed = 1
    end
    if S.t_rope == 1 and S.t_rope_prev == 0 then
        rope_pressed = 1
    end
    local sever_pressed = (sever_down == 1 and S.t_sever_prev == 0)
    local reset_pressed = (reset_down == 1 and S.t_reset_prev == 0)

    S.t_jump_prev = S.t_jump
    S.t_rope_prev = S.t_rope
    S.t_sever_prev = sever_down
    S.t_reset_prev = reset_down

    return jump_pressed == 1, rope_pressed == 1, sever_pressed, reset_pressed
end

local function update_world_events(dt)
    -- Auto-respawn after falling into the cliff chasm.
    if S.alive == 0 and S.death_reason == "cliff" and S.respawn_t > 0.0 then
        S.respawn_t = S.respawn_t - dt
        if S.respawn_t <= 0.0 then
            reset_scene()
            return
        end
    end

    -- Black hole completion sequence -> full level reset.
    if S.win_t > 0.0 then
        S.win_t = S.win_t - dt
        if S.hd_torso ~= 0 then
            local hx = phys_x(S.hd_torso)
            local hy = phys_y(S.hd_torso)
            local k = clamp(dt * 5.5, 0.0, 1.0)
            teleport_hero(hx + (PORTAL_X - hx) * k, hy + (PORTAL_Y - hy) * k)
            phys_set_vel(S.hd_torso, 0.0, 0.0)
            sync_limbs_velocity()
        end
        if S.win_t <= 0.0 then
            reset_scene()
        end
        return
    end

    -- Anti-soft-lock: respawn puzzle crate if pushed into the chasm.
    if S.p_crate ~= 0 then
        local cy = phys_y(S.p_crate)
        local cx = phys_x(S.p_crate)
        if cy > GROUND_Y + 95.0 or (cx > CHASM_X0 - 10.0 and cx < CHASM_X1 + 10.0 and cy > GROUND_Y + 40.0) then
            release_crate()
            phys_set_pos(S.p_crate, CRATE_SPAWN_X, GROUND_Y - CRATE_HY - 1.0)
            phys_set_vel(S.p_crate, 0.0, 0.0)
            phys_set_rot(S.p_crate, 0.0)
            phys_set_ang_vel(S.p_crate, 0.0)
        end
    end

    if S.alive == 1 and S.hd_torso ~= 0 then
        local hx = phys_x(S.hd_torso)
        local hy = phys_y(S.hd_torso)
        -- Cliff chasm fall death (riverbed torso rests at ~547, so > 625 is only the abyss).
        if hy > GROUND_Y + 135.0 then
            sever_hero("cliff")
            return
        end
        -- Destination black hole trigger.
        local dx = hx - PORTAL_X
        local dy = hy - PORTAL_Y
        if (dx * dx + dy * dy) <= (PORTAL_R * PORTAL_R) then
            release_rope()
            release_crate()
            S.win_t = WIN_DUR
            phys_set_vel(S.hd_torso, 0.0, 0.0)
            sync_limbs_velocity()
            audio_play("coin", 0.75)
        end
    end
end

local function update_controls(dt)
    local t_jump_p, t_rope_p, t_sever_p, t_reset_p = poll_pointer_controls()

    if input_key_pressed("r") or t_reset_p then
        reset_scene()
        return
    end
    if input_key_pressed("k") or t_sever_p then
        sever_hero("sever")
        return
    end
    if S.alive == 0 or S.hd_torso == 0 or S.win_t > 0.0 then
        return
    end

    local on_ground = grounded()
    if on_ground then
        if S.was_grounded == 0 then
            S.squash_t = 0.22
        end
        S.coyote_t = COYOTE_MAX
    else
        S.coyote_t = math.max(0.0, S.coyote_t - dt)
    end
    S.was_grounded = on_ground and 1 or 0

    if S.squash_t > 0.0 then
        S.squash_t = math.max(0.0, S.squash_t - dt * 1.45)
    elseif S.squash_t < 0.0 then
        S.squash_t = math.min(0.0, S.squash_t + dt * 1.45)
    end

    if S.stick_active == 1 then
        S.knob_dx = S.stick_dx
        S.knob_dy = S.stick_dy
    else
        local k = clamp(dt * 16.0, 0.0, 1.0)
        S.knob_dx = S.knob_dx + (0.0 - S.knob_dx) * k
        S.knob_dy = S.knob_dy + (0.0 - S.knob_dy) * k
        if math.abs(S.knob_dx) < 0.05 then S.knob_dx = 0.0 end
        if math.abs(S.knob_dy) < 0.05 then S.knob_dy = 0.0 end
    end

    -- Contextual crate pull/grab: hold E or hold touch GRAB while near the crate.
    local grab_held = input_key_down("e") or S.t_rope == 1
    if S.grabbed == 0 and grab_held and near_crate() then
        S.crate_grabbed = 1
    elseif not grab_held or not near_crate() then
        S.crate_grabbed = 0
    end

    local dir = 0.0
    if input_key_down("a") or input_key_down("left") then
        dir = dir - 1.0
    end
    if input_key_down("d") or input_key_down("right") then
        dir = dir + 1.0
    end

    if dir ~= 0.0 then
        S.run_hold_t = math.min(2.0, S.run_hold_t + dt)
    else
        S.run_hold_t = 0.0
    end
    local sprint = input_key_down("left shift") or input_key_down("right shift") or S.run_hold_t > 1.15

    if S.auto ~= 2 then
        if dir == 0.0 and S.stick_active == 1 then
            S.drive_analog = S.stick_axis
            drive(0.0, false, dt)
            S.drive_analog = nil
        else
            S.drive_analog = nil
            drive(dir, sprint, dt)
        end
    end

    local jump_key_p = input_key_pressed("space") or input_key_pressed("w") or input_key_pressed("up")
    local jump_held = input_key_down("space") or input_key_down("w") or input_key_down("up") or S.t_jump == 1
    if jump_key_p or t_jump_p then
        S.jump_buf_t = JUMP_BUF_MAX
    else
        S.jump_buf_t = math.max(0.0, S.jump_buf_t - dt)
    end

    if S.jump_buf_t > 0.0 then
        if S.coyote_t > 0.0 or S.grabbed == 1 or in_water() then
            local jump_dir = dir
            if jump_dir == 0.0 and S.stick_active == 1 and S.stick_axis ~= 0.0 then
                jump_dir = S.stick_axis > 0.0 and 1.0 or -1.0
            end
            do_jump(jump_dir ~= 0.0 and jump_dir or S.face)
        end
    end

    if not jump_held and not on_ground and S.grabbed == 0 then
        local vy = phys_vy(S.hd_torso)
        if vy < -150.0 then
            phys_set_vel(S.hd_torso, phys_vx(S.hd_torso), vy * 0.86)
        end
    end

    if (input_key_pressed("e") or t_rope_p) and S.crate_grabbed == 0 then
        toggle_rope()
    end

    local hx = phys_x(S.hd_torso)
    if hx < 42.0 then
        phys_set_vel(S.hd_torso, math.max(0.0, phys_vx(S.hd_torso)), phys_vy(S.hd_torso))
    elseif hx > WORLD_W - 42.0 then
        phys_set_vel(S.hd_torso, math.min(0.0, phys_vx(S.hd_torso)), phys_vy(S.hd_torso))
    end
end

local function apply_buoyancy(body, buoy, dt)
    if body == 0 then
        return
    end
    local x = phys_x(body)
    local y = phys_y(body)
    if x < WATER_X0 or x > WATER_X1 or y <= WATER_Y then
        return
    end
    local depth = math.min(y - WATER_Y, 80.0) / 80.0
    local vy = phys_vy(body)
    local vx = phys_vx(body)
    phys_apply_force(body, -vx * 420.0, -depth * buoy * 56000.0 - vy * 520.0, x, y)
    if math.abs(vy) > 130.0 and y < WATER_Y + 22.0 and S.splash_t <= 0.0 then
        S.splash_t = 0.45
        S.splash_x = x
    end
end

local function apply_water(dt)
    local parts = {S.hd_head, S.hd_torso, S.hd_arm_l, S.hd_arm_r, S.hd_leg_l, S.hd_leg_r}
    for i = 1, 6 do
        apply_buoyancy(parts[i], 1.56, dt)
    end
    local n = ent_count(TAG_PROP)
    for i = 0, n - 1 do
        local e = ent_at(i, TAG_PROP)
        local b = to_int(ent_num(e, 0))
        apply_buoyancy(b, ent_num(e, 5), dt)
    end
    if S.splash_t > 0.0 then
        S.splash_t = math.max(0.0, S.splash_t - dt)
    end
end

local function update_skeleton_state()
    if S.skel_hero == 0 or S.hd_torso == 0 or S.alive == 0 then
        return
    end
    local vx = math.abs(phys_vx(S.hd_torso))
    local vy = phys_vy(S.hd_torso)
    local target_clip = "idle"
    local speed = 1.0

    if S.grabbed == 1 then
        target_clip = "swing"
        speed = 0.85 + clamp(vx / 320.0, 0.0, 0.45)
    elseif in_water() and S.on_ground == 0 then
        target_clip = "swim"
        speed = 0.85 + clamp(vx / 180.0, 0.0, 0.55)
    elseif not grounded() then
        if vy < -35.0 then
            target_clip = "jump"
        else
            target_clip = "fall"
        end
        speed = 1.0
    else
        -- Natural walk/run transition with hysteresis to prevent flickering.
        local want_run = false
        if S.crate_grabbed == 0 then
            if S.cur_clip == "run" then
                want_run = (vx > RUN_EXIT_SPEED)
            else
                want_run = (vx > RUN_ENTER_SPEED)
            end
        end
        if want_run then
            target_clip = "run"
            speed = clamp(vx / RUN_STRIDE_SPEED, 0.85, 1.25)
        elseif vx > 16.0 then
            target_clip = "walk"
            speed = clamp(vx / WALK_STRIDE_SPEED, 0.55, 1.18)
        else
            target_clip = "idle"
            speed = 1.0
        end
    end

    if target_clip ~= S.cur_clip then
        S.cur_clip = target_clip
        skel_play(S.skel_hero, target_clip, 0.14)
    end
    skel_set_speed(S.skel_hero, speed)
end

local function update_camera(dt)
    S.vw = viewport_logical_w()
    S.vh = viewport_logical_h()
    S.sat = safe_area_top()
    S.sar = safe_area_right()
    S.sab = safe_area_bottom()
    S.sal = safe_area_left()
    S.portrait = (S.vh > S.vw * 1.05) and 1 or 0
    if input_is_touch_device() or S.portrait == 1 then
        S.show_touch = 1
    end

    camera_clear_bounds()
    camera_deadzone(0.0, 0.0)
    camera_smoothing(0.0)

    local hx = S.hd_torso ~= 0 and phys_smooth_x(S.hd_torso) or SPAWN_X
    local hy = S.hd_torso ~= 0 and phys_smooth_y(S.hd_torso) or SPAWN_Y
    local lookahead = S.face * (S.portrait == 1 and 34.0 or 72.0)
    local min_cx = S.vw * 0.5
    local max_cx = math.max(min_cx, WORLD_W - S.vw * 0.5)
    local target_cx = clamp(hx + lookahead, min_cx, max_cx)

    -- Follow elevation softly across high step and sunken river basin.
    local ref_ground = GROUND_Y
    if hx > STEP_X0 - 40.0 and hx < STEP_X1 + 60.0 and hy < 380.0 then
        ref_ground = 430.0
    elseif hx > WATER_X0 - 40.0 and hx < WATER_X1 + 80.0 then
        ref_ground = 545.0
    elseif hx >= FAR_SHORE_X0 - 40.0 then
        ref_ground = FAR_SHORE_Y + 20.0
    end
    local ground_frac = S.portrait == 1 and 0.78 or 0.86
    local target_cy = ref_ground - (ground_frac - 0.5) * S.vh

    if S.frame <= 2 then
        S.cam_x = target_cx
        S.cam_y = target_cy
    else
        local k = clamp(dt * 6.5, 0.0, 1.0)
        S.cam_x = S.cam_x + (target_cx - S.cam_x) * k
        S.cam_y = S.cam_y + (target_cy - S.cam_y) * k
    end
    camera_set_position(S.cam_x - S.vw * 0.5, S.cam_y - S.vh * 0.5)
end

-- ---------------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------------
local function draw_background()
    local cx = camera_x()
    local cy = camera_y()
    draw_set_layer(0)
    draw_set_z(0.0)

    draw_quad(cx - 20.0, cy - 20.0, S.vw + 40.0, S.vh + 40.0, 0.045, 0.068, 0.125, 1.0)

    if S.bg_tex ~= 0 then
        local sky_top = math.min(cy, GROUND_Y - 540.0)
        local bg_h = math.max(540.0, (GROUND_Y + 95.0) - sky_top)
        local bg_w = bg_h * (960.0 / 540.0)
        local bg_y = sky_top
        local para_x = cx * 0.22
        local start_x = cx - ((para_x) % bg_w) - bg_w
        local end_x = cx + S.vw + bg_w
        local x = start_x
        while x < end_x do
            sprite_draw_tinted(S.bg_tex, x, bg_y, bg_w, bg_h, 0.94, 0.97, 1.0, 1.0)
            x = x + bg_w
        end
    end

    -- Soft diagonal volumetric moonlight shafts
    if S.glow_tex ~= 0 then
        draw_set_blend(1)
        for i = 1, #LIGHT_SHAFTS do
            local sh = LIGHT_SHAFTS[i]
            local pulse = sh.a * (0.88 + 0.12 * math.sin(S.time * 0.6 + i))
            sprite_draw_rotated_tinted(S.glow_tex, 0.0, 0.0,
                                       sprite_width(S.glow_tex), sprite_height(S.glow_tex),
                                       sh.x, GROUND_Y - 520.0, sh.w, 580.0,
                                       0.24, sh.w * 0.5, 290.0,
                                       0.62, 0.78, 0.96, pulse)
        end
        draw_set_blend(0)
    end

    -- Layer 1: Far parallax pine silhouettes, cave back-wall, ruins
    draw_set_layer(1)
    if S.tree_tex ~= 0 then
        for i = 1, #FAR_TREES do
            local t = FAR_TREES[i]
            local tw = 160.0 * t.s
            local th = 320.0 * t.s
            local tx = t.x + cx * 0.35 - 120.0
            sprite_draw_tinted(S.tree_tex, tx - tw * 0.5, GROUND_Y - th + 16.0,
                               tw, th, 0.42, 0.55, 0.72, 0.62)
        end
    end

    -- Dark twilight cave interior backdrop framing the chasm (x=790..1400).
    draw_quad(790.0, cy - 40.0, 610.0, 820.0, 0.028, 0.042, 0.075, 0.72)
    -- Distant cave rock pillars inside the cavern.
    draw_quad(835.0, 120.0, 48.0, 640.0, 0.042, 0.060, 0.098, 0.75)
    draw_quad(1065.0, 115.0, 42.0, 640.0, 0.036, 0.052, 0.088, 0.55)
    draw_quad(1305.0, 120.0, 54.0, 640.0, 0.042, 0.060, 0.098, 0.75)

    if S.ruin_tex ~= 0 then
        for i = 1, #RUINS do
            local r = RUINS[i]
            local rw = 190.0 * r.s
            local rh = 285.0 * r.s
            sprite_draw_tinted(S.ruin_tex, r.x - rw * 0.5, r.y - rh + 6.0,
                               rw, rh, 0.72, 0.80, 0.92, 0.82)
        end
    end

    if S.tree_tex ~= 0 then
        for i = 1, #MID_TREES do
            local t = MID_TREES[i]
            local tw = 210.0 * t.s
            local th = 420.0 * t.s
            sprite_draw_tinted(S.tree_tex, t.x - tw * 0.5, GROUND_Y - th + 18.0,
                               tw, th, 0.76, 0.84, 0.95, 0.90)
        end
    end

    -- Drifting twilight mist bands near ground
    if S.glow_tex ~= 0 then
        local drift = (S.time * 14.0) % 420.0
        for i = -1, 8 do
            local mx = i * 420.0 - drift
            sprite_draw_tinted(S.glow_tex, mx, GROUND_Y - 110.0, 520.0, 145.0,
                               0.58, 0.74, 0.90, 0.14)
        end
    end
end

local function draw_cave_ceiling()
    local cy = camera_y()
    local top_y = math.min(cy - 60.0, -180.0)
    -- Solid dark cavern rock mass overhead.
    for i = 1, #CAVE_CEILING_PIECES do
        local p = CAVE_CEILING_PIECES[i]
        local h = p.bot - top_y
        draw_quad(p.x, top_y, p.w, h, 0.055, 0.075, 0.118, 1.0)
        draw_quad(p.x + 6.0, p.bot - 26.0, p.w - 12.0, 26.0, 0.088, 0.118, 0.175, 1.0)
        -- Cool moonlight rim along the underside rock lip.
        draw_quad(p.x + 4.0, p.bot - 4.0, p.w - 8.0, 4.0, 0.30, 0.42, 0.58, 0.65)
    end
    -- Craggy stalactites hanging from the cave roof.
    for i = 1, #CAVE_STALACTITES do
        local st = CAVE_STALACTITES[i]
        draw_quad(st.x - st.w * 0.5, st.y - 6.0, st.w, st.h * 0.55, 0.068, 0.092, 0.142, 1.0)
        draw_quad(st.x - st.w * 0.28, st.y + st.h * 0.42, st.w * 0.56, st.h * 0.55, 0.052, 0.072, 0.115, 1.0)
    end
    -- Iron anchor bracket bolted into the cave ceiling for the hanging rope.
    draw_quad(ROPE_AX - 16.0, ROPE_AY - 18.0, 32.0, 16.0, 0.16, 0.20, 0.28, 1.0)
    draw_quad(ROPE_AX - 8.0, ROPE_AY - 4.0, 16.0, 12.0, 0.32, 0.40, 0.52, 1.0)
end

local function draw_ground_and_shrines()
    local cy = camera_y()
    draw_set_layer(2)

    local bot_edge = math.max(GROUND_Y + 260.0, cy + S.vh + 80.0)

    -- Deep dark cliff abyss gradient between CHASM_X0 and CHASM_X1.
    draw_quad(CHASM_X0, GROUND_Y - 4.0, CHASM_X1 - CHASM_X0, bot_edge - GROUND_Y + 40.0,
              0.015, 0.022, 0.042, 0.96)
    if S.glow_tex ~= 0 then
        sprite_draw_tinted(S.glow_tex, CHASM_X0 - 30.0, GROUND_Y + 45.0,
                           (CHASM_X1 - CHASM_X0) + 60.0, 160.0,
                           0.28, 0.42, 0.62, 0.20)
    end

    -- Draw every solid terrain block (start ground, terrace, high step, river banks, far shore).
    for i = 1, #TERRAIN_RECTS do
        local r = TERRAIN_RECTS[i]
        local w = r.x1 - r.x0
        local h = bot_edge - r.top
        draw_quad(r.x0, r.top, w, h, 0.048, 0.068, 0.110, 1.0)
        if r.kind == "step" then
            -- Dressed twilight stonework on the high step.
            draw_quad(r.x0 + 2.0, r.top + 4.0, w - 4.0, 134.0, 0.078, 0.106, 0.160, 1.0)
            draw_quad(r.x0, r.top, w, 6.0, 0.34, 0.46, 0.62, 0.78)
            draw_quad(r.x0, r.top, 5.0, 140.0, 0.26, 0.36, 0.50, 0.65)
            for row = 1, 3 do
                local ry = r.top + row * 34.0
                draw_quad(r.x0 + 4.0, ry, w - 8.0, 2.0, 0.032, 0.045, 0.075, 0.85)
            end
        elseif r.kind == "riverbed" or r.kind == "bank" then
            draw_quad(r.x0, r.top, w, 6.0, 0.18, 0.28, 0.40, 0.85)
        else
            -- Textured twilight turf / rocky ledge top.
            if S.ground_tex ~= 0 then
                local tx = r.x0
                while tx < r.x1 do
                    local seg_w = math.min(512.0, r.x1 - tx)
                    sprite_draw_tinted(S.ground_tex, tx, r.top - 8.0, seg_w, 128.0,
                                       0.95, 0.98, 1.0, 1.0)
                    tx = tx + 512.0
                end
            end
            draw_quad(r.x0, r.top, w, 4.0, 0.30, 0.42, 0.58, 0.55)
        end
    end

    -- Rugged cliff wall edges framing the chasm.
    draw_quad(CHASM_X0 - 10.0, GROUND_Y, 10.0, bot_edge - GROUND_Y, 0.12, 0.16, 0.24, 1.0)
    draw_quad(CHASM_X1, GROUND_Y, 10.0, bot_edge - GROUND_Y, 0.12, 0.16, 0.24, 1.0)

    draw_cave_ceiling()

    -- Roadside shrine lanterns along the path
    for i = 1, #SHRINE_LANTERNS do
        local sl = SHRINE_LANTERNS[i]
        draw_quad(sl.x - 2.5, sl.y, 5.0, sl.gy - sl.y + 2.0, 0.10, 0.13, 0.19, 1.0)
        draw_quad(sl.x - 10.0, sl.y - 2.0, 20.0, 4.0, 0.14, 0.18, 0.25, 1.0)
        local flicker = 0.88 + 0.12 * math.sin(S.time * 4.5 + i * 1.9)
        if S.glow_tex ~= 0 then
            draw_set_blend(1)
            sprite_draw_tinted(S.glow_tex, sl.x - 56.0, sl.y - 46.0, 112.0, 112.0,
                               1.0, 0.68, 0.26, 0.24 * flicker)
            draw_set_blend(0)
        end
        draw_quad(sl.x - 4.0, sl.y + 2.0, 8.0, 11.0, 1.0, 0.82, 0.42, 0.95)
    end
end

local function draw_disc(x, y, r, cr, cg, cb, ca)
    if S.circle_tex ~= 0 then
        sprite_draw_tinted(S.circle_tex, x - r, y - r, r * 2.0, r * 2.0, cr, cg, cb, ca)
    else
        draw_quad(x - r, y - r, r * 2.0, r * 2.0, cr, cg, cb, ca)
    end
end

local function draw_glow(x, y, r, cr, cg, cb, ca)
    if S.glow_tex ~= 0 then
        draw_set_blend(1)
        sprite_draw_tinted(S.glow_tex, x - r, y - r, r * 2.0, r * 2.0, cr, cg, cb, ca)
        draw_set_blend(0)
    end
end

local function draw_black_hole()
    local px = PORTAL_X
    local py = PORTAL_Y
    local pulse = 1.0 + 0.06 * math.sin(S.time * 2.6)
    -- Outer cool twilight gravitational halo.
    draw_glow(px, py, 108.0 * pulse, 0.26, 0.48, 0.88, 0.30)
    draw_glow(px, py, 68.0 * pulse, 0.56, 0.78, 1.0, 0.36)
    -- Swirling cool accretion rings.
    for i = 1, 3 do
        local r = (34.0 + i * 9.0) * (1.0 + 0.04 * math.sin(S.time * 3.2 + i * 1.4))
        local a = 0.62 - i * 0.14
        draw_circle_outline(px, py, r, 48, 0.58, 0.80, 1.0, a)
    end
    -- Orbiting vortex particles spiraling around the horizon.
    for i = 0, 11 do
        local ang = S.time * (1.4 + (i % 3) * 0.45) + i * 0.5236
        local rad = 32.0 + ((i * 7 + S.time * 18.0) % 28.0)
        local ox = px + math.cos(ang) * rad
        local oy = py + math.sin(ang) * rad * 0.88
        draw_disc(ox, oy, 2.2, 0.74, 0.90, 1.0, 0.75)
    end
    -- Event horizon core: deep pitch-black disc with crisp pale photon rim.
    draw_disc(px, py, 30.0 * pulse, 0.02, 0.03, 0.06, 0.96)
    draw_disc(px, py, 24.0 * pulse, 0.0, 0.0, 0.01, 1.0)
    draw_circle_outline(px, py, 29.0 * pulse, 56, 0.78, 0.92, 1.0, 0.92)
end

local function draw_box_body(body, hx, hy, r, g, b)
    local x = phys_smooth_x(body)
    local y = phys_smooth_y(body)
    local rot = phys_smooth_rot(body)
    if S.brick_tex ~= 0 then
        sprite_draw_rotated_tinted(S.brick_tex, 0.0, 0.0,
                                   sprite_width(S.brick_tex), sprite_height(S.brick_tex),
                                   x - hx, y - hy, hx * 2.0, hy * 2.0,
                                   rot, hx, hy, r, g, b, 1.0)
    end
end

local function draw_circle_body(body, radius, r, g, b)
    local x = phys_smooth_x(body)
    local y = phys_smooth_y(body)
    if S.ball_tex ~= 0 then
        sprite_draw_tinted(S.ball_tex, x - radius, y - radius,
                           radius * 2.0, radius * 2.0, r, g, b, 1.0)
    end
end

local function draw_rope()
    local n = ent_count(TAG_ROPE)
    local prev_x = phys_smooth_x(S.rope_anchor)
    local prev_y = phys_smooth_y(S.rope_anchor)
    for i = 0, n - 1 do
        local e = ent_at(i, TAG_ROPE)
        local b = to_int(ent_num(e, 0))
        if b ~= 0 then
            local bx = phys_smooth_x(b)
            local by = phys_smooth_y(b)
            local dx = bx - prev_x
            local dy = by - prev_y
            local len = math.sqrt(dx * dx + dy * dy)
            local ang = math.atan2(dy, dx) - 1.5708
            if S.rope_tex ~= 0 and len > 1.0 then
                sprite_draw_rotated_tinted(S.rope_tex, 0.0, 0.0, 64.0, 64.0,
                                           (prev_x + bx) * 0.5 - 5.0,
                                           (prev_y + by) * 0.5 - len * 0.5,
                                           10.0, len + 4.0, ang, 5.0, len * 0.5,
                                           0.78, 0.72, 0.62, 1.0)
            end
            prev_x = bx
            prev_y = by
        end
    end
    if S.rope_tip ~= 0 then
        local tx = phys_smooth_x(S.rope_tip)
        local ty = phys_smooth_y(S.rope_tip)
        local highlight = (near_rope() or S.grabbed == 1)
        if S.glow_tex ~= 0 then
            draw_set_blend(1)
            local gr = (S.grabbed == 1) and 48.0 or (highlight and 68.0 or 40.0)
            local ga = (S.grabbed == 1) and 0.18 or (highlight and 0.36 or 0.16)
            sprite_draw_tinted(S.glow_tex, tx - gr * 0.5, ty - gr * 0.5, gr, gr,
                               0.68, 0.86, 1.0, ga)
            draw_set_blend(0)
        end
        draw_circle_body(S.rope_tip, 6.5, 0.74, 0.82, 0.92)
    end
end

local function draw_props()
    local n = ent_count(TAG_PROP)
    for i = 0, n - 1 do
        local e = ent_at(i, TAG_PROP)
        local b = to_int(ent_num(e, 0))
        if b ~= 0 then
            local kind = ent_num(e, 2)
            local shade = ent_num(e, 6)
            if kind == 0.0 then
                local x = phys_smooth_x(b)
                local y = phys_smooth_y(b)
                if S.glow_tex ~= 0 then
                    draw_set_blend(1)
                    sprite_draw_tinted(S.glow_tex, x - 34.0, y - 34.0, 68.0, 68.0,
                                       0.72, 0.88, 1.0, 0.24)
                    draw_set_blend(0)
                end
                draw_circle_body(b, ent_num(e, 3), 0.78, 0.88, 0.98)
            else
                local hx = ent_num(e, 3)
                local hy = ent_num(e, 4)
                draw_box_body(b, hx, hy, shade * 0.82, shade * 0.94, shade * 1.12)
                if b == S.p_crate then
                    local cx = phys_smooth_x(b)
                    local cy = phys_smooth_y(b)
                    local lit = (S.crate_grabbed == 1 or near_crate())
                    draw_rect_outline(cx - hx, cy - hy, hx * 2.0, hy * 2.0,
                                      0.66, 0.84, 1.0, lit and 0.90 or 0.40)
                end
            end
        end
    end
end

local function draw_ragdoll_part(body, spec)
    if body == 0 or S.white_tex == 0 then
        return
    end
    local rot = phys_smooth_rot(body)
    local c = math.cos(rot)
    local s = math.sin(rot)
    local bx = phys_smooth_x(body)
    local by = phys_smooth_y(body)
    for i = 1, #spec do
        local p = spec[i]
        local cx = bx + p[1] * c - p[2] * s
        local cy = by + p[1] * s + p[2] * c
        sprite_draw_rotated_tinted(S.white_tex, 0.0, 0.0, 1.0, 1.0,
                                   cx - (p[3] + 3.0) * 0.5, cy - (p[4] + 3.0) * 0.5,
                                   p[3] + 3.0, p[4] + 3.0, rot,
                                   (p[3] + 3.0) * 0.5, (p[4] + 3.0) * 0.5,
                                   0.58, 0.76, 0.92, 0.55)
        sprite_draw_rotated_tinted(S.white_tex, 0.0, 0.0, 1.0, 1.0,
                                   cx - p[3] * 0.5, cy - p[4] * 0.5,
                                   p[3], p[4], rot,
                                   p[3] * 0.5, p[4] * 0.5,
                                   0.09, 0.13, 0.21, 1.0)
    end
end

local function draw_hero()
    if S.hd_torso == 0 then
        return
    end
    local x = phys_smooth_x(S.hd_torso)
    local y = phys_smooth_y(S.hd_torso)

    -- Soft cool backlight mist behind hero so silhouette always pops cleanly
    if S.glow_tex ~= 0 then
        draw_set_blend(1)
        sprite_draw_tinted(S.glow_tex, x - 125.0, y - 105.0, 250.0, 230.0,
                           0.56, 0.76, 0.96, 0.14)
        draw_set_blend(0)
    end

    if S.alive == 1 and S.skel_hero ~= 0 then
        local foot_y = y + FOOT_OFF
        if S.on_ground == 1 and S.grabbed == 0 and S.support_y < 9000.0 then
            foot_y = math.min(foot_y, S.support_y)
        end

        local win_scale = 1.0
        local win_rot = 0.0
        local win_alpha = 1.0
        if S.win_t > 0.0 then
            local p = clamp(S.win_t / WIN_DUR, 0.0, 1.0)
            win_scale = 0.15 + 0.85 * p
            win_rot = (1.0 - p) * 260.0
            win_alpha = clamp(p * 1.4, 0.0, 1.0)
        end

        local sx = 1.24 * (1.0 + S.squash_t * 0.36) * win_scale
        local sy = 1.24 * (1.0 - S.squash_t * 0.28) * win_scale
        local draw_x = x
        local draw_y = foot_y
        local lean_deg = clamp(S.lean, -12.0, 12.0) + win_rot
        local scale_x = S.face * sx

        -- While swinging on the rope, align the character's raised hands directly
        -- onto the rope tip so both hands visibly grip the rope.
        if S.grabbed == 1 and S.rope_tip ~= 0 then
            local rx = phys_smooth_x(S.rope_tip)
            local ry = phys_smooth_y(S.rope_tip)
            local rope_tilt = 0.0
            if S.rope_prev ~= 0 then
                local px = phys_smooth_x(S.rope_prev)
                local py = phys_smooth_y(S.rope_prev)
                rope_tilt = clamp(math.atan2(px - rx, ry - py) * 57.2958 * 0.65, -24.0, 24.0)
            end
            lean_deg = rope_tilt
            local rad = lean_deg * 0.0174533
            local c = math.cos(rad)
            local s = math.sin(rad)
            -- Local grip point of the raised hands in the swing animation.
            local gx = S.face * 4.2 * (sx / 1.24)
            local gy = -102.0 * (sy / 1.24)
            draw_x = rx - (gx * c - gy * s)
            draw_y = ry - (gx * s + gy * c)
        elseif in_water() and S.on_ground == 0 then
            -- Center horizontal swimming silhouette right at the waterline.
            draw_y = y + 20.0
            lean_deg = clamp(phys_vy(S.hd_torso) * 0.04, -10.0, 10.0)
        end

        skel_draw_ex(S.skel_hero, draw_x, draw_y, lean_deg, scale_x, sy,
                     1.0, 1.0, 1.0, win_alpha)

        if S.lantern_bone >= 0 then
            local bx = skel_bone_x(S.skel_hero, S.lantern_bone)
            local by = skel_bone_y(S.skel_hero, S.lantern_bone)
            local rad = lean_deg * 0.0174533
            local c = math.cos(rad)
            local s = math.sin(rad)
            local lx = bx * scale_x
            local ly = by * sy
            S.lantern_wx = draw_x + lx * c - ly * s
            S.lantern_wy = draw_y + lx * s + ly * c + 8.0
        else
            S.lantern_wx = draw_x + S.face * 18.0
            S.lantern_wy = draw_y - 42.0
        end

        if S.glow_tex ~= 0 then
            local flicker = 0.90 + 0.10 * math.sin(S.time * 7.2) + 0.04 * math.cos(S.time * 17.3)
            draw_set_blend(1)
            sprite_draw_tinted(S.glow_tex, S.lantern_wx - 145.0, S.lantern_wy - 145.0,
                               290.0, 290.0, 0.72, 0.86, 1.0, 0.18 * flicker * win_alpha)
            sprite_draw_tinted(S.glow_tex, S.lantern_wx - 54.0, S.lantern_wy - 54.0,
                               108.0, 108.0, 0.86, 0.94, 1.0, 0.28 * flicker * win_alpha)
            draw_set_blend(0)
        end
    else
        local parts = {S.hd_head, S.hd_arm_l, S.hd_arm_r, S.hd_leg_l, S.hd_leg_r}
        for i = 1, 5 do
            local b = parts[i]
            if b ~= 0 then
                draw_line(x, y, phys_smooth_x(b), phys_smooth_y(b), 0.78, 0.86, 0.96, 0.42)
            end
        end
        draw_ragdoll_part(S.hd_leg_l, LEG_SPEC)
        draw_ragdoll_part(S.hd_arm_l, ARM_SPEC)
        draw_ragdoll_part(S.hd_torso, TORSO_SPEC)
        draw_ragdoll_part(S.hd_leg_r, LEG_SPEC)
        draw_ragdoll_part(S.hd_arm_r, ARM_SPEC)
        draw_ragdoll_part(S.hd_head, HEAD_SPEC)
    end
end

local function draw_water_and_atmosphere()
    draw_set_layer(4)
    local ww = WATER_X1 - WATER_X0
    local wh = RIVER_BED_Y - WATER_Y + 24.0
    if S.water_tex ~= 0 then
        sprite_draw_tinted(S.water_tex, WATER_X0, WATER_Y, ww, wh,
                           0.75, 0.90, 1.0, 0.74)
    else
        draw_quad(WATER_X0, WATER_Y, ww, wh, 0.10, 0.24, 0.36, 0.68)
    end

    -- Animated moonlit river surface ripples
    local n_ripples = math.floor(ww / 58.0)
    for i = 0, n_ripples do
        local rx = WATER_X0 + i * 58.0
        local wave = math.sin(S.time * 2.4 + i * 0.9) * 2.4
        local rw = math.min(48.0, WATER_X1 - rx)
        if rw > 6.0 then
            draw_quad(rx, WATER_Y + wave - 1.5, rw, 3.0, 0.66, 0.84, 0.96, 0.68)
            draw_quad(rx + 8.0, WATER_Y + wave + 5.0, rw * 0.65, 2.0, 0.44, 0.66, 0.82, 0.38)
        end
    end

    if S.splash_t > 0.0 and S.glow_tex ~= 0 then
        local a = (S.splash_t / 0.45) * 0.55
        draw_set_blend(1)
        sprite_draw_tinted(S.glow_tex, S.splash_x - 36.0, WATER_Y - 26.0, 72.0, 44.0,
                           0.76, 0.92, 1.0, a)
        draw_set_blend(0)
    end

    if S.glow_tex ~= 0 then
        draw_set_blend(1)
        for i = 1, #FIREFLIES do
            local f = FIREFLIES[i]
            local fx = f.x + math.cos(S.time * f.sp + f.ph) * f.r
            local fy = f.y + math.sin(S.time * f.sp * 1.3 + f.ph) * (f.r * 0.65)
            local glow_a = 0.32 + 0.32 * math.sin(S.time * 3.2 + f.ph)
            sprite_draw_tinted(S.glow_tex, fx - 12.0, fy - 12.0, 24.0, 24.0,
                               0.72, 0.88, 1.0, glow_a)
            draw_quad(fx - 1.5, fy - 1.5, 3.0, 3.0, 0.88, 0.95, 1.0, glow_a + 0.2)
        end
        draw_set_blend(0)
    end
end

local function current_zone_name()
    local hx = S.hd_torso ~= 0 and phys_x(S.hd_torso) or SPAWN_X
    if hx < 790.0 then return "TWILIGHT GLADE" end
    if hx < 1260.0 then return "CAVERN CHASM" end
    if hx < 1950.0 then return "STONE TERRACE" end
    if hx < 2600.0 then return "SUNKEN RIVER" end
    return "VOID SHORE"
end

local function draw_centered_label(label, x, y, sc, r, g, b, a)
    local tw = text_width(label, sc)
    draw_text_shadow(label, x - tw * 0.5, y - sc * 11.0, sc, 1.5, 2.0, 0.02, 0.03, 0.06, 0.75, r, g, b, a)
end

local function draw_joystick(cx, cy)
    local stick_cx, stick_cy, base_r = touch_pad_layout()
    local bx = cx + stick_cx
    local by = cy + stick_cy
    local active = S.stick_active == 1
    local kx = bx + S.knob_dx
    local ky = by + S.knob_dy
    local defl = math.sqrt(S.knob_dx * S.knob_dx + S.knob_dy * S.knob_dy) / (base_r * 0.72)
    defl = clamp(defl, 0.0, 1.0)

    draw_glow(bx, by + base_r * 0.06, base_r * 1.45, 0.0, 0.0, 0.02, active and 0.55 or 0.38)
    if active then
        draw_glow(bx, by, base_r * 1.35, 0.36, 0.58, 0.92, 0.30)
    end
    draw_disc(bx, by, base_r, 0.07, 0.10, 0.19, active and 0.62 or 0.50)
    draw_disc(bx, by, base_r * 0.86, 0.11, 0.15, 0.26, 0.34)
    draw_circle_outline(bx, by, base_r, 64, 0.66, 0.80, 0.98, active and 0.92 or 0.62)
    draw_circle_outline(bx, by, base_r * 0.62, 48, 0.62, 0.76, 0.94, 0.26)
    local t0 = base_r * 0.80
    local t1 = base_r * 0.93
    local ta = 0.55
    draw_line(bx - t1, by, bx - t0, by, 0.74, 0.84, 0.98, ta)
    draw_line(bx + t0, by, bx + t1, by, 0.74, 0.84, 0.98, ta)
    draw_line(bx, by - t1, bx, by - t0, 0.74, 0.84, 0.98, ta)
    draw_line(bx, by + t0, bx, by + t1, 0.74, 0.84, 0.98, ta)

    if defl > 0.05 then
        draw_glow(kx, ky, base_r * 0.95, 0.45, 0.68, 1.0, 0.22 + 0.30 * defl)
    end

    local kr = base_r * 0.46
    draw_disc(kx, ky + kr * 0.12, kr * 1.08, 0.01, 0.02, 0.05, 0.45)
    draw_disc(kx, ky, kr, 0.30, 0.40, 0.62, active and 0.96 or 0.84)
    draw_disc(kx, ky, kr * 0.80, 0.40, 0.52, 0.76, active and 0.96 or 0.86)
    draw_circle_outline(kx, ky, kr, 48, 0.80, 0.90, 1.0, active and 0.98 or 0.78)
    draw_disc(kx - kr * 0.30, ky - kr * 0.32, kr * 0.30, 0.88, 0.94, 1.0, 0.34)
    draw_circle_outline(kx, ky, kr * 0.36, 32, 0.86, 0.92, 1.0, 0.30)
end

local function draw_round_button(cx, cy, bx, by, r, label, active, lit, ar, ag, ab)
    local x = cx + bx
    local y = cy + by
    local u = ui_scale()
    draw_disc(x, y + r * 0.08, r * 1.06, 0.01, 0.02, 0.05, 0.42)
    if active then
        draw_glow(x, y, r * 1.9, ar, ag, ab, 0.55)
    elseif lit then
        draw_glow(x, y, r * 1.7, ar, ag, ab, 0.34)
    end
    local fill_a = active and 0.78 or (lit and 0.62 or 0.50)
    draw_disc(x, y, r, 0.08 + ar * 0.10, 0.11 + ag * 0.10, 0.18 + ab * 0.10, fill_a)
    draw_disc(x, y, r * 0.84, 0.06, 0.09, 0.16, active and 0.30 or 0.42)
    draw_circle_outline(x, y, r * 0.80, 48, ar, ag, ab, active and 0.55 or 0.30)
    draw_circle_outline(x, y, r, 56, ar, ag, ab, active and 1.0 or (lit and 0.92 or 0.70))
    draw_disc(x - r * 0.34, y - r * 0.40, r * 0.20, 0.92, 0.96, 1.0, active and 0.30 or 0.18)
    local sc = (label == "JUMP" and 0.40 or 0.36) * u
    draw_centered_label(label, x, y, sc, 0.95, 0.97, 1.0, active and 1.0 or 0.92)
end

local function draw_mobile_controls(cx, cy)
    local stick_cx, stick_cy, base_r, jump_cx, jump_cy, jump_r, rope_cx, rope_cy, rope_r =
        touch_pad_layout()
    draw_joystick(cx, cy)
    -- Contextual 2nd button (GRAB): hidden unless near/holding rope or crate.
    if show_grab_button() then
        local grab_active = (S.t_rope == 1 or S.grabbed == 1 or S.crate_grabbed == 1)
        draw_round_button(cx, cy, rope_cx, rope_cy, rope_r, "GRAB", grab_active, true,
                          0.68, 0.86, 1.0)
    end
    draw_round_button(cx, cy, jump_cx, jump_cy, jump_r, "JUMP", S.t_jump == 1, false,
                      0.54, 0.84, 0.96)
end

local function draw_hud()
    local cx = camera_x()
    local cy = camera_y()
    draw_set_layer(6)
    draw_set_z(0.0)

    local u = ui_scale()
    local hud_h = 48.0 * u
    local top = S.sat
    draw_quad(cx, cy, S.vw, top + hud_h, 0.055, 0.078, 0.125, 0.82)
    draw_quad(cx, cy + top + hud_h - 2.0, S.vw, 2.0, 0.56, 0.76, 0.96, 0.70)

    local lx = S.sal + 14.0 * u
    draw_text("DUSKWARD", cx + lx, cy + top + 7.0 * u, 0.58 * u, 0.88, 0.94, 1.0, 1.0)
    draw_text(current_zone_name(), cx + lx, cy + top + 28.0 * u, 0.36 * u, 0.68, 0.82, 0.94, 0.90)

    if S.vw >= 640.0 and S.portrait == 0 then
        local st = S.alive == 1 and string.upper(S.cur_clip) or "SEVERED"
        local info = "JOINTS " .. phys_joint_count() .. "   ANIM " .. st
        if S.grabbed == 1 then
            info = info .. "   ROPE HELD"
        elseif S.crate_grabbed == 1 then
            info = info .. "   PULLING CRATE"
        end
        draw_text(info, cx + lx + 170.0, cy + top + 16.0, 0.40, 0.76, 0.86, 0.96, 0.86)
    end

    local hy, hh, sx, sw, rx, rw = hud_button_rects()
    draw_quad(cx + sx, cy + hy, sw, hh, 0.20, 0.14, 0.18, 0.88)
    draw_rect_outline(cx + sx, cy + hy, sw, hh, 0.76, 0.58, 0.70, 0.78)
    draw_text("SEVER", cx + sx + 12.0 * u, cy + hy + 7.0 * u, 0.38 * u, 0.94, 0.88, 0.92, 1.0)

    draw_quad(cx + rx, cy + hy, rw, hh, 0.12, 0.18, 0.28, 0.88)
    draw_rect_outline(cx + rx, cy + hy, rw, hh, 0.58, 0.78, 0.96, 0.78)
    draw_text("RESET", cx + rx + 12.0 * u, cy + hy + 7.0 * u, 0.38 * u, 0.88, 0.94, 1.0, 1.0)

    if S.show_touch == 0 and S.vw >= 640.0 then
        draw_text("A/D MOVE   SHIFT RUN   SPACE JUMP   E GRAB ROPE/CRATE   K SEVER   R RESET",
                  cx + S.sal + 14.0, cy + S.vh - S.sab - 24.0, 0.36,
                  0.70, 0.80, 0.90, 0.72)
    end

    -- Contextual world-space prompt when near rope or crate.
    if S.alive == 1 and S.win_t <= 0.0 and S.grabbed == 0 and S.crate_grabbed == 0 then
        local prompt = nil
        if near_rope() then
            prompt = "E / GRAB ROPE"
        elseif near_crate() then
            prompt = "HOLD E / PULL"
        end
        if prompt ~= nil then
            local hx = phys_smooth_x(S.hd_torso)
            local hy_w = phys_smooth_y(S.hd_torso) - 96.0
            local pw = 128.0
            draw_quad(hx - pw * 0.5, hy_w - 4.0, pw, 22.0, 0.06, 0.09, 0.15, 0.84)
            draw_rect_outline(hx - pw * 0.5, hy_w - 4.0, pw, 22.0, 0.68, 0.86, 1.0, 0.86)
            draw_text(prompt, hx - pw * 0.5 + 10.0, hy_w, 0.38, 0.88, 0.95, 1.0, 1.0)
        end
    end

    -- Death / Severed overlay banner
    if S.alive == 0 then
        local bw = math.min(S.vw - 32.0, 420.0)
        local bx = cx + (S.vw - bw) * 0.5
        local by = cy + S.vh * 0.34
        draw_quad(bx, by, bw, 98.0, 0.05, 0.07, 0.12, 0.86)
        draw_rect_outline(bx, by, bw, 98.0, 0.68, 0.78, 0.94, 0.85)
        draw_set_z(1.0)
        if S.death_reason == "cliff" then
            draw_text("FALLEN", bx + bw * 0.5 - 56.0, by + 16.0, 0.85, 0.90, 0.94, 1.0, 1.0)
            draw_text("Swallowed by the chasm - respawning...",
                      bx + 44.0, by + 62.0, 0.38, 0.78, 0.86, 0.94, 0.92)
        else
            draw_text("SEVERED", bx + bw * 0.5 - 64.0, by + 16.0, 0.85, 0.92, 0.94, 1.0, 1.0)
            draw_text("Tethered ragdoll active - press R or RESET",
                      bx + 24.0, by + 62.0, 0.38, 0.78, 0.86, 0.94, 0.92)
        end
        draw_set_z(0.0)
    elseif S.win_t > 0.0 then
        local bw = math.min(S.vw - 32.0, 420.0)
        local bx = cx + (S.vw - bw) * 0.5
        local by = cy + S.vh * 0.32
        draw_quad(bx, by, bw, 88.0, 0.04, 0.06, 0.12, 0.86)
        draw_rect_outline(bx, by, bw, 88.0, 0.68, 0.86, 1.0, 0.88)
        draw_set_z(1.0)
        draw_text("VOID REACHED", bx + bw * 0.5 - 92.0, by + 14.0, 0.72, 0.86, 0.94, 1.0, 1.0)
        draw_text("Journey complete - restoring the glade...",
                  bx + 44.0, by + 56.0, 0.38, 0.74, 0.86, 0.98, 0.92)
        draw_set_z(0.0)
    end

    if S.show_touch == 1 then
        draw_mobile_controls(cx, cy)
    end
end

local function draw_all()
    draw_background()
    draw_ground_and_shrines()
    draw_set_layer(3)
    draw_black_hole()
    draw_rope()
    draw_props()
    draw_hero()
    draw_water_and_atmosphere()
    draw_hud()
end

-- ---------------------------------------------------------------------------
-- Headless self-checks (DUSKWARD_TEST / LIMBO_TEST)
-- ---------------------------------------------------------------------------
local function run_headless_checks(sdt)
    if S.auto == 1 then
        if S.frame == 1 and S.hd_torso ~= 0 then
            local parts = {S.hd_head, S.hd_torso, S.hd_arm_l, S.hd_arm_r, S.hd_leg_l, S.hd_leg_r}
            local dx = (WATER_X0 + 220.0) - phys_x(S.hd_torso)
            local dy = (WATER_Y - 12.0) - phys_y(S.hd_torso)
            for i = 1, 6 do
                local b = parts[i]
                if b ~= 0 then
                    phys_set_pos(b, phys_x(b) + dx, phys_y(b) + dy)
                end
            end
        elseif S.frame == 60 then
            sever_hero("sever")
        elseif S.frame == 2000 then
            log_info("duskward: buoyancy/tether check done")
        end
    elseif S.auto == 2 then
        if S.frame >= 110 and S.frame <= 260 then
            drive(1.0, false, sdt)
        end
        if S.frame == 260 then
            local dx = phys_x(S.hd_torso) - SPAWN_X
            local rot = math.abs(phys_rot(S.hd_torso))
            local vy = phys_y(S.hd_torso)
            local verb = "FAIL"
            if rot < 0.2 and vy < 470.0 and S.walk_speed > 60.0 and S.leg_spread > 0.5 then
                verb = "PASS"
            end
            log_info(string.format(
                "duskward: walk %s rot %.3f speed %.0f spread %.2f dx %.0f y %.0f",
                verb, rot, S.walk_speed, S.leg_spread, dx, vy))
        end
    end
end

function update(dt)
    if S.seeded == nil then
        S.seeded = true
        reset_state()
    end

    if not S.inited then
        S.inited = true
        viewport_set_mode("expand")
        init_assets()
        phys_gravity(0.0, 900.0)
        phys_set_sleep(true)
        local env = os.getenv("DUSKWARD_TEST")
        if env == nil then
            env = os.getenv("LIMBO_TEST")
        end
        if env == "2" then
            S.auto = 2
        elseif env ~= nil then
            S.auto = 1
        end
        reset_scene()
    end

    local sdt = clamp(dt, 0.001, 0.05)
    S.frame = S.frame + 1
    S.time = S.time + sdt

    run_headless_checks(sdt)
    update_world_events(sdt)
    update_controls(sdt)
    apply_water(sdt)
    resolve_support()
    update_skeleton_state()
    update_camera(sdt)

    draw_all()
    return 0
end
