-- fake2d breakout sample -- neon arcade brick breaker.
--
-- Move: arrow keys or mouse. Launch / restart: space, enter or left click.
-- update(dt) runs once per frame. Persistent state lives in plain numbers
-- (FakeLua's per-frame arena reset frees script tables and other heap
-- objects at the frame boundary), while all per-frame tables are rebuilt
-- from scratch every frame -- allocation is free, garbage is zero.

local W, H = 960, 540

local COLS, ROWS = 10, 5
local BW, BH, GAP = 80, 24, 6
local LEFT = (W - (COLS * BW + (COLS - 1) * GAP)) * 0.5
local TOP = 84

local WALL_L, WALL_R, WALL_T = 22, 938, 58

local PADDLE_W, PADDLE_H, PADDLE_Y = 124, 16, 496
local WIDE_W = 188
local PADDLE_SPEED = 640
local BALL_R = 8
local BASE_SPEED = 380
local MAX_SPEED = 660
local MAX_BALLS = 3
local TRAIL = 12
local MAX_CAPS = 6
local MAX_POPS = 10
local MAX_RINGS = 8

-- brick kinds
local BR_NONE, BR_NORMAL, BR_ARMOR, BR_CRACK, BR_BOMB = 0, 1, 2, 3, 4

-- capsule kinds
local PU_WIDE, PU_MULTI, PU_FIRE, PU_SLOW, PU_LIFE = 1, 2, 3, 4, 5

-- popup kinds
local POP_SCORE, POP_COMBO, POP_WIDE, POP_MULTI, POP_FIRE = 1, 2, 3, 4, 5
local POP_SLOW, POP_LIFE, POP_BOOM, POP_CRACK = 6, 7, 8, 9

-- state codes (persistent strings are avoided; numbers survive arena resets)
local ST_READY, ST_PLAY, ST_OVER, ST_WIN, ST_CLEAR = 1, 2, 3, 4, 5

-- Persistent state rules (details in docs/SCRIPTING.md): file-level locals are
-- const bindings, so anything that changes across frames lives in a host-side
-- NativeObject whose fields read and write like an ordinary table. Per-frame
-- tables stay the arena's business and are rebuilt every frame. Per-item state
-- uses flat fields ("bk3"), never a table stored on the object.
local S = new_global_obj("breakout", "state")

-- Hand-designed stages, 5 rows x 10 columns: "." empty, "1" neon, "2" armor,
-- "3" bomb core.
local function stage_rows(stage)
    if stage == 2 then
        return {"2213313122", "2.111111.2", "1133113311", ".11111111.", "2..1111..2"}
    end
    if stage == 3 then
        return {"..113311..", ".11333311.", "1113223111", ".11333311.", "2.111111.2"}
    end
    return {"1111111111", ".11111111.", "1111111111", ".11111111.", "1111111111"}
end

-- Row palettes: highly saturated neon, one hue per row.
local function row_color(row)
    if row == 0 then return 1.00, 0.30, 0.42 end
    if row == 1 then return 1.00, 0.55, 0.18 end
    if row == 2 then return 1.00, 0.86, 0.25 end
    if row == 3 then return 0.25, 0.95, 0.55 end
    return 0.25, 0.78, 1.00
end

local function brick_x(i)
    return LEFT + (i % COLS) * (BW + GAP)
end

local function brick_y(i)
    return TOP + math.floor(i / COLS) * (BH + GAP)
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

--- Seed every field the logic tests numerically: an unset NativeObject field
--- reads back nil, and "tex == 0" is how the asset loader detects "not yet".
local function reset_state()
    S.brick_tex = 0
    S.paddle_tex = 0
    S.ball_tex = 0
    S.coin_tex = 0
    S.bg_tex = 0
    S.coin_anim = 0
    S.spark_fx = 0
    S.dust_fx = 0
    S.state = ST_READY
    S.score = 0
    S.best = 0
    S.lives = 3
    S.stage = 1
    S.loop = 0
    S.combo = 0
    S.max_combo = 0
    S.combo_pop = 0
    S.paddle_x = W * 0.5
    S.paddle_w = PADDLE_W
    S.paddle_hit = 0
    S.pad_spot_x = 0
    S.mouse_x = -1.0
    S.wait_frames = 0
    S.time = 0
    S.fire_t = 0
    S.slow_t = 0
    S.wide_t = 0
    S.clear_t = 0
    S.launch_count = 0
    for b = 0, MAX_BALLS - 1 do
        S["bon" .. b] = 0
        S["bx" .. b] = W * 0.5
        S["by" .. b] = PADDLE_Y - BALL_R - 1
        S["bvx" .. b] = 0.0
        S["bvy" .. b] = 0.0
        S["bsp" .. b] = BASE_SPEED
        S["bth" .. b] = 0
        for k = 0, TRAIL - 1 do
            S["trx" .. b .. "_" .. k] = W * 0.5
            S["try" .. b .. "_" .. k] = PADDLE_Y - BALL_R - 1
        end
    end
    for i = 0, COLS * ROWS - 1 do
        S["bk" .. i] = 0
        S["bflash" .. i] = 0
    end
    for c = 0, MAX_CAPS - 1 do
        S["con" .. c] = 0
        S["cx" .. c] = 0
        S["cy" .. c] = 0
        S["ck" .. c] = 0
    end
    for p = 0, MAX_POPS - 1 do
        S["pon" .. p] = 0
        S["pt" .. p] = 0
        S["pk" .. p] = 0
        S["pv" .. p] = 0
        S["px" .. p] = 0
        S["py" .. p] = 0
    end
    for r = 0, MAX_RINGS - 1 do
        S["ron" .. r] = 0
        S["rt" .. r] = 0
    end
    S.bricks_alive = 0
end

local function load_stage(stage)
    local rows = stage_rows(stage)
    local alive = 0
    for r = 0, ROWS - 1 do
        local line = rows[r + 1]
        for c = 0, COLS - 1 do
            local ch = string.sub(line, c + 1, c + 1)
            local k = BR_NONE
            if ch == "1" then k = BR_NORMAL end
            if ch == "2" then k = BR_ARMOR end
            if ch == "3" then k = BR_BOMB end
            local i = r * COLS + c
            S["bk" .. i] = k
            S["bflash" .. i] = 0
            if k ~= BR_NONE then alive = alive + 1 end
        end
    end
    S.bricks_alive = alive
end

local function clear_effects()
    for c = 0, MAX_CAPS - 1 do S["con" .. c] = 0 end
    S.fire_t = 0
    S.slow_t = 0
    S.wide_t = 0
end

local function clear_trail(b)
    for k = 0, TRAIL - 1 do
        S["trx" .. b .. "_" .. k] = S["bx" .. b]
        S["try" .. b .. "_" .. k] = S["by" .. b]
    end
    S["bth" .. b] = 0
end

local function stage_speed()
    return BASE_SPEED + (S.stage - 1) * 18 + S.loop * 30
end

local function stick_ball()
    for b = 0, MAX_BALLS - 1 do S["bon" .. b] = 0 end
    S.bon0 = 1
    S.bx0 = S.paddle_x
    S.by0 = PADDLE_Y - BALL_R - 2
    S.bvx0 = 0.0
    S.bvy0 = 0.0
    S.bsp0 = stage_speed()
    clear_trail(0)
end

local function start_game()
    if S.score > S.best then S.best = S.score end
    S.score = 0
    S.lives = 3
    S.stage = 1
    S.loop = 0
    S.combo = 0
    S.max_combo = 0
    S.paddle_x = W * 0.5
    S.paddle_w = PADDLE_W
    S.state = ST_READY
    S.wait_frames = 0
    clear_effects()
    load_stage(1)
    stick_ball()
end

-- Shipped art first, host-painted placeholder second: the demo still runs on a
-- checkout that has no assets/arcade folder.
local function load_art(art, fallback)
    local t = sprite_load(art)
    if t == 0 then t = sprite_load(fallback) end
    return t
end

local function ensure_assets()
    if S.brick_tex == 0 then
        S.brick_tex = load_art("assets/arcade/brick.png", "assets/brick.png")
        S.paddle_tex = load_art("assets/arcade/paddle.png", "assets/paddle.png")
        S.ball_tex = load_art("assets/arcade/ball.png", "assets/ball.png")
        S.coin_tex = load_art("assets/arcade/coin.png", "assets/coin.png")
        S.bg_tex = sprite_load("assets/arcade/bg.png")

        -- Spinning coin: four equal frames packed side by side in one strip,
        -- which covers both the shipped 128x32 sheet and the 64x16 placeholder.
        local fw = sprite_width(S.coin_tex)
        if fw ~= 0 then fw = fw / 4 end
        S.coin_anim = anim_create()
        if fw > 0 then
            for i = 0, 3 do
                anim_frame(S.coin_anim, S.coin_tex, i * fw, 0, fw, fw)
            end
            anim_fps(S.coin_anim, 9)
            anim_loop(S.coin_anim, true)
            anim_play(S.coin_anim)
        end

        -- Debris emitter: chunky shards with gravity.
        S.spark_fx = part_create()
        part_set_lifetime(S.spark_fx, 0.3, 0.7)
        part_set_speed(S.spark_fx, 90, 300)
        part_set_direction(S.spark_fx, -1.57, 3.14)
        part_set_size(S.spark_fx, 7, 0)
        part_set_gravity(S.spark_fx, 0, 460)
        part_set_drag(S.spark_fx, 1.6)
        part_set_spin(S.spark_fx, 10)
        part_set_color(S.spark_fx, 1, 1, 1, 1, 0)

        -- Spark emitter: small, fast, weightless glints for impacts.
        S.dust_fx = part_create()
        part_set_lifetime(S.dust_fx, 0.12, 0.32)
        part_set_speed(S.dust_fx, 60, 220)
        part_set_direction(S.dust_fx, -1.57, 3.14)
        part_set_size(S.dust_fx, 3.5, 0)
        part_set_gravity(S.dust_fx, 0, 0)
        part_set_drag(S.dust_fx, 3.0)
        part_set_spin(S.dust_fx, 0)
        part_set_color(S.dust_fx, 1, 1, 1, 1, 0)
    end
end

-- ---------------------------------------------------------------- effects

local function add_pop(kind, value, x, y)
    local slot = -1
    local oldest = 1e9
    for p = 0, MAX_POPS - 1 do
        if S["pon" .. p] == 0 then
            slot = p
            break
        end
        if S["pt" .. p] < oldest then
            oldest = S["pt" .. p]
            slot = p
        end
    end
    S["pon" .. slot] = 1
    S["pt" .. slot] = 1.0
    S["pk" .. slot] = kind
    S["pv" .. slot] = value
    S["px" .. slot] = x
    S["py" .. slot] = y
end

local function add_ring(x, y, max_r, life, r, g, b)
    local slot = 0
    local oldest = 1e9
    for i = 0, MAX_RINGS - 1 do
        if S["ron" .. i] == 0 then
            slot = i
            break
        end
        if S["rt" .. i] < oldest then
            oldest = S["rt" .. i]
            slot = i
        end
    end
    S["ron" .. slot] = 1
    S["rt" .. slot] = life
    S["rlife" .. slot] = life
    S["rx" .. slot] = x
    S["ry" .. slot] = y
    S["rmax" .. slot] = max_r
    S["rr" .. slot] = r
    S["rg" .. slot] = g
    S["rb" .. slot] = b
end

local function spawn_capsule(x, y)
    for c = 0, MAX_CAPS - 1 do
        if S["con" .. c] == 0 then
            local roll = rng_float()
            local k = PU_WIDE
            if roll >= 0.26 and roll < 0.48 then k = PU_MULTI end
            if roll >= 0.48 and roll < 0.70 then k = PU_FIRE end
            if roll >= 0.70 and roll < 0.90 then k = PU_SLOW end
            if roll >= 0.90 then k = PU_LIFE end
            S["con" .. c] = 1
            S["cx" .. c] = x
            S["cy" .. c] = y
            S["ck" .. c] = k
            return
        end
    end
end

-- ------------------------------------------------------------ ball helpers

local function ball_speed_scale()
    if S.slow_t > 0 then return 0.72 end
    return 1.0
end

local function set_ball_velocity(b, angle)
    local sp = S["bsp" .. b] * ball_speed_scale()
    S["bvx" .. b] = sp * math.sin(angle)
    S["bvy" .. b] = -math.abs(sp * math.cos(angle))
end

local function rescale_ball(b)
    local vx = S["bvx" .. b]
    local vy = S["bvy" .. b]
    local len = math.sqrt(vx * vx + vy * vy)
    if len > 0.001 then
        local sp = S["bsp" .. b] * ball_speed_scale()
        S["bvx" .. b] = vx / len * sp
        S["bvy" .. b] = vy / len * sp
    end
end

-- Keep the trajectory readable: never let a ball travel nearly horizontally.
local function fix_flat(b)
    local vx = S["bvx" .. b]
    local vy = S["bvy" .. b]
    local sp = math.sqrt(vx * vx + vy * vy)
    if sp < 1 then return end
    local min_vy = sp * 0.28
    if math.abs(vy) < min_vy then
        if vy < 0 then vy = -min_vy else vy = min_vy end
        local sx = 1
        if vx < 0 then sx = -1 end
        vx = sx * math.sqrt(math.max(sp * sp - vy * vy, 0))
        S["bvx" .. b] = vx
        S["bvy" .. b] = vy
    end
end

local function launch_angle()
    return ((S.paddle_x / W) - 0.5) * 0.9
end

local function launch()
    S.state = ST_PLAY
    S.launch_count = S.launch_count + 1
    S.bon0 = 1
    S.bsp0 = stage_speed()
    set_ball_velocity(0, launch_angle())
    clear_trail(0)
    audio_play("launch", 0.35)
end

local function active_balls()
    local n = 0
    for b = 0, MAX_BALLS - 1 do
        if S["bon" .. b] == 1 then n = n + 1 end
    end
    return n
end

local function spawn_extra_ball(src, angle)
    for b = 0, MAX_BALLS - 1 do
        if S["bon" .. b] == 0 then
            S["bon" .. b] = 1
            S["bx" .. b] = S["bx" .. src]
            S["by" .. b] = S["by" .. src]
            S["bsp" .. b] = S["bsp" .. src]
            local sp = S["bsp" .. b] * ball_speed_scale()
            S["bvx" .. b] = sp * math.sin(angle)
            S["bvy" .. b] = -math.abs(sp * math.cos(angle))
            clear_trail(b)
            return
        end
    end
end

-- ------------------------------------------------------------ brick damage

local function destroy_brick(i, chained)
    local k = S["bk" .. i]
    if k == BR_NONE then return end
    local row = math.floor(i / COLS)
    local cx = brick_x(i) + BW * 0.5
    local cy = brick_y(i) + BH * 0.5
    S["bk" .. i] = BR_NONE
    S.bricks_alive = S.bricks_alive - 1

    if not chained then
        S.combo = S.combo + 1
        if S.combo > S.max_combo then S.max_combo = S.combo end
        S.combo_pop = 1.0
    end
    local mult = S.combo
    if mult > 8 then mult = 8 end
    if mult < 1 then mult = 1 end
    local base = (ROWS - row) * 10
    if k == BR_ARMOR or k == BR_CRACK then base = base * 2 end
    if k == BR_BOMB then base = base * 3 end
    if chained then base = math.floor(base * 0.5) end
    local gained = base * mult
    S.score = S.score + gained
    if S.score > S.best then S.best = S.score end
    log_number(S.score)

    local pr, pg, pb = row_color(row)
    if k == BR_BOMB then pr, pg, pb = 1.0, 0.55, 0.2 end
    part_set_color(S.spark_fx, pr, pg, pb, 1.0, 0.0)
    part_emit(S.spark_fx, 12, cx, cy)
    part_set_color(S.dust_fx, 1.0, 1.0, 1.0, 0.9, 0.0)
    part_emit(S.dust_fx, 6, cx, cy)
    add_ring(cx, cy, 46, 0.32, pr, pg, pb)
    add_pop(POP_SCORE, gained, cx, cy - 6)
    if not chained and S.combo >= 3 and S.combo % 2 == 1 then
        add_pop(POP_COMBO, S.combo, cx, cy - 30)
    end
    audio_play("brick", 0.4)
    camera_shake(0.10 + math.min(S.combo, 8) * 0.008)

    if not chained and k ~= BR_BOMB and rng_chance(0.17) then
        spawn_capsule(cx, cy)
    end

    if k == BR_BOMB then
        add_ring(cx, cy, 150, 0.55, 1.0, 0.6, 0.2)
        add_ring(cx, cy, 100, 0.4, 1.0, 0.95, 0.6)
        add_pop(POP_BOOM, 0, cx, cy - 28)
        camera_shake(0.55)
        audio_play("lose", 0.25)
        local col = i % COLS
        for dr = -1, 1 do
            for dc = -1, 1 do
                local rr = row + dr
                local cc = col + dc
                if (dr ~= 0 or dc ~= 0) and rr >= 0 and rr < ROWS and cc >= 0 and cc < COLS then
                    local j = rr * COLS + cc
                    if S["bk" .. j] ~= BR_NONE then
                        if S["bk" .. j] == BR_ARMOR then
                            S["bk" .. j] = BR_CRACK
                            S["bflash" .. j] = 1.0
                        else
                            destroy_brick(j, true)
                        end
                    end
                end
            end
        end
    end
end

local function hit_brick(i)
    local k = S["bk" .. i]
    if k == BR_ARMOR then
        local row = math.floor(i / COLS)
        local cx = brick_x(i) + BW * 0.5
        local cy = brick_y(i) + BH * 0.5
        S["bk" .. i] = BR_CRACK
        S["bflash" .. i] = 1.0
        S.score = S.score + 20
        if S.score > S.best then S.best = S.score end
        log_number(S.score)
        part_set_color(S.spark_fx, 0.8, 0.85, 0.95, 1.0, 0.0)
        part_emit(S.spark_fx, 6, cx, cy)
        add_ring(cx, cy, 30, 0.25, 0.75, 0.85, 1.0)
        add_pop(POP_CRACK, 0, cx, cy - 4)
        audio_play("wall", 0.3)
        camera_shake(0.12)
        return
    end
    S["bflash" .. i] = 1.0
    destroy_brick(i, false)
end

-- ------------------------------------------------------------- simulation

local function lose_life()
    S.lives = S.lives - 1
    S.combo = 0
    clear_effects()
    camera_shake(0.5)
    if S.lives <= 0 then
        S.state = ST_OVER
        S.wait_frames = 0
        if S.score > S.best then S.best = S.score end
        audio_play("lose", 0.5)
    else
        S.state = ST_READY
        S.wait_frames = 0
        S.paddle_w = PADDLE_W
        stick_ball()
        audio_play("wall", 0.25)
    end
end

local function check_clear()
    if S.bricks_alive > 0 then return end
    for c = 0, MAX_CAPS - 1 do S["con" .. c] = 0 end
    S.wait_frames = 0
    if S.stage >= 3 then
        S.state = ST_WIN
        if S.score > S.best then S.best = S.score end
        audio_play("win", 0.5)
    else
        S.state = ST_CLEAR
        S.clear_t = 0
        S.score = S.score + 500
        if S.score > S.best then S.best = S.score end
        log_number(S.score)
        audio_play("win", 0.45)
    end
end

local function step_ball(b, dt)
    local fire = S.fire_t > 0
    -- two substeps keep fast balls from tunnelling through thin bricks
    local steps = 2
    local sdt = dt / steps
    for _ = 1, steps do
        if S["bon" .. b] == 0 then return end
        S["bx" .. b] = S["bx" .. b] + S["bvx" .. b] * sdt
        S["by" .. b] = S["by" .. b] + S["bvy" .. b] * sdt
        local x = S["bx" .. b]
        local y = S["by" .. b]

        -- walls
        if x < WALL_L + BALL_R then
            S["bx" .. b] = WALL_L + BALL_R
            S["bvx" .. b] = math.abs(S["bvx" .. b])
            audio_play("wall", 0.08)
            part_set_color(S.dust_fx, 0.5, 0.9, 1.0, 0.9, 0.0)
            part_emit(S.dust_fx, 4, WALL_L, y)
        end
        if x > WALL_R - BALL_R then
            S["bx" .. b] = WALL_R - BALL_R
            S["bvx" .. b] = -math.abs(S["bvx" .. b])
            audio_play("wall", 0.08)
            part_set_color(S.dust_fx, 0.5, 0.9, 1.0, 0.9, 0.0)
            part_emit(S.dust_fx, 4, WALL_R, y)
        end
        if y < WALL_T + BALL_R then
            S["by" .. b] = WALL_T + BALL_R
            S["bvy" .. b] = math.abs(S["bvy" .. b])
            audio_play("wall", 0.08)
        end

        -- paddle
        local pw = S.paddle_w
        x = S["bx" .. b]
        y = S["by" .. b]
        if S["bvy" .. b] > 0
            and y + BALL_R >= PADDLE_Y
            and y + BALL_R <= PADDLE_Y + PADDLE_H + 16
            and x >= S.paddle_x - pw * 0.5 - BALL_R
            and x <= S.paddle_x + pw * 0.5 + BALL_R then
            local rel = clamp((x - S.paddle_x) / (pw * 0.5), -1, 1)
            local angle = rel * 1.05
            S["bvx" .. b] = S["bsp" .. b] * ball_speed_scale() * math.sin(angle)
            S["bvy" .. b] = -math.abs(S["bsp" .. b] * ball_speed_scale() * math.cos(angle))
            S["by" .. b] = PADDLE_Y - BALL_R
            S.paddle_hit = 1.0
            S.pad_spot_x = x
            S.combo = 0
            audio_play("paddle", 0.5)
            part_set_color(S.dust_fx, 0.7, 0.95, 1.0, 1.0, 0.0)
            part_emit(S.dust_fx, 8, x, PADDLE_Y)
            add_ring(x, PADDLE_Y + 2, 34, 0.28, 0.45, 0.9, 1.0)
        end

        -- bricks: first hit wins, bounce axis = smaller penetration
        for i = 0, COLS * ROWS - 1 do
            if S["bk" .. i] ~= BR_NONE then
                local bx = brick_x(i)
                local by = brick_y(i)
                x = S["bx" .. b]
                y = S["by" .. b]
                if x + BALL_R >= bx and x - BALL_R <= bx + BW
                    and y + BALL_R >= by and y - BALL_R <= by + BH then
                    local armored = S["bk" .. i] == BR_ARMOR
                    hit_brick(i)
                    S["bsp" .. b] = math.min(S["bsp" .. b] * 1.015, MAX_SPEED)
                    if not (fire and not armored) then
                        local pen_x = math.min(x + BALL_R - bx, bx + BW - (x - BALL_R))
                        local pen_y = math.min(y + BALL_R - by, by + BH - (y - BALL_R))
                        if pen_x < pen_y then
                            S["bvx" .. b] = -S["bvx" .. b]
                            if x < bx + BW * 0.5 then S["bx" .. b] = bx - BALL_R else S["bx" .. b] = bx + BW + BALL_R end
                        else
                            S["bvy" .. b] = -S["bvy" .. b]
                            if y < by + BH * 0.5 then S["by" .. b] = by - BALL_R else S["by" .. b] = by + BH + BALL_R end
                        end
                        fix_flat(b)
                    end
                    break
                end
            end
        end

        -- ball lost
        if S["by" .. b] - BALL_R > H then
            S["bon" .. b] = 0
            if active_balls() == 0 then
                lose_life()
                return
            end
        end
    end

    -- trail history
    local h = S["bth" .. b]
    S["trx" .. b .. "_" .. h] = S["bx" .. b]
    S["try" .. b .. "_" .. h] = S["by" .. b]
    S["bth" .. b] = (h + 1) % TRAIL
end

local function apply_capsule(k, x)
    if k == PU_WIDE then
        S.wide_t = 12.0
        add_pop(POP_WIDE, 0, x, PADDLE_Y - 30)
    elseif k == PU_MULTI then
        local src = -1
        for b = 0, MAX_BALLS - 1 do
            if S["bon" .. b] == 1 then src = b break end
        end
        if src >= 0 then
            local vx = S["bvx" .. src]
            local vy = S["bvy" .. src]
            local ang = math.atan2(vx, -vy)
            if active_balls() < MAX_BALLS then spawn_extra_ball(src, ang - 0.5) end
            if active_balls() < MAX_BALLS then spawn_extra_ball(src, ang + 0.5) end
        end
        add_pop(POP_MULTI, 0, x, PADDLE_Y - 30)
    elseif k == PU_FIRE then
        S.fire_t = 8.0
        add_pop(POP_FIRE, 0, x, PADDLE_Y - 30)
    elseif k == PU_SLOW then
        local was = S.slow_t > 0
        S.slow_t = 8.0
        if not was then
            for b = 0, MAX_BALLS - 1 do rescale_ball(b) end
        end
        add_pop(POP_SLOW, 0, x, PADDLE_Y - 30)
    else
        if S.lives < 5 then S.lives = S.lives + 1 end
        add_pop(POP_LIFE, 0, x, PADDLE_Y - 30)
    end
    audio_play("launch", 0.3)
    add_ring(x, PADDLE_Y + PADDLE_H * 0.5, 50, 0.35, 1.0, 1.0, 1.0)
end

local function step_capsules(dt)
    local pw = S.paddle_w
    for c = 0, MAX_CAPS - 1 do
        if S["con" .. c] == 1 then
            S["cy" .. c] = S["cy" .. c] + 150 * dt
            local x = S["cx" .. c]
            local y = S["cy" .. c]
            if y + 11 >= PADDLE_Y and y - 11 <= PADDLE_Y + PADDLE_H
                and x + 20 >= S.paddle_x - pw * 0.5 and x - 20 <= S.paddle_x + pw * 0.5 then
                S["con" .. c] = 0
                apply_capsule(S["ck" .. c], x)
            elseif y > H + 20 then
                S["con" .. c] = 0
            end
        end
    end
end

local function tick_timers(dt)
    S.time = S.time + dt
    if S.paddle_hit > 0 then S.paddle_hit = math.max(0, S.paddle_hit - dt * 4.0) end
    if S.combo_pop > 0 then S.combo_pop = math.max(0, S.combo_pop - dt * 3.0) end
    if S.fire_t > 0 then S.fire_t = math.max(0, S.fire_t - dt) end
    if S.wide_t > 0 then S.wide_t = math.max(0, S.wide_t - dt) end
    if S.slow_t > 0 then
        S.slow_t = math.max(0, S.slow_t - dt)
        if S.slow_t == 0 then
            for b = 0, MAX_BALLS - 1 do rescale_ball(b) end
        end
    end
    local target = PADDLE_W
    if S.wide_t > 0 then target = WIDE_W end
    S.paddle_w = S.paddle_w + (target - S.paddle_w) * math.min(1.0, dt * 8.0)

    for i = 0, COLS * ROWS - 1 do
        if S["bflash" .. i] > 0 then S["bflash" .. i] = math.max(0, S["bflash" .. i] - dt * 5.0) end
    end
    for p = 0, MAX_POPS - 1 do
        if S["pon" .. p] == 1 then
            S["pt" .. p] = S["pt" .. p] - dt * 0.9
            S["py" .. p] = S["py" .. p] - dt * 42
            if S["pt" .. p] <= 0 then S["pon" .. p] = 0 end
        end
    end
    for r = 0, MAX_RINGS - 1 do
        if S["ron" .. r] == 1 then
            S["rt" .. r] = S["rt" .. r] - dt
            if S["rt" .. r] <= 0 then S["ron" .. r] = 0 end
        end
    end
end

-- ---------------------------------------------------------------- drawing

local function glow_circle(x, y, r, cr, cg, cb, a)
    if S.ball_tex ~= 0 then
        sprite_draw_tinted(S.ball_tex, x - r, y - r, r * 2, r * 2, cr, cg, cb, a)
    else
        draw_quad(x - r * 0.7, y - r * 0.7, r * 1.4, r * 1.4, cr, cg, cb, a)
    end
end

local function text_center(txt, cx, y, scale, r, g, b, a, thick)
    local w = text_width(txt, scale)
    draw_text_outline(txt, cx - w * 0.5, y, scale, thick, 0.02, 0.02, 0.08, a * 0.9, r, g, b, a)
end

local function draw_background()
    if S.bg_tex ~= 0 then
        sprite_draw(S.bg_tex, 0, 0, W, H)
    else
        draw_quad(0, 0, W, H, 0.05, 0.06, 0.10, 1.0)
    end
    -- darken and press the hall back so the play field reads first
    draw_quad(0, 0, W, H, 0.01, 0.01, 0.05, 0.62)
    -- play-field plate
    draw_quad(WALL_L, WALL_T, WALL_R - WALL_L, H - WALL_T, 0.02, 0.03, 0.09, 0.55)
    -- faint grid inside the field
    for gx = WALL_L + 48, WALL_R - 10, 48 do
        draw_quad(gx, WALL_T, 1, H - WALL_T, 0.35, 0.55, 1.0, 0.045)
    end
    for gy = WALL_T + 48, H - 4, 48 do
        draw_quad(WALL_L, gy, WALL_R - WALL_L, 1, 0.35, 0.55, 1.0, 0.045)
    end
    -- scanlines
    for sy = WALL_T, H - 2, 4 do
        draw_quad(WALL_L, sy, WALL_R - WALL_L, 1, 0.0, 0.0, 0.0, 0.10)
    end
end

local function draw_frame()
    local pulse = 0.75 + 0.25 * math.sin(S.time * 2.2)
    draw_set_blend(1)
    -- outer halo
    draw_quad(WALL_L - 7, WALL_T - 7, WALL_R - WALL_L + 14, 7, 0.2, 0.6, 1.0, 0.10 * pulse)
    draw_quad(WALL_L - 7, H - 1, WALL_R - WALL_L + 14, 1, 0.2, 0.6, 1.0, 0.0)
    draw_quad(WALL_L - 7, WALL_T - 7, 7, H - WALL_T + 7, 0.2, 0.6, 1.0, 0.10 * pulse)
    draw_quad(WALL_R, WALL_T - 7, 7, H - WALL_T + 7, 0.9, 0.3, 0.8, 0.10 * pulse)
    draw_set_blend(0)
    -- double neon border: left / right / top rails
    draw_quad(WALL_L - 3, WALL_T - 3, 3, H - WALL_T + 3, 0.25, 0.85, 1.0, 0.95)
    draw_quad(WALL_R, WALL_T - 3, 3, H - WALL_T + 3, 1.0, 0.35, 0.85, 0.95)
    draw_quad(WALL_L - 3, WALL_T - 3, WALL_R - WALL_L + 6, 3, 0.55, 0.6, 1.0, 0.95)
    draw_quad(WALL_L + 3, WALL_T + 3, 1, H - WALL_T - 3, 0.25, 0.85, 1.0, 0.30)
    draw_quad(WALL_R - 4, WALL_T + 3, 1, H - WALL_T - 3, 1.0, 0.35, 0.85, 0.30)
    draw_quad(WALL_L + 3, WALL_T + 3, WALL_R - WALL_L - 6, 1, 0.55, 0.6, 1.0, 0.30)
    -- corner brackets
    local L = 22
    draw_quad(WALL_L - 6, WALL_T - 6, L, 3, 1.0, 0.9, 0.5, 1.0)
    draw_quad(WALL_L - 6, WALL_T - 6, 3, L, 1.0, 0.9, 0.5, 1.0)
    draw_quad(WALL_R + 6 - L, WALL_T - 6, L, 3, 1.0, 0.9, 0.5, 1.0)
    draw_quad(WALL_R + 3, WALL_T - 6, 3, L, 1.0, 0.9, 0.5, 1.0)
    draw_quad(WALL_L - 6, H - 3, L, 3, 1.0, 0.9, 0.5, 0.8)
    draw_quad(WALL_L - 6, H - L, 3, L, 1.0, 0.9, 0.5, 0.8)
    draw_quad(WALL_R + 6 - L, H - 3, L, 3, 1.0, 0.9, 0.5, 0.8)
    draw_quad(WALL_R + 3, H - L, 3, L, 1.0, 0.9, 0.5, 0.8)
end

local function draw_hud()
    -- top bar
    draw_quad(0, 0, W, 50, 0.02, 0.02, 0.07, 0.88)
    draw_set_blend(1)
    draw_quad(0, 48, W, 2, 0.3, 0.7, 1.0, 0.8)
    draw_quad(0, 44, W, 4, 0.3, 0.7, 1.0, 0.12)
    draw_set_blend(0)

    -- SCORE
    draw_text_outline("SCORE", 30, 5, 0.46, 1.0, 0.0, 0.05, 0.12, 0.9, 0.45, 0.85, 1.0, 0.95)
    draw_text_outline(string.format("%06d", S.score), 30, 19, 0.92, 1.5, 0.0, 0.05, 0.12, 0.95, 1.0, 1.0, 1.0, 1.0)

    -- BEST
    draw_text_outline("BEST", 196, 5, 0.46, 1.0, 0.0, 0.05, 0.12, 0.9, 1.0, 0.82, 0.35, 0.95)
    local best = S.best
    if S.score > best then best = S.score end
    draw_text_outline(string.format("%06d", best), 196, 19, 0.92, 1.5, 0.0, 0.05, 0.12, 0.95, 1.0, 0.9, 0.55, 1.0)

    -- STAGE centered
    local st = "STAGE " .. S.stage .. "/3"
    text_center(st, W * 0.5, 12, 0.95, 0.85, 0.95, 1.0, 1.0, 1.5)
    for s = 1, 3 do
        local dx = W * 0.5 - 24 + (s - 1) * 20
        if s < S.stage or S.state == ST_WIN then
            draw_quad(dx, 41, 12, 4, 0.4, 1.0, 0.7, 1.0)
        elseif s == S.stage then
            draw_quad(dx, 41, 12, 4, 1.0, 0.85, 0.35, 1.0)
        else
            draw_quad(dx, 41, 12, 4, 0.3, 0.32, 0.45, 0.9)
        end
    end

    -- COMBO
    local combo = S.combo
    local cs = 0.92 + 0.25 * S.combo_pop
    local cr, cg, cb = 0.75, 0.8, 0.95
    if combo >= 3 then cr, cg, cb = 1.0, 0.85, 0.3 end
    if combo >= 6 then cr, cg, cb = 1.0, 0.45, 0.3 end
    if combo >= 10 then cr, cg, cb = 1.0, 0.35, 0.85 end
    draw_text_outline("COMBO", 640, 5, 0.46, 1.0, 0.0, 0.05, 0.12, 0.9, cr, cg, cb, 0.95)
    local ctxt = "x" .. math.max(combo, 1)
    if combo == 0 then ctxt = "x1" end
    draw_text_outline(ctxt, 640, 19 - (cs - 0.92) * 14, cs, 1.5, 0.0, 0.05, 0.12, 0.95, cr, cg, cb, 1.0)
    if combo >= 3 then
        draw_set_blend(1)
        glow_circle(640 + text_width(ctxt, cs) * 0.5, 32, 30 + combo, cr, cg, cb, 0.10)
        draw_set_blend(0)
    end

    -- LIVES
    local lt = "LIVES"
    local lw = text_width(lt, 0.46)
    draw_text_outline(lt, W - 30 - lw, 5, 0.46, 1.0, 0.0, 0.05, 0.12, 0.9, 1.0, 0.55, 0.65, 0.95)
    for i = 0, 4 do
        local lx = W - 40 - i * 22
        if i < S.lives then
            draw_set_blend(1)
            glow_circle(lx, 32, 15, 0.3, 0.85, 1.0, 0.45)
            draw_set_blend(0)
            glow_circle(lx, 32, 8.5, 1.0, 1.0, 1.0, 1.0)
        elseif i < 3 or i < S.lives then
            glow_circle(lx, 32, 7, 0.25, 0.28, 0.4, 0.7)
        end
    end

    -- active power-up timers, small bars under the HUD on the right
    local ty = 62
    if S.fire_t > 0 then
        draw_quad(WALL_R - 70, ty, 60, 5, 0.2, 0.1, 0.1, 0.8)
        draw_quad(WALL_R - 70, ty, 60 * S.fire_t / 8.0, 5, 1.0, 0.5, 0.15, 1.0)
        ty = ty + 9
    end
    if S.wide_t > 0 then
        draw_quad(WALL_R - 70, ty, 60, 5, 0.1, 0.1, 0.2, 0.8)
        draw_quad(WALL_R - 70, ty, 60 * S.wide_t / 12.0, 5, 0.35, 0.8, 1.0, 1.0)
        ty = ty + 9
    end
    if S.slow_t > 0 then
        draw_quad(WALL_R - 70, ty, 60, 5, 0.1, 0.2, 0.1, 0.8)
        draw_quad(WALL_R - 70, ty, 60 * S.slow_t / 8.0, 5, 0.5, 1.0, 0.5, 1.0)
    end
end

local function draw_brick(i)
    local k = S["bk" .. i]
    local row = math.floor(i / COLS)
    local x = brick_x(i)
    local y = brick_y(i)
    local fl = S["bflash" .. i]
    if fl > 0 then
        x = x + math.sin(S.time * 90 + i) * 1.5 * fl
    end
    local cr, cg, cb = row_color(row)

    if k == BR_ARMOR or k == BR_CRACK then
        -- metallic steel plate
        draw_quad(x + 2, y + 4, BW, BH, 0.0, 0.0, 0.0, 0.45)
        if S.brick_tex ~= 0 then
            sprite_draw_tinted(S.brick_tex, x, y, BW, BH, 0.62, 0.68, 0.80, 1.0)
        else
            draw_quad(x, y, BW, BH, 0.62, 0.68, 0.80, 1.0)
        end
        draw_quad(x + 3, y + 3, BW - 6, BH - 6, 0.36, 0.42, 0.55, 0.85)
        -- diagonal metal stripes
        for s = 0, 4 do
            local sx = x + 8 + s * 16
            draw_line(sx, y + BH - 4, sx + 10, y + 4, 0.75, 0.82, 0.95, 0.35)
        end
        draw_quad(x + 3, y + 3, BW - 6, 2, 0.95, 0.97, 1.0, 0.7)
        -- rivets
        draw_quad(x + 5, y + BH * 0.5 - 1.5, 3, 3, 0.9, 0.93, 1.0, 0.9)
        draw_quad(x + BW - 8, y + BH * 0.5 - 1.5, 3, 3, 0.9, 0.93, 1.0, 0.9)
        draw_rect_outline(x + 1, y + 1, BW - 2, BH - 2, 0.85, 0.9, 1.0, 0.9)
        if k == BR_CRACK then
            draw_quad(x + 3, y + 3, BW - 6, BH - 6, 0.9, 0.35, 0.25, 0.28)
            draw_line(x + BW * 0.45, y + 2, x + BW * 0.52, y + BH * 0.45, 0.05, 0.05, 0.1, 0.95)
            draw_line(x + BW * 0.52, y + BH * 0.45, x + BW * 0.40, y + BH * 0.7, 0.05, 0.05, 0.1, 0.95)
            draw_line(x + BW * 0.40, y + BH * 0.7, x + BW * 0.47, y + BH - 2, 0.05, 0.05, 0.1, 0.95)
            draw_line(x + BW * 0.52, y + BH * 0.45, x + BW * 0.66, y + BH * 0.35, 0.05, 0.05, 0.1, 0.9)
            draw_line(x + BW * 0.40, y + BH * 0.7, x + BW * 0.28, y + BH * 0.8, 0.05, 0.05, 0.1, 0.9)
        end
    elseif k == BR_BOMB then
        local pulse = 0.5 + 0.5 * math.sin(S.time * 6.0 + i)
        draw_quad(x + 2, y + 4, BW, BH, 0.0, 0.0, 0.0, 0.45)
        if S.brick_tex ~= 0 then
            sprite_draw_tinted(S.brick_tex, x, y, BW, BH, 0.30, 0.20, 0.36, 1.0)
        else
            draw_quad(x, y, BW, BH, 0.30, 0.20, 0.36, 1.0)
        end
        draw_quad(x + 3, y + 3, BW - 6, BH - 6, 0.16, 0.08, 0.22, 0.9)
        draw_set_blend(1)
        glow_circle(x + BW * 0.5, y + BH * 0.5, 16 + pulse * 6, 1.0, 0.45, 0.15, 0.55 + 0.3 * pulse)
        glow_circle(x + BW * 0.5, y + BH * 0.5, 8 + pulse * 2, 1.0, 0.9, 0.5, 0.9)
        draw_set_blend(0)
        glow_circle(x + BW * 0.5, y + BH * 0.5, 4, 1.0, 1.0, 0.9, 1.0)
        draw_rect_outline(x + 1, y + 1, BW - 2, BH - 2, 1.0, 0.55 + 0.3 * pulse, 0.2, 1.0)
        draw_rect_outline(x, y, BW, BH, 1.0, 0.4, 0.1, 0.35 + 0.3 * pulse)
    else
        -- drop shadow
        draw_quad(x + 2, y + 4, BW, BH, 0.0, 0.0, 0.0, 0.45)
        -- body: saturated base, darker lower half for volume
        draw_quad(x, y, BW, BH, cr * 0.55, cg * 0.55, cb * 0.55, 1.0)
        if S.brick_tex ~= 0 then
            sprite_draw_tinted(S.brick_tex, x, y, BW, BH, cr, cg, cb, 0.92)
        else
            draw_quad(x, y, BW, BH, cr, cg, cb, 1.0)
        end
        draw_quad(x + 2, y + BH * 0.55, BW - 4, BH * 0.45 - 2, cr * 0.35, cg * 0.35, cb * 0.35, 0.35)
        -- bevel highlights: bright top edge, soft left edge, dark bottom
        draw_quad(x + 3, y + 2, BW - 6, 3, 1.0, 1.0, 1.0, 0.55)
        draw_quad(x + 2, y + 3, 3, BH - 6, 1.0, 1.0, 1.0, 0.30)
        draw_quad(x + 3, y + BH - 4, BW - 6, 2, 0.0, 0.0, 0.0, 0.35)
        -- inner glow rim
        draw_rect_outline(x + 1, y + 1, BW - 2, BH - 2,
            math.min(1, cr + 0.35), math.min(1, cg + 0.35), math.min(1, cb + 0.35), 0.75)
        draw_set_blend(1)
        draw_quad(x - 2, y - 2, BW + 4, BH + 4, cr, cg, cb, 0.07)
        draw_set_blend(0)
    end

    if fl > 0 then
        draw_quad(x, y, BW, BH, 1.0, 1.0, 1.0, 0.75 * fl)
    end
end

local function draw_paddle()
    local pw = S.paddle_w
    local hit = S.paddle_hit
    local sq = hit * 3.0
    local x = S.paddle_x - pw * 0.5
    local y = PADDLE_Y + sq * 0.5
    local h = PADDLE_H - sq * 0.5
    local wide = S.wide_t > 0
    local fire = S.fire_t > 0
    local gr, gg, gb = 0.25, 0.85, 1.0
    if wide then gr, gg, gb = 0.35, 1.0, 0.75 end
    if fire then gr, gg, gb = 1.0, 0.55, 0.2 end

    -- outer glow
    draw_set_blend(1)
    draw_quad(x - 10, y - 8, pw + 20, h + 16, gr, gg, gb, 0.10)
    draw_quad(x - 5, y - 4, pw + 10, h + 8, gr, gg, gb, 0.16 + 0.2 * hit)
    draw_set_blend(0)
    -- shadow
    draw_quad(x + 2, y + 4, pw, h, 0.0, 0.0, 0.0, 0.45)
    -- metal body
    draw_quad(x + 8, y, pw - 16, h, 0.16, 0.20, 0.32, 1.0)
    draw_quad(x + 8, y, pw - 16, h * 0.45, 0.42, 0.50, 0.66, 1.0)
    draw_quad(x + 8, y + 1, pw - 16, 2, 0.85, 0.92, 1.0, 0.75)
    -- energy core
    draw_quad(x + 14, y + h * 0.5 - 2, pw - 28, 4, gr * 0.5, gg * 0.5, gb * 0.5, 1.0)
    draw_set_blend(1)
    draw_quad(x + 14, y + h * 0.5 - 3, pw - 28, 6, gr, gg, gb, 0.55)
    draw_quad(x + 16, y + h * 0.5 - 1, pw - 32, 2, 1.0, 1.0, 1.0, 0.9)
    draw_set_blend(0)
    draw_rect_outline(x + 8, y, pw - 16, h, gr, gg, gb, 0.8)
    -- end caps (thruster pods)
    for e = 0, 1 do
        local ex = x
        if e == 1 then ex = x + pw - 14 end
        draw_quad(ex, y - 3, 14, h + 6, 0.10, 0.12, 0.22, 1.0)
        draw_quad(ex + 2, y - 1, 10, (h + 2) * 0.45, 0.45, 0.52, 0.70, 1.0)
        draw_rect_outline(ex, y - 3, 14, h + 6, gr, gg, gb, 0.95)
        draw_set_blend(1)
        glow_circle(ex + 7, y + h * 0.5, 9 + hit * 3, gr, gg, gb, 0.55)
        draw_set_blend(0)
        glow_circle(ex + 7, y + h * 0.5, 3, 1.0, 1.0, 1.0, 1.0)
    end
    -- impact flash on the contact spot
    if hit > 0 then
        draw_set_blend(1)
        glow_circle(S.pad_spot_x, y + 2, 14 + 10 * (1 - hit), 0.8, 0.95, 1.0, 0.7 * hit)
        draw_set_blend(0)
    end
end

local function draw_trail(b)
    local fire = S.fire_t > 0
    local head = S["bth" .. b]
    draw_set_blend(1)
    for k = 1, TRAIL - 1 do
        local idx = (head - 1 - k) % TRAIL
        local tx = S["trx" .. b .. "_" .. idx]
        local ty = S["try" .. b .. "_" .. idx]
        local f = 1.0 - k / TRAIL
        if fire then
            glow_circle(tx, ty, BALL_R * (0.6 + 1.3 * f), 1.0, 0.35 + 0.4 * f, 0.08, 0.45 * f)
            glow_circle(tx, ty, BALL_R * 0.7 * f + 1, 1.0, 0.85, 0.35, 0.5 * f)
        else
            glow_circle(tx, ty, BALL_R * (0.5 + 0.9 * f), 0.35, 0.75, 1.0, 0.40 * f)
            glow_circle(tx, ty, BALL_R * 0.6 * f + 1, 0.9, 0.97, 1.0, 0.45 * f)
        end
    end
    draw_set_blend(0)
end

local function draw_ball(b)
    local x = S["bx" .. b]
    local y = S["by" .. b]
    local fire = S.fire_t > 0 and S.state == ST_PLAY
    draw_set_blend(1)
    if fire then
        glow_circle(x, y, BALL_R * 3.0, 1.0, 0.4, 0.1, 0.45)
        glow_circle(x, y, BALL_R * 2.0, 1.0, 0.75, 0.25, 0.55)
    else
        glow_circle(x, y, BALL_R * 2.6, 0.3, 0.75, 1.0, 0.40)
        glow_circle(x, y, BALL_R * 1.7, 0.6, 0.9, 1.0, 0.35)
    end
    draw_set_blend(0)
    if fire then
        glow_circle(x, y, BALL_R + 1, 1.0, 0.7, 0.3, 1.0)
        glow_circle(x, y, BALL_R * 0.55, 1.0, 1.0, 0.85, 1.0)
    else
        if S.ball_tex ~= 0 then
            sprite_draw(S.ball_tex, x - BALL_R - 1, y - BALL_R - 1, BALL_R * 2 + 2, BALL_R * 2 + 2)
        else
            glow_circle(x, y, BALL_R, 1, 1, 1, 1)
        end
    end
end

local function capsule_color(k)
    if k == PU_WIDE then return 0.30, 0.80, 1.00 end
    if k == PU_MULTI then return 1.00, 0.45, 0.85 end
    if k == PU_FIRE then return 1.00, 0.50, 0.15 end
    if k == PU_SLOW then return 0.45, 1.00, 0.50 end
    return 1.00, 0.85, 0.30
end

local function capsule_label(k)
    if k == PU_WIDE then return "W" end
    if k == PU_MULTI then return "M" end
    if k == PU_FIRE then return "F" end
    if k == PU_SLOW then return "S" end
    return "+"
end

local function draw_capsules()
    for c = 0, MAX_CAPS - 1 do
        if S["con" .. c] == 1 then
            local k = S["ck" .. c]
            local x = S["cx" .. c]
            local y = S["cy" .. c] + math.sin(S.time * 5 + c) * 1.5
            local cr, cg, cb = capsule_color(k)
            local cw, ch = 40, 20
            draw_set_blend(1)
            glow_circle(x, y, 30, cr, cg, cb, 0.30)
            draw_quad(x - cw * 0.5 - 4, y - ch * 0.5 - 4, cw + 8, ch + 8, cr, cg, cb, 0.18)
            draw_set_blend(0)
            -- capsule body with rounded ends (end circles + middle)
            glow_circle(x - cw * 0.5 + ch * 0.5, y, ch * 0.5 + 1, 0.05, 0.06, 0.12, 1.0)
            glow_circle(x + cw * 0.5 - ch * 0.5, y, ch * 0.5 + 1, 0.05, 0.06, 0.12, 1.0)
            draw_quad(x - cw * 0.5 + ch * 0.5, y - ch * 0.5 - 1, cw - ch, ch + 2, 0.05, 0.06, 0.12, 1.0)
            glow_circle(x - cw * 0.5 + ch * 0.5, y, ch * 0.5 - 1.5, cr * 0.8, cg * 0.8, cb * 0.8, 1.0)
            glow_circle(x + cw * 0.5 - ch * 0.5, y, ch * 0.5 - 1.5, cr * 0.8, cg * 0.8, cb * 0.8, 1.0)
            draw_quad(x - cw * 0.5 + ch * 0.5, y - ch * 0.5 + 1.5, cw - ch, ch - 3, cr * 0.8, cg * 0.8, cb * 0.8, 1.0)
            draw_quad(x - cw * 0.5 + 6, y - ch * 0.5 + 3, cw - 12, 3, 1.0, 1.0, 1.0, 0.45)
            local lab = capsule_label(k)
            local ls = 0.62
            local lw = text_width(lab, ls)
            draw_text_outline(lab, x - lw * 0.5, y - 10, ls, 1.2, 0.0, 0.0, 0.05, 0.9, 1.0, 1.0, 1.0, 1.0)
        end
    end
end

local function draw_rings()
    draw_set_blend(1)
    for r = 0, MAX_RINGS - 1 do
        if S["ron" .. r] == 1 then
            local f = 1.0 - S["rt" .. r] / S["rlife" .. r]
            local rad = 6 + S["rmax" .. r] * (1.0 - (1.0 - f) * (1.0 - f))
            local a = (1.0 - f)
            local x = S["rx" .. r]
            local y = S["ry" .. r]
            draw_circle_outline(x, y, rad, 36, S["rr" .. r], S["rg" .. r], S["rb" .. r], 0.9 * a)
            draw_circle_outline(x, y, rad - 1.5, 36, S["rr" .. r], S["rg" .. r], S["rb" .. r], 0.6 * a)
            draw_circle_outline(x, y, rad + 1.5, 36, 1.0, 1.0, 1.0, 0.35 * a)
        end
    end
    draw_set_blend(0)
end

local function pop_text(p)
    local k = S["pk" .. p]
    if k == POP_SCORE then return "+" .. S["pv" .. p] end
    if k == POP_COMBO then return "x" .. S["pv" .. p] .. " COMBO!" end
    if k == POP_WIDE then return "WIDE!" end
    if k == POP_MULTI then return "MULTI-BALL!" end
    if k == POP_FIRE then return "FIREBALL!" end
    if k == POP_SLOW then return "SLOW!" end
    if k == POP_LIFE then return "1UP!" end
    if k == POP_BOOM then return "BOOM!" end
    return "CRACK!"
end

local function draw_pops()
    for p = 0, MAX_POPS - 1 do
        if S["pon" .. p] == 1 then
            local k = S["pk" .. p]
            local t = S["pt" .. p]
            local a = clamp(t * 2.2, 0, 1)
            local scale = 0.62
            local r, g, b = 1.0, 1.0, 1.0
            if k == POP_SCORE then scale = 0.55 r, g, b = 1.0, 0.95, 0.7 end
            if k == POP_COMBO then scale = 0.8 r, g, b = 1.0, 0.8, 0.25 end
            if k == POP_WIDE then scale = 0.85 r, g, b = 0.4, 0.85, 1.0 end
            if k == POP_MULTI then scale = 0.85 r, g, b = 1.0, 0.5, 0.9 end
            if k == POP_FIRE then scale = 0.85 r, g, b = 1.0, 0.55, 0.2 end
            if k == POP_SLOW then scale = 0.85 r, g, b = 0.5, 1.0, 0.55 end
            if k == POP_LIFE then scale = 0.85 r, g, b = 1.0, 0.88, 0.35 end
            if k == POP_BOOM then scale = 1.1 r, g, b = 1.0, 0.6, 0.2 end
            if k == POP_CRACK then scale = 0.5 r, g, b = 0.8, 0.85, 0.95 end
            -- pop-in: starts larger and settles
            if t > 0.85 then scale = scale * (1.0 + (t - 0.85) * 2.5) end
            local txt = pop_text(p)
            local w = text_width(txt, scale)
            local x = clamp(S["px" .. p] - w * 0.5, WALL_L + 4, WALL_R - w - 4)
            draw_text_outline(txt, x, S["py" .. p] - 10, scale, 1.6, 0.0, 0.0, 0.06, 0.95 * a, r, g, b, a)
        end
    end
end

-- Aim prediction: march a point along the launch direction, reflecting off
-- the side and top rails, and drop a dot every few pixels.
local function draw_aim()
    local ang = launch_angle()
    local dx = math.sin(ang)
    local dy = -math.abs(math.cos(ang))
    local x = S.bx0
    local y = S.by0
    local step = 3.0
    local flow = (S.time * 40) % 16
    local dist = 0
    for n = 0, 150 do
        x = x + dx * step
        y = y + dy * step
        dist = dist + step
        if x < WALL_L + BALL_R then x = WALL_L + BALL_R + (WALL_L + BALL_R - x) dx = -dx end
        if x > WALL_R - BALL_R then x = WALL_R - BALL_R - (x - (WALL_R - BALL_R)) dx = -dx end
        if y < WALL_T + BALL_R then y = WALL_T + BALL_R + (WALL_T + BALL_R - y) dy = -dy end
        if y < TOP - 4 then
            -- stop once the guide reaches the brick band
            if n > 4 then break end
        end
        if (dist + flow) % 16 < step then
            local fade = 1.0 - n / 170
            draw_set_blend(1)
            glow_circle(x, y, 5.5, 0.4, 0.85, 1.0, 0.35 * fade)
            draw_set_blend(0)
            glow_circle(x, y, 2.6, 0.9, 0.97, 1.0, 0.9 * fade)
        end
    end
end

local function draw_banner_panel(y, h)
    draw_quad(0, y, W, h, 0.01, 0.01, 0.05, 0.72)
    draw_set_blend(1)
    draw_quad(0, y, W, 2, 0.4, 0.8, 1.0, 0.8)
    draw_quad(0, y + h - 2, W, 2, 1.0, 0.4, 0.8, 0.8)
    draw_set_blend(0)
end

local function draw_overlay()
    if S.state == ST_READY then
        local pulse = 0.65 + 0.35 * math.sin(S.time * 4.0)
        draw_set_blend(1)
        text_center("SPACE / CLICK TO LAUNCH", W * 0.5, 440, 0.95, 0.4 * pulse, 0.85 * pulse, 1.0 * pulse, 0.35, 2.0)
        draw_set_blend(0)
        text_center("SPACE / CLICK TO LAUNCH", W * 0.5, 440, 0.95, 0.85, 0.95 + 0.05 * pulse, 1.0, 0.75 + 0.25 * pulse, 2.0)
        text_center("MOUSE / ARROWS MOVE", W * 0.5, 470, 0.5, 0.6, 0.7, 0.9, 0.8, 1.0)
    elseif S.state == ST_CLEAR then
        local t = clamp(S.clear_t * 3.0, 0, 1)
        draw_banner_panel(200, 140)
        text_center("STAGE " .. S.stage .. " CLEAR", W * 0.5, 214 - (1 - t) * 20, 2.0, 0.45, 1.0, 0.75, t, 3.0)
        text_center("BONUS +500", W * 0.5, 282, 0.8, 1.0, 0.9, 0.5, t, 1.5)
        text_center("GET READY FOR STAGE " .. (S.stage + 1), W * 0.5, 308, 0.6, 0.8, 0.88, 1.0, t, 1.2)
    elseif S.state == ST_OVER or S.state == ST_WIN then
        draw_quad(0, 0, W, H, 0.0, 0.0, 0.0, 0.55)
        draw_banner_panel(150, 240)
        if S.state == ST_WIN then
            text_center("VICTORY", W * 0.5, 166, 2.4, 1.0, 0.85, 0.35, 1.0, 3.0)
        else
            text_center("GAME OVER", W * 0.5, 166, 2.4, 1.0, 0.35, 0.45, 1.0, 3.0)
        end
        text_center("FINAL SCORE  " .. S.score, W * 0.5, 252, 0.95, 1.0, 1.0, 1.0, 1.0, 1.8)
        local best = S.best
        if S.score > best then best = S.score end
        text_center("BEST  " .. best .. "      MAX COMBO  x" .. math.max(S.max_combo, 1), W * 0.5, 288, 0.7, 0.8, 0.88, 1.0, 1.0, 1.4)
        if math.sin(S.time * 5.0) > -0.3 then
            text_center("PRESS SPACE / CLICK TO PLAY AGAIN", W * 0.5, 336, 0.75, 0.5, 0.9, 1.0, 1.0, 1.5)
        end
    end
end

local function draw()
    draw_background()
    draw_frame()

    for i = 0, COLS * ROWS - 1 do
        if S["bk" .. i] ~= BR_NONE then draw_brick(i) end
    end

    if S.state == ST_READY then draw_aim() end

    draw_capsules()

    if S.state == ST_PLAY or S.state == ST_READY then
        for b = 0, MAX_BALLS - 1 do
            if S["bon" .. b] == 1 and S.state == ST_PLAY then draw_trail(b) end
        end
    end

    draw_paddle()

    for b = 0, MAX_BALLS - 1 do
        if S["bon" .. b] == 1 then draw_ball(b) end
    end

    -- Debris sparks: additive glow, all emitters in one batched run.
    draw_set_blend(1)
    part_draw()
    draw_set_blend(0)

    draw_rings()
    draw_hud()
    draw_pops()
    draw_overlay()
end

-- ----------------------------------------------------------------- update

local function next_stage()
    S.stage = S.stage + 1
    if S.stage > 3 then
        S.stage = 1
        S.loop = S.loop + 1
    end
    clear_effects()
    load_stage(S.stage)
    S.combo = 0
    S.state = ST_READY
    S.wait_frames = 0
    stick_ball()
end

function update(dt)
    if S.seeded == nil then
        S.seeded = true
        reset_state()
    end

    -- FakeLua only allows definitions at file level, so one-time
    -- initialization happens on the first update instead.
    if not S.inited then
        S.inited = true
        reset_state()
        start_game()
    end

    ensure_assets()
    if dt > 0.05 then dt = 0.05 end
    tick_timers(dt)

    -- paddle steering: the mouse wins when it moves, arrows otherwise
    local mx = input_mouse_x()
    if mx ~= S.mouse_x and mx >= 0 then
        S.paddle_x = mx
        S.mouse_x = mx
    end
    if input_key_down("left") then
        S.paddle_x = S.paddle_x - PADDLE_SPEED * dt
    end
    if input_key_down("right") then
        S.paddle_x = S.paddle_x + PADDLE_SPEED * dt
    end
    local half = S.paddle_w * 0.5
    S.paddle_x = clamp(S.paddle_x, WALL_L + half, WALL_R - half)

    local launch_pressed = input_key_pressed("space") or input_key_pressed("return") or input_mouse_pressed(0)
    S.wait_frames = S.wait_frames + 1

    if S.state == ST_READY then
        stick_ball()
        if launch_pressed or S.wait_frames > 300 then
            launch()
        end
    elseif S.state == ST_PLAY then
        for b = 0, MAX_BALLS - 1 do
            if S["bon" .. b] == 1 and S.state == ST_PLAY then
                step_ball(b, dt)
            end
        end
        if S.state == ST_PLAY then
            step_capsules(dt)
            check_clear()
        end
    elseif S.state == ST_CLEAR then
        S.clear_t = S.clear_t + dt
        if launch_pressed or S.clear_t > 2.4 then
            next_stage()
        end
    else
        if launch_pressed or S.wait_frames > 450 then
            if S.state == ST_WIN then
                local keep_loop = S.loop + 1
                local sc = S.score
                start_game()
                S.loop = keep_loop
                S.score = sc
            else
                start_game()
            end
        end
    end

    draw()
    return 0
end
