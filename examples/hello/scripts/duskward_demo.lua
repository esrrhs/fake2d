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

local WORLD_W = 12380.0
local GROUND_Y = 490.0
local CHASM_X0 = 1920.0
local CHASM_X1 = 2280.0
local STEP_X0 = 5480.0
local STEP_X1 = 6280.0
local STEP_Y = 352.0
local WATER_X0 = 10740.0
local WATER_X1 = 11280.0
local WATER_Y = 485.0
local RIVER_BED_Y = 585.0
local FAR_SHORE_X0 = 11330.0
local FAR_SHORE_Y = 465.0
local PORTAL_X = 12110.0
local PORTAL_Y = 412.0
local PORTAL_R = 46.0

local SPAWN_X = 260.0
local SPAWN_Y = 452.0
local ROPE_AX = 2100.0
local ROPE_AY = -30.0
local ROPE_NODES = 15
local ROPE_SEG_LEN = 28.0
local ROPE_GRAB_R = 96.0
local CRATE_SPAWN_X = 4560.0
local CRATE_HX = 26.0
local CRATE_HY = 26.0
local CRATE_GRAB_DIST = 54.0

-- Three independent sections after the cave exit:
--   A. Standalone jumpable bear trap (TRAP_X = 3880, open clearing).
--   B. Standalone crate + pressure plate + stone gate (4560..4790).
--   C. Standalone ladder + high stone step (LADDER_X = 5466, STEP_X0 = 5480).
local TRAP_X = 3880.0
local TRAP_HALF = 22.0
local PLATE_X = 4700.0
local PLATE_HALF = 30.0
local GATE_X = 4790.0
local GATE_HALF = 11.0
local GATE_TOP = 196.0
local LADDER_X = 5466.0
local LADDER_TOP = 352.0
local LADDER_BOT = 490.0
local LEDGE_X = 5480.0

-- Boulder slope, then a gap crossed by a moving platform.
local SLOPE_X0 = 6400.0
local SLOPE_Y0 = 352.0
local SLOPE_X1 = 7040.0
local SLOPE_Y1 = 500.0
local SLOPE_TRIGGER_X = 6532.0
local BOULDER_R = 41.0
local BOULDER_X = 6436.0
-- Dedicated jumpable pit ends the boulder chase, well before the ferry cave.
local BOULDER_PIT_X0 = 7160.0
local BOULDER_PIT_X1 = 7296.0
local GAP_X0 = 8740.0
local GAP_X1 = 9240.0
local PLAT_HX = 62.0
local PLAT_HY = 11.0
local PLAT_X0 = 8810.0
local PLAT_X1 = 9170.0
local PLAT_TOP = 500.0
local LAND_Y = 490.0

local CHECKPOINTS = {
    {x = 2340.0, gy = 490.0},
    {x = 5670.0, gy = 352.0},
    {x = 7380.0, gy = 490.0},
    {x = 9270.0, gy = 490.0}
}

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
    {x0 = -60.0, x1 = 1920.0, top = 490.0, bot = 960.0, kind = "ground"},
    {x0 = 2280.0, x1 = 5480.0, top = 490.0, bot = 960.0, kind = "ground"},
    {x0 = 5480.0, x1 = 6400.0, top = 352.0, bot = 960.0, kind = "step"},
    {x0 = 7040.0, x1 = 7160.0, top = 500.0, bot = 960.0, kind = "ground"},
    {x0 = 7296.0, x1 = 8620.0, top = 490.0, bot = 960.0, kind = "ground"},
    {x0 = 8620.0, x1 = 8740.0, top = 500.0, bot = 960.0, kind = "ground"},
    {x0 = 9240.0, x1 = 10690.0, top = 490.0, bot = 960.0, kind = "ground"},
    {x0 = 10690.0, x1 = 10740.0, top = 535.0, bot = 960.0, kind = "bank"},
    {x0 = 10740.0, x1 = 11280.0, top = 585.0, bot = 960.0, kind = "riverbed"},
    {x0 = 11230.0, x1 = 11280.0, top = 535.0, bot = 960.0, kind = "bank"},
    {x0 = 11280.0, x1 = 11330.0, top = 495.0, bot = 960.0, kind = "bank"},
    {x0 = 11330.0, x1 = 12440.0, top = 465.0, bot = 960.0, kind = "shore"},
}
-- Static scenery layouts (constant tables; never mutated). gy = ground line the
-- piece stands on. Placed only on dry land: never inside the cave mountains
-- and never in the river basin.
local FAR_TREES = {
    {x = 5830.0, s = 0.95, gy = 352.0}, {x = 6060.0, s = 1.08, gy = 352.0}, {x = 6270.0, s = 0.85, gy = 352.0},
    {x = 70.0, s = 0.85, gy = 490.0}, {x = 240.0, s = 1.05, gy = 490.0}, {x = 430.0, s = 0.78, gy = 490.0},
    {x = 1000.0, s = 1.00, gy = 490.0}, {x = 4120.0, s = 0.88, gy = 490.0}, {x = 5360.0, s = 0.90, gy = 490.0},
    {x = 5660.0, s = 0.80, gy = 352.0}, {x = 11400.0, s = 0.96, gy = 465.0}, {x = 12050.0, s = 0.80, gy = 465.0},
    {x = 12280.0, s = 0.92, gy = 465.0}, {x = 6820.0, s = 0.72, gy = 449.0},
    {x = 3540.0, s = 0.92, gy = 487.2},
    {x = 3660.0, s = 1.05, gy = 479.5},
    {x = 3810.0, s = 0.76, gy = 490.0},
    {x = 3990.0, s = 0.95, gy = 487.9},
    {x = 4120.0, s = 1.1, gy = 475.1},
    {x = 4270.0, s = 0.84, gy = 486.1},
    {x = 4400.0, s = 1.02, gy = 481.7},
    {x = 4600.0, s = 0.82, gy = 490.0},
    {x = 4880.0, s = 0.9, gy = 489.8},
    {x = 5020.0, s = 1.08, gy = 474.0},
    {x = 5170.0, s = 0.8, gy = 487.4},
    {x = 5310.0, s = 1.0, gy = 481.7},
    {x = 5430.0, s = 0.86, gy = 490.0},
    {x = 396.0, s = 0.94, gy = 490.0},
    {x = 530.0, s = 1.06, gy = 490.0},
    {x = 665.0, s = 0.82, gy = 481.7},
    {x = 810.0, s = 1.00, gy = 481.3},
    {x = 3311.0, s = 1.06, gy = 488.6},
    {x = 3433.0, s = 0.82, gy = 478.5},
    {x = 3556.0, s = 1.00, gy = 475.9},
    {x = 3688.0, s = 0.94, gy = 486.5},
    {x = 7474.0, s = 0.82, gy = 488.7},
    {x = 7580.0, s = 1.00, gy = 479.2},
    {x = 7685.0, s = 0.94, gy = 476.9},
    {x = 7800.0, s = 1.06, gy = 486.8},
    {x = 10125.0, s = 1.00, gy = 488.7},
    {x = 10238.0, s = 0.94, gy = 479.3},
    {x = 10352.0, s = 1.06, gy = 476.9},
    {x = 10474.0, s = 0.82, gy = 486.7},
    {x = 11470.0, s = 0.94, gy = 465.0},
    {x = 11601.0, s = 1.06, gy = 465.0},
    {x = 11732.0, s = 0.82, gy = 465.0},
    {x = 11873.0, s = 1.00, gy = 465.0},
}

local MID_TREES = {
    {x = 5950.0, s = 0.90, gy = 352.0, dark = 1}, {x = 6180.0, s = 0.98, gy = 352.0, dark = 1},
    {x = 120.0, s = 0.95, gy = 490.0}, {x = 360.0, s = 1.08, gy = 490.0}, {x = 960.0, s = 0.88, gy = 490.0},
    {x = 5570.0, s = 0.92, gy = 352.0}, {x = 11980.0, s = 1.04, gy = 465.0}, {x = 12260.0, s = 0.94, gy = 465.0},
    {x = 3600.0, s = 0.88, gy = 480.8, dark = 1},
    {x = 3745.0, s = 0.76, gy = 487.7, dark = 1},
    {x = 4050.0, s = 1.02, gy = 476.7, dark = 1},
    {x = 4320.0, s = 0.94, gy = 479.3, dark = 1},
    {x = 4940.0, s = 0.96, gy = 480.5, dark = 1},
    {x = 5240.0, s = 0.82, gy = 478.5, dark = 1},
    {x = 5350.0, s = 1.04, gy = 487.4, dark = 1},
    {x = 469.0, s = 0.84, gy = 490.0, dark = 1},
    {x = 732.0, s = 0.96, gy = 478.0, dark = 1},
    {x = 3377.0, s = 0.84, gy = 483.5, dark = 1},
    {x = 3617.0, s = 0.96, gy = 480.2, dark = 1},
    {x = 7531.0, s = 0.84, gy = 483.9, dark = 1},
    {x = 7738.0, s = 0.96, gy = 480.8, dark = 1},
    {x = 10187.0, s = 0.84, gy = 483.8, dark = 1},
    {x = 10408.0, s = 0.96, gy = 480.8, dark = 1},
    {x = 11541.0, s = 0.84, gy = 465.0, dark = 1},
    {x = 11797.0, s = 0.96, gy = 465.0, dark = 1},
}

local RUINS = {
    {x = 180.0, s = 0.92, y = 490.0},
    {x = 900.0, s = 0.96, y = 490.0},
    {x = 5520.0, s = 0.80, y = 352.0},
    {x = 12200.0, s = 0.94, y = 465.0},
    {x = 4440.0, s = 0.55, y = 487.4},
}

local SHRINE_LANTERNS = {
    {x = 6070.0, y = 304.0, gy = 352.0, dim = 1},
    {x = 155.0, y = 438.0, gy = 490.0},
    {x = 940.0, y = 438.0, gy = 490.0},
    {x = 1275.0, y = 438.0, gy = 490.0},
    {x = 2360.0, y = 438.0, gy = 490.0},
    {x = 5535.0, y = 300.0, gy = 352.0},
    {x = 11375.0, y = 413.0, gy = 465.0},
    {x = 3680.0, y = 432.8, gy = 480.8, dim = 1},
    {x = 4210.0, y = 441.8, gy = 489.8, dim = 1},
    {x = 5130.0, y = 442.0, gy = 490.0, dim = 1},
    {x = 609.0, y = 438.8, gy = 486.8, dim = 1},
    {x = 3505.0, y = 427.1, gy = 475.1, dim = 1},
    {x = 7641.0, y = 428.1, gy = 476.1, dim = 1},
    {x = 10305.0, y = 428.1, gy = 476.1, dim = 1},
    {x = 11677.0, y = 417.0, gy = 465.0, dim = 1},
}
-- Second mountain enclosing the ferry gorge. Reuse the approved cave shell,
-- shortening its low passages and keeping a tall vault above the ferry.
-- Each slice: texture source X, source width, destination X, destination width.
-- The first cave's detached rope mount is omitted.
local CAV_SHAFTS = {
    {x = 1880.0, w = 130.0, a = 0.15},
    {x = 2110.0, w = 165.0, a = 0.19},
    {x = 2345.0, w = 125.0, a = 0.14},
    {x = 1450.0, w = 140.0, a = 0.10},
    {x = 2740.0, w = 140.0, a = 0.10},
    ferry = {
        x0 = 8050.0, x1 = 9954.0,
        slices = {
            {40.0, 112.0, 7970.0, 80.0},
            {152.0, 368.0, 8050.0, 585.0},
            {520.0, 260.0, 8635.0, 115.0},
            {780.0, 300.0, 8750.0, 200.0},
            {1120.0, 300.0, 8950.0, 190.0},
            {1420.0, 200.0, 9140.0, 108.0},
            {1620.0, 140.0, 9248.0, 40.0},
            {1600.0, 160.0, 9288.0, 160.0, 1.0},
            {1600.0, 160.0, 9448.0, 160.0},
            {1600.0, 160.0, 9608.0, 160.0, 1.0},
            {1600.0, 160.0, 9768.0, 160.0},
            {1760.0, 45.0, 9928.0, 26.0},
            {1805.0, 115.0, 9954.0, 54.0},
        },
        -- Lower the high central vault into view while preserving the height
        -- of the entrance and exit passages.
        rows = {
            {0.0, 1040.0, -1200.0, 1190.0},
            {1040.0, 460.0, -10.0, 310.0},
            {1500.0, 220.0, 300.0, 220.0}
        },
        shafts = {
            {x = 8320.0, w = 140.0, a = 0.10},
            {x = 8790.0, w = 120.0, a = 0.14},
            {x = 8975.0, w = 155.0, a = 0.19},
            {x = 9170.0, w = 115.0, a = 0.13},
            {x = 9630.0, w = 140.0, a = 0.10}
        }
    },
    abyss_zones = {
        {CHASM_X0, CHASM_X1},
        {BOULDER_PIT_X0, BOULDER_PIT_X1},
        {GAP_X0, GAP_X1},
    },
    fg_excluded = {
        {1118.0, 3078.0},
        {BOULDER_PIT_X0 - 30.0, BOULDER_PIT_X1 + 30.0},
        {8030.0, 9974.0},
    },
    ferns = {
        {x = 441.0, gy = 490.0, s = 0.90},
        {x = 581.0, gy = 488.8, s = 1.15},
        {x = 710.0, gy = 478.7, s = 0.80},
        {x = 844.0, gy = 484.4, s = 1.00},
        {x = 3352.0, gy = 485.7, s = 0.90},
        {x = 3479.0, gy = 475.7, s = 1.15},
        {x = 3597.0, gy = 478.5, s = 0.80},
        {x = 3719.0, gy = 488.6, s = 1.00},
        {x = 7509.0, gy = 486.0, s = 0.90},
        {x = 7619.0, gy = 476.7, s = 1.15},
        {x = 7720.0, gy = 479.2, s = 0.80},
        {x = 7826.0, gy = 488.7, s = 1.00},
        {x = 10163.0, gy = 486.0, s = 0.90},
        {x = 10281.0, gy = 476.7, s = 1.15},
        {x = 10390.0, gy = 479.3, s = 0.80},
        {x = 10503.0, gy = 488.7, s = 1.00},
        {x = 11514.0, gy = 465.0, s = 0.90},
        {x = 11650.0, gy = 465.0, s = 1.15},
        {x = 11775.0, gy = 465.0, s = 0.80},
        {x = 11906.0, gy = 465.0, s = 1.00},
    },
}

local LIGHT_SHAFTS = {
    {x = 220.0, w = 135.0, a = 0.085},
    {x = 1020.0, w = 160.0, a = 0.075},
    {x = 3880.0, w = 155.0, a = 0.065},
    {x = 11000.0, w = 190.0, a = 0.070},
    {x = 12010.0, w = 150.0, a = 0.080},
    {x = 6720.0, w = 170.0, a = 0.070},
    {x = 4200.0, w = 180.0, a = 0.055},
    {x = 5110.0, w = 180.0, a = 0.055},
    {x = 6050.0, w = 170.0, a = 0.055},
    {x = 609.0, w = 175.0, a = 0.055},
    {x = 3505.0, w = 175.0, a = 0.055},
    {x = 7641.0, w = 175.0, a = 0.055},
    {x = 10305.0, w = 175.0, a = 0.055},
    {x = 11677.0, w = 175.0, a = 0.055},
}

local FIREFLIES = {
    {x = 190.0, y = 380.0, r = 24.0, sp = 1.1, ph = 0.3},
    {x = 390.0, y = 340.0, r = 30.0, sp = 0.9, ph = 1.7},
    {x = 1050.0, y = 390.0, r = 22.0, sp = 1.3, ph = 2.9},
    {x = 3640.0, y = 370.0, r = 26.0, sp = 1.0, ph = 0.9},
    {x = 5600.0, y = 270.0, r = 24.0, sp = 1.15, ph = 2.1},
    {x = 10880.0, y = 430.0, r = 30.0, sp = 0.95, ph = 4.1},
    {x = 11130.0, y = 435.0, r = 28.0, sp = 1.1, ph = 1.4},
    {x = 11440.0, y = 380.0, r = 26.0, sp = 0.9, ph = 3.2},
    {x = 6760.0, y = 330.0, r = 26.0, sp = 1.0, ph = 2.4},
    {x = 4160.0, y = 365.0, r = 28.0, sp = 0.9, ph = 1.8},
    {x = 4360.0, y = 400.0, r = 22.0, sp = 1.1, ph = 3.1},
    {x = 5040.0, y = 365.0, r = 28.0, sp = 0.95, ph = 2.3},
    {x = 5280.0, y = 395.0, r = 24.0, sp = 1.05, ph = 4.4},
    {x = 6020.0, y = 275.0, r = 24.0, sp = 1.0, ph = 1.2},
    {x = 508.0, y = 380.0, r = 26.0, sp = 0.90, ph = 0.0},
    {x = 760.0, y = 368.3, r = 26.0, sp = 1.05, ph = 1.0},
    {x = 3413.0, y = 370.2, r = 26.0, sp = 0.90, ph = 1.0},
    {x = 3642.0, y = 372.5, r = 26.0, sp = 1.05, ph = 2.0},
    {x = 7562.0, y = 370.8, r = 26.0, sp = 0.90, ph = 2.0},
    {x = 7760.0, y = 373.0, r = 26.0, sp = 1.05, ph = 3.0},
    {x = 10220.0, y = 370.8, r = 26.0, sp = 0.90, ph = 3.0},
    {x = 10432.0, y = 373.0, r = 26.0, sp = 1.05, ph = 4.0},
    {x = 11579.0, y = 355.0, r = 26.0, sp = 0.90, ph = 4.0},
    {x = 11824.0, y = 355.0, r = 26.0, sp = 1.05, ph = 5.0},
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
    S.river_basin_tex = 0
    S.river_banks_fg_tex = 0
    S.cave_tex = 0
    S.cave_bg_far_tex = 0
    S.cave_bg_mid_tex = 0
    S.portal_tex = 0
    S.hills_tex = 0
    S.fg_bough_tex = 0
    S.fg_grass_tex = 0
    S.fg_rock_tex = 0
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
    S.j_sev1 = 0
    S.j_sev2 = 0
    S.j_sev3 = 0
    S.j_sev4 = 0
    S.j_sev5 = 0
    S.rope_tip = 0
    S.rope_prev = 0
    S.rope_grab_idx = -1
    S.rope_grab_body = 0
    S.rope_grab_prev = 0
    S.rope_climb_pos = -1.0
    S.rope_climb_sfx_t = 0.0
    S.rope_climb_t = 0.0
    S.crate_action = 0
    S.walker_tex = 0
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
    S.checkpoint = 0
    S.checkpoint_x = SPAWN_X
    S.checkpoint_gy = GROUND_Y
    S.boulder = 0
    S.boulder_live = 0
    S.boulder_landed = 0
    S.boulder_speed = 0.0
    S.boulder_dust_t = 0.0
    S.boulder_dust_x = 0.0
    S.md_ox = 0.0
    S.md_oy = 0.0
    S.md_c = 1.0
    S.md_s = 0.0
    S.md_flip = 1.0
    S.md_x0 = 0.0
    S.md_y0 = 0.0
    S.md_x1 = 0.0
    S.md_y1 = 0.0
    S.md_cx0 = 0.0
    S.md_cy0 = 0.0
    S.md_cx1 = 0.0
    S.md_cy1 = 0.0
    S.md_w = 1.0
    S.md_k = 3
    S.md_phase = 0.0
    S.md_on = false
    S.platform = 0
    S.plat_prev_x = PLAT_X0
    S.plat_prev_y = PLAT_TOP + PLAT_HY
    S.gate_open = 0.0
    S.plate_down = 0
    S.trap_state = 0
    S.climbing = 0
    S.ledge = 0
    S.ledge_t = 0.0
    S.zoom = 1.0
    S.step_sfx_t = 0.0
    S.scrape_t = 0.0
    S.was_water = 0
    S.slope_body = 0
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
    S.river_basin_tex = sprite_load("assets/art/duskward_river_basin.png")
    S.river_banks_fg_tex = sprite_load("assets/art/duskward_river_banks_fg.png")
    S.cave_tex = sprite_load("assets/art/duskward_cave.png")
    S.cave_bg_far_tex = sprite_load("assets/art/duskward_cave_bg_far.png")
    S.cave_bg_mid_tex = sprite_load("assets/art/duskward_cave_bg_mid.png")
    S.portal_tex = sprite_load("assets/art/duskward_cave_portal.png")
    S.hills_tex = sprite_load("assets/art/duskward_hills.png")
    S.fg_bough_tex = sprite_load("assets/art/duskward_fg_bough.png")
    S.fg_grass_tex = sprite_load("assets/art/duskward_fg_grass.png")
    S.fg_rock_tex = sprite_load("assets/art/duskward_fg_rock.png")
    S.glow_tex = sprite_load("assets/art/glow.png")
    -- Anti-aliased white disc (shared with Slingshot Siege) for round touch controls.
    S.circle_tex = sprite_load("assets/art/slingshot_circle.png")
    S.walker_tex = sprite_load("assets/skeleton/duskward_walker.png")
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
    if S.slope_body == 0 then
        -- Convex ramp for the rolling boulder (hero uses the matching support line).
        S.slope_body = phys_create_poly(0.0, 0.0,
            SLOPE_X0, SLOPE_Y0, SLOPE_X1, SLOPE_Y1, SLOPE_X1, 960.0, SLOPE_X0, 960.0)
        phys_set_static(S.slope_body, true)
        phys_set_friction(S.slope_body, 0.9)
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
    if S.hd_head ~= 0 then phys_set_sensor(S.hd_head, sensor) end
    if S.hd_arm_l ~= 0 then phys_set_sensor(S.hd_arm_l, sensor) end
    if S.hd_arm_r ~= 0 then phys_set_sensor(S.hd_arm_r, sensor) end
    if S.hd_leg_l ~= 0 then phys_set_sensor(S.hd_leg_l, sensor) end
    if S.hd_leg_r ~= 0 then phys_set_sensor(S.hd_leg_r, sensor) end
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
        local j = to_int(ent_num(e, 1))
        if j ~= 0 then
            phys_joint_destroy(j)
        end
        local b = to_int(ent_num(e, 0))
        if b ~= 0 then
            phys_destroy(b)
        end
    end
end

local function slope_y(x)
    local t = clamp((x - SLOPE_X0) / (SLOPE_X1 - SLOPE_X0), 0.0, 1.0)
    return SLOPE_Y0 + (SLOPE_Y1 - SLOPE_Y0) * t
end

local function build_mechanisms()
    -- Hangs high above the path so the hero can walk underneath.
    local by = slope_y(BOULDER_X) - 205.0
    S.boulder = phys_create_circle(BOULDER_X, by, BOULDER_R)
    phys_set_density(S.boulder, 2.6)
    phys_set_friction(S.boulder, 0.85)
    phys_set_restitution(S.boulder, 0.02)
    phys_set_kinematic(S.boulder, true)
    S.boulder_live = 0
    S.boulder_landed = 0
    S.boulder_speed = 0.0
    S.boulder_dust_t = 0.0
    add_entity(TAG_PROP, S.boulder, 0)
    -- kind 2: drawn as a boulder, not a standable crate.
    local n = ent_count(TAG_PROP)
    local e = ent_at(n - 1, TAG_PROP)
    ent_set_num(e, 2, 2.0)
    ent_set_num(e, 3, BOULDER_R)
    ent_set_num(e, 4, BOULDER_R)
    ent_set_num(e, 6, 0.42)

    S.platform = phys_create_box(PLAT_X0, PLAT_TOP + PLAT_HY, PLAT_HX, PLAT_HY)
    phys_set_kinematic(S.platform, true)
    phys_set_friction(S.platform, 0.9)
    add_entity(TAG_PROP, S.platform, 0)
    n = ent_count(TAG_PROP)
    e = ent_at(n - 1, TAG_PROP)
    ent_set_num(e, 2, 1.0)
    ent_set_num(e, 3, PLAT_HX)
    ent_set_num(e, 4, PLAT_HY)
    ent_set_num(e, 6, 0.62)
    S.plat_prev_x = PLAT_X0
    S.plat_prev_y = PLAT_TOP + PLAT_HY
end

local function reset_boulder()
    if S.boulder == 0 then
        return
    end
    local by = slope_y(BOULDER_X) - 205.0
    phys_set_sensor(S.boulder, false)
    phys_set_kinematic(S.boulder, true)
    phys_set_pos(S.boulder, BOULDER_X, by)
    phys_set_vel(S.boulder, 0.0, 0.0)
    phys_set_rot(S.boulder, 0.0)
    phys_set_ang_vel(S.boulder, 0.0)
    S.boulder_live = 0
    S.boulder_landed = 0
    S.boulder_speed = 0.0
end

local function reset_scene()
    if S.j_neck ~= 0 then phys_joint_destroy(S.j_neck); S.j_neck = 0 end
    if S.j_shoulder_l ~= 0 then phys_joint_destroy(S.j_shoulder_l); S.j_shoulder_l = 0 end
    if S.j_shoulder_r ~= 0 then phys_joint_destroy(S.j_shoulder_r); S.j_shoulder_r = 0 end
    if S.j_hip_l ~= 0 then phys_joint_destroy(S.j_hip_l); S.j_hip_l = 0 end
    if S.j_hip_r ~= 0 then phys_joint_destroy(S.j_hip_r); S.j_hip_r = 0 end
    if S.j_grab ~= 0 then phys_joint_destroy(S.j_grab); S.j_grab = 0 end
    if S.j_sev1 ~= 0 then phys_joint_destroy(S.j_sev1); S.j_sev1 = 0 end
    if S.j_sev2 ~= 0 then phys_joint_destroy(S.j_sev2); S.j_sev2 = 0 end
    if S.j_sev3 ~= 0 then phys_joint_destroy(S.j_sev3); S.j_sev3 = 0 end
    if S.j_sev4 ~= 0 then phys_joint_destroy(S.j_sev4); S.j_sev4 = 0 end
    if S.j_sev5 ~= 0 then phys_joint_destroy(S.j_sev5); S.j_sev5 = 0 end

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
    S.p_ball = add_prop(0, WATER_X0 + 150.0, WATER_Y - 12.0, 14.0, 14.0, 0.25, 4.2, 0.90, false)
    S.p_wood = add_prop(1, WATER_X0 + 300.0, WATER_Y - 10.0, 28.0, 11.0, 0.48, 2.3, 0.52, false)
    S.p_stone = add_prop(1, WATER_X0 + 420.0, RIVER_BED_Y - 22.0, 16.0, 16.0, 2.40, 0.45, 0.36, false)
    build_mechanisms()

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
    S.climbing = 0
    S.ledge = 0
    S.ledge_t = 0.0
    S.trap_state = 0
    S.plate_down = 0
    S.gate_open = 0.0
    S.boulder_live = 0
    S.was_water = 0
    if S.skel_hero ~= 0 then
        skel_set_clip(S.skel_hero, "idle")
        skel_set_speed(S.skel_hero, 1.0)
    end
    S.cam_x = SPAWN_X + 72.0
    S.cam_y = 270.0
    S.cam_snap = 1
    S.rope_grab_idx = -1
    S.rope_grab_body = 0
    S.rope_grab_prev = 0
    S.rope_climb_pos = -1.0
    S.rope_climb_sfx_t = 0.0
end

local function release_rope()
    if S.j_grab ~= 0 then
        phys_joint_destroy(S.j_grab)
        S.j_grab = 0
    end
    S.grabbed = 0
    S.rope_grab_idx = -1
    S.rope_grab_body = 0
    S.rope_grab_prev = 0
    S.rope_climb_pos = -1.0
    S.rope_climb_sfx_t = 0.0
    S.rope_climb_t = 0.0
end

local function release_crate()
    S.crate_grabbed = 0
end

local function sever_limb(b, ox, oy)
    if b == 0 then return 0 end
    local tx = S.sev_tx; local ty = S.sev_ty
    local bx = tx + ox; local by = ty + oy
    phys_set_pos(b, bx, by)
    phys_set_rot(b, 0.0)
    phys_set_vel(b, S.sev_vx, S.sev_vy)
    phys_set_ang_vel(b, 0.0)
    phys_wake(b)
    local j = phys_joint_rope(S.hd_torso, b, tx, ty, bx, by, 48.0)
    phys_apply_impulse(b, ox * 9.0, oy * 9.0 - 95.0, bx, by)
    return j
end

local function sever_hero(reason)
    if S.alive == 0 then
        return
    end
    S.alive = 0
    S.death_reason = reason or "sever"
    if S.death_reason == "cliff" or S.death_reason == "trap" or S.death_reason == "boulder" then
        S.respawn_t = CLIFF_RESPAWN_DUR
    else
        S.respawn_t = 0.0
    end
    reset_boulder()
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
    if S.j_sev1 ~= 0 then phys_joint_destroy(S.j_sev1); S.j_sev1 = 0 end
    if S.j_sev2 ~= 0 then phys_joint_destroy(S.j_sev2); S.j_sev2 = 0 end
    if S.j_sev3 ~= 0 then phys_joint_destroy(S.j_sev3); S.j_sev3 = 0 end
    if S.j_sev4 ~= 0 then phys_joint_destroy(S.j_sev4); S.j_sev4 = 0 end
    if S.j_sev5 ~= 0 then phys_joint_destroy(S.j_sev5); S.j_sev5 = 0 end
    S.sev_tx = tx; S.sev_ty = ty; S.sev_vx = tvx; S.sev_vy = tvy
    S.j_sev1 = sever_limb(S.hd_head, 0.0, -24.0)
    S.j_sev2 = sever_limb(S.hd_arm_l, -9.0, 1.0)
    S.j_sev3 = sever_limb(S.hd_arm_r, 9.0, 1.0)
    S.j_sev4 = sever_limb(S.hd_leg_l, -5.5, 27.0)
    S.j_sev5 = sever_limb(S.hd_leg_r, 5.5, 27.0)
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


-- Uneven walkable ground. The spawn / smoke-test stretch x<=540 stays flat at
-- GROUND_Y. Elsewhere gentle mounds, a slight descent toward the chasm, and
-- undulating cavern floor. Returns the surface y.
local function ground_profile(x)
    if x <= 540.0 then
        return GROUND_Y
    end
    if x < 940.0 then
        local sn = math.sin((x - 540.0) / 400.0 * math.pi)
        return GROUND_Y - 12.0 * sn * sn
    end
    if x < 1200.0 then
        local t = (x - 940.0) / 260.0
        local ease = t * t * (3.0 - 2.0 * t)
        return GROUND_Y - ease * (11.0 * math.sin(t * math.pi) + 3.5 * math.sin((x - 400.0) * 0.03))
    end
    if x < CHASM_X0 then
        local t = (x - 1200.0) / (CHASM_X0 - 1200.0)
        return GROUND_Y + 9.0 * t + 5.0 * math.sin(x * 0.016) + 2.6 * math.sin(x * 0.037 + 0.6)
    end
    if x >= CHASM_X1 and x < STEP_X0 then
        if x >= 3200.0 then
            -- Gentle raised mounds in the quiet forest between mechanisms.
            -- All mechanism clearings remain flat for jumping and pushing.
            if x > 3260.0 and x < 3770.0 then
                local sn = math.sin((x - 3260.0) / 510.0 * math.pi)
                return GROUND_Y - 15.0 * sn * sn
            elseif x > 3960.0 and x < 4480.0 then
                local t = (x - 3960.0) / 520.0
                local sn = math.sin(t * 2.0 * math.pi)
                if t < 0.5 then return GROUND_Y - 17.0 * sn * sn end
                return GROUND_Y - 12.24 * sn * sn
            elseif x > 4870.0 and x < 5390.0 then
                local t = (x - 4870.0) / 520.0
                local sn = math.sin(t * 2.0 * math.pi)
                if t < 0.5 then return GROUND_Y - 17.0 * sn * sn end
                return GROUND_Y - 12.24 * sn * sn
            end
            return GROUND_Y
        end
        local wave = 5.5 * math.sin(x * 0.013 + 0.4) + 3.0 * math.sin(x * 0.031)
        if x > 3100.0 then
            wave = wave * (1.0 - (x - 3100.0) / 100.0)
        end
        local lip = 0.0
        if x < CHASM_X1 + 90.0 then
            lip = 7.0 * (1.0 - (x - CHASM_X1) / 90.0)
        end
        return GROUND_Y + wave + lip
    end
    if x > 7430.0 and x < 7870.0 then
        local sn = math.sin((x - 7430.0) / 440.0 * math.pi)
        return 490.0 - 14.0 * sn * sn
    end
    if x > 10078.0 and x < 10550.0 then
        local sn = math.sin((x - 10078.0) / 472.0 * math.pi)
        return 490.0 - 14.0 * sn * sn
    end
    return GROUND_Y
end

-- Highest walkable surface (smallest y) under the hero: terrain blocks + crate/prop tops.
-- Returns 9999.0 over the open cliff chasm (920..1250).
local function consider_support(best, top, feet, prev_feet, vy, allow_step_up, wet)
    if top >= best then
        return best
    end
    local from_above = prev_feet <= top + 8.0 or feet <= top + 8.0
    if from_above and feet >= top - 10.0 and vy >= -30.0 then
        return top
    elseif S.on_ground == 1 and math.abs(feet - top) <= (allow_step_up and 36.0 or 10.0) then
        return top
    elseif wet and feet >= top - 12.0 and feet <= top + 28.0 then
        return top
    end
    return best
end

local function find_support(x, feet, prev_feet, vy)
    local best = 9999.0
    local wet = in_water()

    for i = 1, #TERRAIN_RECTS do
        local r = TERRAIN_RECTS[i]
        if (x + HERO_HALF_W * 0.65 >= r.x0) and (x - HERO_HALF_W * 0.65 <= r.x1) then
            local top = r.top
            if r.kind == "ground" and r.top == GROUND_Y then
                top = ground_profile(x)
            end
            best = consider_support(best, top, feet, prev_feet, vy,
                                    r.kind == "bank" or r.kind == "shore" or r.kind == "ground", wet)
        end
    end

    if x + HERO_HALF_W * 0.65 >= SLOPE_X0 and x - HERO_HALF_W * 0.65 <= SLOPE_X1 then
        best = consider_support(best, slope_y(x), feet, prev_feet, vy, true, wet)
    end

    local n = ent_count(TAG_PROP)
    for i = 0, n - 1 do
        local e = ent_at(i, TAG_PROP)
        local b = to_int(ent_num(e, 0))
        if b ~= 0 and ent_num(e, 2) ~= 0.0 then
            local px = phys_x(b)
            local sx = ent_num(e, 3)
            local sy = ent_num(e, 4)
            if math.abs(x - px) <= sx + HERO_HALF_W * 0.6 then
                best = consider_support(best, phys_y(b) - sy, feet, prev_feet, vy, false, wet)
            end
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
    if S.hd_head ~= 0 then phys_set_pos(S.hd_head, phys_x(S.hd_head) + dx, phys_y(S.hd_head) + dy) end
    phys_set_pos(S.hd_torso, phys_x(S.hd_torso) + dx, phys_y(S.hd_torso) + dy)
    if S.hd_arm_l ~= 0 then phys_set_pos(S.hd_arm_l, phys_x(S.hd_arm_l) + dx, phys_y(S.hd_arm_l) + dy) end
    if S.hd_arm_r ~= 0 then phys_set_pos(S.hd_arm_r, phys_x(S.hd_arm_r) + dx, phys_y(S.hd_arm_r) + dy) end
    if S.hd_leg_l ~= 0 then phys_set_pos(S.hd_leg_l, phys_x(S.hd_leg_l) + dx, phys_y(S.hd_leg_l) + dy) end
    if S.hd_leg_r ~= 0 then phys_set_pos(S.hd_leg_r, phys_x(S.hd_leg_r) + dx, phys_y(S.hd_leg_r) + dy) end
end

local function sync_limbs_velocity()
    if S.alive == 0 or S.hd_torso == 0 then
        return
    end
    local vx = phys_vx(S.hd_torso)
    local vy = phys_vy(S.hd_torso)
    if S.hd_head ~= 0 then phys_set_vel(S.hd_head, vx, vy) end
    if S.hd_arm_l ~= 0 then phys_set_vel(S.hd_arm_l, vx, vy) end
    if S.hd_arm_r ~= 0 then phys_set_vel(S.hd_arm_r, vx, vy) end
    if S.hd_leg_l ~= 0 then phys_set_vel(S.hd_leg_l, vx, vy) end
    if S.hd_leg_r ~= 0 then phys_set_vel(S.hd_leg_r, vx, vy) end
end

local function checkpoint_respawn()
    local cx = S.checkpoint_x
    local gy = S.checkpoint_gy
    reset_scene()
    teleport_hero(cx, gy - FOOT_OFF)
    phys_set_vel(S.hd_torso, 0.0, 0.0)
    sync_limbs_velocity()
    S.prev_feet = gy
    S.support_y = gy
    S.on_ground = 1
    S.cam_x = cx + 40.0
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
        -- Water: the hero floats at the surface; only the shallow bank steps
        -- (top <= 540) can be stood on while wading out. The riverbed and the
        -- submerged stone never turn swimming into underwater walking.
        if support < 9000.0 and support <= 540.0 and feet >= support - 1.0 and vy >= 0.0 then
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

local function rope_seg_body(idx)
    local n = ent_count(TAG_ROPE)
    if idx < 0 or idx >= n then
        return 0
    end
    local e = ent_at(idx, TAG_ROPE)
    return to_int(ent_num(e, 0))
end

local function rope_point_at(pos, smooth)
    local n = ent_count(TAG_ROPE)
    if n < 2 then
        return 0.0, 0.0, 0.0
    end
    local p = clamp(pos, 1.0, n - 1.0)
    local i0 = math.floor(p)
    local i1 = math.min(n - 1, i0 + 1)
    local frac = p - i0
    local b0 = rope_seg_body(i0)
    local b1 = rope_seg_body(i1)
    if b0 == 0 then b0 = S.rope_tip end
    if b1 == 0 then b1 = b0 end
    if b0 == 0 then return 0.0, 0.0, 0.0 end
    local x0 = smooth and phys_smooth_x(b0) or phys_x(b0)
    local y0 = smooth and phys_smooth_y(b0) or phys_y(b0)
    local x1 = smooth and phys_smooth_x(b1) or phys_x(b1)
    local y1 = smooth and phys_smooth_y(b1) or phys_y(b1)
    local rx = x0 + (x1 - x0) * frac
    local ry = y0 + (y1 - y0) * frac
    local tx = x0 - x1
    local ty = y1 - y0
    if i0 == i1 then
        local bp = i0 > 0 and rope_seg_body(i0 - 1) or S.rope_anchor
        if bp ~= 0 then
            local px = smooth and phys_smooth_x(bp) or phys_x(bp)
            local py = smooth and phys_smooth_y(bp) or phys_y(bp)
            tx = px - x0
            ty = y0 - py
        end
    end
    local tilt = clamp(math.atan2(tx, ty) * 57.2958 * 0.65, -24.0, 24.0)
    return rx, ry, tilt
end

local function find_nearest_rope_segment()
    if S.hd_torso == 0 then
        return -1.0, 0, 0
    end
    local hx = phys_x(S.hd_torso)
    local hy = phys_y(S.hd_torso) - 14.0
    local n = ent_count(TAG_ROPE)
    local best_pos = -1.0
    local best_idx = -1
    local best_body = 0
    local best_d2 = ROPE_GRAB_R * ROPE_GRAB_R
    for i = 1, n - 2 do
        local b0 = rope_seg_body(i)
        local b1 = rope_seg_body(i + 1)
        if b0 ~= 0 and b1 ~= 0 then
            local ax = phys_x(b0); local ay = phys_y(b0)
            local bx = phys_x(b1); local by = phys_y(b1)
            local sx = bx - ax; local sy = by - ay
            local slen2 = sx * sx + sy * sy
            local t = 0.0
            if slen2 > 1e-4 then
                t = clamp(((hx - ax) * sx + (hy - ay) * sy) / slen2, 0.0, 1.0)
            end
            local cx = ax + sx * t
            local cy = ay + sy * t
            local dx = hx - cx; local dy = hy - cy
            local d2 = dx * dx + dy * dy
            if d2 <= best_d2 then
                best_d2 = d2
                best_pos = clamp(i + t, 2.0, n - 1.0)
                best_idx = clamp(math.floor(best_pos + 0.5), 2, n - 1)
                best_body = rope_seg_body(best_idx)
            end
        end
    end
    if best_pos < 0.0 then
        return -1.0, 0, 0
    end
    local prev_b = best_idx > 0 and rope_seg_body(best_idx - 1) or S.rope_anchor
    if prev_b == 0 then prev_b = S.rope_anchor end
    return best_pos, best_body, prev_b
end

local function near_rope()
    local idx = find_nearest_rope_segment()
    return idx >= 0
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
    S.crate_action = 0
    if S.grabbed == 1 then
        if push ~= 0.0 then
            S.face = push > 0.0 and 1.0 or -1.0
            phys_apply_force(S.hd_torso, push * 165000.0, 0.0, phys_x(S.hd_torso), phys_y(S.hd_torso))
            local rb = S.rope_grab_body ~= 0 and S.rope_grab_body or S.rope_tip
            if rb ~= 0 then
                phys_apply_force(rb, push * 75000.0, 0.0, phys_x(rb), phys_y(rb))
            end
        end
        return
    end

    -- Pulling / pushing the crate while holding GRAB (J/Enter/F/E).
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
        if push * S.face > 0.05 then
            S.crate_action = 1
        else
            S.crate_action = 2
        end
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
            S.crate_action = 1
        end
    end

    if push ~= 0.0 then
        S.face = push > 0.0 and 1.0 or -1.0
    end

    if S.on_ground == 1 and math.abs(vx) > 40.0 and S.climbing == 0 then
        S.step_sfx_t = S.step_sfx_t - dt
        if S.step_sfx_t <= 0.0 then
            audio_play_pitched("wall", 0.16, 0.72 + (S.gait_phase % 1.0) * 0.12)
            S.step_sfx_t = math.abs(vx) > RUN_ENTER_SPEED and 0.26 or 0.36
        end
    end
    if S.crate_grabbed == 1 and math.abs(vx) > 20.0 then
        S.scrape_t = S.scrape_t - dt
        if S.scrape_t <= 0.0 then
            audio_play_pitched("brick", 0.18, 0.55)
            S.scrape_t = 0.42
        end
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

local function attach_rope_segment(pos, keep_vel)
    local n = ent_count(TAG_ROPE)
    if n < 2 then return false end
    local cpos = clamp(pos, 2.0, n - 1.0)
    local cidx = clamp(math.floor(cpos + 0.5), 2, n - 1)
    local body = rope_seg_body(cidx)
    if body == 0 then return false end
    local prev_b = rope_seg_body(cidx - 1)
    if prev_b == 0 then prev_b = S.rope_anchor end
    if S.j_grab ~= 0 then
        phys_joint_destroy(S.j_grab)
        S.j_grab = 0
    end
    local rx, ry = rope_point_at(cpos, false)
    local hang_y = ry + 54.0
    teleport_hero(rx, hang_y)
    if not keep_vel then
        phys_set_vel(S.hd_torso, phys_vx(S.hd_torso) * 0.75, phys_vy(S.hd_torso) * 0.35)
    else
        phys_set_vel(S.hd_torso, phys_vx(S.hd_torso), phys_vy(body))
    end
    sync_limbs_velocity()
    S.j_grab = phys_joint_distance(S.hd_torso, body, rx, ry, phys_x(body), phys_y(body))
    S.rope_climb_pos = cpos
    S.rope_grab_idx = cidx
    S.rope_grab_body = body
    S.rope_grab_prev = prev_b
    S.grabbed = 1
    S.on_ground = 0
    return true
end

local function toggle_rope()
    if S.alive == 0 or S.hd_torso == 0 or S.rope_tip == 0 or S.win_t > 0.0 then
        return
    end
    if S.grabbed == 1 then
        release_rope()
        return
    end
    local idx = find_nearest_rope_segment()
    if idx >= 0.0 and attach_rope_segment(idx, false) then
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

local function vertical_axis()
    local v = 0.0
    if input_key_down("w") or input_key_down("up") then
        v = v - 1.0
    end
    if input_key_down("s") or input_key_down("down") then
        v = v + 1.0
    end
    if v == 0.0 and S.stick_active == 1 and math.abs(S.stick_dy) > 14.0 then
        v = S.stick_dy < 0.0 and -1.0 or 1.0
    end
    return v
end

local function near_ladder()
    if S.hd_torso == 0 then
        return false
    end
    local x = phys_x(S.hd_torso)
    local feet = phys_y(S.hd_torso) + FOOT_OFF
    return math.abs(x - LADDER_X) <= 26.0 and feet >= LADDER_TOP - 8.0 and feet <= LADDER_BOT + 12.0
end

local function gate_blocks(x, half)
    if S.gate_open > 0.82 then
        return false
    end
    return math.abs(x - GATE_X) < GATE_HALF + half
end

local function update_mechanisms(dt)
    if S.platform ~= 0 then
        local u = 0.5 + 0.5 * math.sin(S.time * 0.52)
        local px = PLAT_X0 + (PLAT_X1 - PLAT_X0) * u
        local py = PLAT_TOP + PLAT_HY
        phys_set_pos(S.platform, px, py)
        phys_set_vel(S.platform, 0.0, 0.0)
        local dx = px - S.plat_prev_x
        local dy = py - S.plat_prev_y
        if S.alive == 1 and S.hd_torso ~= 0 and S.climbing == 0 and S.ledge == 0 then
            local hx = phys_x(S.hd_torso)
            local feet = phys_y(S.hd_torso) + FOOT_OFF
            if math.abs(hx - S.plat_prev_x) <= PLAT_HX + 8.0 and math.abs(feet - PLAT_TOP) <= 8.0 and S.on_ground == 1 then
                teleport_hero(hx + dx, phys_y(S.hd_torso) + dy)
            end
        end
        S.plat_prev_x = px
        S.plat_prev_y = py
    end

    -- Pressure plate: the puzzle crate weighs it down and raises the stone gate.
    local pressed = 0
    if S.p_crate ~= 0 then
        local cx = phys_x(S.p_crate)
        local cy = phys_y(S.p_crate)
        if math.abs(cx - PLATE_X) <= PLATE_HALF + 6.0 and math.abs((cy + CRATE_HY) - GROUND_Y) <= 10.0 then
            pressed = 1
        end
    end
    if pressed == 1 and S.plate_down == 0 then
        audio_play("click", 0.55)
    end
    S.plate_down = pressed
    local target = pressed == 1 and 1.0 or 0.0
    S.gate_open = S.gate_open + (target - S.gate_open) * clamp(dt * 3.2, 0.0, 1.0)

    -- Bear trap: snaps on the hero, disarmed when the crate is pushed onto it.
    if S.trap_state == 0 and S.p_crate ~= 0 then
        local cx = phys_x(S.p_crate)
        local cy = phys_y(S.p_crate)
        if math.abs(cx - TRAP_X) <= TRAP_HALF + CRATE_HX * 0.55 and math.abs((cy + CRATE_HY) - GROUND_Y) <= 12.0 then
            S.trap_state = 2
            audio_play("wall", 0.45)
        end
    end
    if S.alive == 1 and S.trap_state == 0 and S.hd_torso ~= 0 and S.climbing == 0 then
        local hx = phys_x(S.hd_torso)
        local feet = phys_y(S.hd_torso) + FOOT_OFF
        if math.abs(hx - TRAP_X) <= TRAP_HALF and feet >= GROUND_Y - 14.0 and feet <= GROUND_Y + 8.0 then
            S.trap_state = 1
            sever_hero("trap")
            audio_play("brick", 0.8)
        end
    end

    -- Boulder chase: drops from above only after the hero has walked past.
    if S.boulder_dust_t > 0.0 then
        S.boulder_dust_t = math.max(0.0, S.boulder_dust_t - dt)
    end
    if S.boulder ~= 0 then
        if S.boulder_live == 0 and S.alive == 1 and S.hd_torso ~= 0 then
            local hx = phys_x(S.hd_torso)
            if hx >= SLOPE_TRIGGER_X and hx < SLOPE_X1 + 40.0 then
                phys_set_kinematic(S.boulder, false)
                phys_wake(S.boulder)
                phys_set_vel(S.boulder, 90.0, 180.0)
                phys_set_ang_vel(S.boulder, 1.5)
                S.boulder_live = 1
                S.boulder_landed = 0
                S.boulder_speed = 135.0
                audio_play("launch", 0.65)
            end
        end
        if S.boulder_live == 1 then
            local bx = phys_x(S.boulder)
            local by = phys_y(S.boulder)
            local k = (SLOPE_Y1 - SLOPE_Y0) / (SLOPE_X1 - SLOPE_X0)
            local rest_y = slope_y(bx) - BOULDER_R * math.sqrt(1.0 + k * k)
            if bx >= SLOPE_X1 then
                rest_y = SLOPE_Y1 - BOULDER_R
            end
            if S.boulder_landed == 0 and by >= math.min(rest_y, slope_y(bx) - BOULDER_R - 8.0) then
                S.boulder_landed = 1
                audio_play_pitched("brick", 0.85, 0.55)
                audio_play("wall", 0.6)
                camera_shake(0.18)
                S.boulder_dust_t = 0.75
                S.boulder_dust_x = bx
            end
            if S.boulder_landed == 1 and bx < BOULDER_PIT_X0 - 4.0 then
                -- Running outpaces the boulder; walking or waiting lets it catch up.
                S.boulder_speed = math.min(220.0, S.boulder_speed + 45.0 * dt)
                local vx = S.boulder_speed
                if bx > SLOPE_X1 then
                    vx = math.max(170.0, vx - (bx - SLOPE_X1) * 0.4)
                end
                local vy = vx * k
                if bx >= SLOPE_X1 then vy = 0.0 end
                -- Correct small deviations without letting the boulder stall.
                vy = vy + clamp((rest_y - by) * 12.0, -220.0, 220.0)
                phys_set_vel(S.boulder, vx, vy)
                phys_set_ang_vel(S.boulder, vx / BOULDER_R)
            end
            if bx >= BOULDER_PIT_X0 - 10.0 then
                if bx < BOULDER_PIT_X0 + 48.0 and by < 580.0 then
                    phys_set_vel(S.boulder, math.max(175.0, phys_vx(S.boulder)), phys_vy(S.boulder))
                end
                if bx >= BOULDER_PIT_X0 + 6.0 then
                    -- Plunge freely into the abyss without snagging on the ferry platform.
                    phys_set_sensor(S.boulder, true)
                end
            end
            if by > 960.0 then
                S.boulder_live = 2
                phys_set_kinematic(S.boulder, true)
                phys_set_sensor(S.boulder, true)
                phys_set_pos(S.boulder, -9999.0, -9999.0)
                phys_set_vel(S.boulder, 0.0, 0.0)
                phys_set_ang_vel(S.boulder, 0.0)
            end
            if S.boulder_live == 1 and S.alive == 1 and S.hd_torso ~= 0 then
                local dx = phys_x(S.hd_torso) - bx
                local dy = phys_y(S.hd_torso) - by
                if dx * dx + dy * dy <= (BOULDER_R + 16.0) * (BOULDER_R + 16.0) then
                    sever_hero("boulder")
                end
            end
        end
    end

    -- Checkpoints.
    if S.alive == 1 and S.hd_torso ~= 0 then
        local hx = phys_x(S.hd_torso)
        for i = 1, #CHECKPOINTS do
            if i > S.checkpoint and hx >= CHECKPOINTS[i].x then
                S.checkpoint = i
                S.checkpoint_x = CHECKPOINTS[i].x
                S.checkpoint_gy = CHECKPOINTS[i].gy
                audio_play("coin", 0.35)
            end
        end
    end

    -- Closed gate blocks hero and crate.
    if S.alive == 1 and S.hd_torso ~= 0 and S.gate_open <= 0.82 then
        local hx = phys_x(S.hd_torso)
        if hx > GATE_X - 46.0 and hx < GATE_X and hx > GATE_X - GATE_HALF - HERO_HALF_W - 2.0 then
            teleport_hero(GATE_X - GATE_HALF - HERO_HALF_W - 2.0, phys_y(S.hd_torso))
            phys_set_vel(S.hd_torso, math.min(0.0, phys_vx(S.hd_torso)), phys_vy(S.hd_torso))
        elseif hx >= GATE_X and hx < GATE_X + 46.0 and hx < GATE_X + GATE_HALF + HERO_HALF_W + 2.0 then
            teleport_hero(GATE_X + GATE_HALF + HERO_HALF_W + 2.0, phys_y(S.hd_torso))
            phys_set_vel(S.hd_torso, math.max(0.0, phys_vx(S.hd_torso)), phys_vy(S.hd_torso))
        end
    end
    if S.p_crate ~= 0 and S.gate_open <= 0.82 then
        local cx = phys_x(S.p_crate)
        if cx > GATE_X - GATE_HALF - CRATE_HX - 1.0 and cx < GATE_X then
            phys_set_pos(S.p_crate, GATE_X - GATE_HALF - CRATE_HX - 1.0, phys_y(S.p_crate))
            phys_set_vel(S.p_crate, math.min(0.0, phys_vx(S.p_crate)), phys_vy(S.p_crate))
        end
    end

    -- Ladder climb.
    if S.climbing == 1 and S.alive == 1 and S.hd_torso ~= 0 then
        local v = vertical_axis()
        local feet = phys_y(S.hd_torso) + FOOT_OFF
        feet = feet + v * 92.0 * dt
        if feet <= LADDER_TOP + 1.0 then
            S.climbing = 0
            teleport_hero(LEDGE_X + 22.0, LADDER_TOP - FOOT_OFF)
            phys_set_vel(S.hd_torso, 0.0, 0.0)
            S.on_ground = 1
            S.prev_feet = LADDER_TOP
        elseif feet >= LADDER_BOT - 1.0 and v > 0.0 then
            S.climbing = 0
            teleport_hero(LADDER_X - 8.0, LADDER_BOT - FOOT_OFF)
            phys_set_vel(S.hd_torso, 0.0, 0.0)
            S.on_ground = 1
        else
            teleport_hero(LADDER_X, feet - FOOT_OFF)
            phys_set_vel(S.hd_torso, 0.0, 0.0)
            S.on_ground = 0
        end
        sync_limbs_velocity()
    end

    -- Ledge hang / mantle.
    if S.ledge == 1 and S.alive == 1 and S.hd_torso ~= 0 then
        S.ledge_t = S.ledge_t + dt
        teleport_hero(LEDGE_X - 12.0, LEDGE_X * 0.0 + STEP_Y + 18.0)
        phys_set_vel(S.hd_torso, 0.0, 0.0)
        local v = vertical_axis()
        if v < 0.0 or S.ledge_t > 0.55 then
            S.ledge = 0
            teleport_hero(LEDGE_X + 24.0, STEP_Y - FOOT_OFF)
            S.on_ground = 1
            S.prev_feet = STEP_Y
            audio_play("paddle", 0.35)
        elseif input_key_pressed("space") then
            S.ledge = 0
            phys_set_vel(S.hd_torso, -80.0, -280.0)
        end
        sync_limbs_velocity()
    elseif S.alive == 1 and S.hd_torso ~= 0 and S.climbing == 0 and S.grabbed == 0 and S.on_ground == 0 then
        local hx = phys_x(S.hd_torso)
        local feet = phys_y(S.hd_torso) + FOOT_OFF
        local vy = phys_vy(S.hd_torso)
        if hx > LEDGE_X - 42.0 and hx < LEDGE_X + 10.0 and feet > STEP_Y + 6.0 and feet < STEP_Y + 78.0 and vy > -40.0 then
            S.ledge = 1
            S.ledge_t = 0.0
            release_crate()
            audio_play("paddle", 0.4)
        end
    end
end

local function update_world_events(dt)
    -- Auto-respawn after falling into the cliff chasm.
    if S.alive == 0 and (S.death_reason == "cliff" or S.death_reason == "trap" or S.death_reason == "boulder") and S.respawn_t > 0.0 then
        S.respawn_t = S.respawn_t - dt
        if S.respawn_t <= 0.0 then
            checkpoint_respawn()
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
            S.checkpoint = 0
            S.checkpoint_x = SPAWN_X
            S.checkpoint_gy = GROUND_Y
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
            audio_play("win", 0.75)
        end
    end
end

local function update_controls(dt)
    local t_jump_p, t_rope_p, t_sever_p, t_reset_p = poll_pointer_controls()

    if input_key_pressed("r") or t_reset_p then
        S.checkpoint = 0
        S.checkpoint_x = SPAWN_X
        S.checkpoint_gy = GROUND_Y
        reset_scene()
        return
    end
    if input_key_pressed("x") or t_sever_p then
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

    -- Contextual crate pull/grab: hold J/Enter/F/E or hold touch GRAB while near the crate.
    local grab_held = input_key_down("j") or input_key_down("enter") or input_key_down("f") or input_key_down("e") or S.t_rope == 1
    local grab_press = input_key_pressed("j") or input_key_pressed("enter") or input_key_pressed("f") or input_key_pressed("e")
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
    local sprint = input_key_down("left_shift") or input_key_down("right_shift") or S.run_hold_t > 1.15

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

    -- Ladder: Up / W / joystick-up grabs the ladder instead of jumping.
    if S.climbing == 0 and S.ledge == 0 and near_ladder() and vertical_axis() < 0.0 then
        S.climbing = 1
        release_crate()
        release_rope()
        S.on_ground = 0
        audio_play("paddle", 0.3)
    end
    if S.climbing == 1 and (input_key_pressed("space")) then
        S.climbing = 0
    end

    -- Smooth continuous climbing up/down along the rope while grabbed (W/S or Up/Down).
    if S.grabbed == 1 then
        local vax = vertical_axis()
        if vax ~= 0.0 then
            local n = ent_count(TAG_ROPE)
            local cur_pos = S.rope_climb_pos >= 0.0 and S.rope_climb_pos or S.rope_grab_idx
            local next_pos = clamp(cur_pos + vax * 5.2 * dt, 2.0, n - 1.0)
            if math.abs(next_pos - cur_pos) > 1e-4 then
                attach_rope_segment(next_pos, true)
                S.rope_climb_sfx_t = S.rope_climb_sfx_t - dt
                if S.rope_climb_sfx_t <= 0.0 then
                    audio_play_pitched("paddle", 0.18, 0.92)
                    S.rope_climb_sfx_t = 0.24
                end
            end
        else
            S.rope_climb_sfx_t = 0.0
        end
    end

    local jump_key_p = input_key_pressed("space") or (S.grabbed == 0 and (input_key_pressed("w") or input_key_pressed("up")))
    if S.climbing == 1 or S.ledge == 1 or (near_ladder() and vertical_axis() < 0.0) then
        jump_key_p = false
    end
    local jump_held = input_key_down("space") or input_key_down("w") or input_key_down("up") or S.t_jump == 1
    if jump_key_p or t_jump_p then
        S.jump_buf_t = JUMP_BUF_MAX
    else
        S.jump_buf_t = math.max(0.0, S.jump_buf_t - dt)
    end

    if S.jump_buf_t > 0.0 and S.climbing == 0 and S.ledge == 0 then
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

    if (grab_press or t_rope_p) and S.crate_grabbed == 0 then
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

-- Live hero: swim at the surface. Plain buoyancy only balances the body weight
-- once the torso is ~45 units under the waterline, so a walking hero sank to
-- the riverbed. Instead every live part is steered toward a surface velocity
-- (critically damped spring, scaled by dt so it is frame-rate independent),
-- holding the torso a few units below WATER_Y with gentle bobbing.
local SWIM_FLOAT_OFF = 7.0
local function apply_hero_buoyancy(body, dt)
    if body == 0 or S.hd_torso == 0 then
        return
    end
    local tx = phys_x(S.hd_torso)
    local ty = phys_y(S.hd_torso)
    if tx < WATER_X0 - 6.0 or tx > WATER_X1 + 6.0 then
        return
    end
    -- Submersion ramps in as the torso approaches the waterline, so wading
    -- down the bank transitions smoothly into floating.
    local sub = clamp((ty - (WATER_Y - 26.0)) / 26.0, 0.0, 1.0)
    if sub <= 0.0 then
        return
    end
    local vy = phys_vy(body)
    local vx = phys_vx(body)
    local want_vy = clamp((WATER_Y + SWIM_FLOAT_OFF - ty) * 4.0, -150.0, 170.0)
    if vy < -40.0 and want_vy > vy then
        -- Jumping / rising out of the water: do not pull the hero back down.
        want_vy = vy
    end
    local k = clamp(dt * 30.0, 0.0, 1.0) * sub
    local new_vy = vy + (want_vy - vy) * k
    phys_set_vel(body, vx, new_vy)
    if math.abs(vy) > 130.0 and ty < WATER_Y + 22.0 and S.splash_t <= 0.0 then
        S.splash_t = 0.45
        S.splash_x = tx
    end
end

local function apply_water(dt)
    if S.alive == 1 then
        apply_hero_buoyancy(S.hd_head, dt)
        apply_hero_buoyancy(S.hd_torso, dt)
        apply_hero_buoyancy(S.hd_arm_l, dt)
        apply_hero_buoyancy(S.hd_arm_r, dt)
        apply_hero_buoyancy(S.hd_leg_l, dt)
        apply_hero_buoyancy(S.hd_leg_r, dt)
    else
        apply_buoyancy(S.hd_head, 1.56, dt)
        apply_buoyancy(S.hd_torso, 1.56, dt)
        apply_buoyancy(S.hd_arm_l, 1.56, dt)
        apply_buoyancy(S.hd_arm_r, 1.56, dt)
        apply_buoyancy(S.hd_leg_l, 1.56, dt)
        apply_buoyancy(S.hd_leg_r, 1.56, dt)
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

    if S.climbing == 1 or S.ledge == 1 then
        target_clip = "climb"
        speed = 1.0
    elseif S.grabbed == 1 then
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
    elseif S.crate_action == 1 then
        target_clip = "push"
        speed = vx > 8.0 and clamp(vx / 110.0, 0.55, 1.15) or 0.28
    elseif S.crate_action == 2 then
        target_clip = "pull"
        speed = vx > 8.0 and clamp(vx / 100.0, 0.55, 1.10) or 0.25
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

local function smoothstep(e0, e1, x)
    local t = clamp((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)
end

-- Trapezoid weight: 0 outside [a, d], ramps up over [a, b], 1 on [b, c],
-- ramps down over [c, d]. Used for continuous zone framing.
local function zone_weight(x, a, b, c, d)
    if x <= a or x >= d then
        return 0.0
    end
    if x < b then
        return smoothstep(a, b, x)
    end
    if x > c then
        return 1.0 - smoothstep(c, d, x)
    end
    return 1.0
end

local function exp_k(rate, dt)
    return 1.0 - math.exp(-rate * dt)
end

local CAM_RAMP = 160.0

local function cam_target_zoom(hx)
    local want = 1.0
    local h = CAM_RAMP * 0.5
    want = want + (1.04 - want) * zone_weight(hx, 1160.0 - h, 1160.0 + h, 3200.0 - h, 3200.0 + h)
    want = want + (1.03 - want) * zone_weight(hx, 3200.0 - h, 3200.0 + h, SLOPE_X0 - h, SLOPE_X0 + h)
    want = want + (0.90 - want) * zone_weight(hx, SLOPE_X0 - h, SLOPE_X0 + h, WATER_X0 - h, WATER_X0 + h)
    want = want + (0.88 - want) * zone_weight(hx, WATER_X0 - h, WATER_X0 + h, FAR_SHORE_X0 - h, FAR_SHORE_X0 + h)
    if hx > FAR_SHORE_X0 - h then
        want = want + (0.96 - want) * smoothstep(FAR_SHORE_X0 - h, FAR_SHORE_X0 + h, hx)
    end
    want = want + (0.68 - want) * zone_weight(hx, 1680.0 - h, 1680.0 + h, 2540.0 - h, 2540.0 + h)
    want = want + (0.80 - want) * zone_weight(hx, 8440.0, 8680.0, 9310.0, 9470.0)
    if S.portrait ~= 1 then
        -- Widen the cavern framing so the rope and vault remain visible above
        -- the deeper view into each abyss.
        h = zone_weight(hx, CHASM_X0 - 480.0, CHASM_X0 - 80.0, CHASM_X1 + 100.0, CHASM_X1 + 480.0)
        want = want + (0.53 - want) * h
        h = zone_weight(hx, GAP_X0 - 480.0, GAP_X0 - 80.0, GAP_X1 + 100.0, GAP_X1 + 480.0)
        want = want + (0.74 - want) * h
    end
    return want
end

local function abyss_camera_offset(hx, hy)
    local rope_w = zone_weight(hx, CHASM_X0 - 480.0, CHASM_X0 - 80.0, CHASM_X1 + 100.0, CHASM_X1 + 480.0)
    local pit_w = zone_weight(hx, BOULDER_PIT_X0 - 400.0, BOULDER_PIT_X0 - 70.0,
                              BOULDER_PIT_X1 + 100.0, BOULDER_PIT_X1 + 480.0)
    local ferry_w = zone_weight(hx, GAP_X0 - 480.0, GAP_X0 - 80.0, GAP_X1 + 100.0, GAP_X1 + 480.0)
    -- Follow a hero climbing high up the rope without a sudden change.
    rope_w = rope_w * (0.25 + 0.75 * smoothstep(140.0, 330.0, hy))
    if S.portrait == 1 then
        return 95.0 * math.max(rope_w, pit_w, ferry_w)
    end
    return 176.0 * rope_w + 124.0 * pit_w + 151.0 * ferry_w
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

    camera_deadzone(0.0, 0.0)
    camera_smoothing(0.0)

    local hx = S.hd_torso ~= 0 and phys_smooth_x(S.hd_torso) or SPAWN_X
    local hy = S.hd_torso ~= 0 and phys_smooth_y(S.hd_torso) or SPAWN_Y
    -- Lookahead follows the movement direction through its own slow smoothing,
    -- so a turnaround (or crate push/pull facing flips) never snaps the target.
    local look_max = S.portrait == 1 and 34.0 or 72.0
    if S.cam_lookahead == nil then
        S.cam_lookahead = S.face * look_max
    end
    local vx = S.hd_torso ~= 0 and phys_vx(S.hd_torso) or 0.0
    local want_look = S.cam_lookahead
    if vx > 24.0 then
        want_look = look_max
    elseif vx < -24.0 then
        want_look = -look_max
    end
    if S.frame <= 2 then
        S.cam_lookahead = S.face * look_max
    else
        S.cam_lookahead = S.cam_lookahead + (want_look - S.cam_lookahead) * exp_k(2.0, dt)
    end
    local min_cx = S.vw * 0.5
    local max_cx = math.max(min_cx, WORLD_W - S.vw * 0.5)
    local target_cx = clamp(hx + S.cam_lookahead, min_cx, max_cx)

    -- Follow elevation softly across high step and sunken river basin.
    local ref_ground = GROUND_Y
    local step_w = zone_weight(hx, STEP_X0 - 40.0 - CAM_RAMP, STEP_X0 - 40.0,
                               STEP_X1 + 60.0, STEP_X1 + 60.0 + CAM_RAMP)
    step_w = step_w * (1.0 - smoothstep(370.0, 420.0, hy))
    ref_ground = ref_ground + (430.0 - GROUND_Y) * step_w
    local river_w = zone_weight(hx, WATER_X0 - 40.0 - CAM_RAMP, WATER_X0 - 40.0,
                                WATER_X1 + 80.0, WATER_X1 + 80.0 + CAM_RAMP)
    -- River framing only applies where the step framing does not.
    river_w = river_w * (1.0 - step_w)
    ref_ground = ref_ground + (545.0 - ref_ground) * river_w
    -- (the river window reaches WATER_X1 + 80 = 4940, past FAR_SHORE_X0 - 40)
    local shore_w = smoothstep(WATER_X1 + 80.0 - CAM_RAMP * 0.5, WATER_X1 + 80.0 + CAM_RAMP * 0.5, hx)
    shore_w = shore_w * (1.0 - step_w)
    ref_ground = ref_ground + (FAR_SHORE_Y + 20.0 - ref_ground) * shore_w
    local ground_frac = S.portrait == 1 and 0.78 or 0.86
    local target_cy = ref_ground - (ground_frac - 0.5) * S.vh
    -- Grand chamber: lift the framing so the high vault stays in view.
    if S.portrait == 0 then
        local chamber_w = zone_weight(hx, 1680.0 - CAM_RAMP * 0.5, 1680.0 + CAM_RAMP * 0.5,
                                      2540.0 - CAM_RAMP * 0.5, 2540.0 + CAM_RAMP * 0.5)
        target_cy = target_cy - 110.0 * chamber_w
        local ferry_w = zone_weight(hx, 8440.0, 8680.0, 9310.0, 9470.0)
        target_cy = target_cy - 45.0 * ferry_w
    end

    -- Ease downward on approaching every chasm to reveal a deep vertical drop.
    target_cy = target_cy + abyss_camera_offset(hx, hy)

    local snap = S.frame <= 2 or S.cam_snap == 1
    if snap then
        S.cam_x = target_cx
        S.cam_y = target_cy
    else
        local k = exp_k(6.5, dt)
        S.cam_x = S.cam_x + (target_cx - S.cam_x) * k
        S.cam_y = S.cam_y + (target_cy - S.cam_y) * k
    end
    -- Zone zoom: 1.0 in the start glade (keeps smoke framing), closer in the
    -- cavern, slightly wider on the boulder slope and the open river valley.
    -- Zone edges blend over CAM_RAMP so zoom never steps.
    local want_zoom = cam_target_zoom(hx)
    if snap then
        S.zoom = want_zoom
        S.cam_snap = 0
    else
        S.zoom = S.zoom + (want_zoom - S.zoom) * exp_k(2.4, dt)
    end
    camera_set_zoom(S.zoom)
    camera_set_bounds(-80.0, -900.0, WORLD_W + 160.0, 2100.0)
    camera_set_position(S.cam_x - S.vw * 0.5, S.cam_y - S.vh * 0.5)
end

-- ---------------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------------
-- Visible world rectangle. camera_x/y is the visible top-left only at zoom 1;
-- zoom scales around the view centre (camera position + viewport / 2).
local function view_rect()
    local z = camera_zoom()
    if z == nil or z <= 0.01 then
        z = 1.0
    end
    local vw = S.vw / z
    local vh = S.vh / z
    local left = camera_x() + S.vw * 0.5 - vw * 0.5
    local top = camera_y() + S.vh * 0.5 - vh * 0.5
    return left, top, vw, vh, z
end

-- Screen-locked HUD origin: maps logical screen (0,0) to world space at any zoom.
local function hud_origin()
    local left, top, _, _, z = view_rect()
    return left, top, z
end

-- Tiled parallax strip. factor: 0 = locked to screen, 1 = locked to world.
-- Keep the numeric parameter list short: FakeLua JIT_WASM specializes numeric
-- arguments combinatorially, so clip bounds live on S instead of extra params.
local function draw_parallax_strip(tex, factor, y, tile_w, tile_h, r, g, b, a, left, vw)
    if tex == 0 then
        return
    end
    local scroll = left * factor
    local x = left - ((left - scroll) % tile_w) - tile_w
    local end_x = left + vw + tile_w
    while x < end_x do
        sprite_draw_tinted(tex, x, y, tile_w, tile_h, r, g, b, a)
        x = x + tile_w
    end
end

-- Same tiling, clipped to [S.cave_clip0, S.cave_clip1] in world X.
local function draw_parallax_strip_clipped(tex, factor, y, tile_w, tile_h, r, g, b, a, left, vw)
    if tex == 0 then
        return
    end
    local x = left - ((left - left * factor) % tile_w) - tile_w
    local v0 = math.max(S.cave_clip0, left - 20.0)
    local v1 = math.min(S.cave_clip1, left + vw + 20.0)
    local tw, th = sprite_width(tex), sprite_height(tex)
    while x < v1 do
        local cx0 = math.max(x, v0)
        local cx1 = math.min(x + tile_w, v1)
        if cx1 > cx0 then
            sprite_draw_flip_tinted(tex, ((cx0 - x) / tile_w) * tw, 0.0, ((cx1 - cx0) / tile_w) * tw, th,
                                    cx0, y, cx1 - cx0, tile_h, 0.0, 0.0, r, g, b, a)
        end
        x = x + tile_w
    end
end

-- Continues a cavern parallax strip below y = 520 (where the art ends): the
-- bottom rows of the texture are repeated downward in short bands, each tinted
-- darker than the last, so the stone pillars descend into the chasm gloom.
local function draw_cave_depth_pillars(tex, factor, r, g, b, a, left, vw, deep_bot)
    if tex == 0 then
        return
    end
    local tw, th = sprite_width(tex), sprite_height(tex)
    local src_h = th * 0.10
    local scroll = left * factor
    local x0 = left - ((left - scroll) % 1024.0) - 1024.0
    local v0 = math.max(S.cave_clip0, left - 20.0)
    local v1 = math.min(S.cave_clip1, left + vw + 20.0)
    local band = 36.0
    local y = 518.0
    local i = 0
    while y < deep_bot do
        local fade = math.max(0.18, 1.0 - i * 0.075)
        local x = x0
        while x < v1 do
            local cx0 = math.max(x, v0)
            local cx1 = math.min(x + 1024.0, v1)
            if cx1 > cx0 then
                sprite_draw_flip_tinted(tex, ((cx0 - x) / 1024.0) * tw, th - src_h,
                                        ((cx1 - cx0) / 1024.0) * tw, src_h,
                                        cx0, y, cx1 - cx0, band + 1.0, 0.0, 0.0,
                                        r * fade, g * fade, b * fade, a)
            end
            x = x + 1024.0
        end
        y = y + band
        i = i + 1
    end
end

local function draw_first_cave_shell()
        sprite_draw_region(S.cave_tex, 0.0, 0.0, 1760.0, 1720.0, 1000.0, -1200.0, 1760.0, 1720.0)
        -- Mirror a low tunnel segment and reverse it back to keep the ceiling continuous.
        sprite_draw_corners(S.cave_tex, 1640.0, 0.0, 120.0, 1720.0,
            2880.0, -1200.0, 2760.0, -1200.0, 2760.0, 520.0, 2880.0, 520.0, 1.0, 1.0, 1.0, 1.0)
        sprite_draw_region(S.cave_tex, 1640.0, 0.0, 120.0, 1720.0, 2880.0, -1200.0, 120.5, 1720.0)
        sprite_draw_region(S.cave_tex, 1760.0, 0.0, 380.0, 1720.0, 3000.0, -1200.0, 380.0, 1720.0)
end

local function draw_ferry_cave_shell()
    local fc = CAV_SHAFTS.ferry
            for i = 1, #fc.slices do
                local q = fc.slices[i]
                -- Slight overlap prevents hairline seams between adjacent slices.
                local overlap = i < #fc.slices and 0.5 or 0.0
                for j = 1, #fc.rows do
                    local row = fc.rows[j]
                    local oy = j < #fc.rows and 0.5 or 0.0
                    if q[5] == 1 then
                        sprite_draw_corners(S.cave_tex, q[1], row[1], q[2], row[2],
                            q[3] + q[4] + overlap, row[3], q[3], row[3],
                            q[3], row[3] + row[4] + oy, q[3] + q[4] + overlap, row[3] + row[4] + oy,
                            1.0, 1.0, 1.0, 1.0)
                    else
                        sprite_draw_region(S.cave_tex, q[1], row[1], q[2], row[2],
                                           q[3], row[3], q[4] + overlap, row[4] + oy)
                    end
                end
            end
end

local function outdoor_scenery_visible(x)
    if x > 1138.0 and x < 3058.0 then return false end
    if x > CAV_SHAFTS.ferry.x0 and x < CAV_SHAFTS.ferry.x1 then return false end
    if x > CHASM_X0 and x < CHASM_X1 then return false end
    if x > BOULDER_PIT_X0 and x < BOULDER_PIT_X1 then return false end
    if x > GAP_X0 and x < GAP_X1 then return false end
    return true
end

local function draw_background()
    local left, top, vw, vh = view_rect()
    draw_set_layer(0)
    draw_set_z(0.0)

    -- Far background (parallax ~0.16): twilight sky, moon and seamless ridges.
    draw_quad(left - 40.0, top - 40.0, vw + 80.0, vh + 80.0, 0.045, 0.068, 0.125, 1.0)

    if S.bg_tex ~= 0 then
        local sky_top = math.min(top, GROUND_Y - 540.0)
        local bg_h = math.max(540.0, (GROUND_Y + 140.0) - sky_top)
        local bg_w = bg_h * (960.0 / 540.0)
        draw_parallax_strip(S.bg_tex, 0.16, sky_top, bg_w, bg_h, 0.94, 0.97, 1.0, 1.0, left, vw)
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

    -- Mid-far background (parallax ~0.42): misted hills with distant pines.
    -- The band is anchored well above the river so its pines stand on the far
    -- hillside, never in the water; the cave rock drawn next occludes it.
    draw_set_layer(1)
    if S.hills_tex ~= 0 then
        local hills_bottom = 548.0
        draw_parallax_strip(S.hills_tex, 0.42, hills_bottom - 360.0, 1024.0, 360.0,
                            0.86, 0.92, 1.0, 0.92, left, vw)
    end

    -- Midground scenery (world locked): pines and ruins only on dry land,
    -- kept clear of the cave mountain span and the river basin.
    if S.tree_tex ~= 0 then
        for i = 1, #FAR_TREES do
            local t = FAR_TREES[i]
            local tw = 160.0 * t.s
            local th = 320.0 * t.s
            if outdoor_scenery_visible(t.x) then
            sprite_draw_tinted(S.tree_tex, t.x - tw * 0.5, t.gy - th + 16.0,
                               tw, th, 0.46, 0.58, 0.74, 0.66)
            end
        end
    end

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
            if not outdoor_scenery_visible(t.x) then
                -- Keep outdoor forest scenery out of caves and chasms.
            elseif t.dark == 1 then
                sprite_draw_tinted(S.tree_tex, t.x - tw * 0.5, t.gy - th + 18.0,
                                   tw, th, 0.30, 0.38, 0.52, 0.96)
            else
                sprite_draw_tinted(S.tree_tex, t.x - tw * 0.5, t.gy - th + 18.0,
                                   tw, th, 0.76, 0.84, 0.95, 0.90)
            end
        end
    end

    -- Playable midground: Limbo / Hollow Knight multi-layer parallax cavern
    -- (0.25x far mist & volumetric light shafts -> 0.45x distant pillars ->
    --  0.70x mid-near rock columns -> 1.0x darkest near-black solid mountain shell).
    if S.cave_tex ~= 0 then
        if left + vw > 1118.0 and left < 3078.0 then
            draw_quad(1138.0, -138.0, 1920.0, 658.0, 0.115, 0.162, 0.238, 1.0)
            draw_quad(CHASM_X0 - 30.0, GROUND_Y - 30.0, CHASM_X1 - CHASM_X0 + 60.0,
                      math.max(1400.0, top + vh + 400.0), 0.115, 0.162, 0.238, 1.0)
            if S.glow_tex ~= 0 then
                local p25 = (left + vw * 0.5 - 2100.0) * 0.30
                sprite_draw_tinted(S.glow_tex, 1580.0 + p25, -90.0, 1040.0, 560.0, 0.29, 0.41, 0.58, 0.62)
                draw_set_blend(1)
                local gw, gh = sprite_width(S.glow_tex), sprite_height(S.glow_tex)
                for i = 1, #CAV_SHAFTS do
                    local sh = CAV_SHAFTS[i]
                    sprite_draw_rotated_tinted(S.glow_tex, 0.0, 0.0, gw, gh, sh.x + p25, -120.0,
                                               sh.w, 640.0, 0.22, sh.w * 0.5, 320.0, 0.56, 0.74, 0.94, sh.a)
                end
                draw_set_blend(0)
            end
            S.cave_clip0 = 1138.0
            S.cave_clip1 = 3058.0
            draw_parallax_strip_clipped(S.cave_bg_far_tex, 0.45, -138.0, 1024.0, 658.0, 0.95, 0.98, 1.0, 0.92, left, vw)
            if S.glow_tex ~= 0 then
                sprite_draw_tinted(S.glow_tex, 1580.0, 200.0, 1180.0, 310.0, 0.30, 0.43, 0.60, 0.18)
            end
            draw_parallax_strip_clipped(S.cave_bg_mid_tex, 0.70, -138.0, 1024.0, 658.0, 0.96, 0.98, 1.0, 0.96, left, vw)
            -- The cavern backdrop art ends at y = 520. Continue the misty
            -- interior and its parallax pillars down into the cliff chasm so
            -- the abyss shows depth instead of a seam or outdoor sky.
            local _, deep_top, _, deep_vh = view_rect()
            local deep_bot = math.max(GROUND_Y + 900.0, deep_top + deep_vh + 200.0)
            draw_quad(1138.0, 516.0, 1920.0, deep_bot - 516.0, 0.115, 0.162, 0.238, 1.0)
            draw_cave_depth_pillars(S.cave_bg_far_tex, 0.45, 0.95, 0.98, 1.0, 0.80, left, vw, deep_bot)
            draw_cave_depth_pillars(S.cave_bg_mid_tex, 0.70, 0.96, 0.98, 1.0, 0.86, left, vw, deep_bot)
        end


        -- Tall (portrait) viewports can look above the cave texture's top edge
        -- (world y = -1200). Continue the dark charcoal mountain rock upward so
        -- outdoor sky never peeks out above the mountain.
        local _, cave_top = view_rect()
        if cave_top < -1198.0 then
            draw_quad(1150.0, cave_top - 40.0, 1896.0, -1200.0 - (cave_top - 40.0) + 3.0,
                      0.038, 0.052, 0.082, 1.0)
        end
        -- Layer 1.0x: Darkest near-black solid mountain cross-section shell
        -- (cavern interior is transparent so the parallax layers above shine through).
        draw_first_cave_shell()
        -- Second cavern encloses the ferry gorge between the boulder slope
        -- and the open moonlit river valley.
        if left + vw > 7960.0 and left < 10050.0 then
            local fc = CAV_SHAFTS.ferry
            local f0, f1 = 8048.6, 9956.3
            local fw = f1 - f0
            local _, ftop, _, fvh = view_rect()
            local fbot = math.max(GROUND_Y + 900.0, ftop + fvh + 200.0)
            draw_quad(f0, -138.0, fw, fbot + 138.0, 0.115, 0.162, 0.238, 1.0)
            if S.glow_tex ~= 0 then
                sprite_draw_tinted(S.glow_tex, f0, -110.0, fw, 650.0, 0.29, 0.41, 0.58, 0.62)
                sprite_draw_tinted(S.glow_tex, f0, 480.0, fw, 420.0, 0.27, 0.38, 0.54, 0.28)
                draw_set_blend(1)
                local gw, gh = sprite_width(S.glow_tex), sprite_height(S.glow_tex)
                for i = 1, #fc.shafts do
                    local sh = fc.shafts[i]
                    local pulse = sh.a * (0.90 + 0.10 * math.sin(S.time * 0.6 + i))
                    sprite_draw_rotated_tinted(S.glow_tex, 0.0, 0.0, gw, gh, sh.x, -120.0,
                                               sh.w, 760.0, 0.22, sh.w * 0.5, 380.0, 0.56, 0.74, 0.94, pulse)
                end
                draw_set_blend(0)
            end
            S.cave_clip0 = f0
            S.cave_clip1 = f1
            draw_parallax_strip_clipped(S.cave_bg_far_tex, 0.45, -138.0, 1024.0, 658.0, 0.95, 0.98, 1.0, 0.92, left, vw)
            draw_cave_depth_pillars(S.cave_bg_far_tex, 0.45, 0.95, 0.98, 1.0, 0.80, left, vw, fbot)
            if S.glow_tex ~= 0 then
                sprite_draw_tinted(S.glow_tex, f0 + 40.0, 220.0, fw - 80.0, 430.0, 0.30, 0.43, 0.60, 0.18)
            end
            draw_parallax_strip_clipped(S.cave_bg_mid_tex, 0.70, -138.0, 1024.0, 658.0, 0.96, 0.98, 1.0, 0.96, left, vw)
            draw_cave_depth_pillars(S.cave_bg_mid_tex, 0.70, 0.96, 0.98, 1.0, 0.86, left, vw, fbot)

                draw_ferry_cave_shell()
            if ftop < -1198.0 then
                draw_quad(8053.2, ftop - 40.0, 1892.1, -1200.0 - (ftop - 40.0) + 3.0,
                          0.038, 0.052, 0.082, 1.0)
            end
        end

    end

    -- Drifting twilight mist bands near ground
    if S.glow_tex ~= 0 then
        local drift = (S.time * 14.0) % 420.0
        local first = math.floor((left - 520.0 + drift) / 420.0)
        local last = math.ceil((left + vw + drift) / 420.0)
        for i = first, last do
            local mx = i * 420.0 - drift
            sprite_draw_tinted(S.glow_tex, mx, GROUND_Y - 110.0, 520.0, 145.0,
                               0.58, 0.74, 0.90, 0.12)
        end
    end
end

local function draw_chasm_lip(edge_x, side, bot_edge)
    local top = (edge_x == GAP_X0 or edge_x == BOULDER_PIT_X0) and PLAT_TOP or ground_profile(edge_x - side * 2.0)
    local step = 6.0
    local y = top - 2.0
    local depth = 0.0
    while y < bot_edge + 20.0 do
        -- Jagged inner edge: rock juts into the chasm, narrowing with depth
        -- and breaking into irregular teeth.
        local jag = 9.0 * math.sin(depth * 0.071 + side * 1.3) + 5.0 * math.sin(depth * 0.173 + side * 0.4)
            + 3.0 * math.sin(depth * 0.41 + side)
        local inset = 6.0 + jag - math.min(depth, 160.0) * 0.025
        if depth < 14.0 then
            inset = inset + (14.0 - depth) * 0.9  -- rounded, overhanging lip
        end
        inset = math.max(-4.0, inset)
        local outer = edge_x + side * 70.0
        local inner = edge_x - side * inset
        local x = math.min(outer, inner)
        local w = math.abs(inner - outer)
        local shade = 1.0 - smoothstep(15.0, 285.0, depth)
        draw_quad(x, y, w, step + 1.0, 0.030 * shade + 0.006, 0.040 * shade + 0.008, 0.066 * shade + 0.012, 1.0)
        -- Faint moonlit rim on the broken edge facing the abyss.
        local rim = side < 0.0 and inner - 2.5 or inner
        draw_quad(rim, y, 2.5, step + 1.0, 0.20, 0.29, 0.42, 0.30 * shade)
        -- Inner rock face distinguishes the vertical wall from the flat ground.
        local face_w = 12.0 + 6.0 * (0.5 + 0.5 * math.sin(depth * 0.087 + side))
        local face_x = side < 0.0 and inner - face_w - 2.5 or inner + 2.5
        draw_quad(face_x, y, face_w, step + 1.0,
                  0.055 * shade + 0.004, 0.072 * shade + 0.006, 0.108 * shade + 0.011, 1.0)
        y = y + step
        depth = depth + step
    end
    -- Broken rocks on the lip top.
    if side < 0.0 then
        draw_quad(edge_x - 26.0, top - 6.0, 14.0, 7.0, 0.07, 0.09, 0.14, 1.0)
        draw_quad(edge_x - 9.0, top - 3.0, 11.0, 4.0, 0.10, 0.13, 0.19, 1.0)
    else
        draw_quad(edge_x + 12.0, top - 6.0, 15.0, 7.0, 0.07, 0.09, 0.14, 1.0)
        draw_quad(edge_x - 2.0, top - 3.0, 10.0, 4.0, 0.10, 0.13, 0.19, 1.0)
    end
end

-- Natural elevated ground, shared by the ladder terrace, boulder slope
-- and other landings. Collision geometry remains unchanged.
local function natural_surface_y(x)
    local y = S.ns_y
    if S.ns_kind == 1 then
        local dl = x - STEP_X0
        local fade = clamp(math.min(dl, SLOPE_X0 - x) / 45.0, 0.0, 1.0)
        y = STEP_Y + fade * (1.8 * math.sin(x * 0.018) + 1.2 * math.sin(x * 0.047 + 0.8))
        if dl < 18.0 then
            local t = 1.0 - clamp(dl / 18.0, 0.0, 1.0)
            y = y + 5.0 * t * t
        end
    elseif S.ns_kind == 2 then
        local fade = clamp(math.min(x - SLOPE_X0, SLOPE_X1 - x) / 45.0, 0.0, 1.0)
        y = slope_y(x) + fade * (1.4 * math.sin(x * 0.023) + math.sin(x * 0.061))
    end
    return y
end

local function draw_natural_surface()
    local left, top, vw, vh = view_rect()
    local bottom = math.max(S.ns_bottom, top + vh + 80.0)
    local gx = math.max(S.ns_x0, math.floor((left - 30.0) / 12.0) * 12.0)
    local ex = math.min(S.ns_x1, left + vw + 30.0)
    while gx < ex do
        local nx = math.min(gx + 12.0, ex)
        local y0 = natural_surface_y(gx)
        local y1 = natural_surface_y(nx)
        local gy = (y0 + y1) * 0.5
        if S.white_tex ~= 0 then
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                gx, y0, nx + 0.6, y1, nx + 0.6, bottom, gx, bottom,
                0.031, 0.043, 0.071, 1.0)
        else
            draw_quad(gx, gy, nx - gx + 0.6, bottom - gy, 0.031, 0.043, 0.071, 1.0)
        end
        if S.ground_tex ~= 0 then
            local u = gx % 512.0
            local uw = math.min(nx - gx, 512.0 - u)
            if S.white_tex ~= 0 then
                local yu = y0 + (y1 - y0) * uw / (nx - gx)
                sprite_draw_corners(S.ground_tex, u, 0.0, uw, 128.0,
                    gx, y0 - 8.0, gx + uw, yu - 8.0,
                    gx + uw, yu + 120.0, gx, y0 + 120.0,
                    1.0, 1.0, 1.0, 1.0)
                if uw < nx - gx then
                    local rest = nx - gx - uw
                    sprite_draw_corners(S.ground_tex, 0.0, 0.0, rest, 128.0,
                        gx + uw, yu - 8.0, nx, y1 - 8.0,
                        nx, y1 + 120.0, gx + uw, yu + 120.0,
                        1.0, 1.0, 1.0, 1.0)
                end
            else
                sprite_draw_region(S.ground_tex, u, 0.0, uw, 128.0, gx, gy - 8.0, uw, 128.0)
            end
            -- Blend the lower edge of the soil texture into the same dark earth.
            draw_quad(gx, math.max(y0, y1) + 112.0, nx - gx + 0.6, 9.0,
                      0.031, 0.043, 0.071, 0.65)
        end
        draw_line(gx, y0, nx, y1, 0.24, 0.35, 0.50, 0.22)

        local variation = math.sin(gx * 0.071) * math.sin(gx * 0.019 + 1.7)
        if variation > 0.62 then
            draw_quad(gx + 2.0, gy - 3.0, 9.0, 4.0, 0.10, 0.14, 0.20, 0.95)
            draw_quad(gx + 4.0, gy - 5.0, 5.0, 2.0, 0.10, 0.14, 0.20, 0.95)
        elseif variation < -0.55 and S.white_tex ~= 0 then
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                gx + 1.0, gy + 2.0, gx - 3.0, gy - 8.0,
                gx + 5.0, gy - 2.0, gx + 8.0, gy + 2.0,
                0.055, 0.085, 0.105, 1.0)
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                gx + 4.0, gy + 2.0, gx + 10.0, gy - 12.0,
                gx + 9.0, gy - 3.0, gx + 9.0, gy + 2.0,
                0.070, 0.110, 0.130, 1.0)
        end
        -- Scattered subsurface pebbles and broken soil strata.
        local pebble = math.sin(gx * 0.137 + 0.4)
        if pebble > 0.86 and S.white_tex ~= 0 then
            local py = gy + 24.0 + 48.0 * (0.5 + 0.5 * math.sin(gx * 0.043))
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                gx, py + 2.0, gx + 5.0, py - 2.0,
                gx + 15.0, py + 1.0, gx + 10.0, py + 5.0,
                0.060, 0.078, 0.112, 0.85)
        end
        gx = nx
    end
end

local function terrace_cliff_x(depth)
    local t = clamp(depth / (GROUND_Y - STEP_Y), 0.0, 1.0)
    local x = STEP_X0 + 2.0 + 4.0 * math.sin(depth * 0.075)
        + 2.5 * math.sin(depth * 0.173 + 1.2)
    if depth < 12.0 then
        x = x + (12.0 - depth) * 0.65
    end
    x = x - 22.0 * t * t * t
    if depth > GROUND_Y - STEP_Y then
        x = x - math.min(35.0, (depth - (GROUND_Y - STEP_Y)) * 0.65)
    end
    return x
end

local function draw_terrace_cliff()
    local left, top, vw, vh = view_rect()
    if left > STEP_X0 + 100.0 or left + vw < STEP_X0 - 100.0 then return end
    local bottom = math.max(S.ns_bottom, top + vh + 80.0)
    local depth = 0.0
    while STEP_Y + depth < bottom do
        local d1 = math.min(depth + 6.0, bottom - STEP_Y)
        local x0 = terrace_cliff_x(depth)
        local x1 = terrace_cliff_x(d1)
        local y0 = STEP_Y + depth
        local y1 = STEP_Y + d1
        if S.white_tex ~= 0 then
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                x0, y0, STEP_X0 + 36.0, y0,
                STEP_X0 + 36.0, y1 + 0.5, x1, y1 + 0.5,
                0.031, 0.043, 0.071, 1.0)
        else
            draw_quad(x0, y0, STEP_X0 + 36.0 - x0, d1 - depth + 0.5,
                      0.031, 0.043, 0.071, 1.0)
        end
        -- Soft moonlit edge fades into the lower ground.
        local fade = clamp((GROUND_Y - y0) / (GROUND_Y - STEP_Y), 0.0, 1.0)
        if fade > 0.0 then
            draw_line(x0, y0, x1, y1, 0.20, 0.29, 0.42, 0.30 * fade)
        end
        depth = d1
    end

    if S.white_tex ~= 0 then
        -- Irregular weathered rock facets, with no rectangular outline.
        for i = 1, 15 do
            local row = math.floor((i - 1) / 3)
            local col = (i - 1) % 3
            local rx = STEP_X0 + 25.0 + col * (58.0 + row * 9.0) + 17.0 * math.sin(i * 2.3)
            local ry = STEP_Y + 28.0 + row * 25.0 + 7.0 * math.sin(i * 1.7)
            local rw = 24.0 + 12.0 * (0.5 + 0.5 * math.sin(i * 3.1))
            local rh = 12.0 + 8.0 * (0.5 + 0.5 * math.cos(i * 1.9))
            local shade = 1.0 - row * 0.12
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                rx - rw * 0.5, ry, rx + rw * 0.15, ry - rh * 0.5,
                rx + rw * 0.5, ry + rh * 0.25, rx - rw * 0.2, ry + rh * 0.65,
                0.065 * shade, 0.085 * shade, 0.122 * shade, 0.72)
            draw_line(rx - rw * 0.5, ry, rx + rw * 0.15, ry - rh * 0.5,
                      0.12, 0.16, 0.22, 0.40 * (1.0 - row / 5.0))
        end
        -- Moss and hanging roots under the rounded upper lip.
        for i = 0, 8 do
            local rx = STEP_X0 + 8.0 + i * 19.0
            local ry = STEP_Y + 3.0
            local len = 10.0 + 12.0 * (0.5 + 0.5 * math.sin(i * 2.7 + 1.0))
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                rx - 5.0, ry, rx + 6.0, ry,
                rx + 2.0, ry + len * 0.55, rx - 1.0, ry + len,
                0.075, 0.120, 0.130, 0.85)
        end
        -- Earthy talus merges the foot of the cliff into the lower path.
        sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
            STEP_X0 - 8.0, GROUND_Y - 23.0, STEP_X0 + 30.0, GROUND_Y - 35.0,
            STEP_X0 + 85.0, GROUND_Y + 15.0, STEP_X0 - 55.0, GROUND_Y + 15.0,
            0.031, 0.043, 0.071, 1.0)
        sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
            STEP_X0 - 35.0, GROUND_Y + 1.0, STEP_X0 - 25.0, GROUND_Y - 7.0,
            STEP_X0 - 12.0, GROUND_Y - 4.0, STEP_X0 - 8.0, GROUND_Y + 2.0,
            0.085, 0.112, 0.155, 1.0)
    end
end

local function draw_elevated_terrain()
    S.ns_x0 = STEP_X0 + 10.0
    S.ns_x1 = SLOPE_X0
    S.ns_y = STEP_Y
    S.ns_kind = 1
    draw_natural_surface()
    draw_terrace_cliff()

    S.ns_x0 = SLOPE_X0
    S.ns_x1 = SLOPE_X1
    S.ns_y = SLOPE_Y0
    S.ns_kind = 2
    draw_natural_surface()
end

-- Every chasm descends through recessed rock into an opaque black void.
-- The gradient is fixed to world depth, so camera movement cannot shift it.
local function draw_abyss_backdrop(x0, x1, rim, bottom, opaque)
    local left, top, vw, vh = view_rect()
    if x1 < left - 20.0 or x0 > left + vw + 20.0 then return end
    bottom = math.max(bottom, top + vh + 120.0)
    x0 = x0 - 8.0
    x1 = x1 + 8.0
    local span = x1 - x0
    if opaque then
        draw_quad(x0, rim, span, bottom - rim, 0.055, 0.077, 0.119, 1.0)
        for i = 0, 11 do
            local fade = 1.0 - (i + 0.5) / 12.0
            draw_quad(x0, rim + i * 5.0, span, 5.0, 0.120, 0.165, 0.245, fade)
        end
    end

    -- Successive recessed rock buttresses recede into the darkness.
    if S.white_tex ~= 0 then
        for layer = 1, 2 do
            local width = math.min(span * 0.30, layer == 1 and 105.0 or 62.0)
            for side = -1, 1, 2 do
                local edge = side < 0 and x0 or x1
                local y = rim
                while y < bottom do
                    local d0 = y - rim
                    local ny = math.min(y + 12.0, bottom)
                    local d1 = ny - rim
                    local w0 = width * (0.70 + 0.18 * math.sin(d0 * 0.043 + side * 1.7 + layer)
                                      + 0.12 * math.sin(d0 * 0.119 + layer * 2.3 + side))
                    local w1 = width * (0.70 + 0.18 * math.sin(d1 * 0.043 + side * 1.7 + layer)
                                      + 0.12 * math.sin(d1 * 0.119 + layer * 2.3 + side))
                    local shade = layer == 1 and 0.055 or 0.030
                    local a = smoothstep(0.0, 35.0, d0) * 0.86
                    sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                        edge, y, edge - side * w0, y,
                        edge - side * w1, ny + 0.4, edge, ny + 0.4,
                        shade * 0.65, shade * 0.85, shade * 1.35, a)
                    y = ny
                end
            end
        end
    end

    local y = rim
    while y < math.min(bottom, rim + 285.0) do
        local h = math.min(6.0, rim + 285.0 - y, bottom - y)
        local alpha = smoothstep(0.0, 285.0, y - rim + h * 0.5)
        draw_quad(x0, y, span, h, 0.004, 0.006, 0.011, alpha)
        y = y + h
    end
    if bottom > y then
        draw_quad(x0, y, span, bottom - y, 0.004, 0.006, 0.011, 1.0)
    end

    -- Faint cool mist suspended in the upper part of the drop.
    for i = 0, 23 do
        local t = (i + 0.5) / 24.0
        local a = math.sin(t * math.pi)
        draw_quad(x0, rim + 28.0 + i * 5.0, span, 5.0,
                  0.20, 0.28, 0.40, 0.065 * a * a)
    end
end

local function draw_all_abyss_backdrops()
    local left, top, vw, vh = view_rect()
    local bottom = math.max(S.ns_bottom, top + vh + 120.0)
    draw_abyss_backdrop(CHASM_X0, CHASM_X1, GROUND_Y - 2.0, bottom, false)
    draw_abyss_backdrop(BOULDER_PIT_X0, BOULDER_PIT_X1, GROUND_Y - 2.0, bottom, true)
    draw_abyss_backdrop(GAP_X0, GAP_X1, GROUND_Y - 2.0, bottom, false)
end

local function draw_abyss_surroundings()
    local bot_edge = S.ns_bottom
    -- Let the surrounding earth sink into the same darkness below each rim.
    do
        local zones = CAV_SHAFTS.abyss_zones
        local vl, vt, vw, vh = view_rect()
        local bottom = math.max(bot_edge, vt + vh + 120.0)
        for zi = 1, #zones do
            local z = zones[zi]
            if z[2] + 220.0 >= vl and z[1] - 220.0 <= vl + vw then
                local y = GROUND_Y + 24.0
                while y < bottom do
                    local a = smoothstep(GROUND_Y + 24.0, GROUND_Y + 270.0, y)
                    local h = math.min(15.0, bottom - y)
                    for k = 0, 3 do
                        local fade = 1.0 - (k + 0.5) / 4.0
                        fade = fade * fade * (3.0 - 2.0 * fade)
                        draw_quad(z[1] - (k + 1) * 56.0, y, 56.0, h + 0.1,
                                  0.004, 0.006, 0.011, a * 0.82 * fade)
                        draw_quad(z[2] + k * 56.0, y, 56.0, h + 0.1,
                                  0.004, 0.006, 0.011, a * 0.82 * fade)
                    end
                    y = y + 15.0
                end
            end
        end
    end

end

local function draw_ground_and_shrines()
    local cy = camera_y()
    draw_set_layer(2)

    local _, view_top, _, view_h = view_rect()
    local bot_edge = math.max(GROUND_Y + 260.0, cy + S.vh + 80.0, view_top + view_h + 120.0)
    S.ns_bottom = bot_edge
    draw_all_abyss_backdrops()

    -- Draw every solid terrain block (start ground, terrace, high step, far shore).
    -- The sunken river basin (x 3020..3880) is rendered as an organic carved valley
    -- with sloped rocky banks & riverbed below, so skip boxy 90-degree bank/bed quads.
    for i = 1, #TERRAIN_RECTS do
        local r = TERRAIN_RECTS[i]
        if r.kind ~= "riverbed" and r.kind ~= "bank" then
            local rx0 = r.x0
            local rx1 = r.x1
            -- Trim the edges where the organic carved river basin takes over seamlessly.
            if rx0 == 9240.0 and rx1 == 10690.0 then
                rx1 = 10666.0
            elseif rx0 == 11330.0 and rx1 == 12440.0 then
                rx0 = 11346.0
            end
            local w = rx1 - rx0
            local h = bot_edge - r.top
            if w > 0.0 and r.kind == "ground" and r.top == GROUND_Y then
                local left = view_rect()
                local sx = math.max(rx0, left - 20.0)
                local ex = math.min(rx1, left + math.max(1400.0, S.vw / math.max(S.zoom, 0.01) + 20.0))
                local step = 14.0
                local gx = sx
                while gx < ex do
                    local gw = math.min(step + 1.0, ex - gx)
                    local gy = ground_profile(gx + gw * 0.5)
                    draw_quad(gx, gy, gw, bot_edge - gy, 0.031, 0.043, 0.071, 1.0)
                    if S.ground_tex ~= 0 then
                        local u = gx % 512.0
                        local uw = math.min(gw, 512.0 - u)
                        sprite_draw_region(S.ground_tex, u, 0.0, uw, 128.0, gx, gy - 8.0, uw, 128.0)
                    end
                    draw_quad(gx, gy, gw, 2.0, 0.24, 0.35, 0.50, 0.22)
                    local bump = math.sin(gx * 0.071) * math.sin(gx * 0.019 + 1.7)
                    if bump > 0.72 then
                        draw_quad(gx + 2.0, gy - 5.0, 9.0, 6.0, 0.10, 0.14, 0.20, 0.95)
                    elseif bump < -0.78 then
                        draw_quad(gx + 1.0, gy - 3.0, 12.0, 4.0, 0.16, 0.24, 0.28, 0.80)
                    end
                    gx = gx + step
                end
            elseif w > 0.0 then
                if r.kind == "step" then
                    S.ns_bottom = bot_edge
                    draw_elevated_terrain()
                else
                    S.ns_x0 = rx0
                    S.ns_x1 = rx1
                    S.ns_y = r.top
                    S.ns_kind = 0
                    S.ns_bottom = bot_edge
                    draw_natural_surface()
                end
            end
        end
    end

    -- Organic carved river valley (sloped earthen/rocky banks + submerged riverbed).
    if S.river_basin_tex ~= 0 then
        draw_quad(10580.0, 696.0, 860.0, math.max(40.0, bot_edge - 696.0), 0.036, 0.052, 0.088, 1.0)
        sprite_draw_tinted(S.river_basin_tex, 10580.0, 445.0, 860.0, 260.0, 1.0, 1.0, 1.0, 1.0)
    else
        draw_quad(10740.0, 585.0, 540.0, bot_edge - 585.0, 0.070, 0.092, 0.128, 1.0)
    end

    -- Quiet fern silhouettes along the forest corridors.
    if S.white_tex ~= 0 then
        local fern_left, _, fern_w = view_rect()
        for i = 1, #CAV_SHAFTS.ferns do
            local f = CAV_SHAFTS.ferns[i]
            if f.x > fern_left - 60.0 and f.x < fern_left + fern_w + 60.0 then
                for j = -2, 2 do
                    local tip_x = f.x + j * 13.0 * f.s
                    local tip_y = f.gy - (34.0 - math.abs(j) * 8.0) * f.s
                    sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                        f.x - 3.0, f.gy + 2.0, tip_x - 4.0, tip_y + 9.0,
                        tip_x, tip_y, tip_x + 4.0, tip_y + 10.0,
                        0.035, 0.058, 0.078, 1.0)
                end
            end
        end
    end

    draw_abyss_surroundings()

    -- Organic jagged charcoal cliff lips framing the cave chasm and ferry gorge.
    draw_chasm_lip(CHASM_X0, -1.0, bot_edge)
    draw_chasm_lip(CHASM_X1, 1.0, bot_edge)
    draw_chasm_lip(BOULDER_PIT_X0, -1.0, bot_edge)
    draw_chasm_lip(BOULDER_PIT_X1, 1.0, bot_edge)
    draw_chasm_lip(GAP_X0, -1.0, bot_edge)
    draw_chasm_lip(GAP_X1, 1.0, bot_edge)


    -- Roadside shrine lanterns along the path
    for i = 1, #SHRINE_LANTERNS do
        local sl = SHRINE_LANTERNS[i]
        draw_quad(sl.x - 2.5, sl.y, 5.0, sl.gy - sl.y + 2.0, 0.10, 0.13, 0.19, 1.0)
        draw_quad(sl.x - 10.0, sl.y - 2.0, 20.0, 4.0, 0.14, 0.18, 0.25, 1.0)
        local flicker = 0.88 + 0.12 * math.sin(S.time * 4.5 + i * 1.9)
        if S.glow_tex ~= 0 then
            draw_set_blend(1)
            if sl.dim == 1 then
                sprite_draw_tinted(S.glow_tex, sl.x - 36.0, sl.y - 30.0, 72.0, 72.0,
                                   0.65, 0.78, 0.95, 0.16 * flicker)
            else
                sprite_draw_tinted(S.glow_tex, sl.x - 56.0, sl.y - 46.0, 112.0, 112.0,
                                   1.0, 0.68, 0.26, 0.24 * flicker)
            end
            draw_set_blend(0)
        end
        if sl.dim == 1 then
            draw_quad(sl.x - 3.0, sl.y + 3.0, 6.0, 9.0, 0.43, 0.53, 0.65, 0.90)
        else
            draw_quad(sl.x - 4.0, sl.y + 2.0, 8.0, 11.0, 1.0, 0.82, 0.42, 0.95)
        end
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
    -- 100% opaque solid backing so the crate never bleeds background through.
    if S.white_tex ~= 0 then
        sprite_draw_rotated_tinted(S.white_tex, 0.0, 0.0, 1.0, 1.0,
                                   x - hx, y - hy, hx * 2.0, hy * 2.0,
                                   rot, hx, hy, 0.075, 0.095, 0.135, 1.0)
    end
    if S.brick_tex ~= 0 then
        sprite_draw_rotated_tinted(S.brick_tex, 0.0, 0.0,
                                   sprite_width(S.brick_tex), sprite_height(S.brick_tex),
                                   x - hx + 2.0, y - hy + 2.0, hx * 2.0 - 4.0, hy * 2.0 - 4.0,
                                   rot, hx - 2.0, hy - 2.0, r, g, b, 1.0)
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
            if kind == 2.0 or b == S.platform then
                -- Drawn with full detail by the mechanism renderer.
            elseif kind == 0.0 then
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
                if b == S.p_crate then
                    local cx = phys_smooth_x(b)
                    local cy = phys_smooth_y(b)
                    local lit = (S.crate_grabbed == 1 or near_crate())
                    -- 100% opaque dark charcoal-wood crate with planks, cross-brace and iron corners.
                    draw_quad(cx - hx, cy - hy, hx * 2.0, hy * 2.0, 0.085, 0.105, 0.145, 1.0)
                    local ph = (hy * 2.0 - 8.0) * 0.25
                    for pk = 0, 3 do
                        local py = cy - hy + 4.0 + pk * ph
                        local pv = (pk % 2 == 0) and 0.145 or 0.125
                        draw_quad(cx - hx + 4.0, py, hx * 2.0 - 8.0, ph - 1.5, pv, pv * 1.14, pv * 1.38, 1.0)
                    end
                    -- Diagonal wood cross-brace.
                    draw_line(cx - hx + 6.0, cy - hy + 6.0, cx + hx - 6.0, cy + hy - 6.0, 0.18, 0.22, 0.29, 1.0)
                    draw_line(cx - hx + 7.0, cy - hy + 5.0, cx + hx - 5.0, cy + hy - 7.0, 0.06, 0.08, 0.11, 1.0)
                    -- Dark iron frame & corner brackets.
                    draw_rect_outline(cx - hx, cy - hy, hx * 2.0, hy * 2.0,
                                      lit and 0.50 or 0.28, lit and 0.64 or 0.36, lit and 0.80 or 0.46, 1.0)
                    draw_rect_outline(cx - hx + 4.0, cy - hy + 4.0, hx * 2.0 - 8.0, hy * 2.0 - 8.0,
                                      0.05, 0.07, 0.10, 1.0)
                    local cs = 8.0
                    local br = lit and 0.38 or 0.22
                    local bg = lit and 0.48 or 0.29
                    local bb = lit and 0.62 or 0.38
                    draw_quad(cx - hx, cy - hy, cs, cs, br, bg, bb, 1.0)
                    draw_quad(cx + hx - cs, cy - hy, cs, cs, br, bg, bb, 1.0)
                    draw_quad(cx - hx, cy + hy - cs, cs, cs, br, bg, bb, 1.0)
                    draw_quad(cx + hx - cs, cy + hy - cs, cs, cs, br, bg, bb, 1.0)
                else
                    draw_box_body(b, hx, hy, shade * 0.82, shade * 0.94, shade * 1.12)
                end
            end
        end
    end
end

-- Atlas regions in duskward_walker.png (128x128 tiles) for real ragdoll limbs.
-- Each entry: {sx, sy, sw, sh, dw, dh, rot_off, ox, oy}
local RAG_TORSO = {0.0, 0.0, 128.0, 128.0, 44.0, 44.0, 0.0, 0.0, 0.0}
local RAG_CLOAK = {512.0, 0.0, 128.0, 128.0, 46.0, 46.0, 1.5708, -4.0, 4.0}
local RAG_HEAD  = {128.0, 0.0, 128.0, 128.0, 40.0, 40.0, 0.0, 0.0, -2.0}
local RAG_EYES  = {384.0, 0.0, 128.0, 128.0, 40.0, 40.0, 0.0, 0.0, -2.0}
local RAG_ARM   = {768.0, 0.0, 128.0, 128.0, 30.0, 30.0, 1.5708, 0.0, 0.0}
local RAG_LEG   = {0.0, 128.0, 128.0, 128.0, 34.0, 34.0, 1.5708, 0.0, 0.0}

local function draw_ragdoll_sprite(body, r)
    if body == 0 or S.walker_tex == 0 then
        return
    end
    local rot = phys_smooth_rot(body)
    local c = math.cos(rot)
    local s = math.sin(rot)
    local bx = phys_smooth_x(body) + r[8] * c - r[9] * s
    local by = phys_smooth_y(body) + r[8] * s + r[9] * c
    local dw = r[5]
    local dh = r[6]
    sprite_draw_rotated_tinted(S.walker_tex, r[1], r[2], r[3], r[4],
                               bx - dw * 0.5, by - dh * 0.5, dw, dh,
                               rot + r[7], dw * 0.5, dh * 0.5,
                               0.92, 0.94, 1.0, 1.0)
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
        -- onto the actual grabbed rope segment (not always the bottom tip).
        if S.grabbed == 1 then
            local cpos = S.rope_climb_pos
            if cpos < 0.0 then cpos = S.rope_grab_idx end
            if cpos < 0.0 then cpos = ent_count(TAG_ROPE) - 1.0 end
            local rx, ry, rope_tilt = rope_point_at(cpos, true)
            if rx ~= 0.0 or ry ~= 0.0 then
                lean_deg = rope_tilt
                local rad = lean_deg * 0.0174533
                local c = math.cos(rad)
                local s = math.sin(rad)
                -- Local grip point of the raised hands in the swing animation.
                local gx = S.face * 4.2 * (sx / 1.24)
                local gy = -102.0 * (sy / 1.24)
                draw_x = rx - (gx * c - gy * s)
                draw_y = ry - (gx * s + gy * c)
            end
        elseif in_water() and S.on_ground == 0 then
            -- Sink swimmer into the water so chest/legs are genuinely submerged
            -- below WATER_Y while only hooded head and upper back break the surface.
            draw_y = y + 48.0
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
        -- Real character sprite limbs from duskward_walker.png (zero rectangles).
        draw_ragdoll_sprite(S.hd_leg_l, RAG_LEG)
        draw_ragdoll_sprite(S.hd_arm_l, RAG_ARM)
        draw_ragdoll_sprite(S.hd_torso, RAG_CLOAK)
        draw_ragdoll_sprite(S.hd_torso, RAG_TORSO)
        draw_ragdoll_sprite(S.hd_leg_r, RAG_LEG)
        draw_ragdoll_sprite(S.hd_arm_r, RAG_ARM)
        draw_ragdoll_sprite(S.hd_head, RAG_HEAD)
        draw_ragdoll_sprite(S.hd_head, RAG_EYES)
    end
end

local function draw_water_surface(vis_x0, vis_x1)
    -- Continuous, smooth moonlit water surface (zero dashed bars)
    local t = S.time * 2.1
    local px = vis_x0 + 8.0
    local py = WATER_Y + math.sin(px * 0.024 + t) * 1.7
    local x = px + 14.0
    while x <= vis_x1 - 8.0 do
        local wy = WATER_Y + math.sin(x * 0.024 + t) * 1.7
        draw_line(px, py, x, wy, 0.62, 0.82, 0.96, 0.58)
        draw_line(px, py + 6.5, x, wy + 6.5, 0.06, 0.14, 0.24, 0.26)
        px = x
        py = wy
        x = x + 14.0
    end
end

local function draw_water_glints()
    if S.glow_tex == 0 then return end
    draw_set_blend(1)
    for i = 1, 5 do
        local gx = 10750.0 + ((i * 118.0 + S.time * (9.0 + i * 1.5)) % 480.0)
        local gw = 68.0 + (i % 3) * 26.0
        local ga = 0.13 + 0.07 * math.sin(S.time * 2.1 + i * 1.7)
        sprite_draw_tinted(S.glow_tex, gx - gw * 0.5, WATER_Y - 6.0, gw, 12.0, 0.72, 0.90, 1.0, ga)
    end
    for i = 1, 8 do
        local ux = 10770.0 + ((i * 97.0 + S.time * (5.5 + i)) % 450.0)
        local uy = WATER_Y + 24.0 + ((i * 31.0) % 68.0)
        sprite_draw_tinted(S.glow_tex, ux - 5.0, uy - 5.0, 10.0, 10.0, 0.58, 0.82, 0.96, 0.11)
    end
    local sa = 0.16 + 0.06 * math.sin(S.time * 2.0)
    sprite_draw_tinted(S.glow_tex, 10662.0, WATER_Y - 12.0, 56.0, 24.0, 0.62, 0.82, 0.96, sa)
    sprite_draw_tinted(S.glow_tex, 11286.0, WATER_Y - 12.0, 56.0, 24.0, 0.62, 0.82, 0.96, sa)
    draw_set_blend(0)
end

local function draw_water_and_atmosphere()
    draw_set_layer(4)
    local vis_x0 = 10664.0
    local vis_x1 = 11344.0
    local ww = vis_x1 - vis_x0
    local wh = (RIVER_BED_Y + 36.0) - WATER_Y
    if S.water_tex ~= 0 then
        sprite_draw_tinted(S.water_tex, vis_x0, WATER_Y, ww, wh,
                           0.86, 0.95, 1.0, 0.82)
    else
        draw_quad(vis_x0, WATER_Y, ww, wh, 0.10, 0.24, 0.36, 0.72)
    end
    draw_water_surface(vis_x0, vis_x1)
    draw_water_glints()
    if S.river_banks_fg_tex ~= 0 then
        sprite_draw_tinted(S.river_banks_fg_tex, 10580.0, 445.0, 860.0, 260.0, 1.0, 1.0, 1.0, 1.0)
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
    if hx < 1190.0 then return "TWILIGHT GLADE" end
    if hx < 3200.0 then return "CAVERN CHASM" end
    if hx < SLOPE_X0 then return "STONE TERRACE" end
    if hx < BOULDER_PIT_X1 then return "BOULDER SLOPE" end
    if hx < CAV_SHAFTS.ferry.x0 then return "MOONLIT FOREST" end
    if hx < CAV_SHAFTS.ferry.x1 then return "FERRY CAVERN" end
    if hx < WATER_X0 - 80.0 then return "RIVERBANK FOREST" end
    if hx < FAR_SHORE_X0 then return "SUNKEN RIVER" end
    return "VOID SHORE"
end

local function draw_centered_label(label, x, y, sc, r, g, b, a)
    local tw = text_width(label, sc)
    draw_text_shadow(label, x - tw * 0.5, y - sc * 11.0, sc, 1.5, 2.0, 0.02, 0.03, 0.06, 0.75, r, g, b, a)
end

-- HUD is authored in logical screen pixels. Under camera zoom the world-space
-- draw calls are scaled about the view centre, so map screen pixels back.

local function hud_begin()
    local z = camera_zoom()
    if z == nil or z <= 0.01 then
        z = 1.0
    end
    S.hud_inv = 1.0 / z
    S.hud_ox = camera_screen_to_world_x(0.0, 0.0)
    S.hud_oy = camera_screen_to_world_y(0.0, 0.0)
end

local function hud_x(sx)
    return S.hud_ox + sx * S.hud_inv
end

local function hud_y(sy)
    return S.hud_oy + sy * S.hud_inv
end

local function hud_s(v)
    return v * S.hud_inv
end

local function draw_joystick(cx, cy)
    local stick_cx, stick_cy, base_r = touch_pad_layout()
    local bx = hud_x(cx + stick_cx)
    local by = hud_y(cy + stick_cy)
    base_r = hud_s(base_r)
    local active = S.stick_active == 1
    local kx = bx + hud_s(S.knob_dx)
    local ky = by + hud_s(S.knob_dy)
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

-- Numeric button placement/colour lives on S so JIT_WASM does not emit the
-- 2^8 int/double specializations of an 8-number parameter list.
local function draw_round_button(label, active, lit)
    local cx, cy, bx, by, r = S.rb_cx, S.rb_cy, S.rb_bx, S.rb_by, S.rb_r
    local ar, ag, ab = S.rb_ar, S.rb_ag, S.rb_ab
    local x = hud_x(cx + bx)
    local y = hud_y(cy + by)
    r = hud_s(r)
    local u = ui_scale() * S.hud_inv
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
        S.rb_cx, S.rb_cy, S.rb_bx, S.rb_by, S.rb_r = cx, cy, rope_cx, rope_cy, rope_r
        S.rb_ar, S.rb_ag, S.rb_ab = 0.68, 0.86, 1.0
        draw_round_button("GRAB", grab_active, true)
    end
    S.rb_cx, S.rb_cy, S.rb_bx, S.rb_by, S.rb_r = cx, cy, jump_cx, jump_cy, jump_r
    S.rb_ar, S.rb_ag, S.rb_ab = 0.54, 0.84, 0.96
    draw_round_button("JUMP", S.t_jump == 1, false)
end

local function draw_hud()
    hud_begin()
    local cx = 0.0
    local cy = 0.0
    draw_set_layer(6)
    draw_set_z(0.0)

    local u = ui_scale()
    local hud_h = 48.0 * u
    local top = S.sat
    draw_quad(hud_x(cx), hud_y(cy), hud_s(S.vw), hud_s(top + hud_h), 0.055, 0.078, 0.125, 0.82)
    draw_quad(hud_x(cx), hud_y(cy + top + hud_h - 2.0), hud_s(S.vw), hud_s(2.0), 0.56, 0.76, 0.96, 0.70)

    local lx = S.sal + 14.0 * u
    draw_text("DUSKWARD", hud_x(cx + lx), hud_y(cy + top + 7.0 * u), hud_s(0.58 * u), 0.88, 0.94, 1.0, 1.0)
    draw_text(current_zone_name(), hud_x(cx + lx), hud_y(cy + top + 28.0 * u), hud_s(0.36 * u), 0.68, 0.82, 0.94, 0.90)

    if S.vw >= 640.0 and S.portrait == 0 then
        local st = S.alive == 1 and string.upper(S.cur_clip) or "SEVERED"
        local info = "JOINTS " .. phys_joint_count() .. "   ANIM " .. st
        if S.grabbed == 1 then
            info = info .. "   ROPE HELD"
        elseif S.crate_grabbed == 1 then
            info = info .. "   PULLING CRATE"
        end
        draw_text(info, hud_x(cx + lx + 170.0), hud_y(cy + top + 16.0), hud_s(0.40), 0.76, 0.86, 0.96, 0.86)
    end

    local hy, hh, sx, sw, rx, rw = hud_button_rects()
    draw_quad(hud_x(cx + sx), hud_y(cy + hy), hud_s(sw), hud_s(hh), 0.20, 0.14, 0.18, 0.88)
    draw_rect_outline(hud_x(cx + sx), hud_y(cy + hy), hud_s(sw), hud_s(hh), 0.76, 0.58, 0.70, 0.78)
    draw_text("SEVER", hud_x(cx + sx + 12.0 * u), hud_y(cy + hy + 7.0 * u), hud_s(0.38 * u), 0.94, 0.88, 0.92, 1.0)

    draw_quad(hud_x(cx + rx), hud_y(cy + hy), hud_s(rw), hud_s(hh), 0.12, 0.18, 0.28, 0.88)
    draw_rect_outline(hud_x(cx + rx), hud_y(cy + hy), hud_s(rw), hud_s(hh), 0.58, 0.78, 0.96, 0.78)
    draw_text("RESET", hud_x(cx + rx + 12.0 * u), hud_y(cy + hy + 7.0 * u), hud_s(0.38 * u), 0.88, 0.94, 1.0, 1.0)

    if S.show_touch == 0 and S.vw >= 640.0 then
        draw_text("A/D MOVE   SHIFT RUN   SPACE JUMP   J/E GRAB   X SEVER   R RESET",
                  hud_x(cx + S.sal + 14.0), hud_y(cy + S.vh - S.sab - 24.0), hud_s(0.36),
                  0.70, 0.80, 0.90, 0.72)
    end

    -- Contextual world-space prompt when near rope or crate.
    if S.alive == 1 and S.win_t <= 0.0 and S.grabbed == 0 and S.crate_grabbed == 0 then
        local prompt = nil
        if near_rope() then
            prompt = "J/E · GRAB ROPE"
        elseif near_crate() then
            prompt = "HOLD J/E · PULL"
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
        local bx = hud_x(cx + (S.vw - bw) * 0.5)
        local by = hud_y(cy + S.vh * 0.34)
        draw_quad(bx, by, hud_s(bw), hud_s(98.0), 0.05, 0.07, 0.12, 0.86)
        draw_rect_outline(bx, by, hud_s(bw), hud_s(98.0), 0.68, 0.78, 0.94, 0.85)
        draw_set_z(1.0)
        if S.death_reason == "cliff" or S.death_reason == "trap" or S.death_reason == "boulder" then
            draw_text("FALLEN", bx + hud_s(bw * 0.5 - 56.0), by + hud_s(16.0), hud_s(0.85), 0.90, 0.94, 1.0, 1.0)
            draw_text("Fallen - returning to the last checkpoint...",
                      bx + hud_s(44.0), by + hud_s(62.0), hud_s(0.38), 0.78, 0.86, 0.94, 0.92)
        else
            draw_text("SEVERED", bx + hud_s(bw * 0.5 - 64.0), by + hud_s(16.0), hud_s(0.85), 0.92, 0.94, 1.0, 1.0)
            draw_text("Tethered ragdoll active - press R or RESET",
                      bx + hud_s(24.0), by + hud_s(62.0), hud_s(0.38), 0.78, 0.86, 0.94, 0.92)
        end
        draw_set_z(0.0)
    elseif S.win_t > 0.0 then
        local bw = math.min(S.vw - 32.0, 420.0)
        local bx = hud_x(cx + (S.vw - bw) * 0.5)
        local by = hud_y(cy + S.vh * 0.32)
        draw_quad(bx, by, hud_s(bw), hud_s(88.0), 0.04, 0.06, 0.12, 0.86)
        draw_rect_outline(bx, by, hud_s(bw), hud_s(88.0), 0.68, 0.86, 1.0, 0.88)
        draw_set_z(1.0)
        draw_text("VOID REACHED", bx + hud_s(bw * 0.5 - 92.0), by + hud_s(14.0), hud_s(0.72), 0.86, 0.94, 1.0, 1.0)
        draw_text("Journey complete - restoring the glade...",
                  bx + hud_s(44.0), by + hud_s(56.0), hud_s(0.38), 0.74, 0.86, 0.98, 0.92)
        draw_set_z(0.0)
    end

    if S.show_touch == 1 then
        draw_mobile_controls(cx, cy)
    end
end


-- Foreground parallax (faster than the world, ~1.22x): dark silhouettes kept at
-- the top and bottom edges so they never hide gameplay. Drawn in front of the
-- hero and water, behind the HUD.
local FG_FACTOR = 1.22

local function fg_x(world_x, left)
    return world_x - left * (FG_FACTOR - 1.0)
end

local function draw_fg_grass()
    local excluded = CAV_SHAFTS.fg_excluded
    local gx, gy, gw, gh = S.fg_x, S.fg_y, S.fg_w, S.fg_h
    local flip = S.fg_flip
    local tw, th = sprite_width(S.fg_grass_tex), sprite_height(S.fg_grass_tex)
    local cursor = gx
    local finish = gx + gw
    while cursor < finish do
        local blocked = false
        for i = 1, #excluded do
            local e = excluded[i]
            if cursor >= e[1] and cursor < e[2] then
                cursor = e[2]
                blocked = true
            end
        end
        if not blocked then
            local segment_end = finish
            local near_edge = false
            for i = 1, #excluded do
                local e = excluded[i]
                if e[1] > cursor and e[1] < segment_end then
                    segment_end = e[1]
                end
                if (cursor >= e[2] and cursor < e[2] + 60.0)
                    or (cursor < e[1] and cursor >= e[1] - 60.0) then
                    near_edge = true
                end
            end
            local next_x = segment_end
            if near_edge then
                next_x = math.min(segment_end, cursor + 10.0)
            else
                for i = 1, #excluded do
                    local fade_start = excluded[i][1] - 60.0
                    if fade_start > cursor and fade_start < next_x then
                        next_x = fade_start
                    end
                end
            end
            local mid = (cursor + next_x) * 0.5
            local alpha = 1.0
            for i = 1, #excluded do
                local e = excluded[i]
                if mid < e[1] then
                    alpha = math.min(alpha, smoothstep(0.0, 60.0, e[1] - mid))
                else
                    alpha = math.min(alpha, smoothstep(0.0, 60.0, mid - e[2]))
                end
            end
            if alpha > 0.001 then
                local u0 = (cursor - gx) / gw
                local u1 = (next_x - gx) / gw
                if flip == 1.0 then
                    u0, u1 = 1.0 - u1, 1.0 - u0
                end
                sprite_draw_flip_tinted(S.fg_grass_tex, u0 * tw, 0.0, (u1 - u0) * tw, th,
                    cursor, gy, next_x - cursor, gh, flip, 0.0,
                    S.fg_r, S.fg_g, S.fg_b, S.fg_a * alpha)
            end
            cursor = next_x
        end
    end
end

local function draw_foreground()
    local left, top, vw, vh = view_rect()
    local right = left + vw
    local bottom = top + vh
    draw_set_layer(5)
    local cam_mid = left + vw * 0.5

    -- Bottom fringe: grass tufts on land, reeds near the river.
    if S.fg_grass_tex ~= 0 then
        local tile = 512.0
        local scroll = left * FG_FACTOR
        local x = left - ((left - scroll) % tile) - tile
        while x < right + tile do
            local world_at = x + left * (FG_FACTOR - 1.0)
            local river = world_at > 10660.0 and world_at < 11360.0
            local hgt = river and 92.0 or 70.0
            S.fg_x = x; S.fg_y = bottom - hgt + 6.0; S.fg_w = tile; S.fg_h = hgt
            S.fg_flip = 0.0
            S.fg_r = 0.55; S.fg_g = 0.66; S.fg_b = 0.82
            S.fg_a = river and 0.92 or 0.86
            draw_fg_grass()
            x = x + tile
        end
    end

    if S.fg_grass_tex ~= 0 and cam_mid > 3200.0 and cam_mid < SLOPE_X0 then
        local tile = 256.0
        local x = left - ((left * 0.22) % tile) - tile
        while x < right + tile do
            S.fg_x = x + 40.0; S.fg_y = bottom - 44.0; S.fg_w = 190.0; S.fg_h = 50.0
            S.fg_flip = 1.0
            S.fg_r = 0.30; S.fg_g = 0.38; S.fg_b = 0.50; S.fg_a = 0.80
            draw_fg_grass()
            x = x + tile
        end
    end

    -- Tunnel portal lips in front of the hero: walking through the mouth, the
    -- front cliff face passes over the character like a train entering a tunnel.
    if S.portal_tex ~= 0 then
        local pw = sprite_width(S.portal_tex)
        local ph = sprite_height(S.portal_tex)
        sprite_draw_tinted(S.portal_tex, 1000.0, 160.0, 280.0, 360.0, 1.0, 1.0, 1.0, 1.0)
        sprite_draw_flip_tinted(S.portal_tex, 0.0, 0.0, pw, ph, 2916.0, 160.0, 280.0, 360.0, 1.0, 0.0,
                                 1.0, 1.0, 1.0, 1.0)
        if right > 7960.0 and left < 10050.0 then
            -- Narrow foreground tunnel mouths; the widened vault stays clear
            -- above the ferry and the right-hand checkpoint remains visible.
            sprite_draw_tinted(S.portal_tex, 7980.0, 160.0, 180.0, 360.0, 1.0, 1.0, 1.0, 1.0)
            sprite_draw_flip_tinted(S.portal_tex, 0.0, 0.0, pw, ph, 9872.0, 160.0, 140.0, 360.0, 1.0, 0.0,
                                    1.0, 1.0, 1.0, 1.0)
        end
    end

    -- Top corners: hanging pine boughs outside the cave, cave rock ribs inside it.
    local in_cave = (cam_mid > 1160.0 and cam_mid < 3120.0)
        or (cam_mid > CAV_SHAFTS.ferry.x0 and cam_mid < CAV_SHAFTS.ferry.x1)
    if in_cave then
        if S.fg_rock_tex ~= 0 then
            local rw = sprite_width(S.fg_rock_tex)
            local rh = sprite_height(S.fg_rock_tex)
            local p12 = math.sin(left * 0.0045) * 18.0
            sprite_draw_tinted(S.fg_rock_tex, left - 22.0 + p12, top - 12.0, 148.0, vh + 24.0, 0.75, 0.82, 0.95, 0.90)
            sprite_draw_flip_tinted(S.fg_rock_tex, 0.0, 0.0, rw, rh, right - 126.0 + p12, top - 12.0, 148.0, vh + 24.0, 1.0, 0.0,
                                    0.75, 0.82, 0.95, 0.90)
        end
    elseif S.fg_bough_tex ~= 0 then
        local bw = sprite_width(S.fg_bough_tex)
        local bh = sprite_height(S.fg_bough_tex)
        local drift = (left * (FG_FACTOR - 1.0)) % 160.0
        sprite_draw_flip_tinted(S.fg_bough_tex, 0.0, 0.0, bw, bh, right - 330.0 + drift * 0.3, top - 16.0, 360.0, 220.0,
                                0.0, 0.0, 0.75, 0.84, 0.96, 0.90)
        sprite_draw_flip_tinted(S.fg_bough_tex, 0.0, 0.0, bw, bh, left - 30.0 - drift * 0.3, top - 16.0, 300.0, 190.0,
                                1.0, 0.0, 0.75, 0.84, 0.96, 0.86)
    end
end

-- Atmosphere: drifting dust motes and a subtle dark vignette.
local MOTES = 46

local function draw_atmosphere_overlay()
    local left, top, vw, vh = view_rect()
    draw_set_layer(5)
    if S.glow_tex ~= 0 then
        draw_set_blend(1)
        for i = 1, MOTES do
            local span_x = vw + 160.0
            local span_y = vh + 120.0
            local bx = (i * 137.3) % span_x
            local by = (i * 89.7) % span_y
            local depth = 0.6 + (i % 5) * 0.12
            local mx = left - 80.0 + ((bx - left * 0.08 * depth + S.time * (6.0 + i % 7)) % span_x)
            local my = top - 60.0 + ((by + math.sin(S.time * 0.7 + i) * 14.0 + S.time * 3.0) % span_y)
            local sz = 3.0 + (i % 4) * 1.6
            local al = 0.16 + 0.12 * math.sin(S.time * 1.3 + i * 0.7)
            sprite_draw_tinted(S.glow_tex, mx - sz * 2.0, my - sz * 2.0, sz * 4.0, sz * 4.0,
                               0.78, 0.88, 1.0, al)
        end
        draw_set_blend(0)
    end
    -- Vignette: soft dark bands along the screen edges (Limbo framing).
    if S.glow_tex ~= 0 then
        local band_x = vw * 0.16
        local band_y = vh * 0.18
        sprite_draw_tinted(S.glow_tex, left - band_x, top - vh * 0.2, band_x * 2.0, vh * 1.4, 0.0, 0.0, 0.0, 0.55)
        sprite_draw_tinted(S.glow_tex, left + vw - band_x, top - vh * 0.2, band_x * 2.0, vh * 1.4, 0.0, 0.0, 0.0, 0.55)
        sprite_draw_tinted(S.glow_tex, left - vw * 0.1, top - band_y, vw * 1.2, band_y * 2.0, 0.0, 0.0, 0.0, 0.45)
        sprite_draw_tinted(S.glow_tex, left - vw * 0.1, top + vh - band_y, vw * 1.2, band_y * 2.0, 0.0, 0.0, 0.0, 0.55)
    end
end

-- Drawing helpers for readable mechanisms. Shape data and transform live in
-- tables so JIT_WASM does not specialize on many numeric arguments.
local MD = {
    pal = {
        {0.020, 0.028, 0.048, 1.0},   -- 1 near-black outline
        {0.085, 0.110, 0.160, 1.0},   -- 2 dark charcoal (back structural)
        {0.165, 0.215, 0.285, 1.0},   -- 3 muted slate steel (back structural)
        {0.420, 0.515, 0.625, 1.0},   -- 4 restrained rim highlight (interactive)
        {0.255, 0.325, 0.415, 1.0},   -- 5 medium-dark steel (interactive fill)
        {0.125, 0.165, 0.225, 1.0},   -- 6 mid charcoal
        {0.210, 0.270, 0.350, 1.0},   -- 7 subtle facet
        {0.520, 0.620, 0.725, 1.0},   -- 8 soft glint (interactive tips only)
        {0.200, 0.275, 0.380, 0.26},  -- 9 translucent
    },
    open_jaw = {
        {1, 0.0, -4.0, 12.0, -9.0, 12.0, 1},
        {1, 12.0, -9.0, 24.0, -22.0, 11.0, 1},
        {1, 24.0, -22.0, 31.0, -37.0, 9.0, 1},
        {1, 0.0, -4.0, 12.0, -9.0, 7.0, 3},
        {1, 12.0, -9.0, 24.0, -22.0, 6.5, 3},
        {1, 24.0, -22.0, 31.0, -37.0, 5.0, 5},
        {4, 5.0, -7.0, 14.0, -11.0, 7.0, -23.0, 7.0, -23.0, 4},
        {4, 13.0, -12.0, 21.0, -19.0, 11.0, -30.0, 11.0, -30.0, 4},
        {4, 20.0, -19.0, 27.0, -28.0, 16.0, -38.0, 16.0, -38.0, 8},
        {4, 26.0, -28.0, 32.0, -37.0, 24.0, -45.0, 24.0, -45.0, 8},
        {1, 2.0, -1.0, 13.0, -5.5, 1.4, 5},
        {1, 13.0, -5.5, 26.0, -19.0, 1.5, 4},
        {1, 26.0, -19.0, 34.0, -37.0, 1.5, 4},
    },
    shut_jaw = {
        {1, 27.0, -4.0, 22.0, -18.0, 11.0, 1},
        {1, 22.0, -18.0, 3.0, -35.0, 10.0, 1},
        {1, 27.0, -4.0, 22.0, -18.0, 6.0, 3},
        {1, 22.0, -18.0, 3.0, -35.0, 5.5, 5},
        {4, 23.0, -10.0, 20.0, -20.0, 7.0, -16.0, 7.0, -16.0, 4},
        {4, 19.0, -21.0, 12.0, -28.0, 1.0, -25.0, 1.0, -25.0, 8},
        {1, 30.0, -5.0, 25.0, -20.0, 1.5, 4},
        {1, 25.0, -20.0, 4.0, -38.0, 1.5, 4},
    },
    flat_jaw = {
        {1, 0.0, -3.0, 16.0, -10.0, 8.0, 1},
        {1, 16.0, -10.0, 25.0, -3.0, 7.0, 1},
        {1, 25.0, -3.0, 36.0, -7.0, 6.0, 1},
        {1, 0.0, -3.0, 16.0, -10.0, 4.0, 5},
        {1, 16.0, -10.0, 25.0, -3.0, 3.5, 3},
        {1, 25.0, -3.0, 36.0, -7.0, 3.0, 5},
        {4, 8.0, -6.0, 14.0, -9.0, 12.0, -15.0, 12.0, -15.0, 5},
        {4, 27.0, -4.0, 33.0, -6.0, 32.0, -13.0, 32.0, -13.0, 5},
    },
    trap_base = {
        {1, -33.0, -2.0, 33.0, -2.0, 9.0, 1},
        {1, -31.0, -3.0, 31.0, -3.0, 5.0, 3},
        {1, -31.0, -5.0, 31.0, -5.0, 1.5, 5},
        {2, -25.0, -3.0, 2.0, 0.0, 0.0, 4},
        {2, 25.0, -3.0, 2.0, 0.0, 0.0, 4},
        {1, -8.0, -6.0, 8.0, -6.0, 7.0, 1},
        {1, -7.0, -7.0, 7.0, -7.0, 3.0, 4},
    },
    pulley = {
        {2, 0.0, 0.0, 17.0, 0.0, 0.0, 1},
        {2, 0.0, 0.0, 15.0, 0.0, 0.0, 4},
        {2, 0.0, 0.0, 12.0, 0.0, 0.0, 2},
        {1, -11.0, 0.0, 11.0, 0.0, 3.0, 5},
        {1, 0.0, -11.0, 0.0, 11.0, 3.0, 5},
        {3, 0.0, 0.0, 9.0, 0.0, 0.0, 3},
        {2, 0.0, 0.0, 4.5, 0.0, 0.0, 1},
        {2, 0.0, 0.0, 2.8, 0.0, 0.0, 8},
    },
    perch = {
        {4, -128.0, -82.0, -100.0, -400.0, 70.0, -400.0, 100.0, -88.0, 2},
        {4, -128.0, -82.0, 100.0, -88.0, 78.0, -66.0, -90.0, -48.0, 2},
        {4, -90.0, -48.0, -40.0, -52.0, -55.0, -30.0, -78.0, -34.0, 2},
        {4, -78.0, -34.0, -55.0, -30.0, -70.0, -8.0, -72.0, -9.0, 2},
        {4, 55.0, -62.0, 78.0, -66.0, 64.0, -40.0, 62.0, -41.0, 2},
        {4, -20.0, -54.0, -2.0, -55.0, -12.0, -39.0, -13.0, -39.0, 2},
        {1, -128.0, -82.0, -100.0, -400.0, 2.2, 3},
        {1, 70.0, -400.0, 100.0, -88.0, 2.0, 3},
        {1, -128.0, -82.0, -90.0, -48.0, 1.8, 3},
        {1, -90.0, -48.0, -78.0, -34.0, 1.8, 3},
        {1, -78.0, -34.0, -70.0, -8.0, 1.5, 3},
        {1, 100.0, -88.0, 78.0, -66.0, 1.8, 3},
        {1, -95.0, -80.0, -65.0, -72.0, 2.0, 3},
        {1, -65.0, -72.0, -48.0, -91.0, 2.0, 3},
        {1, 38.0, -101.0, 58.0, -87.0, 2.0, 3},
        {1, 58.0, -87.0, 55.0, -75.0, 2.0, 3},
    },
    rock = {
        {4, -27.0, -16.0, -7.0, -30.0, 5.0, -10.0, -16.0, 3.0, 6},
        {4, 5.0, -10.0, -7.0, -30.0, 25.0, -24.0, 32.0, 0.0, 3},
        {4, -16.0, 3.0, 5.0, -10.0, 17.0, 13.0, -4.0, 27.0, 2},
        {4, 17.0, 13.0, 32.0, 0.0, 25.0, 24.0, 8.0, 31.0, 6},
        {1, -33.0, -18.0, -20.0, -8.0, 3.0, 1},
        {1, -20.0, -8.0, -24.0, 5.0, 3.0, 1},
        {1, -24.0, 5.0, -9.0, 14.0, 2.6, 1},
        {1, -9.0, 14.0, -5.0, 32.0, 2.6, 1},
        {1, 10.0, -36.0, 5.0, -20.0, 3.0, 1},
        {1, 5.0, -20.0, 17.0, -10.0, 3.0, 1},
        {1, 17.0, -10.0, 13.0, 3.0, 2.6, 1},
        {1, 13.0, 3.0, 28.0, 12.0, 2.6, 1},
        {1, 28.0, 12.0, 35.0, 8.0, 2.0, 1},
        {1, 5.0, -18.0, -7.0, -12.0, 1.8, 1},
        {1, -19.0, -10.0, -32.0, -21.0, 1.3, 5},
        {1, 8.0, -21.0, 12.0, -35.0, 1.3, 5},
        {1, 18.0, -8.0, 16.0, 1.0, 1.2, 4},
        {1, -7.0, 13.0, -3.0, 29.0, 1.2, 5},
        {4, -12.0, -23.0, -3.0, -27.0, 0.0, -21.0, -9.0, -18.0, 5},
        {4, 22.0, 23.0, 29.0, 17.0, 28.0, 25.0, 21.0, 28.0, 5},
        {4, -32.0, 13.0, -25.0, 15.0, -22.0, 22.0, -29.0, 21.0, 3},
    },
}

-- Thick beam using the absolute coordinates stored in S.
local function md_beam()
    local dx = S.md_x1 - S.md_x0
    local dy = S.md_y1 - S.md_y0
    local len = math.sqrt(dx * dx + dy * dy)
    local col = MD.pal[S.md_k]
    if len > 0.01 then
        local nx = -dy / len * S.md_w * 0.5
        local ny = dx / len * S.md_w * 0.5
        if S.white_tex ~= 0 then
            sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                S.md_x0 + nx, S.md_y0 + ny, S.md_x1 + nx, S.md_y1 + ny,
                S.md_x1 - nx, S.md_y1 - ny, S.md_x0 - nx, S.md_y0 - ny,
                col[1], col[2], col[3], col[4])
        else
            draw_line(S.md_x0, S.md_y0, S.md_x1, S.md_y1, col[1], col[2], col[3], col[4])
        end
    end
end

-- Shapes: {1, x0, y0, x1, y1, width, colour} beam
--         {2, x, y, radius, 0, 0, colour} filled disc
--         {3, x, y, radius, 0, 0, colour} ring
--         {4, ...} quad: {4, x0,y0, x1,y1, x2,y2, x3,y3, colour}
local function md_draw()
    local shapes = S.md_shapes
    local c = S.md_c
    local s = S.md_s
    local f = S.md_flip
    local ox = S.md_ox
    local oy = S.md_oy
    for i = 1, #shapes do
        local q = shapes[i]
        local t = q[1]
        if t == 1 then
            local ax = q[2] * f
            local bx = q[4] * f
            S.md_x0 = ox + ax * c - q[3] * s
            S.md_y0 = oy + ax * s + q[3] * c
            S.md_x1 = ox + bx * c - q[5] * s
            S.md_y1 = oy + bx * s + q[5] * c
            S.md_w = q[6]
            S.md_k = q[7]
            md_beam()
        elseif t == 4 then
            local col = MD.pal[q[10]]
            if S.white_tex ~= 0 then
                local a0 = q[2] * f
                local a1 = q[4] * f
                local a2 = q[6] * f
                local a3 = q[8] * f
                sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                    ox + a0 * c - q[3] * s, oy + a0 * s + q[3] * c,
                    ox + a1 * c - q[5] * s, oy + a1 * s + q[5] * c,
                    ox + a2 * c - q[7] * s, oy + a2 * s + q[7] * c,
                    ox + a3 * c - q[9] * s, oy + a3 * s + q[9] * c,
                    col[1], col[2], col[3], col[4])
            end
        else
            local ax = q[2] * f
            local x = ox + ax * c - q[3] * s
            local y = oy + ax * s + q[3] * c
            local col = MD.pal[q[7]]
            local r = q[4]
            if t == 2 then
                draw_disc(x, y, r, col[1], col[2], col[3], col[4])
            else
                draw_circle_outline(x, y, r, 24, col[1], col[2], col[3], col[4])
            end
        end
    end
end

-- Chain between the absolute points stored in S; links alternate
-- between wide and thin to read as iron chain.
local function md_chain()
    local x0 = S.md_cx0
    local y0 = S.md_cy0
    local dx = S.md_cx1 - x0
    local dy = S.md_cy1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    if len > 0.5 then
        S.md_x0 = x0; S.md_y0 = y0; S.md_x1 = S.md_cx1; S.md_y1 = S.md_cy1
        S.md_w = 6.0; S.md_k = 1
        md_beam()
        S.md_w = 1.6; S.md_k = 5
        md_beam()
        local ux = dx / len
        local uy = dy / len
        local pos = (S.md_phase or 0.0) % 9.0
        if pos < 0.0 then pos = pos + 9.0 end
        local idx = 0
        while pos < len - 1.0 do
            local e = math.min(len, pos + 6.0)
            S.md_x0 = x0 + ux * pos
            S.md_y0 = y0 + uy * pos
            S.md_x1 = x0 + ux * e
            S.md_y1 = y0 + uy * e
            S.md_w = (idx % 2 == 0) and 3.8 or 2.2
            S.md_k = (idx % 2 == 0) and 3 or 6
            md_beam()
            pos = pos + 9.0
            idx = idx + 1
        end
    end
end

local function md_lamp()
    local x = S.md_ox
    local y = S.md_oy
    local on = S.md_on
    local col = MD.pal[3]
    draw_glow(x, y, on and 15.0 or 7.0, 0.30, 0.44, 0.58, on and 0.22 or 0.04)
    draw_disc(x, y, 8.0, 0.020, 0.028, 0.048, 1.0)
    draw_disc(x, y, 6.5, col[1], col[2], col[3], on and 0.82 or 0.55)
    if on then
        draw_disc(x, y, 4.5, 0.38, 0.50, 0.62, 1.0)
    else
        draw_disc(x, y, 4.5, 0.10, 0.14, 0.21, 1.0)
    end
end

local function origin_reset()
    S.md_c = 1.0
    S.md_s = 0.0
    S.md_flip = 1.0
end

local function draw_clear_mechanisms()
    origin_reset()
    S.md_phase = 0.0
    local on = S.plate_down == 1
    local gl = GATE_X
    local open = S.gate_open

    -- Keep mechanism backdrop dark so the switch and gate blend into twilight depth.
    draw_glow(PLATE_X, GROUND_Y - 26.0, 62.0, 0.20, 0.30, 0.42, 0.03)
    draw_glow(TRAP_X, GROUND_Y - 18.0, 44.0, 0.24, 0.34, 0.48, 0.045)

    -- Bear trap.
    for side = -1, 1, 2 do
        S.md_ox = TRAP_X
        S.md_oy = GROUND_Y
        S.md_flip = side * 1.0
        if S.trap_state == 0 then
            S.md_shapes = MD.open_jaw
        elseif S.trap_state == 1 then
            S.md_shapes = MD.shut_jaw
        else
            S.md_shapes = MD.flat_jaw
        end
        md_draw()
    end
    S.md_flip = 1.0
    S.md_ox = TRAP_X
    S.md_oy = GROUND_Y
    S.md_shapes = MD.trap_base
    md_draw()
    if S.trap_state == 0 then
        local pulse = 0.5 + 0.5 * math.sin(S.time * 3.4)
        draw_glow(TRAP_X - 25.0, GROUND_Y - 43.0, 4.5 + 3.0 * pulse,
                  0.48, 0.60, 0.74, 0.08 + 0.14 * pulse)
        draw_glow(TRAP_X + 25.0, GROUND_Y - 43.0, 4.5 + 3.0 * pulse,
                  0.48, 0.60, 0.74, 0.08 + 0.14 * pulse)
    end

    -- Pressure plate: recessed dark steel housing, springs and a low-key deck.
    local pl = PLATE_X - PLATE_HALF
    local plate_y = GROUND_Y - (on and 5.0 or 14.0)
    draw_quad(pl - 4.0, GROUND_Y - 4.0, PLATE_HALF * 2.0 + 8.0, 10.0, 0.022, 0.030, 0.052, 1.0)
    draw_quad(pl - 2.0, GROUND_Y - 2.0, PLATE_HALF * 2.0 + 4.0, 5.0, 0.09, 0.12, 0.17, 1.0)
    for k = -1, 1 do
        local sx = PLATE_X + k * 19.0
        if on then
            draw_line(sx - 5.0, GROUND_Y - 1.0, sx + 5.0, plate_y + 3.0, 0.20, 0.26, 0.34, 1.0)
        else
            local mid = (plate_y + 4.0 + GROUND_Y) * 0.5
            draw_line(sx - 4.0, plate_y + 4.0, sx + 4.0, plate_y + 6.5, 0.20, 0.26, 0.34, 1.0)
            draw_line(sx + 4.0, plate_y + 6.5, sx - 4.0, mid + 1.0, 0.20, 0.26, 0.34, 1.0)
            draw_line(sx - 4.0, mid + 1.0, sx + 4.0, GROUND_Y - 1.0, 0.20, 0.26, 0.34, 1.0)
        end
    end
    draw_quad(pl - 2.0, plate_y - 1.0, PLATE_HALF * 2.0 + 4.0, 8.0, 0.022, 0.030, 0.052, 1.0)
    draw_quad(pl, plate_y, PLATE_HALF * 2.0, 5.0, 0.14, 0.19, 0.25, 1.0)
    if on then
        draw_quad(pl, plate_y, PLATE_HALF * 2.0, 2.0, 0.34, 0.43, 0.54, 1.0)
    else
        draw_quad(pl, plate_y, PLATE_HALF * 2.0, 2.0, 0.26, 0.33, 0.42, 1.0)
    end
    draw_quad(pl, plate_y + 5.0, PLATE_HALF * 2.0, 1.5, 0.17, 0.23, 0.30, 1.0)
    for k = -2, 2 do
        draw_quad(PLATE_X + k * 11.0 - 1.0, plate_y + 3.0, 3.0, 1.5, 0.05, 0.07, 0.11, 1.0)
    end

    -- Linkage: plate -> indicator post -> riser beside the gate -> overhead
    -- pulley. The counterweight moves as the gate opens.
    local riser = gl - GATE_HALF - 13.0
    local top = GATE_TOP
    local wy = top - 31.0
    local cw = gl + GATE_HALF + 20.0
    S.md_phase = open * 60.0

    -- Continuous above-ground chain: indicator post -> overhead cable ->
    -- gate riser -> overhead pulley.
    local lx0 = pl - 9.0
    S.md_cx0 = lx0; S.md_cy0 = GROUND_Y - 58.0
    S.md_cx1 = lx0; S.md_cy1 = GROUND_Y - 132.0
    md_chain()
    S.md_cx0 = lx0; S.md_cy0 = GROUND_Y - 132.0
    S.md_cx1 = riser; S.md_cy1 = GROUND_Y - 190.0
    md_chain()
    S.md_cx0 = riser; S.md_cy0 = GROUND_Y - 190.0
    S.md_cx1 = riser; S.md_cy1 = wy
    md_chain()
    draw_disc(lx0, GROUND_Y - 132.0, 6.5, 0.022, 0.030, 0.052, 1.0)
    draw_circle_outline(lx0, GROUND_Y - 132.0, 6.0, 16, 0.22, 0.28, 0.37, 1.0)
    draw_disc(riser, GROUND_Y - 190.0, 6.5, 0.022, 0.030, 0.052, 1.0)
    draw_circle_outline(riser, GROUND_Y - 190.0, 6.0, 16, 0.22, 0.28, 0.37, 1.0)

    -- Plate indicator post on the left edge of the plate.
    local lx = pl - 9.0
    draw_quad(lx - 3.0, GROUND_Y - 43.0, 6.0, 44.0, 0.022, 0.030, 0.052, 1.0)
    draw_quad(lx - 1.0, GROUND_Y - 43.0, 2.0, 44.0, 0.14, 0.19, 0.26, 1.0)
    draw_line(lx, GROUND_Y - 2.0, pl, GROUND_Y - 2.0, 0.20, 0.26, 0.34, 1.0)
    S.md_ox = lx
    S.md_oy = GROUND_Y - 49.0
    S.md_on = on
    md_lamp()

    -- Gate frame, with a deep dark shadow recess behind the portcullis.
    draw_quad(gl - GATE_HALF - 9.0, top - 12.0, GATE_HALF * 2.0 + 18.0,
              GROUND_Y - top + 12.0, 0.020, 0.028, 0.048, 0.96)
    draw_quad(gl - GATE_HALF, top, GATE_HALF * 2.0, GROUND_Y - top,
              0.045, 0.065, 0.105, 0.60 + 0.25 * (1.0 - open))

    -- Stone gate, lowered into the floor when open.
    local gate_h = (GROUND_Y - top) * (1.0 - open)
    local gtop = GROUND_Y - gate_h
    if gate_h > 2.0 then
        -- Three vertical iron bars.
        for k = -1, 1 do
            local bx = gl + k * 8.0
            draw_quad(bx - 2.5, gtop, 5.0, gate_h, 0.12, 0.16, 0.23, 1.0)
            draw_quad(bx - 2.5, gtop, 1.5, gate_h, 0.23, 0.30, 0.39, 1.0)
        end
        for gy = gtop + 20.0, GROUND_Y - 6.0, 38.0 do
            draw_quad(gl - GATE_HALF - 1.0, gy, GATE_HALF * 2.0 + 2.0, 7.0, 0.10, 0.14, 0.20, 1.0)
            draw_quad(gl - GATE_HALF - 1.0, gy, GATE_HALF * 2.0 + 2.0, 1.5, 0.22, 0.29, 0.38, 1.0)
            draw_quad(gl - 1.2, gy + 2.5, 2.4, 2.4, 0.03, 0.04, 0.07, 1.0)
        end
        draw_quad(gl - GATE_HALF - 2.0, gtop, GATE_HALF * 2.0 + 4.0, math.min(8.0, gate_h),
                  0.14, 0.19, 0.26, 1.0)
        draw_quad(gl - GATE_HALF - 2.0, gtop, GATE_HALF * 2.0 + 4.0, 2.0, 0.26, 0.33, 0.42, 1.0)
        for k = 0, 2 do
            local sx = gl - GATE_HALF + k * 8.0
            if gate_h > 16.0 and S.white_tex ~= 0 then
                sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
                    sx, GROUND_Y - 12.0, sx + 7.0, GROUND_Y - 12.0,
                    sx + 3.5, GROUND_Y, sx + 3.5, GROUND_Y,
                    0.24, 0.31, 0.40, 1.0)
            end
        end
    end

    -- Sturdy dark side posts and lintel.
    for side = -1, 1, 2 do
        local fx = side < 0 and gl - GATE_HALF - 8.0 or gl + GATE_HALF + 2.0
        draw_quad(fx, top - 9.0, 6.0, GROUND_Y - top + 9.0, 0.10, 0.14, 0.20, 1.0)
        draw_quad(side < 0 and fx or fx + 4.5, top - 9.0, 1.5, GROUND_Y - top + 9.0,
                  0.22, 0.28, 0.37, 1.0)
        for fy = top + 18.0, GROUND_Y - 12.0, 46.0 do
            draw_quad(fx + 1.5, fy, 3.0, 3.0, 0.03, 0.05, 0.08, 1.0)
        end
    end
    draw_quad(riser - 8.0, top - 15.0, cw - riser + 18.0, 17.0, 0.020, 0.028, 0.048, 1.0)
    draw_quad(riser - 6.0, top - 13.0, cw - riser + 14.0, 13.0, 0.09, 0.13, 0.18, 1.0)
    draw_quad(riser - 6.0, top - 13.0, cw - riser + 14.0, 2.0, 0.20, 0.26, 0.35, 1.0)

    -- Overhead gantry and pulley.
    S.md_x0 = gl; S.md_y0 = top - 14.0; S.md_x1 = gl; S.md_y1 = wy
    S.md_w = 8.0; S.md_k = 2
    md_beam()
    S.md_cx0 = riser; S.md_cy0 = wy
    S.md_cx1 = gl; S.md_cy1 = wy - 14.0
    md_chain()
    S.md_cx0 = gl; S.md_cy0 = wy - 14.0
    S.md_cx1 = cw; S.md_cy1 = wy
    md_chain()

    local weight_y = top + 25.0 + open * 85.0
    S.md_cx0 = cw; S.md_cy0 = wy
    S.md_cx1 = cw; S.md_cy1 = weight_y
    md_chain()
    draw_quad(cw - 9.0, weight_y - 2.0, 18.0, 34.0, 0.020, 0.028, 0.048, 1.0)
    draw_quad(cw - 7.0, weight_y, 14.0, 30.0, 0.10, 0.14, 0.20, 1.0)
    draw_quad(cw - 7.0, weight_y, 14.0, 2.0, 0.20, 0.26, 0.35, 1.0)
    draw_quad(cw - 7.0, weight_y, 1.5, 30.0, 0.22, 0.28, 0.37, 1.0)
    draw_quad(cw - 7.0, weight_y + 14.0, 14.0, 2.0, 0.05, 0.07, 0.11, 1.0)

    local ang = open * 4.7124
    S.md_ox = gl; S.md_oy = wy
    S.md_c = math.cos(ang); S.md_s = math.sin(ang)
    S.md_shapes = MD.pulley
    md_draw()
    origin_reset()

    S.md_ox = gl
    S.md_oy = top - 6.5
    S.md_on = on
    md_lamp()
end

local function draw_clear_platform()
    if S.platform == 0 then return end
    origin_reset()
    local px = phys_smooth_x(S.platform)
    local py = phys_smooth_y(S.platform)
    local l = px - PLAT_HX
    local r = px + PLAT_HX
    local top = py - PLAT_HY
    local bottom = py + PLAT_HY

    -- A single dark stone slab; only a faint moonlit edge marks the standing surface.
    draw_quad(l + 4.0, bottom - 2.0, PLAT_HX * 2.0 - 8.0, 7.0, 0.005, 0.008, 0.015, 0.22)
    draw_quad(l + 8.0, bottom + 2.0, PLAT_HX * 2.0 - 16.0, 7.0, 0.005, 0.008, 0.015, 0.12)
    if S.white_tex ~= 0 then
        sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
            l, top, r, top, r - 9.0, bottom + 2.0, l + 9.0, bottom + 2.0,
            0.016, 0.022, 0.038, 1.0)
        sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
            l, top, r, top, r - 7.0, bottom - 3.0, l + 7.0, bottom - 3.0,
            0.034, 0.043, 0.050, 1.0)
        sprite_draw_corners(S.white_tex, 0.0, 0.0, 0.0, 0.0,
            l + 2.0, top + 2.0, r - 2.0, top + 2.0,
            r - 3.0, top + 5.0, l + 3.0, top + 5.0,
            0.042, 0.048, 0.050, 1.0)
    else
        draw_quad(l, top, PLAT_HX * 2.0, PLAT_HY * 2.0, 0.034, 0.043, 0.050, 1.0)
    end
    draw_quad(l + 1.0, top, PLAT_HX * 2.0 - 2.0, 2.0, 0.25, 0.31, 0.39, 0.72)
end

local function draw_clear_boulder()
    if S.boulder == 0 then return end
    origin_reset()
    local bx = phys_smooth_x(S.boulder)
    local by = phys_smooth_y(S.boulder)
    local home = slope_y(BOULDER_X) - 205.0

    S.md_ox = BOULDER_X
    S.md_oy = home
    S.md_shapes = MD.perch
    md_draw()

    -- Suspended sling, or a short broken rope after release.
    S.md_phase = 0.0
    if S.boulder_live == 0 then
        S.md_cx0 = BOULDER_X - 15.0; S.md_cy0 = home - 68.0
        S.md_cx1 = bx - 25.0; S.md_cy1 = by - 28.0
        md_chain()
        S.md_cx0 = BOULDER_X + 15.0; S.md_cy0 = home - 74.0
        S.md_cx1 = bx + 25.0; S.md_cy1 = by - 28.0
        md_chain()

        -- Ground marker showing where the boulder will land.
        local pulse = 0.45 + 0.20 * math.sin(S.time * 3.0)
        local gx = BOULDER_X
        local gy = slope_y(gx)
        draw_line(gx - 34.0, slope_y(gx - 34.0) - 2.0, gx + 34.0, slope_y(gx + 34.0) - 2.0,
                  0.76, 0.87, 0.98, pulse)
        for k = 0, 2 do
            local yy = home + BOULDER_R + 22.0 + k * 42.0
            draw_line(gx - 6.0, yy, gx, yy + 7.0, 0.66, 0.79, 0.92, pulse * 0.75)
            draw_line(gx + 6.0, yy, gx, yy + 7.0, 0.66, 0.79, 0.92, pulse * 0.75)
        end
        -- Trigger notch on the slope, just ahead of the drop point.
        local tx = SLOPE_TRIGGER_X
        draw_line(tx, slope_y(tx) - 1.0, tx, slope_y(tx) - 12.0, 0.76, 0.87, 0.98, 0.85)
        draw_disc(tx, slope_y(tx) - 13.0, 3.0, 0.76, 0.87, 0.98, 0.85)
    else
        S.md_cx0 = BOULDER_X; S.md_cy0 = home - 72.0
        S.md_cx1 = BOULDER_X + 4.0; S.md_cy1 = home - 43.0
        md_chain()
    end

    -- Dust puff and falling debris.
    if S.boulder_dust_t > 0.0 then
        local u = 1.0 - S.boulder_dust_t / 0.75
        local a = (1.0 - u) * 0.62
        for k = 0, 9 do
            local side = (k % 2 == 0) and -1.0 or 1.0
            local spread = 0.45 + (k % 5) * 0.18
            local dx = side * (18.0 + u * 105.0 * spread)
            local x = S.boulder_dust_x + dx
            local y = slope_y(x) - 5.0 - math.sin(u * math.pi) * (8.0 + (k % 3) * 9.0) - u * 10.0
            draw_disc(x, y, 5.0 + u * (12.0 + (k % 3) * 4.0), 0.53, 0.62, 0.74, a)
        end
    end
    if S.boulder_live == 1 and S.boulder_landed == 0 then
        for k = 0, 2 do
            local x = bx - 22.0 + k * 22.0
            draw_line(x, by - BOULDER_R - 10.0, x - 3.0, by - BOULDER_R - 35.0 - (k % 2) * 12.0,
                      0.70, 0.82, 0.95, 0.65)
        end
    elseif S.boulder_live == 1 then
        for k = 0, 3 do
            local t = (S.time * 2.8 + k * 0.27) % 1.0
            local x = bx - BOULDER_R * 0.7 - t * 65.0
            local y = slope_y(x) - 4.0 - t * (12.0 + k * 3.0)
            draw_disc(x, y, 4.0 + t * 10.0, 0.53, 0.62, 0.74, (1.0 - t) * 0.38)
        end
    end

    if S.boulder_live == 2 then
        return
    end
    -- Dark body with a cool halo, rotating facets and fixed moonlit rim.
    draw_glow(bx, by, BOULDER_R * 2.0, 0.48, 0.64, 0.88, 0.48)
    draw_disc(bx, by, BOULDER_R + 1.5, 0.015, 0.022, 0.040, 1.0)
    draw_disc(bx, by, BOULDER_R, 0.10, 0.13, 0.19, 1.0)
    draw_disc(bx - 5.0, by - 6.0, BOULDER_R - 9.0, 0.14, 0.18, 0.25, 1.0)
    local rot = phys_rot(S.boulder)
    S.md_ox = bx; S.md_oy = by
    S.md_c = math.cos(rot); S.md_s = math.sin(rot)
    S.md_shapes = MD.rock
    md_draw()
    origin_reset()
    -- Fixed moonlit rim: brightest along the upper-left edge.
    for i = 0, 23 do
        local a0 = i * 0.261799388
        local a1 = (i + 1) * 0.261799388
        local r = BOULDER_R - 1.0
        S.md_x0 = bx + math.cos(a0) * r
        S.md_y0 = by + math.sin(a0) * r
        S.md_x1 = bx + math.cos(a1) * r
        S.md_y1 = by + math.sin(a1) * r
        if i >= 11 and i <= 21 then
            S.md_w = 3.2
            S.md_k = (i >= 15 and i <= 20) and 8 or 4
        else
            S.md_w = 2.0
            S.md_k = 5
        end
        md_beam()
    end
end


local function draw_mechanisms()
    draw_set_layer(3)
    local bot_edge = GROUND_Y + 420.0

    -- The boulder slope is rendered with the unified natural ground on layer 2.

    -- Gap abyss is rendered openly in draw_ground_and_shrines (no opaque black block).

    draw_clear_mechanisms()

    -- Ladder against the high step: solid rails, rungs and wall mounts.
    draw_set_layer(3)
    draw_set_blend(0)
    local ry = LADDER_TOP + 18.0
    for bracket = 1, 2 do
        draw_quad(LADDER_X + 11.0, ry - 1.0, STEP_X0 - LADDER_X - 8.0, 9.0, 0.020, 0.028, 0.048, 1.0)
        draw_quad(LADDER_X + 12.0, ry, STEP_X0 - LADDER_X - 10.0, 7.0, 0.14, 0.17, 0.22, 1.0)
        draw_quad(LADDER_X + 12.0, ry, STEP_X0 - LADDER_X - 10.0, 1.2, 0.38, 0.46, 0.56, 0.90)
        draw_quad(STEP_X0 - 1.0, ry + 2.5, 2.0, 2.0, 0.38, 0.46, 0.56, 0.90)
        ry = LADDER_BOT - 26.0
    end

    ry = LADDER_TOP + 6.0
    while ry <= LADDER_BOT - 8.0 do
        draw_quad(LADDER_X - 8.0, ry - 1.0, 17.0, 5.5, 0.020, 0.028, 0.048, 1.0)
        draw_quad(LADDER_X - 7.5, ry, 15.5, 3.5, 0.14, 0.17, 0.22, 1.0)
        draw_quad(LADDER_X - 7.5, ry, 15.5, 1.3, 0.42, 0.50, 0.62, 0.92)
        ry = ry + 18.0
    end

    for rail = 1, 2 do
        ry = LADDER_X - 12.0
        if rail == 2 then ry = LADDER_X + 8.0 end
        draw_quad(ry - 1.0, LADDER_TOP - 11.0, 6.5, LADDER_BOT - LADDER_TOP + 14.0, 0.020, 0.028, 0.048, 1.0)
        draw_quad(ry, LADDER_TOP - 10.0, 4.5, LADDER_BOT - LADDER_TOP + 12.0, 0.14, 0.17, 0.22, 1.0)
        draw_quad(ry, LADDER_TOP - 10.0, 1.4, LADDER_BOT - LADDER_TOP + 12.0, 0.38, 0.46, 0.56, 0.90)
        draw_quad(ry, LADDER_TOP - 10.0, 4.5, 1.2, 0.38, 0.46, 0.56, 0.90)
    end

    -- Checkpoint lanterns.
    for i = 1, #CHECKPOINTS do
        local cp = CHECKPOINTS[i]
        local lit = S.checkpoint >= i
        draw_quad(cp.x - 3.0, cp.gy - 46.0, 6.0, 46.0, 0.12, 0.15, 0.20, 1.0)
        draw_quad(cp.x - 9.0, cp.gy - 58.0, 18.0, 14.0, 0.16, 0.20, 0.27, 1.0)
        local glow = lit and 0.85 or 0.28
        if S.glow_tex ~= 0 then
            draw_set_blend(1)
            sprite_draw_tinted(S.glow_tex, cp.x - 34.0, cp.gy - 84.0, 68.0, 68.0,
                               0.55, 0.86, 1.0, lit and 0.42 or 0.12)
            draw_set_blend(0)
        end
        draw_quad(cp.x - 4.0, cp.gy - 55.0, 8.0, 9.0, 0.55, 0.86, 1.0, glow)
    end

end

local function draw_all()
    draw_background()
    draw_ground_and_shrines()
    draw_set_layer(3)
    draw_black_hole()
    draw_rope()
    draw_mechanisms()
    draw_props()
    draw_set_layer(3)
    draw_clear_platform()
    draw_clear_boulder()
    draw_hero()
    draw_water_and_atmosphere()
    draw_foreground()
    draw_atmosphere_overlay()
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
    update_mechanisms(sdt)
    apply_water(sdt)
    if S.alive == 1 then
        local wet = in_water() and 1 or 0
        if wet == 1 and S.was_water == 0 then
            audio_play("launch", 0.4)
            S.splash_t = 0.45
            S.splash_x = phys_x(S.hd_torso)
        end
        S.was_water = wet
    end
    resolve_support()
    update_skeleton_state()
    update_camera(sdt)

    draw_all()
    return 0
end
