-- fake2d Celeste-inspired precision platformer (--platformer-demo).
--
-- SNOWBOUND: a handcrafted snow-mountain ruins ascent. Tight precision
-- movement (coyote time, jump buffering, variable jump height, corner
-- correction, one-way snow bridges), 8-way dash with hit-stop, afterimages
-- and coral/cyan hair feedback, wall slide + wall jump, spring pads, dash
-- refresh crystals, crumbling snow-stone blocks, ice spikes, strawberries
-- and a summit campfire.
--
-- Controls: A/D or arrows move (W/S or Up/Down aim the dash),
-- Space/Z/C jump, J/K/X/Shift dash, R restart. Gamepad supported.
-- `--ai` hands the climb to the attract pilot (headless CI).
--
-- Collision is script-owned (axis-aligned snow-stone blocks), so the level
-- layout lives entirely in this file. assets/platformer.json is still loaded
-- so the generated asset contract stays intact.

local ATTRACT = ai_mode()

-- physics box
local PW, PH = 14.0, 28.0
local RUN_SPEED = 150.0
local GROUND_ACCEL, AIR_ACCEL = 1600.0, 1100.0
local GROUND_FRICTION, AIR_FRICTION = 1400.0, 500.0
local GRAVITY, MAX_FALL = 980.0, 300.0
local JUMP_V = 410.0
local JUMP_CUT = 0.42
local COYOTE, JUMP_BUFFER = 0.10, 0.12
local WALL_COYOTE = 0.08
local WALL_SLIDE_MAX = 62.0
local WALL_JUMP_VX, WALL_JUMP_VY = 250.0, -330.0
local DASH_SPEED, DASH_TIME = 980.0, 0.20
local DASH_FREEZE = 0.045
local SPRING_V = -540.0
local CORNER_CORRECT = 6.0

local WORLD_W = 5760.0
local KILL_Y = 980.0

local S = new_global_obj("platformer_demo", "state")

-- ---------------------------------------------------------------------------
-- Level data. Each solid: x, y (top), w, h, kind
-- kind: 0 snow-stone block, 1 one-way snow bridge, 2 crumble block
-- ---------------------------------------------------------------------------
local SOLIDS = {
    -- A. trailhead ruins
    -200.0, 470.0, 1390.0, 520.0, 0.0,
    520.0, 428.0, 96.0, 42.0, 0.0,
    760.0, 414.0, 128.0, 12.0, 1.0,
    -- gap 1124..1190
    1190.0, 470.0, 390.0, 520.0, 0.0,
    -- B. wall-jump chimney (inner faces x=1580 and x=1664)
    1540.0, 190.0, 40.0, 236.0, 0.0,
    1580.0, 470.0, 84.0, 520.0, 0.0,
    1664.0, 250.0, 40.0, 740.0, 0.0,
    1704.0, 250.0, 456.0, 740.0, 0.0,
    -- C. dash chasm 2160..2330, crystal over the middle
    2330.0, 190.0, 690.0, 800.0, 0.0,
    -- D. spring lifts to the high shelf; lower road continues right
    2700.0, 60.0, 300.0, 40.0, 0.0,
    3020.0, 190.0, 300.0, 800.0, 0.0,
    -- E. crumble bridge over spikes
    3320.0, 214.0, 84.0, 18.0, 2.0,
    3444.0, 214.0, 84.0, 18.0, 2.0,
    3568.0, 214.0, 84.0, 18.0, 2.0,
    3320.0, 470.0, 332.0, 520.0, 0.0,
    3652.0, 214.0, 448.0, 776.0, 0.0,
    -- F. summit climb
    4100.0, 170.0, 220.0, 820.0, 0.0,
    4320.0, 130.0, 240.0, 860.0, 0.0,
    4560.0, 90.0, 1200.0, 900.0, 0.0,
}
local N_SOLIDS = 19

-- spikes: x, y (base), w, dir (1 = pointing up)
local SPIKES = {
    3330.0, 470.0, 312.0, 1.0,
    2790.0, 60.0, 40.0, 1.0,
    4180.0, 170.0, 48.0, 1.0,
}
local N_SPIKES = 3

-- springs: x (centre), y (top of ground)
local SPRING_X, SPRING_Y = 2620.0, 190.0

-- crystals: x, y centre
local CRYS_X = {2245.0, 3380.0, 0.0, 0.0}
local CRYS_Y = {120.0, 150.0, 0.0, 0.0}
local N_CRYS = 2

-- strawberries: x, y centre
local STRAW_X = {470.0, 1622.0, 2850.0, 3760.0}
local STRAW_Y = {330.0, 96.0, -10.0, 150.0}
local N_STRAW = 4

-- checkpoints: x threshold, respawn x, respawn feet y
local CP_X = {-1000.0, 1740.0, 2370.0, 3680.0, 4360.0}
local CP_RX = {120.0, 1820.0, 2410.0, 3720.0, 4400.0}
local CP_RY = {470.0, 250.0, 190.0, 214.0, 130.0}

local GOAL_X = 5120.0
local GOAL_Y = 90.0

local function reset_state()
    S.inited = false
    S.px = 120.0
    S.py = 440.0
    S.vx = 0.0
    S.vy = 0.0
    S.on_ground = false
    S.facing = 1.0
    S.coyote = 0.0
    S.buffer = 0.0
    S.wall_coyote = 0.0
    S.wall_dir = 0.0
    S.wall_lock = 0.0
    S.cut_used = false
    S.can_dash = true
    S.dash_t = 0.0
    S.dash_dx = 0.0
    S.dash_dy = 0.0
    S.freeze = 0.0
    S.dash_cool = 0.0
    S.dead = 0.0
    S.deaths = 0.0
    S.cp = 1.0
    S.anim_t = 0.0
    S.time = 0.0
    S.won = 0.0
    S.win_t = 0.0
    S.straw_count = 0.0
    S.spring_t = 0.0
    S.wall_slide = false
    S.jump_hold_ai = 0.0
    S.frame = 0.0
    S.trail_t = 0.0
    S.dust_t = 0.0
    S.shot = ""
    S.test = ""
    S.test_phase = 0.0
    S.test_fail = 0.0
    S.ai_dash_cd = 0.0
    S.hair_init = false
    S.land_squash = 0.0
    S.respawn_flash = 0.0
    S.drop_t = 0.0
    S.spring_lock = 0.0
    for i = 1, N_CRYS do
        S["cry_live" .. i] = true
        S["cry_t" .. i] = 0.0
    end
    for i = 1, 3 do
        S["cru_state" .. i] = 0.0  -- 0 idle, 1 shaking, 2 gone
        S["cru_t" .. i] = 0.0
    end
    for i = 1, N_STRAW do
        S["st_state" .. i] = 0.0 -- 0 waiting, 1 following, 2 collected
        S["st_x" .. i] = STRAW_X[i]
        S["st_y" .. i] = STRAW_Y[i]
    end
    for i = 1, 64 do
        S["p_life" .. i] = 0.0
    end
    for i = 1, 10 do
        S["a_life" .. i] = 0.0
    end
    for i = 1, 6 do
        S["h_x" .. i] = 0.0
        S["h_y" .. i] = 0.0
    end
    S.p_next = 1.0
    S.a_next = 1.0
end

local function clampf(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- ---------------------------------------------------------------------------
-- particles / afterimages
-- ---------------------------------------------------------------------------
local function spawn_particle(x, y, vx, vy, life, size, r, g, b, grav)
    local i = math.floor(S.p_next)
    S.p_next = S.p_next + 1.0
    if S.p_next > 64.0 then S.p_next = 1.0 end
    S["p_x" .. i] = x
    S["p_y" .. i] = y
    S["p_vx" .. i] = vx
    S["p_vy" .. i] = vy
    S["p_life" .. i] = life
    S["p_max" .. i] = life
    S["p_size" .. i] = size
    S["p_r" .. i] = r
    S["p_g" .. i] = g
    S["p_b" .. i] = b
    S["p_grav" .. i] = grav
end

local function burst(x, y, n, speed, life, size, r, g, b, grav)
    for k = 1, n do
        local a = (k / n) * 6.28318 + S.time
        local sp = speed * (0.45 + 0.55 * ((k * 37) % 10) / 10.0)
        spawn_particle(x, y, math.cos(a) * sp, math.sin(a) * sp, life, size, r, g, b, grav)
    end
end

local function add_afterimage(pose)
    local i = math.floor(S.a_next)
    S.a_next = S.a_next + 1.0
    if S.a_next > 10.0 then S.a_next = 1.0 end
    S["a_x" .. i] = S.px
    S["a_y" .. i] = S.py
    S["a_life" .. i] = 0.32
    S["a_pose" .. i] = pose
    S["a_face" .. i] = S.facing
end

-- ---------------------------------------------------------------------------
-- collision
-- ---------------------------------------------------------------------------
local function crumble_index_of(i)
    -- solids 11,12,13 are crumble blocks 1..3
    if i == 12 then return 1 end
    if i == 13 then return 2 end
    if i == 14 then return 3 end
    return 0
end

local function solid_active(i)
    local ci = crumble_index_of(i)
    if ci == 0 then return true end
    return S["cru_state" .. ci] < 2.0
end

local function solid_kind(i)
    return SOLIDS[(i - 1) * 5 + 5]
end

local function overlaps(ax, ay, aw, ah, bx, by, bw, bh)
    return ax < bx + bw and ax + aw > bx and ay < by + bh and ay + ah > by
end

-- move horizontally; returns true if blocked
local function move_x(dx)
    if dx == 0.0 then return false end
    S.px = S.px + dx
    local blocked = false
    for i = 1, N_SOLIDS do
        if solid_kind(i) ~= 1.0 and solid_active(i) then
            local b = (i - 1) * 5
            local sx, sy, sw, sh = SOLIDS[b + 1], SOLIDS[b + 2], SOLIDS[b + 3], SOLIDS[b + 4]
            if overlaps(S.px, S.py, PW, PH, sx, sy, sw, sh) then
                if dx > 0.0 then S.px = sx - PW else S.px = sx + sw end
                blocked = true
            end
        end
    end
    if S.px < 0.0 then S.px = 0.0 blocked = true end
    if S.px > WORLD_W - PW then S.px = WORLD_W - PW blocked = true end
    return blocked
end

-- move vertically. Returns: 1 landed, -1 ceiling, 0 none
local function move_y(dy)
    local feet_before = S.py + PH
    S.py = S.py + dy
    local res = 0.0
    for i = 1, N_SOLIDS do
        if solid_active(i) then
            local b = (i - 1) * 5
            local sx, sy, sw, sh = SOLIDS[b + 1], SOLIDS[b + 2], SOLIDS[b + 3], SOLIDS[b + 4]
            local kind = SOLIDS[b + 5]
            if overlaps(S.px, S.py, PW, PH, sx, sy, sw, sh) then
                if dy >= 0.0 then
                    local pass = false
                    if kind == 1.0 and feet_before > sy + 1.0 then pass = true end
                    if kind == 1.0 and S.drop_t > 0.0 then pass = true end
                    if not pass and feet_before <= sy + math.max(2.0, dy + 0.5) then
                        S.py = sy - PH
                        res = 1.0
                        local ci = crumble_index_of(i)
                        if ci > 0 and S["cru_state" .. ci] == 0.0 then
                            S["cru_state" .. ci] = 1.0
                            S["cru_t" .. ci] = 0.0
                        end
                    elseif not pass and kind ~= 1.0 then
                        -- pushed into from below? only if moving up is handled elsewhere
                    end
                else
                    if kind ~= 1.0 then
                        -- corner correction: nudge sideways if barely clipping a ceiling corner
                        local over_l = (S.px + PW) - sx
                        local over_r = (sx + sw) - S.px
                        local fixed = false
                        if over_l <= CORNER_CORRECT and not S.corner_block_l then
                            local ox = S.px
                            S.px = sx - PW - 0.01
                            if not move_x(0.0) then fixed = true end
                            if not fixed then S.px = ox end
                        elseif over_r <= CORNER_CORRECT then
                            local ox = S.px
                            S.px = sx + sw + 0.01
                            fixed = true
                        end
                        if not fixed then
                            S.py = sy + sh
                            res = -1.0
                        end
                    end
                end
            end
        end
    end
    return res
end

local function touching_wall(dir)
    local probe = 1.5
    local x = S.px + (dir > 0.0 and probe or -probe)
    for i = 1, N_SOLIDS do
        if solid_kind(i) ~= 1.0 and solid_active(i) then
            local b = (i - 1) * 5
            local sx, sy, sw, sh = SOLIDS[b + 1], SOLIDS[b + 2], SOLIDS[b + 3], SOLIDS[b + 4]
            if overlaps(x, S.py + 3.0, PW, PH - 6.0, sx, sy, sw, sh) then
                return true
            end
        end
    end
    return false
end

local function ground_check()
    local feet = S.py + PH
    for i = 1, N_SOLIDS do
        if solid_active(i) then
            local b = (i - 1) * 5
            local sx, sy, sw = SOLIDS[b + 1], SOLIDS[b + 2], SOLIDS[b + 3]
            if S.px + PW > sx + 0.5 and S.px < sx + sw - 0.5 then
                if feet >= sy - 0.5 and feet <= sy + 1.5 then
                    if SOLIDS[b + 5] == 1.0 and S.drop_t > 0.0 then
                        -- dropping through
                    else
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Stable camera: horizontal deadzone independent of facing, vertical anchor
-- on the last platform. Only spawn/respawn cut directly to a new view.
-- ---------------------------------------------------------------------------
local function cam_clamp(x, y, vw, vh)
    -- Existing level bounds include the scenery below the trail and the
    -- summit area above y=0.
    local min_x, max_x = -40.0, WORLD_W - vw
    local min_y, max_y = -260.0, 500.0 - vh
    if max_x < min_x then
        x = (min_x + max_x) * 0.5
    else
        x = clampf(x, min_x, max_x)
    end
    if max_y < min_y then
        y = (min_y + max_y) * 0.5
    else
        y = clampf(y, min_y, max_y)
    end
    return x, y
end

local function cam_target(vw, vh)
    return cam_clamp(S.cam_focus_x - vw * 0.5,
        S.cam_anchor_y - PH * 0.5 - 20.0 - vh * 0.5, vw, vh)
end

local function cam_reset()
    local vw, vh = camera_viewport_w(), camera_viewport_h()
    camera_set_bounds(-40.0, -260.0, WORLD_W + 40.0, 760.0)
    S.cam_focus_x = S.px + PW * 0.5
    S.cam_anchor_y = S.py + PH
    S.cam_air = false
    S.cam_x, S.cam_y = cam_target(vw, vh)
    -- camera_snap takes the engine position (top-left), not the view centre.
    camera_snap(S.cam_x, S.cam_y)
end

local function cam_damp(value, target, rate, dt)
    if dt <= 0.0 then return value end
    local d = target - value
    local next_value = value + d * (1.0 - math.exp(-rate * dt))
    if math.abs(target - next_value) < 0.01 then return target end
    return next_value
end

local function cam_update(dt)
    local vw, vh = camera_viewport_w(), camera_viewport_h()
    camera_set_bounds(-40.0, -260.0, WORLD_W + 40.0, 760.0)
    if S.cam_x == nil then cam_reset() end
    if dt > 0.0 and S.dead <= 0.0 and S.shot == "" then
        local cx = S.px + PW * 0.5
        local feet = S.py + PH
        if cx > S.cam_focus_x + 55.0 then
            S.cam_focus_x = cx - 55.0
        elseif cx < S.cam_focus_x - 55.0 then
            S.cam_focus_x = cx + 55.0
        end

        if S.on_ground then
            -- Ignore insignificant landing differences; accumulate against
            -- the existing anchor so successive small steps still count.
            if S.cam_air or math.abs(feet - S.cam_anchor_y) >= 20.0 then
                S.cam_anchor_y = feet
            end
            S.cam_air = false
        elseif feet < S.cam_anchor_y - 110.0 then
            -- A full normal jump rises about 86px. Larger launches and
            -- wall-jump climbs push the upper edge of the safe band.
            S.cam_anchor_y = feet + 110.0
            S.cam_air = true
        elseif feet > S.cam_anchor_y + 100.0 then
            S.cam_anchor_y = feet - 100.0
            S.cam_air = true
        end
    end

    local tx, ty = cam_target(vw, vh)
    S.cam_x = cam_damp(S.cam_x, tx, 6.0, dt)
    S.cam_y = cam_damp(S.cam_y, ty, 4.5, dt)
    S.cam_x, S.cam_y = cam_clamp(S.cam_x, S.cam_y, vw, vh)
    camera_snap(S.cam_x, S.cam_y)
end

-- ---------------------------------------------------------------------------
-- lifecycle
-- ---------------------------------------------------------------------------
local function respawn()
    local cp = math.floor(S.cp)
    S.px = CP_RX[cp]
    S.py = CP_RY[cp] - PH
    S.vx, S.vy = 0.0, 0.0
    S.dash_t = 0.0
    S.freeze = 0.0
    S.can_dash = true
    S.dead = 0.0
    S.on_ground = true
    S.coyote = 0.0
    S.buffer = 0.0
    S.wall_slide = false
    S.respawn_flash = 0.25
    for i = 1, N_STRAW do
        if S["st_state" .. i] == 1.0 then
            S["st_state" .. i] = 0.0
            S["st_x" .. i] = STRAW_X[i]
            S["st_y" .. i] = STRAW_Y[i]
        end
    end
    for i = 1, 3 do
        S["cru_state" .. i] = 0.0
        S["cru_t" .. i] = 0.0
    end
    cam_reset()
end

local function full_restart()
    S.cp = 1.0
    S.deaths = 0.0
    S.straw_count = 0.0
    S.won = 0.0
    S.win_t = 0.0
    for i = 1, N_STRAW do
        S["st_state" .. i] = 0.0
        S["st_x" .. i] = STRAW_X[i]
        S["st_y" .. i] = STRAW_Y[i]
    end
    for i = 1, N_CRYS do
        S["cry_live" .. i] = true
        S["cry_t" .. i] = 0.0
    end
    respawn()
end

local function kill_player()
    if S.dead > 0.0 then return end
    S.dead = 0.45
    S.deaths = S.deaths + 1.0
    burst(S.px + PW * 0.5, S.py + PH * 0.5, 18, 190.0, 0.45, 3.0, 0.95, 0.45, 0.55, 200.0)
    burst(S.px + PW * 0.5, S.py + PH * 0.5, 10, 120.0, 0.4, 2.0, 0.85, 0.92, 1.0, 60.0)
    audio_play("death", 0.35)
end

-- ---------------------------------------------------------------------------
-- input
-- ---------------------------------------------------------------------------
local function key_jump_pressed()
    return input_key_pressed("space") or input_key_pressed("z") or input_key_pressed("c")
end

local function key_jump_down()
    return input_key_down("space") or input_key_down("z") or input_key_down("c")
end

local function key_dash_pressed()
    return input_key_pressed("j") or input_key_pressed("k") or input_key_pressed("x")
        or input_key_pressed("left_shift") or input_key_pressed("right_shift")
end

local function read_input()
    local mx, my = 0.0, 0.0
    if input_key_down("left") or input_key_down("a") then mx = -1.0 end
    if input_key_down("right") or input_key_down("d") then mx = 1.0 end
    if input_key_down("up") or input_key_down("w") then my = -1.0 end
    if input_key_down("down") or input_key_down("s") then my = 1.0 end
    local jp = key_jump_pressed()
    local jh = key_jump_down()
    local dp = key_dash_pressed()
    if input_pad_connected(0) then
        local lx = input_pad_axis(0, "left_x")
        local ly = input_pad_axis(0, "left_y")
        if lx < -0.4 or input_pad_down(0, "dpad_left") then mx = -1.0 end
        if lx > 0.4 or input_pad_down(0, "dpad_right") then mx = 1.0 end
        if ly < -0.4 then my = -1.0 end
        if ly > 0.4 then my = 1.0 end
        if input_pad_pressed(0, "a") then jp = true end
        if input_pad_down(0, "a") then jh = true end
        if input_pad_pressed(0, "x") or input_pad_pressed(0, "b") then dp = true end
    end
    return mx, my, jp, jh, dp
end

-- ---------------------------------------------------------------------------
-- attract pilot / mechanics test driver
-- returns mx, my, jump_pressed, jump_held, dash_pressed
-- ---------------------------------------------------------------------------
local function ai_pilot()
    local mx, my, jp, jh, dp = 1.0, 0.0, false, true, false
    local cx = S.px + PW * 0.5
    local feet = S.py + PH
    S.ai_dash_cd = S.ai_dash_cd - 0.016

    -- small gap 1100..1200
    if cx > 1060.0 and cx < 1124.0 and S.on_ground then jp = true end
    -- chimney: climb between walls
    if cx > 1540.0 and cx < 1664.0 and feet > 200.0 then
        if S.wall_slide then
            jp = true
            jh = true
        elseif S.on_ground then
            jp = true
        end
        -- steer toward the opposite wall
        if S.wall_dir > 0.0 then mx = -1.0 elseif S.wall_dir < 0.0 then mx = 1.0 end
        if S.on_ground then mx = 1.0 end
        if feet < 244.0 then
            mx = 1.0
            jp = false
        end
    end
    -- dash across chasm 2160..2400
    if cx > 2090.0 and cx < 2160.0 and S.can_dash and S.ai_dash_cd <= 0.0 then
        dp = true
        mx = 1.0
        my = -0.35
        S.ai_dash_cd = 0.6
    end
    if cx > 2160.0 and cx < 2400.0 then
        mx = 1.0
    end
    -- spring at 2620 launches upward; afterwards drift left/right to shelf
    if cx > 2700.0 and cx < 3000.0 and feet < 120.0 then
        mx = 1.0
    end
    -- drop from shelf to lower road
    if cx > 2960.0 and feet < 120.0 then mx = 1.0 end
    -- crumble bridge: keep running and hop
    if cx > 3260.0 and cx < 3660.0 then
        mx = 1.0
        if S.on_ground and cx > 3290.0 and cx < 3330.0 then jp = true end
    end
    -- summit steps
    if cx > 4040.0 and cx < 4100.0 and S.on_ground then jp = true end
    if cx > 4260.0 and cx < 4320.0 and S.on_ground then jp = true end
    if cx > 4500.0 and cx < 4560.0 and S.on_ground then jp = true end
    -- hop onto low ledges / steps blocking the way ahead
    if S.on_ground and mx > 0.1 then
        local ax = S.px + PW + 26.0
        for i = 1, N_SOLIDS do
            if solid_active(i) and solid_kind(i) ~= 1.0 then
                local b = (i - 1) * 5
                local sx, sy, sw, sh = SOLIDS[b + 1], SOLIDS[b + 2], SOLIDS[b + 3], SOLIDS[b + 4]
                if ax >= sx and ax <= sx + sw and feet > sy + 4.0 and feet - sy <= 110.0 and S.py < sy + sh then
                    jp = true
                end
            end
        end
    end
    -- strawberry on the trailhead step: hop up onto it
    if S.on_ground and cx > 470.0 and cx < 520.0 and feet > 420.0 then jp = true end
    if S.won > 0.0 then mx = 0.0 end
    if jp then S.jump_hold_ai = 40.0 end
    jh = S.jump_hold_ai > 0.0
    if S.jump_hold_ai > 0.0 then S.jump_hold_ai = S.jump_hold_ai - 1.0 end
    return mx, my, jp, jh, dp
end

local function start_dash(mx, my)
    local dx, dy = mx, my
    if dx == 0.0 and dy == 0.0 then dx = S.facing end
    local len = math.sqrt(dx * dx + dy * dy)
    dx, dy = dx / len, dy / len
    S.dash_dx, S.dash_dy = dx, dy
    S.dash_t = DASH_TIME
    S.freeze = DASH_FREEZE
    S.can_dash = false
    if dx ~= 0.0 then S.facing = dx > 0.0 and 1.0 or -1.0 end
    S.vx = dx * DASH_SPEED
    S.vy = dy * DASH_SPEED
    time_hitstop(DASH_FREEZE)
    audio_play("launch", 0.3)
    burst(S.px + PW * 0.5, S.py + PH * 0.5, 12, 150.0, 0.35, 2.5, 0.62, 0.92, 1.0, 0.0)
    add_afterimage(9.0)
    S.dash_count = (S.dash_count or 0.0) + 1.0
end

local function step_player(dt, mx, my, jp, jh, dp)
    if jp then S.buffer = JUMP_BUFFER else S.buffer = S.buffer - dt end
    if S.dash_cool > 0.0 then S.dash_cool = S.dash_cool - dt end

    if dp and S.can_dash and S.dash_cool <= 0.0 then
        start_dash(mx, my)
    end

    if S.freeze > 0.0 then
        S.freeze = S.freeze - dt
        return
    end

    if S.dash_t > 0.0 then
        S.dash_t = S.dash_t - dt
        S.vx = S.dash_dx * DASH_SPEED
        S.vy = S.dash_dy * DASH_SPEED
        S.trail_t = S.trail_t - dt
        if S.trail_t <= 0.0 then
            S.trail_t = 0.035
            add_afterimage(9.0)
            spawn_particle(S.px + PW * 0.5, S.py + PH * 0.5, 0.0, -10.0, 0.3, 2.0, 0.7, 0.95, 1.0, 0.0)
        end
        if S.dash_t <= 0.0 then
            S.vx = S.dash_dx * RUN_SPEED * 1.1
            if S.dash_dy < 0.0 then S.vy = S.dash_dy * DASH_SPEED * 0.55 else S.vy = S.vy * 0.5 end
            S.dash_cool = 0.05
        end
    else
        -- horizontal
        if S.wall_lock > 0.0 then
            S.wall_lock = S.wall_lock - dt
        else
            local target = mx * RUN_SPEED
            local rate
            if math.abs(mx) > 0.1 then
                rate = S.on_ground and GROUND_ACCEL or AIR_ACCEL
            else
                rate = S.on_ground and GROUND_FRICTION or AIR_FRICTION
            end
            if S.vx < target then S.vx = math.min(target, S.vx + rate * dt)
            else S.vx = math.max(target, S.vx - rate * dt) end
        end
        if math.abs(mx) > 0.1 and S.wall_lock <= 0.0 then S.facing = mx > 0.0 and 1.0 or -1.0 end

        -- gravity
        S.vy = math.min(MAX_FALL, S.vy + GRAVITY * dt)

        -- wall slide
        S.wall_slide = false
        if not S.on_ground and S.vy > 0.0 then
            if mx > 0.1 and touching_wall(1.0) then
                S.wall_slide = true
                S.wall_dir = 1.0
            elseif mx < -0.1 and touching_wall(-1.0) then
                S.wall_slide = true
                S.wall_dir = -1.0
            end
        end
        if S.wall_slide then
            if S.vy > WALL_SLIDE_MAX then S.vy = WALL_SLIDE_MAX end
            S.wall_coyote = WALL_COYOTE
            S.dust_t = S.dust_t - dt
            if S.dust_t <= 0.0 then
                S.dust_t = 0.08
                spawn_particle(S.px + (S.wall_dir > 0.0 and PW or 0.0), S.py + PH * 0.6,
                    -S.wall_dir * 20.0, -30.0, 0.35, 2.0, 0.85, 0.9, 1.0, 40.0)
            end
        else
            S.wall_coyote = S.wall_coyote - dt
        end

        -- jump
        local jumped = false
        if S.buffer > 0.0 then
            if S.coyote > 0.0 then
                S.vy = -JUMP_V
                S.coyote = 0.0
                S.buffer = 0.0
                S.cut_used = false
                S.on_ground = false
                jumped = true
                burst(S.px + PW * 0.5, S.py + PH, 5, 50.0, 0.25, 2.0, 0.9, 0.94, 1.0, 30.0)
            elseif S.wall_coyote > 0.0 then
                S.vy = WALL_JUMP_VY
                S.vx = -S.wall_dir * WALL_JUMP_VX
                S.facing = -S.wall_dir
                S.wall_lock = 0.14
                S.wall_coyote = 0.0
                S.buffer = 0.0
                S.cut_used = false
                jumped = true
                S.walljump_count = (S.walljump_count or 0.0) + 1.0
                burst(S.px + (S.wall_dir > 0.0 and PW or 0.0), S.py + PH * 0.5, 6, 70.0, 0.3, 2.0, 0.9, 0.94, 1.0, 20.0)
            end
        end
        if jumped then audio_play("jump", 0.16) end
        if not jh and S.vy < 0.0 and not S.cut_used and S.spring_lock <= 0.0 then
            S.vy = S.vy * JUMP_CUT
            S.cut_used = true
        end
    end
    if S.spring_lock > 0.0 then S.spring_lock = S.spring_lock - dt end

    -- drop through one-ways
    if my > 0.5 and jp then S.drop_t = 0.18 end
    if S.drop_t > 0.0 then S.drop_t = S.drop_t - dt end

    -- integrate with substeps
    local dx, dy = S.vx * dt, S.vy * dt
    local n = math.ceil(math.max(math.abs(dx), math.abs(dy)) / 6.0)
    if n < 1.0 then n = 1.0 end
    local was_ground = S.on_ground
    local landed = false
    for k = 1, math.floor(n) do
        if move_x(dx / n) then
            if S.dash_t > 0.0 and S.dash_dx ~= 0.0 then
                -- dash into wall ends horizontal dash
            end
            S.vx = 0.0
        end
        local r = move_y(dy / n)
        if r > 0.0 then
            if S.vy > 260.0 then
                S.land_squash = 0.12
                burst(S.px + PW * 0.5, S.py + PH, 6, 60.0, 0.3, 2.0, 0.9, 0.94, 1.0, 20.0)
            end
            S.vy = 0.0
            landed = true
        elseif r < 0.0 then
            S.vy = 0.0
        end
    end
    if S.vy >= 0.0 then
        S.on_ground = landed or ground_check()
    else
        S.on_ground = false
    end
    if S.on_ground then
        S.coyote = COYOTE
        if not S.can_dash then
            S.can_dash = true
        end
        if not was_ground then
            -- landed: collect following strawberries
            for i = 1, N_STRAW do
                if S["st_state" .. i] == 1.0 then
                    S["st_state" .. i] = 2.0
                    S.straw_count = S.straw_count + 1.0
                    burst(S.px + PW * 0.5, S.py, 12, 110.0, 0.5, 2.5, 1.0, 0.45, 0.55, 80.0)
                    audio_play("pickup", 0.4)
                end
            end
        end
    else
        S.coyote = S.coyote - dt
    end
end

-- ---------------------------------------------------------------------------
-- objects
-- ---------------------------------------------------------------------------
local function update_objects(dt)
    local cx, cy = S.px + PW * 0.5, S.py + PH * 0.5

    -- spring
    S.spring_t = math.max(0.0, S.spring_t - dt)
    if S.dead <= 0.0 and math.abs(cx - SPRING_X) < 16.0 and S.py + PH >= SPRING_Y - 4.0
        and S.py + PH <= SPRING_Y + 12.0 and S.vy >= -10.0 then
        S.vy = SPRING_V
        S.on_ground = false
        S.can_dash = true
        S.spring_t = 0.25
        S.spring_lock = 0.25
        S.cut_used = true
        S.spring_count = (S.spring_count or 0.0) + 1.0
        audio_play("launch", 0.35)
        burst(SPRING_X, SPRING_Y - 6.0, 8, 90.0, 0.35, 2.0, 1.0, 0.85, 0.4, 60.0)
    end

    -- crystals
    for i = 1, N_CRYS do
        if S["cry_live" .. i] then
            local dx, dy = cx - CRYS_X[i], cy - CRYS_Y[i]
            if dx * dx + dy * dy < 22.0 * 22.0 and S.dead <= 0.0 then
                S["cry_live" .. i] = false
                S["cry_t" .. i] = 2.2
                S.can_dash = true
                S.freeze = 0.04
                time_hitstop(0.04)
                S.crystal_count = (S.crystal_count or 0.0) + 1.0
                burst(CRYS_X[i], CRYS_Y[i], 14, 140.0, 0.5, 3.0, 0.4, 0.95, 0.7, 60.0)
                audio_play("coin", 0.4)
            end
        else
            S["cry_t" .. i] = S["cry_t" .. i] - dt
            if S["cry_t" .. i] <= 0.0 then
                S["cry_live" .. i] = true
            end
        end
    end

    -- crumble blocks
    for i = 1, 3 do
        local st = S["cru_state" .. i]
        if st == 1.0 then
            S["cru_t" .. i] = S["cru_t" .. i] + dt
            if math.floor(S["cru_t" .. i] * 30.0) % 3 == 0 then
                local b = (11 + i - 1) * 5
                spawn_particle(SOLIDS[b + 1] + ((S.frame * 7.0 + i * 13.0) % SOLIDS[b + 3]), SOLIDS[b + 2] + 2.0,
                    0.0, 20.0, 0.4, 2.0, 0.9, 0.93, 1.0, 120.0)
            end
            if S["cru_t" .. i] > 0.55 then
                S["cru_state" .. i] = 2.0
                S["cru_t" .. i] = 0.0
                local b = (11 + i - 1) * 5
                burst(SOLIDS[b + 1] + SOLIDS[b + 3] * 0.5, SOLIDS[b + 2] + 8.0, 10, 80.0, 0.5, 3.0, 0.6, 0.6, 0.75, 200.0)
                audio_play("brick", 0.2)
            end
        elseif st == 2.0 then
            S["cru_t" .. i] = S["cru_t" .. i] + dt
            if S["cru_t" .. i] > 2.5 then
                S["cru_state" .. i] = 0.0
                S["cru_t" .. i] = 0.0
            end
        end
    end

    -- strawberries
    for i = 1, N_STRAW do
        local st = S["st_state" .. i]
        if st == 0.0 then
            local dx, dy = cx - STRAW_X[i], cy - STRAW_Y[i]
            if dx * dx + dy * dy < 22.0 * 22.0 and S.dead <= 0.0 then
                S["st_state" .. i] = 1.0
                audio_play("coin", 0.25)
            end
        elseif st == 1.0 then
            local tx = S.px + PW * 0.5 - S.facing * 22.0
            local ty = S.py - 6.0
            local k = math.min(1.0, dt * 6.0)
            S["st_x" .. i] = S["st_x" .. i] + (tx - S["st_x" .. i]) * k
            S["st_y" .. i] = S["st_y" .. i] + (ty - S["st_y" .. i]) * k
        end
    end

    -- spikes
    if S.dead <= 0.0 then
        for i = 1, N_SPIKES do
            local b = (i - 1) * 4
            local sx, sy, sw = SPIKES[b + 1], SPIKES[b + 2], SPIKES[b + 3]
            if overlaps(S.px + 2.0, S.py + 4.0, PW - 4.0, PH - 4.0, sx, sy - 16.0, sw, 16.0) then
                kill_player()
            end
        end
        if S.py > KILL_Y then kill_player() end
    end

    -- checkpoints
    for i = 2, 5 do
        if cx > CP_X[i] and S.cp < i and S.on_ground then
            S.cp = i + 0.0
            audio_play("clear", 0.2)
        end
    end

    -- goal
    if S.won == 0.0 and cx > GOAL_X - 20.0 and cx < GOAL_X + 60.0 and S.dead <= 0.0 then
        S.won = 1.0
        S.win_t = 0.0
        audio_play("win", 0.45)
        burst(cx, cy - 10.0, 30, 180.0, 1.2, 3.0, 0.95, 0.97, 1.0, 120.0)
    end
    if S.won > 0.0 then
        S.win_t = S.win_t + dt
        if math.floor(S.win_t * 10.0) % 4 == 0 then
            spawn_particle(GOAL_X + 20.0 + math.sin(S.time * 3.0) * 40.0, GOAL_Y - 60.0, 0.0, 30.0, 1.0, 2.0, 1.0, 0.9, 0.6, 10.0)
        end
    end
end

local function update_particles(dt)
    for i = 1, 64 do
        local l = S["p_life" .. i]
        if l > 0.0 then
            S["p_life" .. i] = l - dt
            S["p_x" .. i] = S["p_x" .. i] + S["p_vx" .. i] * dt
            S["p_y" .. i] = S["p_y" .. i] + S["p_vy" .. i] * dt
            S["p_vy" .. i] = S["p_vy" .. i] + S["p_grav" .. i] * dt
        end
    end
    if S.shot == "" then
        for i = 1, 10 do
            if S["a_life" .. i] > 0.0 then S["a_life" .. i] = S["a_life" .. i] - dt end
        end
    end
    -- snowfall (screen-space stored as world offset around camera)
    for i = 1, 40 do
        local k = "sn" .. i
        if S[k .. "y"] == nil then
            S[k .. "x"] = (i * 97.0) % 960.0
            S[k .. "y"] = (i * 53.0) % 540.0
        end
        S[k .. "y"] = S[k .. "y"] + (18.0 + (i % 5) * 8.0) * dt
        S[k .. "x"] = S[k .. "x"] - (12.0 + (i % 3) * 6.0) * dt
        if S[k .. "y"] > 540.0 then S[k .. "y"] = -4.0 end
        if S[k .. "x"] < 0.0 then S[k .. "x"] = 960.0 end
    end
end

local function update_hair(dt)
    local hx = S.px + PW * 0.5 - S.facing * 4.0
    local hy = S.py + 9.0
    if not S.hair_init then
        S.hair_init = true
        for i = 1, 6 do
            S["h_x" .. i] = hx
            S["h_y" .. i] = hy
        end
    end
    S.h_x1 = hx
    S.h_y1 = hy
    for i = 2, 6 do
        local px, py = S["h_x" .. (i - 1)], S["h_y" .. (i - 1)]
        local x, y = S["h_x" .. i], S["h_y" .. i]
        local k = math.min(1.0, dt * (26.0 - i * 2.0))
        local tx = px - S.facing * 4.5 - S.vx * 0.012
        local ty = py + 1.2 + math.sin(S.time * 6.0 + i) * 0.4
        x = x + (tx - x) * k
        y = y + (ty - y) * k
        -- keep segment length
        local ddx, ddy = x - px, y - py
        local d = math.sqrt(ddx * ddx + ddy * ddy)
        if d > 5.0 then
            x = px + ddx / d * 5.0
            y = py + ddy / d * 5.0
        end
        S["h_x" .. i] = x
        S["h_y" .. i] = y
    end
end

-- ---------------------------------------------------------------------------
-- drawing
-- ---------------------------------------------------------------------------
local function draw_parallax(tex, factor, y, w, h, left, vw, tint)
    local off = -(left * factor) % w
    local x = left + off - w
    while x < left + vw do
        sprite_draw_tinted(tex, x, y, w, h, tint, tint, tint, 1.0)
        x = x + w
    end
end

local function draw_background(left, top, vw, vh)
    draw_set_layer(0)
    sprite_draw(S.tex_sky, left, top, vw, vh)
    -- Keep the distant scenery visible throughout the ascent.
    local climb = clampf(-top - 40.0, 0.0, 300.0)
    local mid_y = top + 165.0 - climb * 0.16
    draw_set_layer(1)
    draw_quad(left, mid_y + 300.0, vw, 700.0, 0.176, 0.176, 0.310, 1.0)
    draw_parallax(S.tex_far, 0.15, top + 100.0 - climb * 0.10, 960.0, 380.0, left, vw, 1.0)
    draw_set_layer(2)
    draw_quad(left, mid_y + 320.0, vw, 700.0, 0.176, 0.176, 0.310, 1.0)
    draw_parallax(S.tex_mid, 0.35, mid_y, 960.0, 340.0, left, vw, 0.95)
    draw_set_layer(3)
    draw_parallax(S.tex_ruins, 0.6, top + 265.0 - climb * 0.20, 960.0, 300.0, left, vw, 0.9)
    draw_set_layer(4)
end

local function draw_block(i, left, top, vw, vh)
    if not solid_active(i) then
        local ci = crumble_index_of(i)
        if ci > 0 then
            -- ghost outline while reforming
            local b = (i - 1) * 5
            local t = S["cru_t" .. ci] / 2.5
            if t > 0.6 then
                draw_rect_outline(SOLIDS[b + 1], SOLIDS[b + 2], SOLIDS[b + 3], SOLIDS[b + 4], 0.7, 0.75, 0.9, (t - 0.6) * 1.5)
            end
        end
        return
    end
    local b = (i - 1) * 5
    local sx, sy, sw, sh = SOLIDS[b + 1], SOLIDS[b + 2], SOLIDS[b + 3], SOLIDS[b + 4]
    local kind = SOLIDS[b + 5]
    if sx > left + vw or sx + sw < left or sy > top + vh then return end
    local shake = 0.0
    local ci = crumble_index_of(i)
    if ci > 0 and S["cru_state" .. ci] == 1.0 then
        shake = math.sin(S["cru_t" .. ci] * 70.0) * 1.5
    end
    sx = sx + shake
    if kind == 1.0 then
        local x = sx
        while x < sx + sw - 0.5 do
            local w = math.min(32.0, sx + sw - x)
            sprite_draw_region(S.tex_terrain, 192.0, 0.0, 64.0 * w / 32.0, 64.0, x, sy - 2.0, w, 32.0)
            x = x + w
        end
        return
    end
    if kind == 2.0 then
        sprite_draw_region(S.tex_terrain, 0.0, 64.0, 64.0, 64.0, sx, sy, sw, sh + 6.0)
        return
    end
    -- top snow row
    local x = sx
    while x < sx + sw - 0.5 do
        local w = math.min(32.0, sx + sw - x)
        sprite_draw_region(S.tex_terrain, 0.0, 0.0, 64.0 * w / 32.0, 64.0, x, sy, w, 32.0)
        x = x + w
    end
    local y = sy + 32.0
    local row = 0
    while y < sy + sh - 0.5 do
        local h = math.min(32.0, sy + sh - y)
        x = sx
        while x < sx + sw - 0.5 do
            local w = math.min(32.0, sx + sw - x)
            local src = row >= 2 and 128.0 or 64.0
            sprite_draw_region(S.tex_terrain, src, 0.0, 64.0 * w / 32.0, 64.0 * h / 32.0, x, y, w, h)
            x = x + w
        end
        y = y + h
        row = row + 1
    end
    -- hanging icicles under overhangs? only on bridge undersides skipped
end

local function draw_spikes()
    for i = 1, N_SPIKES do
        local b = (i - 1) * 4
        local sx, sy, sw = SPIKES[b + 1], SPIKES[b + 2], SPIKES[b + 3]
        local x = sx
        while x < sx + sw - 0.5 do
            local w = math.min(32.0, sx + sw - x)
            sprite_draw_region(S.tex_props, 160.0, 0.0, w, 32.0, x, sy - 32.0, w, 32.0)
            x = x + w
        end
    end
end

local function draw_props()
    -- lanterns at checkpoints
    for i = 1, 5 do
        local lx = CP_RX[i] - 40.0
        if i == 1 then lx = CP_RX[i] + 80.0 end
        local ly = CP_RY[i]
        draw_quad(lx - 12.0, ly - 78.0, 5.0, 78.0, 0.22, 0.20, 0.32, 1.0)
        draw_quad(lx - 12.0, ly - 78.0, 23.0, 4.0, 0.28, 0.25, 0.39, 1.0)
        draw_quad(lx - 13.0, ly - 80.0, 25.0, 2.0, 0.65, 0.70, 0.86, 1.0)
        draw_quad(lx - 17.0, ly - 5.0, 15.0, 5.0, 0.20, 0.18, 0.30, 1.0)
        draw_set_blend(1)
        sprite_draw_tinted(S.tex_glow, lx - 29.0, ly - 101.0, 80.0, 80.0, 1.0, 0.7, 0.35, 0.35)
        draw_set_blend(0)
        sprite_draw_region(S.tex_props, 192.0, 0.0, 32.0, 32.0, lx - 3.0, ly - 74.0, 28.0, 28.0)
    end
    -- spring
    local comp = S.spring_t > 0.12 and 32.0 or 0.0
    sprite_draw_region(S.tex_props, comp, 0.0, 32.0, 32.0, SPRING_X - 16.0, SPRING_Y - 30.0, 32.0, 32.0)
    -- crystals
    for i = 1, N_CRYS do
        local bob = math.sin(S.time * 2.5 + i) * 3.0
        if S["cry_live" .. i] then
            draw_set_blend(1)
            sprite_draw_tinted(S.tex_glow, CRYS_X[i] - 30.0, CRYS_Y[i] - 30.0 + bob, 60.0, 60.0, 0.3, 0.9, 0.65, 0.45)
            draw_set_blend(0)
            sprite_draw_region(S.tex_props, 64.0, 0.0, 32.0, 32.0, CRYS_X[i] - 16.0, CRYS_Y[i] - 16.0 + bob, 32.0, 32.0)
        else
            local pulse = 0.5 + 0.5 * math.sin(S.time * 8.0)
            sprite_draw_region(S.tex_props, 96.0, 0.0, 32.0, 32.0, CRYS_X[i] - 16.0, CRYS_Y[i] - 16.0 + bob, 32.0, 32.0)
            draw_circle_outline(CRYS_X[i], CRYS_Y[i] + bob, 18.0 + pulse * 3.0, 16, 0.6, 0.95, 0.8, 0.25 + pulse * 0.3)
        end
    end
    -- strawberries
    for i = 1, N_STRAW do
        if S["st_state" .. i] < 2.0 then
            local bob = S["st_state" .. i] == 0.0 and math.sin(S.time * 3.0 + i * 1.3) * 3.0 or 0.0
            sprite_draw_region(S.tex_props, 128.0, 0.0, 32.0, 32.0, S["st_x" .. i] - 14.0, S["st_y" .. i] - 14.0 + bob, 28.0, 28.0)
        end
    end
    -- summit camp
    draw_set_blend(1)
    sprite_draw_tinted(S.tex_glow, GOAL_X - 50.0, GOAL_Y - 80.0, 140.0, 120.0, 1.0, 0.62, 0.3, 0.55)
    draw_set_blend(0)
    local ff = math.floor(S.time * 8.0) % 2
    sprite_draw_region(S.tex_props, ff * 32.0, 32.0, 32.0, 32.0, GOAL_X - 16.0, GOAL_Y - 36.0, 36.0, 36.0)
    sprite_draw_region(S.tex_props, 64.0, 32.0, 32.0, 32.0, GOAL_X + 40.0, GOAL_Y - 72.0, 54.0, 72.0)
    -- Weathered summit cairn and small snow-covered rocks.
    local gx = GOAL_X + 170.0
    draw_quad(gx - 24.0, GOAL_Y - 12.0, 48.0, 12.0, 0.13, 0.13, 0.25, 1.0)
    draw_quad(gx - 24.0, GOAL_Y - 15.0, 48.0, 3.0, 0.57, 0.62, 0.80, 1.0)
    draw_quad(gx - 16.0, GOAL_Y - 27.0, 32.0, 12.0, 0.16, 0.16, 0.29, 1.0)
    draw_quad(gx - 16.0, GOAL_Y - 30.0, 32.0, 3.0, 0.57, 0.62, 0.80, 1.0)
    draw_quad(gx - 8.0, GOAL_Y - 41.0, 16.0, 11.0, 0.18, 0.18, 0.32, 1.0)
    draw_quad(gx - 8.0, GOAL_Y - 44.0, 16.0, 3.0, 0.65, 0.69, 0.86, 1.0)
end

local function pose_frame()
    if S.dash_t > 0.0 or S.freeze > 0.0 then return 9 end
    if S.wall_slide then return 8 end
    if not S.on_ground then
        if S.vy < -20.0 then return 6 end
        return 7
    end
    if math.abs(S.vx) > 15.0 then
        return 2 + math.floor(S.anim_t * 10.0) % 4
    end
    return math.floor(S.anim_t * 2.0) % 2
end

local function draw_hero_at(frame, x, y, face, r, g, b, a)
    -- sprite 32x40, physics box 14x28: centre horizontally, feet aligned
    local dx = x + PW * 0.5 - 16.0
    local dy = y + PH - 39.0
    anim_set_frame(S.hero_anim, frame)
    -- tint via anim? anim_draw_flip has no tint; draw normal then overlay
    anim_draw_flip(S.hero_anim, dx, dy, 32.0, 40.0, face < 0.0, false)
end

local function hair_color()
    if S.can_dash then return 0.93, 0.33, 0.42 end
    return 0.45, 0.85, 0.98
end

local function draw_hair(r, g, b, a)
    for i = 5, 1, -1 do
        local x0, y0 = S["h_x" .. i], S["h_y" .. i]
        local x1, y1 = S["h_x" .. (i + 1)], S["h_y" .. (i + 1)]
        local w = 6.0 - i * 0.7
        draw_line(x0, y0, x1, y1, r, g, b, a)
        draw_line(x0, y0 + 1.0, x1, y1 + 1.0, r, g, b, a)
        draw_quad(x0 - w * 0.5, y0 - w * 0.5, w, w, r, g, b, a)
    end
end

local function draw_afterimages()
    for i = 1, 10 do
        local l = S["a_life" .. i]
        if l > 0.0 then
            local a = l / 0.32
            local x = S["a_x" .. i] + PW * 0.5 - 16.0
            local y = S["a_y" .. i] + PH - 39.0
            local f = 0.0
            if S["a_face" .. i] < 0.0 then f = 1.0 end
            sprite_draw_flip_tinted(S.tex_hero, math.floor(S["a_pose" .. i]) * 32.0, 0.0, 32.0, 40.0,
                x, y, 32.0, 40.0, f, 0.0, 0.65, 0.90, 1.0, 0.85 * a)
        end
    end
end

local function draw_particles()
    for i = 1, 64 do
        local l = S["p_life" .. i]
        if l > 0.0 then
            local a = l / S["p_max" .. i]
            local s = S["p_size" .. i]
            draw_quad(S["p_x" .. i], S["p_y" .. i], s, s, S["p_r" .. i], S["p_g" .. i], S["p_b" .. i], a)
        end
    end
end

local function draw_snow(left, top)
    for i = 1, 40 do
        local k = "sn" .. i
        local s = 1.0 + (i % 3) * 0.7
        draw_quad(left + S[k .. "x"], top + S[k .. "y"], s, s, 0.92, 0.95, 1.0, 0.55)
    end
end

local function draw_hud(left, top, vw, vh)
    draw_set_layer(10)
    local r, g, b = hair_color()
    draw_quad(left + 12.0, top + 10.0, 490.0, 68.0, 0.03, 0.035, 0.10, 0.78)
    sprite_draw_region(S.tex_props, 128.0, 0.0, 32.0, 32.0, left + 22.0, top + 16.0, 26.0, 26.0)
    draw_set_layer(11)
    draw_text("STRAWBERRIES " .. math.floor(S.straw_count) .. "/" .. N_STRAW, left + 54.0, top + 18.0, 0.6, 1.0, 0.65, 0.70, 1.0)
    draw_set_layer(10)
    draw_quad(left + 260.0, top + 24.0, 12.0, 12.0, r, g, b, 1.0)
    local dash_label = "DASH READY"
    if not S.can_dash then dash_label = "DASH SPENT" end
    draw_set_layer(11)
    draw_text(dash_label, left + 282.0, top + 21.0, 0.48, 0.88, 0.91, 1.0, 1.0)
    draw_text("A/D MOVE   SPACE/Z JUMP   J/X/SHIFT DASH   R RESTART", left + 24.0, top + 51.0, 0.45, 0.80, 0.84, 0.96, 1.0)
    draw_set_layer(10)
    local bx = vw - 132.0
    local mx, my = input_mouse_x(), input_mouse_y()
    local hover = mx >= bx and mx <= bx + 120.0 and my >= 12.0 and my <= 44.0
    if hover then
        draw_quad(left + bx, top + 12.0, 120.0, 32.0, 0.20, 0.22, 0.38, 0.92)
    else
        draw_quad(left + bx, top + 12.0, 120.0, 32.0, 0.08, 0.09, 0.21, 0.85)
    end
    draw_rect_outline(left + bx, top + 12.0, 120.0, 32.0, 0.48, 0.52, 0.72, 0.85)
    draw_set_layer(11)
    draw_text("RESTART", left + bx + (120.0 - text_width("RESTART", 0.5)) * 0.5, top + 18.0, 0.5, 0.90, 0.92, 1.0, 1.0)
    draw_set_layer(10)
    if hover and input_mouse_pressed(0) then S.restart_clicked = true end
    if S.won > 0.0 then
        local banner = "SUMMIT REACHED!"
        local w = text_width(banner, 1.4)
        draw_quad(left + vw * 0.5 - 270.0, top + vh * 0.19, 540.0, 106.0, 0.03, 0.035, 0.10, 0.78)
        draw_set_layer(11)
        draw_text(banner, left + vw * 0.5 - w * 0.5, top + vh * 0.19 + 12.0, 1.4, 1.0, 0.86, 0.55, 1.0)
        local sub = "STRAWBERRIES " .. math.floor(S.straw_count) .. "/" .. N_STRAW .. "   DEATHS " .. math.floor(S.deaths)
        local w2 = text_width(sub, 0.7)
        draw_text(sub, left + vw * 0.5 - w2 * 0.5, top + vh * 0.19 + 64.0, 0.7, 0.9, 0.93, 1.0, 1.0)
    end
end

-- ---------------------------------------------------------------------------
-- preview shots: place the hero for a staged screenshot
-- ---------------------------------------------------------------------------
local function apply_shot(mode)
    local function place(x, feet, face)
        S.px = x
        S.py = feet - PH
        S.vx, S.vy = 0.0, 0.0
        S.facing = face
        S.hair_init = false
    end
    if mode == "intro" then
        place(400.0, 470.0, 1.0)
    elseif mode == "wall" then
        place(1664.0 - PW, 300.0, 1.0)
        S.vx = 0.0
        S.vy = 40.0
        S.on_ground = false
    elseif mode == "dash" then
        place(2190.0, 150.0, 1.0)
        S.can_dash = false
        S.dash_t = 0.08
        S.dash_dx = 1.0
        S.dash_dy = -0.2
        S.vx = 400.0
        for k = 1, 4 do
            local i = k
            S["a_x" .. i] = 2190.0 - k * 34.0
            S["a_y" .. i] = 150.0 - PH + k * 5.0
            S["a_life" .. i] = 0.3 - k * 0.05
            S["a_pose" .. i] = 9.0
            S["a_face" .. i] = 1.0
        end
    elseif mode == "crystal" then
        place(2560.0, 190.0, 1.0)
    elseif mode == "summit" then
        place(5060.0, 90.0, 1.0)
        S.won = 1.0
        S.win_t = 0.5
        S.straw_count = 3.0
    end
    cam_reset()
end

-- ---------------------------------------------------------------------------
-- mechanics self-test (PLATFORMER_TEST=1): scripted inputs, logs PASS/FAIL
-- ---------------------------------------------------------------------------
local function test_drive()
    local mx, my, jp, jh, dp = 0.0, 0.0, false, false, false
    local f = S.frame
    local cx = S.px + PW * 0.5
    -- phase timeline by frames
    if f < 30 then
        -- idle
    elseif f < 40 then
        -- dash right
        if f == 31 then dp = true end
        mx = 1.0
    elseif f < 50 then
        if f == 41 then
            log_info("PTEST dash_used=" .. tostring((S.dash_count or 0.0) >= 1.0) .. " dash_spent=" .. tostring(not S.can_dash or S.dash_t > 0.0))
        end
    elseif f == 50 then
        -- teleport to chimney floor
        S.px = 1600.0
        S.py = 470.0 - PH
        S.vx, S.vy = 0.0, 0.0
    elseif f < 200 then
        -- wall jump climb
        mx = 1.0
        if S.wall_slide then jp = true S.jump_hold_ai = 24.0 end
        if S.on_ground and f > 56 then jp = true jh = true end
        if S.wall_dir > 0.0 then mx = -1.0 elseif S.wall_dir < 0.0 then mx = 1.0 end
        if S.on_ground then mx = 1.0 end
        if cx > 1664.0 and S.on_ground then mx = 0.0 end
        jh = S.jump_hold_ai > 0.0 or S.wall_slide
        if S.jump_hold_ai > 0.0 then S.jump_hold_ai = S.jump_hold_ai - 1.0 end
    elseif f == 200 then
        log_info("PTEST walljumps=" .. math.floor(S.walljump_count or 0.0) .. " x=" .. math.floor(cx) .. " feet=" .. math.floor(S.py + PH))
        -- spring
        S.px = SPRING_X - PW * 0.5
        S.py = SPRING_Y - PH - 30.0
        S.vx, S.vy = 0.0, 60.0
        S.can_dash = false
    elseif f < 280 then
        if f == 276 then
            log_info("PTEST pos=" .. math.floor(S.px) .. "," .. math.floor(S.py) .. " vy=" .. math.floor(S.vy) .. " st=" .. math.floor(S.st_state1) .. " dead=" .. tostring(S.dead) .. " springs=" .. math.floor(S.spring_count or 0.0) .. " dash_restored=" .. tostring(S.can_dash) .. " vy=" .. math.floor(S.vy))
        end
    elseif f == 280 then
        -- crystal: dash to spend, then touch crystal
        S.px = CRYS_X[1] - 60.0
        S.py = CRYS_Y[1] - PH * 0.5
        S.vx, S.vy = 0.0, 0.0
    elseif f < 340 then
        if f == 282 then dp = true mx = 1.0 end
        mx = 1.0
        if f == 336 then
            log_info("PTEST pos=" .. math.floor(S.px) .. "," .. math.floor(S.py) .. " crystals=" .. math.floor(S.crystal_count or 0.0) .. " can_dash=" .. tostring(S.can_dash))
        end
    elseif f == 340 then
        -- strawberry
        S.px = STRAW_X[1] - PW * 0.5
        S.py = STRAW_Y[1] - PH * 0.5
        S.vx, S.vy = 0.0, 0.0
    elseif f < 460 then
        -- fall to ground and land
        if f == 456 then
            log_info("PTEST pos=" .. math.floor(S.px) .. "," .. math.floor(S.py) .. " ground=" .. tostring(S.on_ground) .. " strawberries=" .. math.floor(S.straw_count) .. " state=" .. math.floor(S.st_state1))
        end
    elseif f == 460 then
        -- spikes
        S.px = 3400.0
        S.py = 470.0 - PH - 20.0
        S.vx, S.vy = 0.0, 0.0
    elseif f < 560 then
        if f == 550 then
            log_info("PTEST deaths=" .. math.floor(S.deaths) .. " respawn_x=" .. math.floor(S.px) .. " cp=" .. math.floor(S.cp))
        end
    elseif f == 600 then
        S.dead = 0.0
        S.px = GOAL_X
        S.py = GOAL_Y - PH
        S.vx, S.vy = 0.0, 0.0
    elseif f == 630 then
        log_info("PTEST won=" .. math.floor(S.won))
    end
    return mx, my, jp, jh, dp
end

local function update_body(dt)
    if S.seeded == nil then
        S.seeded = true
        reset_state()
    end
    if not S.inited then
        S.inited = true
        S.map_id = map_load("assets/platformer.json")
        S.tex_sky = sprite_load("assets/art/platformer_sky.png")
        S.tex_far = sprite_load("assets/art/platformer_peaks_far.png")
        S.tex_mid = sprite_load("assets/art/platformer_peaks_mid.png")
        S.tex_ruins = sprite_load("assets/art/platformer_ruins.png")
        S.tex_terrain = sprite_load_nearest("assets/art/platformer_terrain.png")
        S.tex_hero = sprite_load_nearest("assets/art/platformer_hero.png")
        S.tex_props = sprite_load_nearest("assets/art/platformer_props.png")
        S.tex_glow = sprite_load("assets/art/glow.png")
        S.hero_anim = anim_create()
        for i = 0, 9 do
            anim_frame(S.hero_anim, S.tex_hero, i * 32.0, 0.0, 32.0, 40.0)
        end
        anim_pause(S.hero_anim)
        S.shot = os.getenv("PLATFORMER_SHOT") or ""
        S.test = os.getenv("PLATFORMER_TEST") or ""
        respawn()
        audio_music("music", 0.18, 0.0)
        if S.shot ~= "" then apply_shot(S.shot) end
    end

    S.frame = S.frame + 1.0
    local frozen_shot = S.shot ~= ""

    if S.dead > 0.0 then
        S.dead = S.dead - dt
        if S.dead <= 0.0 then respawn() end
    else
        local mx, my, jp, jh, dp = read_input()
        if ATTRACT then
            mx, my, jp, jh, dp = ai_pilot()
        end
        if S.test ~= "" then
            mx, my, jp, jh, dp = test_drive()
        end
        if input_key_pressed("r") then full_restart() end
        if not frozen_shot then
            step_player(dt, mx, my, jp, jh, dp)
            update_objects(dt)
        elseif S.shot == "wall" then
            S.wall_slide = true
            S.wall_dir = 1.0
        end
    end

    S.time = S.time + dt
    S.anim_t = S.anim_t + dt
    S.land_squash = math.max(0.0, S.land_squash - dt)
    S.spring_t = S.spring_t
    update_particles(dt)
    update_hair(dt)

    local vw, vh = camera_viewport_w(), camera_viewport_h()
    cam_update(dt)
    local left = camera_x()
    local top = camera_y()

    draw_background(left, top, vw, vh)
    for i = 1, N_SOLIDS do
        draw_block(i, left, top, vw, vh)
    end
    draw_set_layer(5)
    draw_spikes()
    draw_props()
    draw_set_layer(6)
    draw_afterimages()
    draw_set_layer(7)
    local hr, hg, hb = hair_color()
    if S.dead <= 0.0 then
        draw_hair(hr, hg, hb, 1.0)
        draw_set_layer(8)
        draw_hero_at(pose_frame(), S.px, S.py, S.facing, 1.0, 1.0, 1.0, 1.0)
    end
    draw_set_layer(9)
    draw_particles()
    draw_snow(left, top)
    draw_hud(left, top, vw, vh)
    draw_set_layer(0)
    return 0
end

function update(dt)
    ui_begin()
    local result = update_body(dt)
    ui_end()
    if S.restart_clicked then
        S.restart_clicked = false
        full_restart()
    end
    return result
end
