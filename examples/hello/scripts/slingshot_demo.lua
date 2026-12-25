-- SLINGSHOT SIEGE: an original fantasy siege physics demo built on fake2d's
-- rigid-body engine. Drag the wooden slingshot to launch Stone, Split, and
-- Bomb orbs at timber-stone-glass fortresses guarded by mischievous slimes.
--
-- Features:
--   * 3 progressive stages with timber, castle stone, and crystal glass blocks
--   * 3 orb types with mid-air abilities (Heavy Slam, Triple Split, Blast Wave)
--   * Engine-level Expand viewport + safe-area HUD + smart portrait/landscape
--     camera (intro pan, aim shift, flight follow, manual drag-to-pan)
--   * Touch-friendly slingshot grab, cancel zone, tap-in-flight ability
--
-- Controls:
--   Touch:   drag slingshot to aim, release to fire; tap in flight for ability;
--            drag background to pan camera; tap VIEW / RESET in HUD.
--   Desktop: left-drag slingshot, click/SPACE in flight for ability, R reset.
-- Headless:  set SLINGSHOT_TEST=1 (or ANGRY_TEST=1) for automated aimed shots.

local WORLD_W = 1440.0
local GROUND_Y = 472.0
local GRAVITY = 900.0

local SLING_X = 196.0
local SLING_Y = 382.0
local FORK_W = 86.0
local FORK_H = 129.0
local FORK_BACK_TIP_X = SLING_X - 18.0
local FORK_BACK_TIP_Y = SLING_Y - 12.0
local FORK_FRONT_TIP_X = SLING_X + 19.0
local FORK_FRONT_TIP_Y = SLING_Y - 9.0

local MAX_PULL = 96.0
local CANCEL_PULL = 16.0
local LAUNCH_SCALE = 10.8

local ORB_STONE = 1
local ORB_SPLIT = 2
local ORB_BOMB = 3

local MAT_GLASS = 1
local MAT_WOOD = 2
local MAT_STONE = 3

local ST_AIM = 0
local ST_FLY = 1
local ST_WIN = 2
local ST_LOSE = 3

local MAX_ORBS = 3
local MAX_SLIMES = 6
local MAX_BLOCKS = 20
local MAX_POPS = 14
local MAX_RINGS = 8

-- User ID encoding for physics contacts:
--   1..3   : active orbs
--   10..19 : slimes (10 + idx - 1)
--   30..59 : blocks (30 + idx - 1)
local UID_ORB_BASE = 1
local UID_SLIME_BASE = 10
local UID_BLOCK_BASE = 30

-- Stage definitions (constant tables; never mutated).
local STAGE_NAMES = {
    "TIMBER OUTPOST",
    "CRYSTAL BASTION",
    "IRON CITADEL"
}

local STAGE_ORBS = {
    {ORB_STONE, ORB_SPLIT, ORB_STONE, ORB_BOMB},
    {ORB_SPLIT, ORB_BOMB, ORB_STONE, ORB_BOMB},
    {ORB_STONE, ORB_SPLIT, ORB_BOMB, ORB_SPLIT, ORB_BOMB}
}

-- Slimes & blocks per stage returned from functions to stay well under FakeLua's register limit.
local function stage_slimes(st)
    if st == 1 then
        return {
            {x = 760.0, y = 454.0, r = 17.0, armor = 0},
            {x = 760.0, y = 352.0, r = 19.0, armor = 1},
            {x = 918.0, y = 454.0, r = 17.0, armor = 0}
        }
    end
    if st == 2 then
        return {
            {x = 796.0, y = 454.0, r = 17.0, armor = 0},
            {x = 890.0, y = 454.0, r = 17.0, armor = 0},
            {x = 843.0, y = 356.0, r = 19.0, armor = 1},
            {x = 986.0, y = 454.0, r = 17.0, armor = 0}
        }
    end
    return {
        {x = 752.0, y = 454.0, r = 17.0, armor = 0},
        {x = 858.0, y = 454.0, r = 17.0, armor = 0},
        {x = 964.0, y = 454.0, r = 17.0, armor = 0},
        {x = 805.0, y = 354.0, r = 19.0, armor = 1},
        {x = 911.0, y = 354.0, r = 19.0, armor = 1}
    }
end

local function stage_blocks_1()
    return {
        {x = 716.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 804.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 760.0, y = 380.0, hx = 56.0, hy = 8.0, mat = MAT_WOOD},
        {x = 724.0, y = 336.0, hx = 8.0, hy = 36.0, mat = MAT_WOOD},
        {x = 796.0, y = 336.0, hx = 8.0, hy = 36.0, mat = MAT_WOOD},
        {x = 760.0, y = 292.0, hx = 48.0, hy = 8.0, mat = MAT_GLASS},
        {x = 876.0, y = 434.0, hx = 8.0, hy = 38.0, mat = MAT_WOOD},
        {x = 960.0, y = 434.0, hx = 8.0, hy = 38.0, mat = MAT_WOOD},
        {x = 918.0, y = 388.0, hx = 54.0, hy = 8.0, mat = MAT_WOOD}
    }
end

local function stage_blocks_2()
    return {
        {x = 712.0, y = 432.0, hx = 7.0, hy = 40.0, mat = MAT_GLASS},
        {x = 712.0, y = 356.0, hx = 7.0, hy = 36.0, mat = MAT_GLASS},
        {x = 758.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 843.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_WOOD},
        {x = 928.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 800.0, y = 380.0, hx = 52.0, hy = 8.0, mat = MAT_WOOD},
        {x = 886.0, y = 380.0, hx = 52.0, hy = 8.0, mat = MAT_WOOD},
        {x = 800.0, y = 338.0, hx = 8.0, hy = 34.0, mat = MAT_WOOD},
        {x = 886.0, y = 338.0, hx = 8.0, hy = 34.0, mat = MAT_WOOD},
        {x = 843.0, y = 296.0, hx = 54.0, hy = 8.0, mat = MAT_GLASS},
        {x = 1020.0, y = 436.0, hx = 8.0, hy = 36.0, mat = MAT_WOOD},
        {x = 986.0, y = 392.0, hx = 46.0, hy = 8.0, mat = MAT_GLASS}
    }
end

local function stage_blocks_3()
    return {
        {x = 708.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 805.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 911.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 1008.0, y = 430.0, hx = 9.0, hy = 42.0, mat = MAT_STONE},
        {x = 756.0, y = 380.0, hx = 58.0, hy = 8.0, mat = MAT_WOOD},
        {x = 858.0, y = 380.0, hx = 56.0, hy = 8.0, mat = MAT_WOOD},
        {x = 960.0, y = 380.0, hx = 58.0, hy = 8.0, mat = MAT_WOOD},
        {x = 752.0, y = 338.0, hx = 8.0, hy = 34.0, mat = MAT_WOOD},
        {x = 858.0, y = 338.0, hx = 9.0, hy = 34.0, mat = MAT_STONE},
        {x = 964.0, y = 338.0, hx = 8.0, hy = 34.0, mat = MAT_WOOD},
        {x = 805.0, y = 296.0, hx = 60.0, hy = 8.0, mat = MAT_WOOD},
        {x = 911.0, y = 296.0, hx = 60.0, hy = 8.0, mat = MAT_WOOD},
        {x = 824.0, y = 262.0, hx = 7.0, hy = 26.0, mat = MAT_GLASS},
        {x = 892.0, y = 262.0, hx = 7.0, hy = 26.0, mat = MAT_GLASS},
        {x = 858.0, y = 228.0, hx = 44.0, hy = 8.0, mat = MAT_GLASS}
    }
end

local function stage_blocks(st)
    if st == 1 then return stage_blocks_1() end
    if st == 2 then return stage_blocks_2() end
    return stage_blocks_3()
end

local CLOUDS = {
    {x = 160.0, y = 84.0, s = 1.05, spd = 7.0},
    {x = 510.0, y = 62.0, s = 0.85, spd = 5.2},
    {x = 860.0, y = 104.0, s = 0.95, spd = 6.4},
    {x = 1220.0, y = 76.0, s = 0.90, spd = 4.8}
}

local S = new_global_obj("slingshot_demo", "state")

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function orb_name(kind)
    if kind == ORB_SPLIT then return "SPLIT" end
    if kind == ORB_BOMB then return "BOMB" end
    return "STONE"
end

local function orb_hint(kind, is_touch)
    local act = is_touch and "TAP" or "SPACE/CLICK"
    if kind == ORB_SPLIT then return "SPLIT ORB  ·  " .. act .. ": 3X CLUSTER" end
    if kind == ORB_BOMB then return "BLAST BOMB  ·  " .. act .. ": DETONATE" end
    return "RUNE STONE  ·  " .. act .. ": HEAVY SLAM"
end

local function orb_tex(kind)
    if kind == ORB_SPLIT then return S.tex_orb_split end
    if kind == ORB_BOMB then return S.tex_orb_bomb end
    return S.tex_orb_stone
end

local function orb_radius(kind)
    if kind == ORB_SPLIT then return 14.0 end
    if kind == ORB_BOMB then return 15.5 end
    return 15.0
end

local function orb_density(kind)
    if kind == ORB_SPLIT then return 1.65 end
    if kind == ORB_BOMB then return 2.15 end
    return 2.65
end

local function mat_hp(mat)
    if mat == MAT_GLASS then return 1 end
    if mat == MAT_WOOD then return 2 end
    return 3
end

local function mat_density(mat)
    if mat == MAT_GLASS then return 0.24 end
    if mat == MAT_WOOD then return 0.36 end
    return 0.62
end

local function mat_score(mat)
    if mat == MAT_GLASS then return 80 end
    if mat == MAT_WOOD then return 120 end
    return 180
end

local function mat_tex(mat)
    if mat == MAT_GLASS then return S.tex_glass end
    if mat == MAT_WOOD then return S.tex_wood end
    return S.tex_stone
end

local function reset_state()
    S.inited = false
    S.tex_circle = 0
    S.tex_orb_stone = 0
    S.tex_orb_split = 0
    S.tex_orb_bomb = 0
    S.tex_slime_green = 0
    S.tex_slime_knight = 0
    S.tex_slime_hurt = 0
    S.tex_wood = 0
    S.tex_stone = 0
    S.tex_glass = 0
    S.tex_crack = 0
    S.tex_fork_back = 0
    S.tex_fork_front = 0
    S.slime_rig = 0
    S.orb_rig = 0
    S.recoil_x = 0.0
    S.recoil_y = 0.0
    S.recoil_vx = 0.0
    S.recoil_vy = 0.0

    S.fx_slime = 0
    S.fx_wood = 0
    S.fx_stone = 0
    S.fx_glass = 0
    S.fx_fire = 0

    S.ground = 0
    S.stage = 1
    S.score = 0
    S.best = 0
    S.stage_score = 0
    S.bonus_awarded = 0
    S.stars = 0

    S.state = ST_AIM
    S.orb_idx = 1
    S.orbs_total = 4
    S.slimes_left = 0
    S.slime_count = 0
    S.block_count = 0

    S.aiming = 0
    S.panning = 0
    S.pan_last_sx = 0.0
    S.pan_x = 0.0
    S.view_fortress = 0
    S.intro_t = 0.0
    S.drag_x = SLING_X
    S.drag_y = SLING_Y
    S.drag_off_x = 0.0
    S.drag_off_y = 0.0
    S.ability_used = 0
    S.bomb_fuse = 0.0

    S.flight_t = 0.0
    S.calm_t = 0.0
    S.linger_t = 0.0
    S.hit_cd = 0.0
    S.time = 0.0
    S.frame = 0
    S.auto = 0
    S.auto_shots = 0

    S.vw = 960.0
    S.vh = 540.0
    S.portrait = 0
    S.sat = 0.0
    S.sab = 0.0
    S.sal = 0.0
    S.sar = 0.0
    S.hud_h = 56.0
    S.cam_tx = 590.0
    S.cam_ty = 270.0
    S.cam_snap_next = 1

    for i = 1, MAX_ORBS do
        S["oid" .. i] = 0
        S["okind" .. i] = ORB_STONE
        S["orad" .. i] = 15.0
        S["oskel" .. i] = 0
        S["ostate" .. i] = ""
    end
    for i = 1, 6 do
        S["qskel" .. i] = 0
    end
    for i = 1, MAX_SLIMES do
        S["sid" .. i] = 0
        S["shp" .. i] = 0
        S["smax" .. i] = 1
        S["srad" .. i] = 17.0
        S["sarm" .. i] = 0
        S["sflash" .. i] = 0.0
        S["sskel" .. i] = 0
        S["sstate" .. i] = ""
    end
    for i = 1, MAX_BLOCKS do
        S["bid" .. i] = 0
        S["bhp" .. i] = 0
        S["bmax" .. i] = 2
        S["bhx" .. i] = 10.0
        S["bhy" .. i] = 10.0
        S["bmat" .. i] = MAT_WOOD
        S["bflash" .. i] = 0.0
    end
    for i = 1, MAX_POPS do
        S["pon" .. i] = 0
        S["px" .. i] = 0.0
        S["py" .. i] = 0.0
        S["pt" .. i] = 0.0
        S["ptxt" .. i] = ""
        S["pr" .. i] = 1.0
        S["pg" .. i] = 1.0
        S["pb" .. i] = 1.0
    end
    for i = 1, MAX_RINGS do
        S["ron" .. i] = 0
        S["rx" .. i] = 0.0
        S["ry" .. i] = 0.0
        S["rt" .. i] = 0.0
        S["rmax" .. i] = 100.0
        S["rr" .. i] = 1.0
        S["rg" .. i] = 0.8
        S["rb" .. i] = 0.3
    end
end

local function sync_viewport()
    viewport_set_mode("expand")
    viewport_set_design_size(540.0, 540.0)
    local lw = viewport_logical_w()
    local lh = viewport_logical_h()
    if lw == nil or lw < 1.0 then lw = 960.0 end
    if lh == nil or lh < 1.0 then lh = 540.0 end
    S.vw = lw
    S.vh = lh
    if lh > lw then
        S.portrait = 1
    else
        S.portrait = 0
    end
    local sat = safe_area_top()
    local sab = safe_area_bottom()
    local sal = safe_area_left()
    local sar = safe_area_right()
    if sat == nil then sat = 0.0 end
    if sab == nil then sab = 0.0 end
    if sal == nil then sal = 0.0 end
    if sar == nil then sar = 0.0 end
    S.sat = sat
    S.sab = sab
    S.sal = sal
    S.sar = sar
    S.hud_h = S.portrait == 1 and 54.0 or 56.0
end

local function spawn_pop(x, y, text, r, g, b)
    for i = 1, MAX_POPS do
        if S["pon" .. i] == 0 then
            S["pon" .. i] = 1
            S["px" .. i] = x
            S["py" .. i] = y
            S["pt" .. i] = 0.0
            S["ptxt" .. i] = text
            S["pr" .. i] = r
            S["pg" .. i] = g
            S["pb" .. i] = b
            return
        end
    end
end

local function spawn_ring(x, y, max_r, r, g, b)
    for i = 1, MAX_RINGS do
        if S["ron" .. i] == 0 then
            S["ron" .. i] = 1
            S["rx" .. i] = x
            S["ry" .. i] = y
            S["rt" .. i] = 0.0
            S["rmax" .. i] = max_r
            S["rr" .. i] = r
            S["rg" .. i] = g
            S["rb" .. i] = b
            return
        end
    end
end

local function add_score(pts)
    S.score = S.score + pts
    S.stage_score = S.stage_score + pts
    if S.score > S.best then
        S.best = S.score
    end
end

local function init_assets()
    S.tex_circle = sprite_load("assets/art/slingshot_circle.png")
    S.tex_orb_stone = sprite_load("assets/art/slingshot_orb_stone.png")
    S.tex_orb_split = sprite_load("assets/art/slingshot_orb_split.png")
    S.tex_orb_bomb = sprite_load("assets/art/slingshot_orb_bomb.png")
    S.tex_slime_green = sprite_load("assets/art/slingshot_slime_green.png")
    S.tex_slime_knight = sprite_load("assets/art/slingshot_slime_knight.png")
    S.tex_slime_hurt = sprite_load("assets/art/slingshot_slime_hurt.png")
    S.tex_wood = sprite_load("assets/art/slingshot_wood.png")
    S.tex_stone = sprite_load("assets/art/slingshot_stone.png")
    S.tex_glass = sprite_load("assets/art/slingshot_glass.png")
    S.tex_crack = sprite_load("assets/art/slingshot_crack.png")
    S.tex_fork_back = sprite_load("assets/art/slingshot_fork_back.png")
    S.tex_fork_front = sprite_load("assets/art/slingshot_fork_front.png")
    S.slime_rig = skel_load("assets/skeleton/slingshot_slime.json")
    S.orb_rig = skel_load("assets/skeleton/slingshot_orb.json")

    local function mk_fx(life_a, life_b, sp_a, sp_b, grav, sz_a, sz_b, r, g, b)
        local fx = part_create()
        part_set_lifetime(fx, life_a, life_b)
        part_set_speed(fx, sp_a, sp_b)
        part_set_direction(fx, 0.0, 6.283)
        part_set_gravity(fx, 0.0, grav)
        part_set_drag(fx, 0.85)
        part_set_size(fx, sz_a, sz_b)
        part_set_spin(fx, 6.0)
        part_set_color(fx, r, g, b, 1.0, 0.0)
        return fx
    end

    S.fx_slime = mk_fx(0.35, 0.72, 45.0, 165.0, 320.0, 7.0, 1.5, 0.44, 0.94, 0.48)
    S.fx_wood = mk_fx(0.30, 0.65, 50.0, 170.0, 480.0, 6.5, 1.5, 0.78, 0.50, 0.25)
    S.fx_stone = mk_fx(0.32, 0.68, 40.0, 145.0, 520.0, 7.0, 2.0, 0.62, 0.66, 0.74)
    S.fx_glass = mk_fx(0.28, 0.58, 60.0, 195.0, 360.0, 5.5, 1.2, 0.62, 0.93, 1.00)
    S.fx_fire = mk_fx(0.25, 0.60, 80.0, 260.0, 120.0, 10.0, 2.0, 1.00, 0.52, 0.18)
end

local function orb_skin_name(kind)
    if kind == ORB_SPLIT then return "split" end
    if kind == ORB_BOMB then return "bomb" end
    return "stone"
end

local function setup_orb_skel(inst, kind, clip, phase)
    if inst == 0 then return end
    skel_skin(inst, orb_skin_name(kind))
    skel_slot_color(inst, "fx_slot", 1.0, 1.0, 1.0, kind == ORB_BOMB and 1.0 or 0.0)
    skel_play(inst, clip, 0.0)
    if phase > 0.0 then
        skel_set_time(inst, phase)
    end
end

local function clear_orbs()
    for i = 1, MAX_ORBS do
        local id = S["oid" .. i]
        if id ~= 0 then
            phys_destroy(id)
            S["oid" .. i] = 0
        end
        local sk = S["oskel" .. i]
        if sk ~= 0 then
            skel_destroy(sk)
            S["oskel" .. i] = 0
            S["ostate" .. i] = ""
        end
    end
end

local function spawn_ready_orb()
    clear_orbs()
    local queue = STAGE_ORBS[S.stage]
    if S.orb_idx > #queue then
        return
    end
    local kind = queue[S.orb_idx]
    local rad = orb_radius(kind)
    local id = phys_create_circle(SLING_X, SLING_Y, rad)
    phys_set_density(id, orb_density(kind))
    phys_set_friction(id, 0.45)
    phys_set_restitution(id, 0.26)
    phys_set_gravity_scale(id, 0.0)
    phys_set_user(id, UID_ORB_BASE)
    S.oid1 = id
    S.okind1 = kind
    S.orad1 = rad
    if S.orb_rig ~= 0 then
        local sk = skel_create(S.orb_rig)
        S.oskel1 = sk
        S.ostate1 = "idle"
        setup_orb_skel(sk, kind, "idle", 0.0)
    end
    S.drag_x = SLING_X
    S.drag_y = SLING_Y
    S.ability_used = 0
    S.bomb_fuse = 0.0
    S.state = ST_AIM
end

local function build_stage(stage_num)
    if stage_num < 1 then stage_num = 1 end
    if stage_num > #STAGE_NAMES then stage_num = 1 end
    S.stage = stage_num

    clear_orbs()
    for i = 1, MAX_SLIMES do
        local id = S["sid" .. i]
        if id ~= 0 then
            phys_destroy(id)
            S["sid" .. i] = 0
        end
        local sk = S["sskel" .. i]
        if sk ~= 0 then
            skel_destroy(sk)
            S["sskel" .. i] = 0
            S["sstate" .. i] = ""
        end
    end
    for i = 1, 6 do
        local qsk = S["qskel" .. i]
        if qsk ~= 0 then
            skel_destroy(qsk)
            S["qskel" .. i] = 0
        end
    end
    for i = 1, MAX_BLOCKS do
        local id = S["bid" .. i]
        if id ~= 0 then
            phys_destroy(id)
            S["bid" .. i] = 0
        end
    end

    if S.ground == 0 then
        S.ground = phys_create_box(WORLD_W * 0.5, GROUND_Y + 24.0, WORLD_W * 0.65, 24.0)
        phys_set_static(S.ground, true)
        phys_set_friction(S.ground, 0.82)
        phys_set_restitution(S.ground, 0.0)
    end

    local sdefs = stage_slimes(S.stage)
    S.slime_count = #sdefs
    S.slimes_left = #sdefs
    for i = 1, #sdefs do
        local d = sdefs[i]
        local id = phys_create_circle(d.x, d.y, d.r)
        phys_set_density(id, 0.48)
        phys_set_friction(id, 0.58)
        phys_set_restitution(id, 0.08)
        phys_set_user(id, UID_SLIME_BASE + i - 1)
        S["sid" .. i] = id
        S["srad" .. i] = d.r
        S["sarm" .. i] = d.armor
        S["smax" .. i] = d.armor == 1 and 2 or 1
        S["shp" .. i] = S["smax" .. i]
        S["sflash" .. i] = 0.0
        if S.slime_rig ~= 0 then
            local sk = skel_create(S.slime_rig)
            S["sskel" .. i] = sk
            skel_skin(sk, d.armor == 1 and "captain" or "green")
            skel_slot_visible(sk, "helmet_slot", d.armor == 1)
            skel_play(sk, "idle", 0.0)
            skel_set_time(sk, (i - 1) * 0.57)
            S["sstate" .. i] = "idle"
        end
    end

    local bdefs = stage_blocks(S.stage)
    S.block_count = #bdefs
    for i = 1, #bdefs do
        local d = bdefs[i]
        local id = phys_create_box(d.x, d.y, d.hx, d.hy)
        phys_set_density(id, mat_density(d.mat))
        phys_set_friction(id, 0.72)
        phys_set_restitution(id, 0.04)
        phys_set_user(id, UID_BLOCK_BASE + i - 1)
        S["bid" .. i] = id
        S["bhx" .. i] = d.hx
        S["bhy" .. i] = d.hy
        S["bmat" .. i] = d.mat
        S["bmax" .. i] = mat_hp(d.mat)
        S["bhp" .. i] = S["bmax" .. i]
        S["bflash" .. i] = 0.0
    end

    local queue = STAGE_ORBS[S.stage]
    S.orbs_total = #queue
    if S.orb_rig ~= 0 then
        for i = 1, #queue do
            local qsk = skel_create(S.orb_rig)
            S["qskel" .. i] = qsk
            setup_orb_skel(qsk, queue[i], "idle", (i - 1) * 0.42)
        end
    end
    S.orb_idx = 1
    S.stage_score = 0
    S.bonus_awarded = 0
    S.stars = 0
    S.aiming = 0
    S.panning = 0
    S.view_fortress = 0
    S.flight_t = 0.0
    S.calm_t = 0.0
    S.linger_t = 0.0
    S.hit_cd = 0.0
    S.auto_shots = 0

    for i = 1, MAX_POPS do S["pon" .. i] = 0 end
    for i = 1, MAX_RINGS do S["ron" .. i] = 0 end

    spawn_ready_orb()

    -- In portrait, briefly preview the fortress before gliding to the slingshot.
    if S.portrait == 1 and S.auto == 0 then
        S.intro_t = 0.85
        S.pan_x = 850.0
    else
        S.intro_t = 0.0
        S.pan_x = 300.0
    end
    S.cam_snap_next = 1
end

local function damage_slime(idx, dmg)
    local id = S["sid" .. idx]
    if id == 0 then return end
    local hp = S["shp" .. idx] - dmg
    S["shp" .. idx] = hp
    S["sflash" .. idx] = 0.14
    local x = phys_x(id)
    local y = phys_y(id)
    if hp <= 0 then
        phys_destroy(id)
        S["sid" .. idx] = 0
        local sk = S["sskel" .. idx]
        if sk ~= 0 then
            skel_destroy(sk)
            S["sskel" .. idx] = 0
        end
        S.slimes_left = S.slimes_left - 1
        local pts = S["sarm" .. idx] == 1 and 800 or 500
        add_score(pts)
        part_emit(S.fx_slime, 20, x, y)
        spawn_ring(x, y, 42.0, 0.45, 0.96, 0.52)
        spawn_pop(x, y - 14.0, "+" .. pts, 0.56, 1.0, 0.54)
        camera_shake(0.32)
        audio_play("coin", 0.90)
        log_number(900 + idx)
    else
        -- Helmet knocked off!
        local sk = S["sskel" .. idx]
        if sk ~= 0 then
            skel_slot_visible(sk, "helmet_slot", false)
            skel_play(sk, "hurt", 0.10)
            S["sstate" .. idx] = "hurt"
        end
        part_emit(S.fx_stone, 10, x, y - 12.0)
        spawn_pop(x, y - 18.0, "CRACK!", 1.0, 0.86, 0.35)
        camera_shake(0.18)
        audio_play("brick", 0.75)
    end
end

local function damage_block(idx, dmg)
    local id = S["bid" .. idx]
    if id == 0 then return end
    local hp = S["bhp" .. idx] - dmg
    S["bhp" .. idx] = hp
    S["bflash" .. idx] = 0.12
    local x = phys_x(id)
    local y = phys_y(id)
    local mat = S["bmat" .. idx]
    if hp <= 0 then
        phys_destroy(id)
        S["bid" .. idx] = 0
        local pts = mat_score(mat)
        add_score(pts)
        if mat == MAT_GLASS then
            part_emit(S.fx_glass, 16, x, y)
            spawn_pop(x, y - 10.0, "+" .. pts, 0.62, 0.94, 1.0)
        elseif mat == MAT_WOOD then
            part_emit(S.fx_wood, 14, x, y)
            spawn_pop(x, y - 10.0, "+" .. pts, 1.0, 0.82, 0.46)
        else
            part_emit(S.fx_stone, 16, x, y)
            spawn_pop(x, y - 10.0, "+" .. pts, 0.84, 0.88, 0.96)
        end
        if S.hit_cd <= 0.0 then
            audio_play("brick", 0.68)
            camera_shake(0.18)
            S.hit_cd = 0.06
        end
    else
        if S.hit_cd <= 0.0 then
            audio_play("brick", 0.48)
            camera_shake(0.10)
            S.hit_cd = 0.07
        end
    end
end

local function detonate_bomb(orb_slot)
    local id = S["oid" .. orb_slot]
    if id == 0 then return end
    local bx = phys_x(id)
    local by = phys_y(id)
    S.ability_used = 1
    S.bomb_fuse = 0.0

    local BLAST_R = 148.0
    part_emit(S.fx_fire, 34, bx, by)
    part_emit(S.fx_stone, 16, bx, by)
    spawn_ring(bx, by, BLAST_R, 1.0, 0.56, 0.18)
    spawn_ring(bx, by, BLAST_R * 0.62, 1.0, 0.92, 0.45)
    spawn_pop(bx, by - 22.0, "BOOM!", 1.0, 0.64, 0.22)
    camera_shake(0.65)
    audio_play("brick", 1.0)

    -- Apply outward blast impulse & damage to nearby blocks
    for i = 1, S.block_count do
        local bid = S["bid" .. i]
        if bid ~= 0 then
            local dx = phys_x(bid) - bx
            local dy = phys_y(bid) - by
            local dist = math.sqrt(dx * dx + dy * dy)
            if dist < BLAST_R then
                local falloff = 1.0 - (dist / BLAST_R)
                local nx = dist > 1.0 and (dx / dist) or 0.0
                local ny = dist > 1.0 and (dy / dist) or -1.0
                phys_wake(bid)
                phys_apply_impulse(bid, nx * 240.0 * falloff, (ny * 220.0 - 90.0) * falloff)
                if dist < BLAST_R * 0.68 then
                    damage_block(i, 3)
                else
                    damage_block(i, 1)
                end
            end
        end
    end

    -- Apply blast to nearby slimes
    for i = 1, S.slime_count do
        local sid = S["sid" .. i]
        if sid ~= 0 then
            local dx = phys_x(sid) - bx
            local dy = phys_y(sid) - by
            local dist = math.sqrt(dx * dx + dy * dy)
            if dist < BLAST_R then
                damage_slime(i, 2)
            end
        end
    end

    phys_destroy(id)
    S["oid" .. orb_slot] = 0
end

local function trigger_orb_ability()
    if S.state ~= ST_FLY or S.ability_used == 1 then
        return
    end
    local id = S.oid1
    if id == 0 then return end
    local kind = S.okind1
    local x = phys_x(id)
    local y = phys_y(id)
    local vx = phys_vx(id)
    local vy = phys_vy(id)
    S.ability_used = 1

    if kind == ORB_SPLIT then
        local spd = math.sqrt(vx * vx + vy * vy)
        if spd < 120.0 then spd = 320.0 end
        local base_ang = math.atan2(vy, vx)
        local offsets = {-0.24, 0.24}
        for k = 1, 2 do
            local slot = k + 1
            local ang = base_ang + offsets[k]
            local rad = 11.5
            local cid = phys_create_circle(x, y + (k == 1 and -14.0 or 14.0), rad)
            phys_set_density(cid, 1.55)
            phys_set_friction(cid, 0.40)
            phys_set_restitution(cid, 0.28)
            phys_set_gravity_scale(cid, 1.0)
            phys_set_vel(cid, math.cos(ang) * spd * 1.06, math.sin(ang) * spd * 1.06)
            phys_set_ang_vel(cid, -vx * 0.02)
            phys_set_user(cid, UID_ORB_BASE + slot - 1)
            S["oid" .. slot] = cid
            S["okind" .. slot] = ORB_SPLIT
            S["orad" .. slot] = rad
            if S.orb_rig ~= 0 then
                local csk = skel_create(S.orb_rig)
                S["oskel" .. slot] = csk
                S["ostate" .. slot] = "fly"
                setup_orb_skel(csk, ORB_SPLIT, "fly", k * 0.1)
            end
        end
        part_emit(S.fx_glass, 18, x, y)
        spawn_ring(x, y, 56.0, 0.36, 0.94, 0.98)
        spawn_pop(x, y - 18.0, "3X SPLIT!", 0.45, 0.98, 1.0)
        audio_play("launch", 0.90)
        camera_shake(0.16)
    elseif kind == ORB_BOMB then
        detonate_bomb(1)
    else
        -- Heavy Rune Stone slam boost
        phys_set_vel(id, vx * 1.18 + 60.0, vy + 240.0)
        part_emit(S.fx_stone, 14, x, y)
        spawn_ring(x, y, 48.0, 0.48, 0.88, 1.0)
        spawn_pop(x, y - 18.0, "SLAM!", 0.62, 0.92, 1.0)
        audio_play("launch", 0.85)
        camera_shake(0.20)
    end
end

local function launch_orb(vx, vy)
    local id = S.oid1
    if id == 0 then return end
    S.aiming = 0
    S.state = ST_FLY
    S.flight_t = 0.0
    S.calm_t = 0.0
    S.linger_t = 0.0
    S.ability_used = 0
    S.bomb_fuse = 0.0
    S.view_fortress = 0
    S.recoil_x = S.drag_x - SLING_X
    S.recoil_y = S.drag_y - SLING_Y
    S.recoil_vx = 0.0
    S.recoil_vy = 0.0
    if S.oskel1 ~= 0 then
        skel_play(S.oskel1, "fly", 0.08)
        S.ostate1 = "fly"
    end
    phys_set_pos(id, S.drag_x, S.drag_y)
    phys_set_gravity_scale(id, 1.0)
    phys_set_vel(id, vx, vy)
    phys_set_ang_vel(id, -vx * 0.014)
    audio_play("launch", 0.80)
    log_number(880 + S.orb_idx)
end

local function finish_flight()
    if S.slimes_left <= 0 then
        S.state = ST_WIN
        local remaining = S.orbs_total - S.orb_idx
        if remaining < 0 then remaining = 0 end
        local bonus = remaining * 1000
        S.bonus_awarded = bonus
        add_score(bonus)
        if remaining >= 2 then
            S.stars = 3
        elseif remaining == 1 then
            S.stars = 2
        else
            S.stars = 1
        end
        audio_play("win", 0.88)
        log_number(950)
        return
    end

    S.orb_idx = S.orb_idx + 1
    if S.orb_idx <= S.orbs_total then
        spawn_ready_orb()
        S.view_fortress = 0
    else
        clear_orbs()
        S.state = ST_LOSE
        audio_play("lose", 0.72)
        log_number(951)
    end
end

local function score_contacts()
    local n = phys_contact_count()
    for i = 0, n - 1 do
        local ua = phys_contact_user_a(i)
        local ub = phys_contact_user_b(i)
        local orb_slot = 0
        local other = 0
        if ua >= UID_ORB_BASE and ua < UID_ORB_BASE + MAX_ORBS then
            orb_slot = ua - UID_ORB_BASE + 1
            other = ub
        elseif ub >= UID_ORB_BASE and ub < UID_ORB_BASE + MAX_ORBS then
            orb_slot = ub - UID_ORB_BASE + 1
            other = ua
        end

        if orb_slot > 0 then
            local oid = S["oid" .. orb_slot]
            local spd = 0.0
            if oid ~= 0 then
                local vx = phys_vx(oid)
                local vy = phys_vy(oid)
                spd = math.sqrt(vx * vx + vy * vy)
            end

            -- Bomb starts short fuse on first impact
            if S["okind" .. orb_slot] == ORB_BOMB and S.ability_used == 0 and S.bomb_fuse <= 0.0 then
                S.bomb_fuse = 0.55
            end

            if other >= UID_SLIME_BASE and other < UID_SLIME_BASE + MAX_SLIMES then
                local sidx = other - UID_SLIME_BASE + 1
                local dmg = (S["okind" .. orb_slot] == ORB_STONE or spd > 280.0) and 2 or 1
                damage_slime(sidx, dmg)
            elseif other >= UID_BLOCK_BASE and other < UID_BLOCK_BASE + MAX_BLOCKS then
                local bidx = other - UID_BLOCK_BASE + 1
                local mat = S["bmat" .. bidx]
                local dmg = 1
                if mat == MAT_GLASS then
                    dmg = 2
                elseif S["okind" .. orb_slot] == ORB_STONE and spd > 260.0 then
                    dmg = 2
                elseif spd > 380.0 then
                    dmg = 2
                end
                if spd > 70.0 then
                    damage_block(bidx, dmg)
                end
            end
        else
            -- Block-on-slime crush detection
            local sidx = 0
            local bidx = 0
            if ua >= UID_SLIME_BASE and ua < UID_SLIME_BASE + MAX_SLIMES and
               ub >= UID_BLOCK_BASE and ub < UID_BLOCK_BASE + MAX_BLOCKS then
                sidx = ua - UID_SLIME_BASE + 1
                bidx = ub - UID_BLOCK_BASE + 1
            elseif ub >= UID_SLIME_BASE and ub < UID_SLIME_BASE + MAX_SLIMES and
                   ua >= UID_BLOCK_BASE and ua < UID_BLOCK_BASE + MAX_BLOCKS then
                sidx = ub - UID_SLIME_BASE + 1
                bidx = ua - UID_BLOCK_BASE + 1
            end
            if sidx > 0 and bidx > 0 then
                local bid = S["bid" .. bidx]
                if bid ~= 0 then
                    local bvx = phys_vx(bid)
                    local bvy = phys_vy(bid)
                    if bvx * bvx + bvy * bvy > 115.0 * 115.0 then
                        damage_slime(sidx, 1)
                    end
                end
            end
        end
    end
end

local function check_shoved_entities()
    for i = 1, S.slime_count do
        local id = S["sid" .. i]
        if id ~= 0 then
            local vx = phys_vx(id)
            local vy = phys_vy(id)
            local x = phys_x(id)
            local y = phys_y(id)
            if vx * vx + vy * vy > 155.0 * 155.0 or y > GROUND_Y + 60.0 or x > WORLD_W + 40.0 then
                damage_slime(i, 2)
            end
        end
    end
end

-- HUD button rects in logical screen coordinates
local function btn_reset_rect()
    local y = S.sat + 10.0
    local h = S.hud_h - 20.0
    local w = S.portrait == 1 and 72.0 or 80.0
    local x = S.vw - S.sar - 12.0 - w
    return x, y, w, h
end

local function btn_view_rect()
    local rx, ry, rw, rh = btn_reset_rect()
    local w = S.portrait == 1 and 88.0 or 84.0
    return rx - 8.0 - w, ry, w, rh
end

local function modal_btn_rect()
    local cw = S.portrait == 1 and math.min(S.vw - 44.0, 380.0) or 410.0
    local ch = 220.0
    local cx = (S.vw - cw) * 0.5
    local cy = (S.vh - ch) * 0.5
    local bw = 200.0
    local bh = 44.0
    return cx + (cw - bw) * 0.5, cy + ch - 60.0, bw, bh
end

local function in_rect(px, py, x, y, w, h)
    return px >= x and px <= x + w and py >= y and py <= y + h
end

local function update_input(dt)
    if input_key_pressed("r") then
        build_stage(S.stage)
        return
    end

    if S.state == ST_WIN or S.state == ST_LOSE then
        if input_key_pressed("space") or input_key_pressed("return") then
            if S.state == ST_WIN then
                build_stage(S.stage < #STAGE_NAMES and (S.stage + 1) or 1)
            else
                build_stage(S.stage)
            end
            return
        end
        if input_mouse_pressed(0) then
            local mx = input_mouse_x()
            local my = input_mouse_y()
            local bx, by, bw, bh = modal_btn_rect()
            if in_rect(mx, my, bx, by, bw, bh) then
                if S.state == ST_WIN then
                    build_stage(S.stage < #STAGE_NAMES and (S.stage + 1) or 1)
                else
                    build_stage(S.stage)
                end
                return
            end
        end
        return
    end

    local mx = input_mouse_x()
    local my = input_mouse_y()
    local pressed = input_mouse_pressed(0)
    local down = input_mouse_down(0)
    local is_touch = input_is_touch_device()

    -- Check HUD buttons first
    if pressed then
        local rx, ry, rw, rh = btn_reset_rect()
        if in_rect(mx, my, rx, ry, rw, rh) then
            build_stage(S.stage)
            return
        end
        local vx, vy, vw, vh = btn_view_rect()
        if in_rect(mx, my, vx, vy, vw, vh) then
            S.intro_t = 0.0
            if S.view_fortress == 1 then
                S.view_fortress = 0
                S.pan_x = 300.0
            else
                S.view_fortress = 1
                S.pan_x = 860.0
            end
            return
        end
    end

    local wx = camera_screen_to_world_x(mx, my)
    local wy = camera_screen_to_world_y(mx, my)

    if S.state == ST_AIM then
        local grab_r = is_touch and 84.0 or 58.0
        if pressed and my > S.sat + S.hud_h then
            local dx = wx - SLING_X
            local dy = wy - SLING_Y
            if dx * dx + dy * dy <= grab_r * grab_r then
                S.aiming = 1
                S.panning = 0
                S.intro_t = 0.0
                S.view_fortress = 0
                -- Preserve subtle offset so finger doesn't snap the orb abruptly
                S.drag_off_x = clamp(dx * 0.35, -24.0, 24.0)
                S.drag_off_y = clamp(dy * 0.35, -24.0, 24.0)
            elseif S.portrait == 1 then
                -- Dragging elsewhere on portrait pans the camera smoothly
                S.panning = 1
                S.intro_t = 0.0
                S.pan_last_sx = mx
            end
        end

        if S.aiming == 1 then
            if down then
                local tx = wx - S.drag_off_x
                local ty = wy - S.drag_off_y
                local dx = tx - SLING_X
                local dy = ty - SLING_Y
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist > MAX_PULL then
                    dx = dx * (MAX_PULL / dist)
                    dy = dy * (MAX_PULL / dist)
                end
                -- Keep orb above ground
                local ny = SLING_Y + dy
                if ny > GROUND_Y - 18.0 then
                    ny = GROUND_Y - 18.0
                end
                S.drag_x = SLING_X + dx
                S.drag_y = ny
                if S.oid1 ~= 0 then
                    phys_set_pos(S.oid1, S.drag_x, S.drag_y)
                end
            else
                local dx = SLING_X - S.drag_x
                local dy = SLING_Y - S.drag_y
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist >= CANCEL_PULL then
                    launch_orb(dx * LAUNCH_SCALE, dy * LAUNCH_SCALE)
                else
                    -- Cancel shot cleanly
                    S.aiming = 0
                    S.drag_x = SLING_X
                    S.drag_y = SLING_Y
                    if S.oid1 ~= 0 then
                        phys_set_pos(S.oid1, SLING_X, SLING_Y)
                    end
                end
            end
        elseif S.panning == 1 then
            if down then
                local dmx = mx - S.pan_last_sx
                S.pan_last_sx = mx
                S.pan_x = clamp(S.pan_x - dmx * 1.15, S.vw * 0.5, WORLD_W - S.vw * 0.5)
                S.view_fortress = S.pan_x > 600.0 and 1 or 0
            else
                S.panning = 0
            end
        end
    elseif S.state == ST_FLY then
        -- Tap screen or press Space to trigger mid-air orb ability
        if input_key_pressed("space") or (pressed and my > S.sat + S.hud_h) then
            trigger_orb_ability()
        end

        S.flight_t = S.flight_t + dt
        if S.bomb_fuse > 0.0 then
            S.bomb_fuse = S.bomb_fuse - dt
            if S.bomb_fuse <= 0.0 then
                detonate_bomb(1)
            end
        end

        -- Check if all active orbs have settled or left the world
        local active = 0
        local moving = 0
        for i = 1, MAX_ORBS do
            local id = S["oid" .. i]
            if id ~= 0 then
                local x = phys_x(id)
                local y = phys_y(id)
                if x > WORLD_W + 60.0 or x < -90.0 or y > GROUND_Y + 90.0 then
                    phys_destroy(id)
                    S["oid" .. i] = 0
                else
                    active = active + 1
                    local vx = phys_vx(id)
                    local vy = phys_vy(id)
                    if vx * vx + vy * vy >= 38.0 * 38.0 then
                        moving = moving + 1
                    end
                end
            end
        end

        if active == 0 then
            S.linger_t = S.linger_t + dt
            if S.linger_t > 0.85 or S.slimes_left <= 0 then
                finish_flight()
            end
        else
            if moving == 0 then
                S.calm_t = S.calm_t + dt
            else
                S.calm_t = 0.0
            end
            if S.calm_t > 0.72 or S.flight_t > 6.2 or (S.slimes_left <= 0 and S.flight_t > 1.0) then
                finish_flight()
            end
        end
    end
end

local function update_camera(dt)
    camera_clear_bounds()
    camera_deadzone(0.0, 0.0)
    camera_smoothing(5.5)

    -- Vertical framing: place ground near bottom in landscape, ergonomic lower-third in portrait.
    local ground_screen_frac = S.portrait == 1 and 0.74 or 0.88
    local target_cy = GROUND_Y - (ground_screen_frac - 0.5) * S.vh

    local target_cx = 590.0
    if S.portrait == 1 then
        if S.intro_t > 0.0 then
            S.intro_t = S.intro_t - dt
            target_cx = 860.0
            if S.intro_t <= 0.0 then
                S.pan_x = 300.0
            end
        elseif S.state == ST_FLY then
            -- Follow the leading active orb
            local lead_x = -1.0
            for i = 1, MAX_ORBS do
                local id = S["oid" .. i]
                if id ~= 0 then
                    local ox = phys_x(id)
                    if ox > lead_x then lead_x = ox end
                end
            end
            if lead_x > 0.0 then
                target_cx = lead_x + 70.0
            else
                target_cx = 860.0
            end
        elseif S.aiming == 1 then
            local pull_ratio = clamp((SLING_X - S.drag_x) / MAX_PULL, 0.0, 1.0)
            target_cx = 300.0 + pull_ratio * 95.0
        elseif S.panning == 1 or S.view_fortress == 1 then
            target_cx = S.pan_x
        else
            target_cx = 300.0
        end
    else
        -- Wide landscape: show both slingshot & fortress comfortably, gentle follow in flight
        local rest_cx = 600.0
        if S.vw >= 1060.0 then
            rest_cx = 610.0
        end
        if S.view_fortress == 1 and S.state == ST_AIM then
            target_cx = 840.0
        elseif S.state == ST_FLY then
            local lead_x = -1.0
            for i = 1, MAX_ORBS do
                local id = S["oid" .. i]
                if id ~= 0 then
                    local ox = phys_x(id)
                    if ox > lead_x then lead_x = ox end
                end
            end
            if lead_x > rest_cx then
                target_cx = rest_cx + (lead_x - rest_cx) * 0.55
            else
                target_cx = rest_cx
            end
        else
            target_cx = rest_cx
        end
    end

    local min_cx = S.vw * 0.5
    local max_cx = math.max(min_cx, WORLD_W - S.vw * 0.5)
    target_cx = clamp(target_cx, min_cx, max_cx)

    if S.cam_snap_next == 1 then
        S.cam_snap_next = 0
        S.cam_tx = target_cx
        S.cam_ty = target_cy
        camera_snap(S.cam_tx - S.vw * 0.5, S.cam_ty - S.vh * 0.5)
    else
        local k = clamp(dt * 6.5, 0.0, 1.0)
        S.cam_tx = S.cam_tx + (target_cx - S.cam_tx) * k
        S.cam_ty = S.cam_ty + (target_cy - S.cam_ty) * k
        camera_set_position(S.cam_tx - S.vw * 0.5, S.cam_ty - S.vh * 0.5)
    end
end

local function update_fx(dt)
    -- Slingshot damped harmonic elastic recoil after launch
    if S.state ~= ST_AIM then
        local ax = -420.0 * S.recoil_x - 11.5 * S.recoil_vx
        local ay = -420.0 * S.recoil_y - 11.5 * S.recoil_vy
        S.recoil_vx = S.recoil_vx + ax * dt
        S.recoil_vy = S.recoil_vy + ay * dt
        S.recoil_x = S.recoil_x + S.recoil_vx * dt
        S.recoil_y = S.recoil_y + S.recoil_vy * dt
    else
        S.recoil_x = 0.0
        S.recoil_y = 0.0
        S.recoil_vx = 0.0
        S.recoil_vy = 0.0
    end

    -- Active orb rig state machine (idle <-> aim <-> fly)
    if S.oskel1 ~= 0 then
        local want = "idle"
        if S.state == ST_FLY then
            want = "fly"
        elseif S.aiming == 1 then
            want = "aim"
        end
        if S.ostate1 ~= want then
            skel_play(S.oskel1, want, 0.10)
            S.ostate1 = want
        end
    end

    -- Slime rig state machine (idle <-> panic <-> hurt)
    for i = 1, S.slime_count do
        local sid = S["sid" .. i]
        local sk = S["sskel" .. i]
        if sid ~= 0 and sk ~= 0 then
            local want = "idle"
            if S["shp" .. i] < S["smax" .. i] then
                want = "hurt"
            elseif S.state == ST_FLY then
                local sx = phys_x(sid)
                local sy = phys_y(sid)
                for j = 1, MAX_ORBS do
                    local oid = S["oid" .. j]
                    if oid ~= 0 then
                        local dx = phys_x(oid) - sx
                        local dy = phys_y(oid) - sy
                        if dx * dx + dy * dy < 250.0 * 250.0 then
                            want = "panic"
                            break
                        end
                    end
                end
            end
            if S["sstate" .. i] ~= want then
                skel_play(sk, want, 0.12)
                S["sstate" .. i] = want
            end
        end
    end
    for i = 1, S.slime_count do
        if S["sflash" .. i] > 0.0 then
            S["sflash" .. i] = math.max(0.0, S["sflash" .. i] - dt)
        end
    end
    for i = 1, S.block_count do
        if S["bflash" .. i] > 0.0 then
            S["bflash" .. i] = math.max(0.0, S["bflash" .. i] - dt)
        end
    end
    for i = 1, MAX_POPS do
        if S["pon" .. i] == 1 then
            S["pt" .. i] = S["pt" .. i] + dt
            S["py" .. i] = S["py" .. i] - 34.0 * dt
            if S["pt" .. i] >= 0.95 then
                S["pon" .. i] = 0
            end
        end
    end
    for i = 1, MAX_RINGS do
        if S["ron" .. i] == 1 then
            S["rt" .. i] = S["rt" .. i] + dt
            if S["rt" .. i] >= 0.36 then
                S["ron" .. i] = 0
            end
        end
    end
end

-- Helper: draw anti-aliased circle using slingshot_circle.png
local function draw_disc(cx, cy, r, cr, cg, cb, ca)
    sprite_draw_tinted(S.tex_circle, cx - r, cy - r, r * 2.0, r * 2.0, cr, cg, cb, ca)
end

-- Helper: draw thick rotated bar (for elastic slingshot bands & bevels)
local function draw_thick_line(x0, y0, x1, y1, thick, r, g, b, a)
    local dx = x1 - x0
    local dy = y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1.0 then return end
    local mx = (x0 + x1) * 0.5
    local my = (y0 + y1) * 0.5
    sprite_draw_rotated_tinted(S.tex_wood, 48.0, 20.0, 16.0, 16.0,
        mx - len * 0.5, my - thick * 0.5, len, thick,
        math.atan2(dy, dx), len * 0.5, thick * 0.5,
        r, g, b, a)
end

local function draw_background()
    local cx = camera_x()
    local cy = camera_y()
    draw_set_layer(0)

    -- 1. Seamless vertical sky gradient from top of viewport to GROUND_Y
    local top_y = cy - 20.0
    local sky_h = math.max(120.0, GROUND_Y - top_y)
    local bands = 64
    local bh = sky_h / bands + 1.5
    for i = 0, bands - 1 do
        local t = i / (bands - 1)
        local r, g, b
        if t < 0.62 then
            local u = t / 0.62
            r = 0.20 + (0.60 - 0.20) * u
            g = 0.52 + (0.83 - 0.52) * u
            b = 0.84 + (0.96 - 0.84) * u
        else
            local u = (t - 0.62) / 0.38
            r = 0.60 + (0.99 - 0.60) * u
            g = 0.83 + (0.88 - 0.83) * u
            b = 0.96 + (0.70 - 0.96) * u
        end
        draw_quad(cx - 40.0, top_y + i * (sky_h / bands), S.vw + 80.0, bh, r, g, b, 1.0)
    end

    -- 2. Warm afternoon sun halo (parallax)
    local sun_x = cx + S.vw * 0.78 - cx * 0.08
    local sun_y = math.min(GROUND_Y - 260.0, cy + S.sat + S.hud_h + 76.0)
    draw_disc(sun_x, sun_y, 92.0, 1.0, 0.95, 0.74, 0.14)
    draw_disc(sun_x, sun_y, 56.0, 1.0, 0.96, 0.78, 0.24)
    draw_disc(sun_x, sun_y, 26.0, 1.0, 0.98, 0.86, 0.88)

    -- 3. Drifting multi-puff clouds
    for i = 1, #CLOUDS do
        local cl = CLOUDS[i]
        local px = ((cl.x + S.time * cl.spd) % (WORLD_W + 260.0)) - 130.0
        local py = math.min(cl.y, GROUND_Y - 240.0)
        if S.portrait == 1 then
            py = cy + S.sat + S.hud_h + 50.0 + (i - 1) * 52.0
        end
        local s = cl.s
        -- Soft under-shadow
        draw_disc(px - 28.0 * s, py + 10.0 * s, 21.0 * s, 0.82, 0.89, 0.95, 0.65)
        draw_disc(px,            py + 12.0 * s, 26.0 * s, 0.82, 0.89, 0.95, 0.65)
        draw_disc(px + 28.0 * s, py + 10.0 * s, 21.0 * s, 0.82, 0.89, 0.95, 0.65)
        -- Bright cream cloud puffs
        draw_disc(px - 28.0 * s, py + 4.0 * s,  22.0 * s, 1.0, 0.99, 0.96, 0.95)
        draw_disc(px,            py - 7.0 * s,  30.0 * s, 1.0, 0.99, 0.96, 0.95)
        draw_disc(px + 28.0 * s, py + 4.0 * s,  22.0 * s, 1.0, 0.99, 0.96, 0.95)
    end

    -- 4. Distant mountain ridge & castle silhouette (slow parallax)
    local p1 = cx * 0.25
    for i = 0, 4 do
        local mx = p1 + i * 320.0 - 80.0
        draw_disc(mx, GROUND_Y + 46.0, 175.0, 0.48, 0.65, 0.77, 0.82)
    end
    -- Distant castle keep silhouette
    local kx = p1 + 490.0
    draw_quad(kx, GROUND_Y - 178.0, 44.0, 62.0, 0.41, 0.56, 0.69, 0.85)
    draw_quad(kx - 10.0, GROUND_Y - 194.0, 16.0, 78.0, 0.41, 0.56, 0.69, 0.85)
    draw_quad(kx + 38.0, GROUND_Y - 194.0, 16.0, 78.0, 0.41, 0.56, 0.69, 0.85)

    -- 5. Midground rolling emerald hills
    local p2 = cx * 0.12
    draw_disc(p2 + 210.0, GROUND_Y + 110.0, 260.0, 0.40, 0.69, 0.37, 1.0)
    draw_disc(p2 + 640.0, GROUND_Y + 125.0, 290.0, 0.34, 0.63, 0.33, 1.0)
    draw_disc(p2 + 1090.0, GROUND_Y + 115.0, 270.0, 0.38, 0.67, 0.35, 1.0)
end

local function draw_ground()
    local cx = camera_x()
    local cy = camera_y()
    draw_set_layer(1)

    local bot_h = math.max(120.0, (cy + S.vh + 80.0) - GROUND_Y)
    -- Deep subsoil
    draw_quad(cx - 40.0, GROUND_Y, S.vw + 80.0, bot_h, 0.42, 0.28, 0.17, 1.0)
    draw_quad(cx - 40.0, GROUND_Y + 42.0, S.vw + 80.0, math.max(0.0, bot_h - 42.0), 0.33, 0.22, 0.13, 1.0)
    draw_quad(cx - 40.0, GROUND_Y + 104.0, S.vw + 80.0, math.max(0.0, bot_h - 104.0), 0.26, 0.18, 0.12, 1.0)

    -- Decorative subsoil pebbles
    for i = 0, 14 do
        local px = 60.0 + i * 96.0
        local py = GROUND_Y + 48.0 + (i % 3) * 18.0
        draw_disc(px, py, 10.0 + (i % 2) * 4.0, 0.50, 0.36, 0.23, 0.45)
    end

    -- Lush top grass strip & sunlit highlight edge
    draw_quad(cx - 40.0, GROUND_Y, S.vw + 80.0, 22.0, 0.27, 0.64, 0.24, 1.0)
    draw_quad(cx - 40.0, GROUND_Y, S.vw + 80.0, 6.0, 0.50, 0.84, 0.36, 1.0)
    draw_quad(cx - 40.0, GROUND_Y + 20.0, S.vw + 80.0, 4.0, 0.20, 0.44, 0.18, 0.65)

    -- Grass tufts along the battlefield
    for i = 0, 22 do
        local gx = 28.0 + i * 62.0
        draw_quad(gx, GROUND_Y - 5.0, 4.0, 6.0, 0.44, 0.80, 0.32, 1.0)
        draw_quad(gx + 5.0, GROUND_Y - 3.0, 3.0, 4.0, 0.35, 0.72, 0.28, 1.0)
    end

    -- Subtle stone pedestal beneath the slingshot
    draw_quad(SLING_X - 36.0, GROUND_Y - 4.0, 72.0, 9.0, 0.52, 0.56, 0.62, 1.0)
    draw_quad(SLING_X - 36.0, GROUND_Y - 4.0, 72.0, 3.0, 0.74, 0.78, 0.84, 1.0)
end

local function draw_queued_orbs()
    draw_set_layer(2)
    local queue = STAGE_ORBS[S.stage]
    local slot = 0
    for i = S.orb_idx + 1, #queue do
        slot = slot + 1
        local kind = queue[i]
        local rad = orb_radius(kind) * 0.86
        local qx = SLING_X - 62.0 - (slot - 1) * 34.0
        local qy = GROUND_Y - rad
        draw_disc(qx, GROUND_Y - 1.0, rad * 0.78, 0.08, 0.16, 0.08, 0.30)
        local qsk = S["qskel" .. i]
        if qsk ~= 0 then
            skel_slot_visible(qsk, "fx_slot", kind == ORB_BOMB)
            skel_draw_ex(qsk, qx, qy, 0.0, 0.86, 0.86, 1.0, 1.0, 1.0, 1.0)
        else
            sprite_draw(orb_tex(kind), qx - rad, qy - rad, rad * 2.0, rad * 2.0)
        end
    end
end

local function draw_slingshot_and_orbs()
    draw_set_layer(2)
    local fx = SLING_X - FORK_W * 0.5
    local fy = GROUND_Y - FORK_H + 2.0

    -- 1. Back fork prong + stem
    sprite_draw(S.tex_fork_back, fx, fy, FORK_W, FORK_H)

    -- Determine pouch position (with elastic recoil twang after launch)
    local px = SLING_X + S.recoil_x
    local py = SLING_Y + S.recoil_y
    local tension = 0.0
    if S.state == ST_AIM then
        px = S.drag_x
        py = S.drag_y
        local dx = SLING_X - px
        local dy = SLING_Y - py
        tension = clamp(math.sqrt(dx * dx + dy * dy) / MAX_PULL, 0.0, 1.0)
    end

    -- Subtle pull-zone ring when idle or aiming
    if S.state == ST_AIM then
        local pulse = 0.18 + 0.08 * math.sin(S.time * 3.5)
        draw_circle_outline(SLING_X, SLING_Y, 26.0 + tension * 8.0, 24, 1.0, 0.96, 0.78, pulse)
    end

    -- 2. Back elastic band (dark leather, brightens slightly with tension)
    local br = 0.42 + tension * 0.24
    local bg = 0.22 + tension * 0.10
    local bb = 0.12 + tension * 0.04
    local thick = 7.5 - tension * 2.2
    draw_thick_line(FORK_BACK_TIP_X, FORK_BACK_TIP_Y, px, py, thick, br, bg, bb, 1.0)

    -- 3. Leather pouch behind orb when aiming
    if S.state == ST_AIM then
        draw_disc(px, py, 10.5, 0.30, 0.16, 0.08, 1.0)
    end

    -- 4. Active orb(s)
    for i = 1, MAX_ORBS do
        local id = S["oid" .. i]
        if id ~= 0 then
            local ox = phys_smooth_x(id)
            local oy = phys_smooth_y(id)
            local rot = phys_smooth_rot(id)
            local rad = S["orad" .. i]
            local tex = orb_tex(S["okind" .. i])
            -- Soft aura for bomb fuse or split orb in flight
            if S.state == ST_FLY and S["okind" .. i] == ORB_BOMB and S.bomb_fuse > 0.0 then
                local pulse = 0.35 + 0.35 * math.sin(S.time * 28.0)
                draw_disc(ox, oy, rad * 1.55, 1.0, 0.42, 0.12, pulse)
            end
            local osk = S["oskel" .. i]
            if osk ~= 0 then
                local sc = rad / 16.0
                local sx = sc
                local sy = sc
                local deg = rot * 57.29578
                if S.state == ST_AIM and S.aiming == 1 then
                    local dx = SLING_X - S.drag_x
                    local dy = SLING_Y - S.drag_y
                    local pull = clamp(math.sqrt(dx * dx + dy * dy) / MAX_PULL, 0.0, 1.0)
                    sx = sc * (1.0 + pull * 0.14)
                    sy = sc * (1.0 - pull * 0.11)
                    deg = math.atan2(dy, dx) * 57.29578
                elseif S.state == ST_FLY then
                    local vx = phys_vx(id)
                    local vy = phys_vy(id)
                    local spd = math.sqrt(vx * vx + vy * vy)
                    local stretch = clamp(spd / 900.0, 0.0, 0.18)
                    sx = sc * (1.0 + stretch)
                    sy = sc * (1.0 - stretch * 0.7)
                end
                skel_slot_visible(osk, "fx_slot", S["okind" .. i] == ORB_BOMB)
                skel_draw_ex(osk, ox, oy, deg, sx, sy, 1.0, 1.0, 1.0, 1.0)
            else
                sprite_draw_rotated_tinted(tex, 0.0, 0.0,
                    sprite_width(tex), sprite_height(tex),
                    ox - rad, oy - rad, rad * 2.0, rad * 2.0,
                    rot, rad, rad, 1.0, 1.0, 1.0, 1.0)
            end
        end
    end

    -- 5. Front elastic band
    draw_thick_line(FORK_FRONT_TIP_X, FORK_FRONT_TIP_Y, px, py, thick + 0.8, br * 1.18, bg * 1.18, bb * 1.15, 1.0)

    -- 6. Front fork prong
    sprite_draw(S.tex_fork_front, fx, fy, FORK_W, FORK_H)
end

local function draw_trajectory()
    if S.state ~= ST_AIM or S.aiming == 0 then
        return
    end
    local dx = SLING_X - S.drag_x
    local dy = SLING_Y - S.drag_y
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist < CANCEL_PULL then
        return
    end
    local vx = dx * LAUNCH_SCALE
    local vy = dy * LAUNCH_SCALE
    draw_set_layer(3)
    for k = 1, 14 do
        local t = k * 0.068
        local px = S.drag_x + vx * t
        local py = S.drag_y + vy * t + 0.5 * GRAVITY * t * t
        if py > GROUND_Y - 4.0 then
            break
        end
        local r = math.max(2.6, 6.2 - k * 0.28)
        local a = math.max(0.22, 0.94 - k * 0.055)
        draw_disc(px, py + 1.0, r + 1.0, 0.12, 0.16, 0.22, a * 0.35)
        draw_disc(px, py, r, 1.0, 0.97, 0.84, a)
    end
end

local function draw_fortress()
    draw_set_layer(2)
    -- Blocks
    for i = 1, S.block_count do
        local id = S["bid" .. i]
        if id ~= 0 then
            local x = phys_smooth_x(id)
            local y = phys_smooth_y(id)
            local rot = phys_smooth_rot(id)
            local hx = S["bhx" .. i]
            local hy = S["bhy" .. i]
            local w = hx * 2.0
            local h = hy * 2.0
            local tex = mat_tex(S["bmat" .. i])
            local fl = S["bflash" .. i]
            local tr = fl > 0.0 and 1.25 or 1.0
            local tg = fl > 0.0 and 1.20 or 1.0
            local tb = fl > 0.0 and 1.15 or 1.0
            sprite_draw_rotated_tinted(tex, 0.0, 0.0,
                sprite_width(tex), sprite_height(tex),
                x - hx, y - hy, w, h, rot, hx, hy, tr, tg, tb, 1.0)
            -- Crack overlay when damaged
            if S["bhp" .. i] < S["bmax" .. i] then
                sprite_draw_rotated_tinted(S.tex_crack, 0.0, 0.0,
                    sprite_width(S.tex_crack), sprite_height(S.tex_crack),
                    x - hx, y - hy, w, h, rot, hx, hy, 1.0, 1.0, 1.0, 0.92)
            end
        end
    end

    -- Slimes (driven by native SkeletonSystem rig: idle/blink/hop, panic, hurt)
    for i = 1, S.slime_count do
        local id = S["sid" .. i]
        if id ~= 0 then
            local x = phys_smooth_x(id)
            local y = phys_smooth_y(id)
            local rot = phys_smooth_rot(id)
            local r = S["srad" .. i]
            local sk = S["sskel" .. i]
            local fl = S["sflash" .. i]
            local tr = fl > 0.0 and 1.25 or 1.0
            local tg = fl > 0.0 and 1.20 or 1.0
            local tb = fl > 0.0 and 1.15 or 1.0
            if sk ~= 0 then
                local sc = r / 17.5
                local deg = rot * 57.29578
                skel_draw_ex(sk, x, y + r * 0.92, deg, sc, sc, tr, tg, tb, 1.0)
            else
                local tex = S.tex_slime_green
                sprite_draw_rotated_tinted(tex, 0.0, 0.0,
                    sprite_width(tex), sprite_height(tex),
                    x - r, y - r, r * 2.0, r * 2.0,
                    rot, r, r, tr, tg, tb, 1.0)
            end
        end
    end
end

local function draw_rings_and_popups()
    draw_set_layer(3)
    for i = 1, MAX_RINGS do
        if S["ron" .. i] == 1 then
            local t = S["rt" .. i] / 0.36
            local rad = 10.0 + (S["rmax" .. i] - 10.0) * (1.0 - (1.0 - t) * (1.0 - t))
            local a = (1.0 - t) * 0.85
            draw_circle_outline(S["rx" .. i], S["ry" .. i], rad, 32, S["rr" .. i], S["rg" .. i], S["rb" .. i], a)
            draw_circle_outline(S["rx" .. i], S["ry" .. i], rad * 0.84, 28, 1.0, 0.96, 0.85, a * 0.6)
        end
    end

    for i = 1, MAX_POPS do
        if S["pon" .. i] == 1 then
            local t = S["pt" .. i] / 0.95
            local a = clamp(1.2 - t * 1.2, 0.0, 1.0)
            local txt = S["ptxt" .. i]
            local sc = 0.68
            local tw = text_width(txt, sc)
            draw_text_shadow(txt, S["px" .. i] - tw * 0.5, S["py" .. i], sc,
                S["pr" .. i], S["pg" .. i], S["pb" .. i], a, 1.5, 1.5, 0.05, 0.07, 0.12, a * 0.8)
        end
    end
end

local function draw_hud_button(cx, cy, x, y, w, h, label, active)
    local br = active and 0.96 or 0.18
    local bg = active and 0.72 or 0.24
    local bb = active and 0.24 or 0.34
    draw_quad(cx + x, cy + y, w, h, br, bg, bb, 0.92)
    draw_rect_outline(cx + x, cy + y, w, h, 1.0, 0.92, 0.72, active and 0.95 or 0.35)
    local sc = 0.46
    local tw = text_width(label, sc)
    local th = text_line_height() * sc
    local tr = active and 0.10 or 0.94
    local tg = active and 0.10 or 0.96
    local tb = active and 0.12 or 1.00
    draw_text(label, cx + x + (w - tw) * 0.5, cy + y + (h - th) * 0.5, sc, tr, tg, tb, 1.0)
end

local function draw_hud()
    local cx = camera_x()
    local cy = camera_y()
    draw_set_layer(4)

    local top = S.sat
    local hh = S.hud_h

    -- Translucent dark-slate HUD bar
    draw_quad(cx, cy, S.vw, top + hh, 0.08, 0.11, 0.17, 0.86)
    draw_quad(cx, cy + top + hh - 2.0, S.vw, 2.0, 0.94, 0.76, 0.34, 0.78)

    local lx = S.sal + 14.0
    local mid_y = top + 9.0

    -- Left: Stage badge & orb queue
    local stg_txt = "STAGE " .. S.stage .. "/" .. #STAGE_NAMES
    draw_text(stg_txt, cx + lx, cy + mid_y, 0.52, 1.0, 0.86, 0.44, 1.0)
    if S.portrait == 0 then
        draw_text(STAGE_NAMES[S.stage], cx + lx, cy + mid_y + 21.0, 0.42, 0.76, 0.84, 0.94, 0.92)
    else
        -- Compact orb count icons right under stage in portrait
        local queue = STAGE_ORBS[S.stage]
        local rem = 0
        for i = S.orb_idx, #queue do
            if i == S.orb_idx and S.state == ST_FLY then
                -- currently airborne
            else
                local ix = lx + rem * 18.0
                sprite_draw(orb_tex(queue[i]), cx + ix, cy + mid_y + 20.0, 15.0, 15.0)
                rem = rem + 1
            end
        end
        if rem == 0 then
            draw_text("LAST SHOT", cx + lx, cy + mid_y + 21.0, 0.38, 0.95, 0.58, 0.44, 0.95)
        end
    end

    -- Center: Score & Slimes remaining
    local score_lbl = "SCORE " .. S.score
    local slime_lbl = "SLIMES " .. S.slimes_left
    if S.portrait == 0 then
        local sc_x = S.vw * 0.36
        draw_text(score_lbl, cx + sc_x, cy + mid_y, 0.54, 1.0, 1.0, 1.0, 1.0)
        draw_text("BEST " .. S.best, cx + sc_x, cy + mid_y + 22.0, 0.40, 0.68, 0.76, 0.86, 0.9)

        local sl_x = S.vw * 0.56
        draw_text(slime_lbl, cx + sl_x, cy + mid_y, 0.54, 0.54, 0.98, 0.58, 1.0)
        -- Remaining orb icons
        local queue = STAGE_ORBS[S.stage]
        local rem = 0
        for i = S.orb_idx, #queue do
            if not (i == S.orb_idx and S.state == ST_FLY) then
                sprite_draw(orb_tex(queue[i]), cx + sl_x + rem * 20.0, cy + mid_y + 20.0, 16.0, 16.0)
                rem = rem + 1
            end
        end
    else
        local center_x = S.vw * 0.46
        local sw = text_width(score_lbl, 0.50)
        draw_text(score_lbl, cx + center_x - sw * 0.5, cy + mid_y, 0.50, 1.0, 1.0, 1.0, 1.0)
        local tw = text_width(slime_lbl, 0.44)
        draw_text(slime_lbl, cx + center_x - tw * 0.5, cy + mid_y + 21.0, 0.44, 0.54, 0.98, 0.58, 1.0)
    end

    -- Right: VIEW + RESET buttons
    local vx, vy, vw, vh = btn_view_rect()
    draw_hud_button(cx, cy, vx, vy, vw, vh, S.view_fortress == 1 and "SLING" or "FORTRESS", S.view_fortress == 1)
    local rx, ry, rw, rh = btn_reset_rect()
    draw_hud_button(cx, cy, rx, ry, rw, rh, "RESET", false)

    -- Active orb ability pill + bottom prompt
    if S.state == ST_AIM or S.state == ST_FLY then
        local is_touch = input_is_touch_device()
        local kind = S.okind1
        local pill_txt = orb_hint(kind, is_touch)
        if S.state == ST_AIM and S.aiming == 0 then
            if is_touch then
                pill_txt = "DRAG SLINGSHOT TO AIM  ·  RELEASE TO FIRE"
            else
                pill_txt = "DRAG SLINGSHOT TO AIM  ·  " .. orb_hint(kind, false)
            end
        elseif S.state == ST_FLY and S.ability_used == 1 then
            pill_txt = "WATCH THE FORTRESS CRUMBLE!"
        end
        local psc = S.portrait == 1 and 0.42 or 0.45
        local ptw = text_width(pill_txt, psc)
        local pth = text_line_height() * psc
        local pw = math.min(S.vw - 24.0, ptw + 30.0)
        local ph = pth + 14.0
        local px = (S.vw - pw) * 0.5
        local py = S.vh - S.sab - ph - (S.portrait == 1 and 18.0 or 10.0)
        draw_quad(cx + px, cy + py, pw, ph, 0.08, 0.11, 0.17, 0.78)
        draw_rect_outline(cx + px, cy + py, pw, ph, 0.94, 0.78, 0.40, 0.45)
        draw_text(pill_txt, cx + (S.vw - ptw) * 0.5, cy + py + 7.0, psc, 0.96, 0.96, 0.98, 0.96)
    end

end

local function draw_modal_card()
    if S.state ~= ST_WIN and S.state ~= ST_LOSE then
        return
    end
    local cx = camera_x()
    local cy = camera_y()
    local top = S.sat
    local hh = S.hud_h
    draw_set_layer(4)
    if true then
        local cw = S.portrait == 1 and math.min(S.vw - 44.0, 380.0) or 410.0
        local ch = 220.0
        local mx = (S.vw - cw) * 0.5
        local my = (S.vh - ch) * 0.5

        -- Subtle dim backdrop
        draw_quad(cx, cy + top + hh, S.vw, S.vh - top - hh, 0.04, 0.06, 0.10, 0.48)
        -- Card panel
        draw_quad(cx + mx, cy + my, cw, ch, 0.10, 0.13, 0.20, 0.94)
        draw_rect_outline(cx + mx, cy + my, cw, ch, 0.96, 0.78, 0.36, 0.90)
        draw_quad(cx + mx, cy + my, cw, 4.0, 0.96, 0.78, 0.36, 1.0)

        if S.state == ST_WIN then
            local title = S.stage == #STAGE_NAMES and "CITADEL CONQUERED!" or "STAGE CLEAR!"
            local tw = text_width(title, 0.86)
            draw_text_shadow(title, cx + (S.vw - tw) * 0.5, cy + my + 22.0, 0.86,
                1.0, 0.88, 0.38, 1.0, 2.0, 2.0, 0.0, 0.0, 0.0, 0.7)

            -- 1..3 golden star badges
            for s = 1, 3 do
                local sx = cx + S.vw * 0.5 + (s - 2) * 44.0
                local sy = cy + my + 74.0
                if s <= S.stars then
                    draw_disc(sx, sy, 14.0, 1.0, 0.82, 0.24, 1.0)
                    draw_disc(sx - 3.0, sy - 3.0, 5.0, 1.0, 0.97, 0.78, 0.9)
                else
                    draw_disc(sx, sy, 13.0, 0.24, 0.28, 0.36, 0.9)
                end
            end

            local sub = "SCORE " .. S.score .. "  (ORB BONUS +" .. S.bonus_awarded .. ")"
            local sw = text_width(sub, 0.46)
            draw_text(sub, cx + (S.vw - sw) * 0.5, cy + my + 108.0, 0.46, 0.86, 0.92, 0.98, 0.95)

            local bx, by, bw, bh = modal_btn_rect()
            local blbl = S.stage == #STAGE_NAMES and "PLAY AGAIN" or "NEXT STAGE"
            draw_hud_button(cx, cy, bx, by, bw, bh, blbl, true)
        else
            local title = "OUT OF ORBS"
            local tw = text_width(title, 0.88)
            draw_text_shadow(title, cx + (S.vw - tw) * 0.5, cy + my + 28.0, 0.88,
                1.0, 0.46, 0.38, 1.0, 2.0, 2.0, 0.0, 0.0, 0.0, 0.7)

            local sub = "SLIMES LEFT: " .. S.slimes_left .. "  ·  SCORE " .. S.score
            local sw = text_width(sub, 0.48)
            draw_text(sub, cx + (S.vw - sw) * 0.5, cy + my + 88.0, 0.48, 0.86, 0.90, 0.96, 0.92)

            local bx, by, bw, bh = modal_btn_rect()
            draw_hud_button(cx, cy, bx, by, bw, bh, "RETRY STAGE", true)
        end
    end
end

function update(dt)
    if S.seeded == nil then
        S.seeded = true
        reset_state()
    end

    sync_viewport()

    if not S.inited then
        S.inited = true
        init_assets()
        phys_gravity(0.0, GRAVITY)
        phys_set_sleep(true)
        if os.getenv("SLINGSHOT_TEST") ~= nil or os.getenv("ANGRY_TEST") ~= nil then
            S.auto = 1
        end
        build_stage(1)
    end

    S.frame = S.frame + 1
    S.time = S.time + dt
    if S.hit_cd > 0.0 then
        S.hit_cd = S.hit_cd - dt
    end

    -- Automated aimed shots for headless CI smoke tests
    if S.auto == 1 and S.state == ST_AIM and S.frame > 20 then
        S.auto_shots = S.auto_shots + 1
        S.drag_x = SLING_X - 58.0
        S.drag_y = SLING_Y + 38.0
        launch_orb(625.0, -405.0)
    end

    update_input(dt)
    score_contacts()
    check_shoved_entities()
    update_fx(dt)
    update_camera(dt)

    draw_background()
    draw_ground()
    draw_queued_orbs()
    draw_fortress()
    draw_slingshot_and_orbs()
    draw_trajectory()
    part_draw()
    draw_rings_and_popups()
    draw_hud()
    draw_modal_card()
    return 0
end
