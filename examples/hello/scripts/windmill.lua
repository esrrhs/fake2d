-- fake2d WINDMILL TRAIL — sunlit pastoral valley adventure (--windmill-demo).
-- Pure Lua game logic over engine primitives; enemies, items, particles,
-- popups and tile-restore records live in the C++ EntityStore (ent_*) so they
-- survive FakeLua's per-frame arena reset.

local TILE        = 32.0
local COLS        = 136
local ROWS        = 15
local MAP_W       = COLS * TILE
local MAP_H       = ROWS * TILE
local GROUND_TOP  = 13.0 * TILE

-- 1-based GIDs in assets/windmill.json
local G_GRASS     = 1
local G_DIRT      = 2
local G_CRATE     = 3
local G_CHEST     = 4
local G_USED      = 5
local G_STONE     = 6
local G_BRIDGE    = 7
local G_BARREL_T  = 8
local G_BARREL_B  = 9
local G_EMBLEM    = 10
local G_SLOPE_UP  = 14
local G_SLOPE_DN  = 15

-- Hitbox dimensions (decoupled from 40x48 hero draw frame)
local BOX_W       = 22.0
local SMALL_H     = 30.0
local BIG_H       = 38.0
local START_X     = 80.0
local CHECKPOINT_X = 68.0 * TILE + 16.0
local CHECKPOINT_Y = 12.0 * TILE
local TOWER_TRIG_X = 122.0 * TILE
local TOWER_DOOR_X = 125.5 * TILE

-- Physics constants
local GRAV        = 1420.0
local MAX_FALL    = 660.0
local WALK_SPD    = 190.0
local RUN_SPD     = 285.0
local ACCEL_G     = 1350.0
local ACCEL_A     = 880.0
local FRIC_G      = 1450.0
local JUMP_VY     = -540.0
local JUMP_CUT    = 0.48
local STOMP_VY    = -340.0
local WISP_VY     = -440.0
local COYOTE_MAX  = 0.10
local JBUF_MAX    = 0.12

-- Game modes
local M_PLAY      = 0
local M_DYING     = 1
local M_VICTORY   = 2
local M_CLEAR     = 3
local M_GAMEOVER  = 4

-- EntityStore tags & numeric slots
local TAG_ENEMY   = 1
local TAG_FEATHER = 2
local TAG_BUMP    = 3
local TAG_POPUP   = 4
local TAG_RESTORE = 5
local TAG_PART    = 6

local SL_X        = 0
local SL_Y        = 1
local SL_VX       = 2
local SL_VY       = 3
local SL_STATE    = 4
local SL_TIMER    = 5
local SL_EXTRA    = 6

-- Enemy kinds
local E_BEETLE    = 0
local E_BRAMBLE   = 1
local E_WISP      = 2

-- Particle kinds
local P_DUST      = 0
local P_SPLINTER  = 1
local P_SPARKLE   = 2
local P_RIBBON    = 3

local SAVE_SLOT   = "saves/windmill.json"
local AI          = ai_mode()
local S           = new_global_obj("windmill", "state")

local function istr(n) return tostring(math.floor(n + 0.5)) end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function env_int(name, def)
    local v = os.getenv(name)
    if v == nil or v == "" then return def end
    local n = tonumber(v)
    if n == nil then return def end
    return math.floor(n)
end

local function draw_text_str(s, x, y, scale, r, g, b)
    draw_text(s, x, y, scale, r, g, b, 1.0)
end

local function clear_tag(tag)
    local n = ent_count(tag)
    while n > 0 do
        local id = ent_at(n - 1, tag)
        if id ~= 0 then ent_destroy(id) end
        n = ent_count(tag)
    end
end

-- ---------------------------------------------------------------------------
-- Particle & Popup helpers
-- ---------------------------------------------------------------------------
local function spawn_part(x, y, vx, vy, kind, life)
    local id = ent_create(TAG_PART)
    if id ~= 0 then
        ent_set_num(id, SL_X, x)
        ent_set_num(id, SL_Y, y)
        ent_set_num(id, SL_VX, vx)
        ent_set_num(id, SL_VY, vy)
        ent_set_num(id, SL_EXTRA, kind)
        ent_set_num(id, SL_TIMER, life)
    end
end

local function emit_dust(x, y, count)
    local i = 0
    while i < count do
        local vx = (i - (count - 1) * 0.5) * 44.0
        spawn_part(x, y, vx, -35.0 - (i % 2) * 28.0, P_DUST, 0.28)
        i = i + 1
    end
end

local function emit_sparkles(x, y, count)
    local i = 0
    while i < count do
        local ang = i * (6.283 / count)
        spawn_part(x, y, math.cos(ang) * 95.0, math.sin(ang) * 95.0 - 40.0, P_SPARKLE, 0.36)
        i = i + 1
    end
end

local function emit_splinters(x, y)
    spawn_part(x, y, -110.0, -230.0, P_SPLINTER, 0.55)
    spawn_part(x + 12.0, y, 110.0, -240.0, P_SPLINTER, 0.55)
    spawn_part(x, y + 10.0, -70.0, -160.0, P_SPLINTER, 0.50)
    spawn_part(x + 12.0, y + 10.0, 75.0, -165.0, P_SPLINTER, 0.50)
end

local function emit_ribbons(x, y, count)
    local i = 0
    while i < count do
        local vx = (i - count * 0.5) * 48.0
        local vy = -180.0 - (i % 3) * 65.0
        spawn_part(x, y, vx, vy, P_RIBBON, 1.1)
        i = i + 1
    end
end

local function spawn_popup(x, y, score_val)
    local id = ent_create(TAG_POPUP)
    if id ~= 0 then
        ent_set_num(id, SL_X, x)
        ent_set_num(id, SL_Y, y)
        ent_set_num(id, SL_VY, -48.0)
        ent_set_num(id, SL_EXTRA, score_val)
        ent_set_num(id, SL_TIMER, 0.72)
    end
end

local function record_restore(col, row, orig_gid)
    local id = ent_create(TAG_RESTORE)
    if id ~= 0 then
        ent_set_num(id, SL_X, col)
        ent_set_num(id, SL_Y, row)
        ent_set_num(id, SL_EXTRA, orig_gid)
    end
end

local function spawn_bump(col, row, gid)
    local id = ent_create(TAG_BUMP)
    if id ~= 0 then
        ent_set_num(id, SL_X, col * TILE)
        ent_set_num(id, SL_Y, row * TILE)
        ent_set_num(id, SL_EXTRA, gid)
        ent_set_num(id, SL_TIMER, 0.16)
    end
end

-- ---------------------------------------------------------------------------
-- Persistence (best score in saves/windmill.json)
-- ---------------------------------------------------------------------------
local function load_best()
    if not storage_load(SAVE_SLOT) then return 0 end
    return math.floor(storage_get_num("best_score", 0))
end

local function save_best(score)
    if score > S.best then
        S.best = score
        storage_set_num("best_score", S.best)
        storage_set_str("version", "1.0")
        storage_save(SAVE_SLOT)
    end
end

-- ---------------------------------------------------------------------------
-- Map collision & slope helpers
-- ---------------------------------------------------------------------------
local function is_solid_cell(col, row)
    if col < 0 or col >= COLS or row < 0 or row >= ROWS then return false end
    return map_solid(S.map_id, col, row)
end

local function is_bridge_cell(col, row)
    if col < 0 or col >= COLS or row < 0 or row >= ROWS then return false end
    return map_tile(S.map_id, col, row) == G_BRIDGE
end

local function box_hits_solid(x, y, w, h)
    local c0 = math.floor(x / TILE)
    local c1 = math.floor((x + w - 0.01) / TILE)
    local r0 = math.floor(y / TILE)
    local r1 = math.floor((y + h - 0.01) / TILE)
    local r = r0
    while r <= r1 do
        local c = c0
        while c <= c1 do
            if is_solid_cell(c, r) then return true end
            c = c + 1
        end
        r = r + 1
    end
    return false
end

local function slope_ground_at(wx, feet_y)
    local gy = map_ground_y(S.map_id, wx, feet_y)
    if gy > 0.0 and gy <= MAP_H then return gy end
    return -1.0
end

-- ---------------------------------------------------------------------------
-- Spawns & level reset
-- ---------------------------------------------------------------------------
local function clear_entities()
    clear_tag(TAG_ENEMY)
    clear_tag(TAG_FEATHER)
    clear_tag(TAG_BUMP)
    clear_tag(TAG_POPUP)
    clear_tag(TAG_PART)
end

local function restore_modified_tiles()
    local n = ent_count(TAG_RESTORE)
    local i = 0
    while i < n do
        local id = ent_at(i, TAG_RESTORE)
        if id ~= 0 then
            local col = math.floor(ent_num(id, SL_X) + 0.5)
            local row = math.floor(ent_num(id, SL_Y) + 0.5)
            local gid = math.floor(ent_num(id, SL_EXTRA) + 0.5)
            map_set_tile(S.map_id, col, row, gid)
        end
        i = i + 1
    end
    clear_tag(TAG_RESTORE)
end

local function spawn_enemy(kind, x, y, vx, vy)
    local id = ent_create(TAG_ENEMY)
    if id ~= 0 then
        ent_set_num(id, SL_X, x)
        ent_set_num(id, SL_Y, y)
        ent_set_num(id, SL_VX, vx)
        ent_set_num(id, SL_VY, vy)
        ent_set_num(id, SL_STATE, 0)
        ent_set_num(id, SL_TIMER, 0.0)
        ent_set_num(id, SL_EXTRA, kind)
        return 1
    end
    return 0
end

local function spawn_enemies_from_map()
    local layer = map_find_layer(S.map_id, "spawns")
    if layer < 0 then return 0 end
    local count = map_obj_count(S.map_id, layer)
    local spawned = 0
    local i = 0
    while i < count do
        local nm = map_obj_name(S.map_id, layer, i)
        local ox = map_obj_x(S.map_id, layer, i)
        local oy = map_obj_y(S.map_id, layer, i)
        if nm == "beetle" then
            spawned = spawned + spawn_enemy(E_BEETLE, ox, oy, -52.0, 0.0)
        elseif nm == "bramble" then
            spawned = spawned + spawn_enemy(E_BRAMBLE, ox, oy, -68.0, 0.0)
        elseif nm == "wisp" then
            spawned = spawned + spawn_enemy(E_WISP, ox, oy, -38.0, oy)
        elseif nm == "player_start" then
            S.spawn_x = ox
            S.spawn_y = oy
        elseif nm == "checkpoint" then
            S.cp_x = ox
            S.cp_y = oy
        end
        i = i + 1
    end
    return spawned
end

-- ---------------------------------------------------------------------------
-- Stable Camera (SNOWBOUND proven model: +-55px deadzone, grounded Y anchor)
-- ---------------------------------------------------------------------------
local function cam_clamp(x, y, vw, vh)
    local max_x = math.max(0.0, MAP_W - vw)
    local min_y = -52.0
    local max_y = math.max(min_y, MAP_H - vh + 24.0)
    return clamp(x, 0.0, max_x), clamp(y, min_y, max_y)
end

local function cam_target(vw, vh)
    local tx = S.cam_focus_x - vw * 0.5
    local ty = S.cam_anchor_y - S.box_h * 0.5 - 32.0 - vh * 0.5
    return cam_clamp(tx, ty, vw, vh)
end

local function cam_reset()
    local vw, vh = camera_viewport_w(), camera_viewport_h()
    camera_forward_only(false)
    camera_smoothing(0.0)
    camera_set_bounds(0.0, -52.0, MAP_W, MAP_H + 24.0)
    S.cam_focus_x = S.px + BOX_W * 0.5
    S.cam_anchor_y = S.py + S.box_h
    S.cam_air = false
    S.cam_x, S.cam_y = cam_target(vw, vh)
    camera_snap(S.cam_x, S.cam_y)
end

local function cam_damp(value, target, rate, dt)
    local a = 1.0 - math.exp(-rate * dt)
    return value + (target - value) * a
end

local function cam_update(dt)
    local vw, vh = camera_viewport_w(), camera_viewport_h()
    camera_forward_only(false)
    camera_set_bounds(0.0, -52.0, MAP_W, MAP_H + 24.0)
    if S.cam_x == nil then cam_reset() end
    local cx = S.px + BOX_W * 0.5
    local feet = S.py + S.box_h
    -- Horizontal +-55px deadzone independent of facing (zero turnaround whip)
    if cx > S.cam_focus_x + 55.0 then
        S.cam_focus_x = cx - 55.0
    elseif cx < S.cam_focus_x - 55.0 then
        S.cam_focus_x = cx + 55.0
    end
    -- Vertical anchor follows grounded elevation; air safe band (-110/+100)
    if S.on_ground == 1 then
        if S.cam_air or math.abs(feet - S.cam_anchor_y) >= 20.0 then
            S.cam_anchor_y = feet
        end
        S.cam_air = false
    elseif feet < S.cam_anchor_y - 110.0 then
        S.cam_anchor_y = feet + 110.0
        S.cam_air = true
    elseif feet > S.cam_anchor_y + 100.0 then
        S.cam_anchor_y = feet - 100.0
        S.cam_air = true
    end
    local tx, ty = cam_target(vw, vh)
    S.cam_x = cam_damp(S.cam_x, tx, 6.0, dt)
    S.cam_y = cam_damp(S.cam_y, ty, 4.5, dt)
    S.cam_x, S.cam_y = cam_clamp(S.cam_x, S.cam_y, vw, vh)
    camera_snap(S.cam_x, S.cam_y)
end

local function reset_level(use_checkpoint)
    clear_entities()
    if not use_checkpoint then
        restore_modified_tiles()
        S.cp_active = 0
    end
    local n_en = spawn_enemies_from_map()
    S.mode = M_PLAY
    S.mtime = 0.0
    S.death_done = false
    S.big = 0
    S.box_h = SMALL_H
    if use_checkpoint and S.cp_active == 1 then
        S.px = S.cp_x - BOX_W * 0.5
        S.py = GROUND_TOP - S.box_h
    else
        S.px = S.spawn_x
        S.py = S.spawn_y - S.box_h
    end
    S.vx = 0.0
    S.vy = 0.0
    S.facing = 1
    S.on_ground = 1
    S.coyote = COYOTE_MAX
    S.jbuf = 0.0
    S.invuln = 0.0
    S.hitstop = 0.0
    S.land_squash = 0.0
    S.run_anim = 0.0
    S.time_left = 300.0
    S.win_bonus = 0
    S.sail_speed = 0.65
    cam_reset()
    return n_en
end

local function full_reset()
    S.lives = 3
    S.score = 0
    S.emblems = 0
    S.cp_active = 0
    reset_level(false)
end

-- ---------------------------------------------------------------------------
-- Block interactions (Rune Chest & Timber Crate)
-- ---------------------------------------------------------------------------
local function bump_enemy_above(col, row)
    local bx0 = col * TILE - 4.0
    local bx1 = (col + 1) * TILE + 4.0
    local by = row * TILE
    local n = ent_count(TAG_ENEMY)
    local i = 0
    while i < n do
        local id = ent_at(i, TAG_ENEMY)
        if id ~= 0 and ent_num(id, SL_STATE) == 0 then
            local ex, ey = ent_num(id, SL_X), ent_num(id, SL_Y)
            if ex + 26.0 > bx0 and ex < bx1 and ey + 28.0 >= by - 14.0 and ey <= by + 6.0 then
                ent_set_num(id, SL_STATE, 1)
                ent_set_num(id, SL_TIMER, 0.35)
                S.score = S.score + 100
                spawn_popup(ex, ey - 10.0, 100)
                audio_play("brick", 0.35)
            end
        end
        i = i + 1
    end
end

local function hit_head_tile(col, row)
    if col < 0 or col >= COLS or row < 0 or row >= ROWS then return end
    local gid = map_tile(S.map_id, col, row)
    if gid == G_CHEST then
        record_restore(col, row, G_CHEST)
        map_set_tile(S.map_id, col, row, G_USED)
        spawn_bump(col, row, G_USED)
        bump_enemy_above(col, row)
        if S.big == 0 and (col == 11 or col == 80) then
            local fid = ent_create(TAG_FEATHER)
            if fid ~= 0 then
                ent_set_num(fid, SL_X, col * TILE + 4.0)
                ent_set_num(fid, SL_Y, (row - 1) * TILE + 4.0)
                ent_set_num(fid, SL_VX, 62.0)
                ent_set_num(fid, SL_VY, -140.0)
                ent_set_num(fid, SL_TIMER, 0.0)
            end
            audio_play("launch", 0.42)
            log_number(510000 + col)
        else
            S.emblems = S.emblems + 1
            S.score = S.score + 100
            emit_sparkles(col * TILE + 16.0, row * TILE - 8.0, 6)
            spawn_popup(col * TILE + 8.0, row * TILE - 16.0, 100)
            audio_play("coin", 0.42)
            log_number(500000 + col)
        end
    elseif gid == G_CRATE then
        bump_enemy_above(col, row)
        if S.big == 1 then
            record_restore(col, row, G_CRATE)
            map_set_tile(S.map_id, col, row, 0)
            emit_splinters(col * TILE + 10.0, row * TILE + 8.0)
            S.score = S.score + 50
            audio_play("brick", 0.45)
            log_number(520000 + col)
        else
            spawn_bump(col, row, G_CRATE)
            audio_play("wall", 0.35)
        end
    end
end

-- ---------------------------------------------------------------------------
-- Player physics & collectibles
-- ---------------------------------------------------------------------------
local function collect_emblems()
    local c0 = clamp(math.floor(S.px / TILE), 0, COLS - 1)
    local c1 = clamp(math.floor((S.px + BOX_W) / TILE), 0, COLS - 1)
    local r0 = clamp(math.floor(S.py / TILE), 0, ROWS - 1)
    local r1 = clamp(math.floor((S.py + S.box_h) / TILE), 0, ROWS - 1)
    local r = r0
    while r <= r1 do
        local c = c0
        while c <= c1 do
            if map_tile(S.map_id, c, r) == G_EMBLEM then
                record_restore(c, r, G_EMBLEM)
                map_set_tile(S.map_id, c, r, 0)
                S.emblems = S.emblems + 1
                S.score = S.score + 50
                emit_sparkles(c * TILE + 16.0, r * TILE + 16.0, 5)
                audio_play("coin", 0.38)
            end
            c = c + 1
        end
        r = r + 1
    end
end

local function power_up_player()
    if S.big == 0 then
        local bottom = S.py + S.box_h
        S.big = 1
        S.box_h = BIG_H
        S.py = bottom - S.box_h
    end
    S.score = S.score + 500
    emit_sparkles(S.px + BOX_W * 0.5, S.py + S.box_h * 0.5, 10)
    spawn_popup(S.px, S.py - 12.0, 500)
    audio_play("win", 0.38)
    log_number(530000)
end

local function hurt_player()
    if S.invuln > 0.0 or S.mode ~= M_PLAY then return end
    if S.big == 1 then
        local bottom = S.py + S.box_h
        S.big = 0
        S.box_h = SMALL_H
        S.py = bottom - S.box_h
        S.invuln = 1.6
        S.vy = -220.0
        audio_play("brick", 0.45)
    else
        S.mode = M_DYING
        S.mtime = 0.0
        S.death_done = false
        S.vy = -310.0
        audio_play("lose", 0.5)
        log_number(300010)
    end
end

local function step_player(dt, intent_x, running, jp, jh)
    local was_ground = S.on_ground
    local max_spd = running and RUN_SPD or WALK_SPD
    local accel = (S.on_ground == 1) and ACCEL_G or ACCEL_A

    if intent_x ~= 0.0 then
        S.facing = intent_x > 0.0 and 1 or -1
        if S.on_ground == 1 and ((intent_x > 0 and S.vx < -90.0) or (intent_x < 0 and S.vx > 90.0)) then
            S.skidding = 1
            if (S.frame_n % 4) == 0 then emit_dust(S.px + BOX_W * 0.5, S.py + S.box_h - 2.0, 1) end
        else
            S.skidding = 0
        end
        S.vx = clamp(S.vx + intent_x * accel * dt, -max_spd, max_spd)
    else
        S.skidding = 0
        if S.on_ground == 1 then
            if S.vx > 0.0 then S.vx = math.max(0.0, S.vx - FRIC_G * dt)
            elseif S.vx < 0.0 then S.vx = math.min(0.0, S.vx + FRIC_G * dt) end
        end
    end

    if jp then S.jbuf = JBUF_MAX end
    if S.jbuf > 0.0 then S.jbuf = S.jbuf - dt end
    if S.on_ground == 1 then S.coyote = COYOTE_MAX
    elseif S.coyote > 0.0 then S.coyote = S.coyote - dt end

    if S.jbuf > 0.0 and S.coyote > 0.0 then
        S.vy = JUMP_VY
        S.on_ground = 0
        S.coyote = 0.0
        S.jbuf = 0.0
        emit_dust(S.px + BOX_W * 0.5, S.py + S.box_h - 2.0, 4)
        audio_play("jump", 0.35)
    end

    if not jh and S.vy < -180.0 then
        S.vy = S.vy * (1.0 - (1.0 - JUMP_CUT) * dt * 14.0)
    end

    -- Horizontal sweep
    local nx = clamp(S.px + S.vx * dt, 0.0, MAP_W - BOX_W)
    if not box_hits_solid(nx, S.py + 2.0, BOX_W, S.box_h - 6.0) then
        S.px = nx
    elseif S.on_ground == 1 and not box_hits_solid(nx, S.py - 12.0, BOX_W, S.box_h - 4.0) then
        S.px = nx
        S.py = S.py - 12.0
    else
        S.vx = 0.0
    end

    -- Gravity + vertical sweep
    local prev_bot = S.py + S.box_h
    S.vy = math.min(MAX_FALL, S.vy + GRAV * dt)
    local ny = S.py + S.vy * dt
    S.on_ground = 0

    if S.vy < 0.0 then
        if box_hits_solid(S.px + 2.0, ny, BOX_W - 4.0, S.box_h) then
            local head_r = math.floor(ny / TILE)
            local head_c = math.floor((S.px + BOX_W * 0.5) / TILE)
            hit_head_tile(head_c, head_r)
            S.py = (head_r + 1) * TILE
            S.vy = 0.0
        else
            S.py = ny
        end
    else
        local sgy = slope_ground_at(S.px + BOX_W * 0.5, ny + S.box_h)
        if sgy > 0.0 and ny + S.box_h >= sgy - 6.0 and prev_bot <= sgy + 16.0 then
            S.py = sgy - S.box_h
            S.vy = 0.0
            S.on_ground = 1
        elseif box_hits_solid(S.px + 2.0, ny, BOX_W - 4.0, S.box_h) then
            local foot_r = math.floor((ny + S.box_h) / TILE)
            S.py = foot_r * TILE - S.box_h
            S.vy = 0.0
            S.on_ground = 1
        else
            local new_bot = ny + S.box_h
            local br = math.floor(new_bot / TILE)
            local b_top = br * TILE
            local bc0 = math.floor((S.px + 3.0) / TILE)
            local bc1 = math.floor((S.px + BOX_W - 3.0) / TILE)
            if prev_bot <= b_top + 6.0 and new_bot >= b_top and (is_bridge_cell(bc0, br) or is_bridge_cell(bc1, br)) then
                S.py = b_top - S.box_h
                S.vy = 0.0
                S.on_ground = 1
            else
                S.py = ny
            end
        end
    end

    if was_ground == 0 and S.on_ground == 1 then
        S.land_squash = 0.12
        emit_dust(S.px + BOX_W * 0.5, S.py + S.box_h - 2.0, 3)
    end
    if S.land_squash > 0.0 then S.land_squash = math.max(0.0, S.land_squash - dt) end
    if S.invuln > 0.0 then S.invuln = math.max(0.0, S.invuln - dt) end
    if S.on_ground == 1 and math.abs(S.vx) > 15.0 then
        S.run_anim = S.run_anim + dt * (math.abs(S.vx) / 26.0)
    end

    collect_emblems()

    -- Windvane Checkpoint check
    if S.cp_active == 0 and S.px + BOX_W >= S.cp_x - 10.0 then
        S.cp_active = 1
        S.score = S.score + 250
        emit_sparkles(S.cp_x, S.cp_y - 8.0, 10)
        spawn_popup(S.cp_x - 16.0, S.cp_y - 24.0, 250)
        audio_play("win", 0.35)
        log_number(300050)
    end

    if S.py > MAP_H + 32.0 then
        S.mode = M_DYING
        S.mtime = 0.0
        S.death_done = false
        S.vy = -200.0
        audio_play("lose", 0.5)
        log_number(300011)
    end
end

-- ---------------------------------------------------------------------------
-- Enemy & Feather updates
-- ---------------------------------------------------------------------------
local function update_enemies(dt)
    local i = ent_count(TAG_ENEMY) - 1
    while i >= 0 do
        local id = ent_at(i, TAG_ENEMY)
        if id ~= 0 then
            local st = ent_num(id, SL_STATE)
            local kind = math.floor(ent_num(id, SL_EXTRA) + 0.5)
            local ex, ey = ent_num(id, SL_X), ent_num(id, SL_Y)
            local evx, evy = ent_num(id, SL_VX), ent_num(id, SL_VY)
            if st == 1 then
                local tm = ent_num(id, SL_TIMER) - dt
                if tm <= 0.0 then ent_destroy(id) else ent_set_num(id, SL_TIMER, tm) end
            elseif math.abs(ex - S.px) < 760.0 then
                local t = ent_num(id, SL_TIMER) + dt
                ent_set_num(id, SL_TIMER, t)
                if kind == E_WISP then
                    local base_y = evy
                    local nx = ex + evx * dt
                    local col = math.floor((nx + (evx > 0 and 26.0 or 0.0)) / TILE)
                    local row = math.floor((ey + 12.0) / TILE)
                    if nx < 32.0 or nx > MAP_W - 64.0 or is_solid_cell(col, row) then
                        evx = -evx
                    else
                        ex = nx
                    end
                    if math.floor(t / 3.2) ~= math.floor((t - dt) / 3.2) then evx = -evx end
                    ey = base_y + math.sin(t * 3.1) * 22.0
                    ent_set_num(id, SL_X, ex); ent_set_num(id, SL_Y, ey)
                    ent_set_num(id, SL_VX, evx); ent_set_num(id, SL_VY, base_y)
                else
                    local nx = ex + evx * dt
                    if box_hits_solid(nx, ey + 2.0, 26.0, 24.0) or nx < 16.0 or nx > MAP_W - 48.0 then
                        evx = -evx
                    else
                        ex = nx
                    end
                    evy = math.min(MAX_FALL, evy + GRAV * dt)
                    local ny = ey + evy * dt
                    if box_hits_solid(ex + 2.0, ny, 22.0, 28.0) then
                        local fr = math.floor((ny + 28.0) / TILE)
                        ey = fr * TILE - 28.0
                        evy = 0.0
                        if kind == E_BRAMBLE and math.fmod(t, 1.4) < dt then evy = -260.0 end
                        local ahead_c = math.floor((ex + (evx > 0 and 28.0 or -2.0)) / TILE)
                        if not is_solid_cell(ahead_c, fr) then evx = -evx end
                    else
                        ey = ny
                    end
                    if ey > MAP_H + 64.0 then
                        ent_destroy(id)
                    else
                        ent_set_num(id, SL_X, ex); ent_set_num(id, SL_Y, ey)
                        ent_set_num(id, SL_VX, evx); ent_set_num(id, SL_VY, evy)
                    end
                end

                if S.mode == M_PLAY and ex + 24.0 > S.px + 2.0 and ex + 2.0 < S.px + BOX_W - 2.0
                    and ey + 26.0 > S.py + 2.0 and ey + 2.0 < S.py + S.box_h then
                    local p_bot = S.py + S.box_h
                    if S.vy > 0.0 and p_bot - ey < 18.0 then
                        ent_set_num(id, SL_STATE, 1)
                        ent_set_num(id, SL_TIMER, 0.35)
                        S.vy = (kind == E_WISP) and WISP_VY or STOMP_VY
                        S.hitstop = 0.045
                        local pts = (kind == E_WISP) and 200 or ((kind == E_BRAMBLE) and 150 or 100)
                        S.score = S.score + pts
                        emit_sparkles(ex + 14.0, ey + 10.0, 6)
                        spawn_popup(ex, ey - 10.0, pts)
                        audio_play("paddle", 0.45)
                        log_number(300040 + kind)
                    else
                        hurt_player()
                    end
                end
            end
        end
        i = i - 1
    end
end

local function update_feathers(dt)
    local i = ent_count(TAG_FEATHER) - 1
    while i >= 0 do
        local id = ent_at(i, TAG_FEATHER)
        if id ~= 0 then
            local fx, fy = ent_num(id, SL_X), ent_num(id, SL_Y)
            local fvx, fvy = ent_num(id, SL_VX), ent_num(id, SL_VY)
            fvy = math.min(260.0, fvy + 680.0 * dt)
            local nx = fx + fvx * dt
            if box_hits_solid(nx, fy + 2.0, 22.0, 22.0) then fvx = -fvx else fx = nx end
            local ny = fy + fvy * dt
            if box_hits_solid(fx + 2.0, ny, 18.0, 24.0) then
                local fr = math.floor((ny + 24.0) / TILE)
                fy = fr * TILE - 24.0
                fvy = 0.0
            else
                fy = ny
            end
            ent_set_num(id, SL_X, fx); ent_set_num(id, SL_Y, fy)
            ent_set_num(id, SL_VX, fvx); ent_set_num(id, SL_VY, fvy)
            if fx + 24.0 > S.px and fx < S.px + BOX_W and fy + 24.0 > S.py and fy < S.py + S.box_h then
                ent_destroy(id)
                power_up_player()
            elseif fy > MAP_H + 64.0 then
                ent_destroy(id)
            end
        end
        i = i - 1
    end
end

local function update_fx(dt)
    local i = ent_count(TAG_BUMP) - 1
    while i >= 0 do
        local id = ent_at(i, TAG_BUMP)
        if id ~= 0 then
            local t = ent_num(id, SL_TIMER) - dt
            if t <= 0.0 then ent_destroy(id) else ent_set_num(id, SL_TIMER, t) end
        end
        i = i - 1
    end
    i = ent_count(TAG_POPUP) - 1
    while i >= 0 do
        local id = ent_at(i, TAG_POPUP)
        if id ~= 0 then
            local t = ent_num(id, SL_TIMER) - dt
            if t <= 0.0 then ent_destroy(id)
            else
                ent_set_num(id, SL_Y, ent_num(id, SL_Y) + ent_num(id, SL_VY) * dt)
                ent_set_num(id, SL_TIMER, t)
            end
        end
        i = i - 1
    end
    i = ent_count(TAG_PART) - 1
    while i >= 0 do
        local id = ent_at(i, TAG_PART)
        if id ~= 0 then
            local t = ent_num(id, SL_TIMER) - dt
            if t <= 0.0 then ent_destroy(id)
            else
                local kind = math.floor(ent_num(id, SL_EXTRA) + 0.5)
                local vy = ent_num(id, SL_VY) + ((kind == P_SPLINTER) and 760.0 or ((kind == P_RIBBON) and 140.0 or 60.0)) * dt
                ent_set_num(id, SL_X, ent_num(id, SL_X) + ent_num(id, SL_VX) * dt)
                ent_set_num(id, SL_Y, ent_num(id, SL_Y) + vy * dt)
                ent_set_num(id, SL_VY, vy)
                ent_set_num(id, SL_TIMER, t)
            end
        end
        i = i - 1
    end
end

-- ---------------------------------------------------------------------------
-- Input & Built-in Autopilot (--ai)
-- ---------------------------------------------------------------------------
local function build_intent(dt)
    local pad = input_pad_connected(0)
    local left  = input_key_down("left") or input_key_down("a")
    local right = input_key_down("right") or input_key_down("d")
    local run   = input_key_down("left_shift") or input_key_down("right_shift") or input_key_down("j")
    local jp    = input_key_pressed("space") or input_key_pressed("w") or input_key_pressed("up")
    local jh    = input_key_down("space") or input_key_down("w") or input_key_down("up")
    if pad then
        local lx = input_pad_axis(0, "left_x")
        if lx < -0.35 or input_pad_down(0, "dpad_left") then left = true end
        if lx > 0.35 or input_pad_down(0, "dpad_right") then right = true end
        if input_pad_down(0, "x") then run = true end
        if input_pad_pressed(0, "a") then jp = true end
        if input_pad_down(0, "a") then jh = true end
    end

    if left or right or jp or run then S.human_seen = 1 end

    if AI and S.human_seen == 0 then
        local ix = 1.0
        local want_jump = false
        local pc = math.floor((S.px + BOX_W + 14.0) / TILE)
        local pr = math.floor((S.py + S.box_h - 4.0) / TILE)
        if is_solid_cell(pc, pr) or (S.on_ground == 1 and not is_solid_cell(pc, 13) and not is_solid_cell(pc, 12)) then
            want_jump = true
        end
        local n = ent_count(TAG_ENEMY)
        local i = 0
        while i < n do
            local id = ent_at(i, TAG_ENEMY)
            if id ~= 0 and ent_num(id, SL_STATE) == 0 then
                local dx = ent_num(id, SL_X) - S.px
                if dx > 12.0 and dx < 82.0 and math.abs(ent_num(id, SL_Y) - S.py) < 42.0 then
                    want_jump = true
                end
            end
            i = i + 1
        end
        if want_jump and S.on_ground == 1 then
            S.ai_hold = 0.24
            return ix, true, true, true
        end
        if S.ai_hold > 0.0 then
            S.ai_hold = S.ai_hold - dt
            return ix, true, false, true
        end
        return ix, true, false, false
    end

    local ix = 0.0
    if left then ix = ix - 1.0 end
    if right then ix = ix + 1.0 end
    return ix, run, jp, jh
end

-- ---------------------------------------------------------------------------
-- Headless deterministic test drivers (WINDMILL_TEST_PHYS / WINDMILL_TEST_BLOCKS)
-- ---------------------------------------------------------------------------
local function run_phys_mode(dt)
    local f = S.frame_n
    local ix, run, jp, jh = 0.0, false, false, false
    if f >= 10 and f < 80 then ix = 1.0; run = true
    elseif f == 80 then ix = 1.0; jp = true; jh = true
    elseif f > 80 and f < 105 then ix = 1.0; jh = true
    elseif f >= 120 and f < 260 then ix = 1.0; run = true end
    step_player(dt, ix, run, jp, jh)
    update_enemies(dt)
    update_feathers(dt)
    if f == 95 and S.py < GROUND_TOP - S.box_h - 40.0 then log_number(810001) end
    if f == 250 and S.px > 420.0 then log_number(810002) end
    if f == 300 and S.on_ground == 1 then log_number(810003) end
end

local function run_blocks_mode(dt)
    local f = S.frame_n
    if f == 10 then
        S.px = 11.0 * TILE + 5.0
        S.py = GROUND_TOP - S.box_h
        S.vx = 0.0; S.vy = 0.0; S.on_ground = 1
    end
    local ix, jp, jh = 0.0, false, false
    if f == 20 then jp = true; jh = true end
    if f > 20 and f < 40 then jh = true end
    if f >= 75 and f < 160 then ix = 1.0 end
    if f == 190 then
        S.px = 12.0 * TILE + 5.0
        S.py = GROUND_TOP - S.box_h
        S.vx = 0.0; S.vy = 0.0; S.on_ground = 1
    end
    if f == 200 then jp = true; jh = true end
    if f > 200 and f < 222 then jh = true end
    step_player(dt, ix, false, jp, jh)
    update_feathers(dt)
    if f == 260 then
        if map_tile(S.map_id, 11, 9) == G_USED then log_number(820001) end
        if S.big == 1 then log_number(820002) end
        if map_tile(S.map_id, 12, 9) == 0 then log_number(820003) end
    end
end

-- ---------------------------------------------------------------------------
-- Rendering: HD illustrated parallax, terrain atlas, props, hero, enemies, HUD
-- The tilemap sheet (assets/w_tiles.png) is transparent: collision lives in
-- assets/windmill.json and every visible tile is painted from the HD atlas.
-- ---------------------------------------------------------------------------
local TSCALE = 0.30          -- world px per terrain-atlas px
local GRASS_SOIL = 50.0      -- atlas y of the soil line inside the grass strip
local GRASS_BOT = 137.0      -- atlas y where the grass strip ends

local function draw_tiled_layer(tex, tex_w, tex_h, cam_x, y, factor, vw)
    local ox = -math.fmod(cam_x * factor, tex_w)
    if ox > 0.0 then ox = ox - tex_w end
    local x = cam_x + ox
    while x < cam_x + vw + tex_w do
        sprite_draw(tex, x, y, tex_w, tex_h)
        x = x + tex_w
    end
end

-- Horizontal textured span, repeating a seamless atlas band of width period.
local function draw_band(sx0, sy, sw, sh, period, wx, dy, dw, dh, tint)
    local u = math.fmod(wx / TSCALE, period)
    if u < 0.0 then u = u + period end
    local need = dw / TSCALE
    local x = wx
    while need > 0.05 do
        local take = math.min(need, period - u)
        sprite_draw_flip_tinted(S.tex_terrain, sx0 + u, sy, take, sh, x, dy, take * TSCALE, dh,
                                0.0, 0.0, 1.0, 1.0, 1.0, tint)
        x = x + take * TSCALE
        need = need - take
        u = 0.0
    end
end

local function bump_offset(col, row)
    local n = ent_count(TAG_BUMP)
    local i = 0
    while i < n do
        local id = ent_at(i, TAG_BUMP)
        if id ~= 0 and math.floor(ent_num(id, SL_X) / TILE + 0.5) == col
            and math.floor(ent_num(id, SL_Y) / TILE + 0.5) == row then
            return -math.sin(ent_num(id, SL_TIMER) / 0.16 * math.pi) * 7.0
        end
        i = i + 1
    end
    return 0.0
end

local function draw_prop_cell(cell, x, y, w, h, alpha)
    sprite_draw_flip_tinted(S.tex_props, cell * 160.0, 0.0, 160.0, 160.0, x, y, w, h, 0.0, 0.0, 1.0, 1.0, 1.0, alpha)
end

local function draw_shadow(cx, feet, w, alpha)
    sprite_draw_flip_tinted(S.tex_fx, 0.0, 0.0, 128.0, 64.0, cx - w * 0.5, feet - w * 0.16, w, w * 0.32,
                            0.0, 0.0, 1.0, 1.0, 1.0, alpha)
end

local function draw_background(left, top, vw, vh)
    local sw = 2048.0 * (vh + 40.0) / 576.0
    draw_tiled_layer(S.tex_sky, sw, vh + 40.0, left, top - 20.0, 0.06, vw)
    -- hills / windmills / aqueduct, bottom tucked behind the meadow
    local hh = 330.0
    local hw = 2560.0 * hh / 720.0
    draw_tiled_layer(S.tex_hills, hw, hh, left, GROUND_TOP - hh + 46.0, 0.22, vw)
    -- warm diagonal sunlight shafts
    draw_set_blend(1)
    local i = 0
    while i < 3 do
        local sx = left + math.fmod(i * 380.0 - left * 0.12 + S.clock * 4.0, vw + 420.0) - 160.0
        sprite_draw_rotated_tinted(S.tex_fx, 128.0, 0.0, 128.0, 256.0, sx, top - 60.0, 150.0, vh + 120.0,
                                   0.42, 75.0, 0.0, 1.0, 0.92, 0.70, 0.16)
        i = i + 1
    end
    draw_set_blend(0)
end

local function draw_terrain(left, vw)
    local c0 = math.max(0, math.floor(left / TILE) - 1)
    local c1 = math.min(COLS - 1, math.floor((left + vw) / TILE) + 1)
    local c = c0
    -- creeks: water showing through the gaps in the meadow
    while c <= c1 do
        if map_tile(S.map_id, c, 13) == 0 and map_tile(S.map_id, c, 12) ~= G_SLOPE_UP then
            local x = c * TILE
            if (c >= 42 and c <= 43) or (c >= 73 and c <= 74) then
                draw_quad(x, GROUND_TOP + 6.0, TILE, MAP_H - GROUND_TOP, 0.22, 0.52, 0.78, 0.92)
                draw_quad(x, GROUND_TOP + 6.0 + math.sin(S.clock * 2.0 + c) * 1.5, TILE, 3.0, 0.72, 0.90, 1.0, 0.55)
            end
        end
        c = c + 1
    end
    c = c0
    while c <= c1 do
        local x = c * TILE
        if map_tile(S.map_id, c, 13) == G_GRASS then
            draw_band(0.0, 160.0, 0.0, 160.0, 512.0, x, GROUND_TOP + 20.0, TILE, MAP_H - GROUND_TOP - 20.0, 1.0)
            draw_band(0.0, 0.0, 0.0, GRASS_BOT, 1024.0, x, GROUND_TOP - GRASS_SOIL * TSCALE, TILE, GRASS_BOT * TSCALE, 1.0)
        end
        local r = 0
        while r <= 12 do
            local g = map_tile(S.map_id, c, r)
            local y = r * TILE
            if g == G_STONE then
                local u = math.fmod(c * TILE / TSCALE, 480.0)
                local v = math.fmod(r * TILE / TSCALE, 128.0)
                local tw = math.min(TILE / TSCALE, 480.0 - u)
                local th = math.min(TILE / TSCALE, 128.0 - v)
                sprite_draw_region(S.tex_terrain, 530.0 + u, 160.0 + v, tw, th, x, y, tw * TSCALE, th * TSCALE)
                if tw < TILE / TSCALE then
                    sprite_draw_region(S.tex_terrain, 530.0, 160.0 + v, TILE / TSCALE - tw, th, x + tw * TSCALE, y, TILE - tw * TSCALE, th * TSCALE)
                end
                if map_tile(S.map_id, c, r - 1) ~= G_STONE then
                    sprite_draw_region(S.tex_terrain, 1024.0, 330.0, 120.0, 90.0, x - 2.0, y - 16.0, 36.0, 22.0)
                end
            elseif g == G_BRIDGE then
                draw_band(0.0, 330.0, 0.0, 80.0, 1024.0, x, y - 6.0 * TSCALE, TILE, 80.0 * TSCALE, 1.0)
            elseif g == G_SLOPE_UP or g == G_SLOPE_DN then
                local yl = (g == G_SLOPE_UP) and (y + TILE) or y
                local yr = (g == G_SLOPE_UP) and y or (y + TILE)
                local ov = GRASS_SOIL * TSCALE
                sprite_draw_region(S.tex_slopes, (g == G_SLOPE_UP) and 0.0 or 107.0, 0.0, 107.0, 470.0,
                                   x, y - GRASS_SOIL * TSCALE, TILE, 470.0 * TSCALE)
            elseif g == G_DIRT then
                if map_tile(S.map_id, c, 13) ~= G_GRASS then
                    draw_band(0.0, 160.0, 0.0, 160.0, 512.0, x, y, TILE, TILE, 1.0)
                end
            end
            r = r + 1
        end
        c = c + 1
    end
    -- props and decorations on top of terrain
    c = c0
    while c <= c1 do
        local r = 0
        while r <= 12 do
            local g = map_tile(S.map_id, c, r)
            local x = c * TILE
            local y = r * TILE
            if g == G_CRATE then
                draw_prop_cell(0, x - 3.0, y - 3.0 + bump_offset(c, r), 38.0, 38.0, 1.0)
            elseif g == G_CHEST then
                local bob = math.sin(S.clock * 3.0 + c) * 1.2
                draw_prop_cell(1, x - 4.0, y - 6.0 + bob + bump_offset(c, r), 40.0, 40.0, 1.0)
            elseif g == G_USED then
                draw_prop_cell(5, x - 4.0, y - 6.0 + bump_offset(c, r), 40.0, 40.0, 1.0)
            elseif g == G_EMBLEM then
                local bob = math.sin(S.clock * 4.0 + c * 0.7) * 3.0
                draw_set_blend(1)
                sprite_draw_flip_tinted(S.tex_fx, 256.0, 0.0, 128.0, 128.0, x - 8.0, y - 8.0 + bob, 48.0, 48.0, 0.0, 0.0, 1.0, 0.85, 0.4, 0.35)
                draw_set_blend(0)
                draw_prop_cell(2, x - 1.0, y - 1.0 + bob, 34.0, 34.0, 1.0)
            elseif g == G_BARREL_T then
                local rows = 1
                while map_tile(S.map_id, c, r + rows) == G_BARREL_B do rows = rows + 1 end
                local h = (rows + 1) * TILE + 4.0
                draw_prop_cell(4, x - 5.0, y + (rows + 1) * TILE - h + 2.0, 42.0, h, 1.0)
            elseif g == 16 then
                sprite_draw_region(S.tex_terrain, 1024.0, 330.0, 120.0, 90.0, x - 6.0, y + TILE - 26.0, 44.0, 28.0)
            end
            r = r + 1
        end
        c = c + 1
    end
end

local function draw_hero()
    if S.invuln > 0.0 and (S.frame_n % 6) < 3 then return end
    local pose = 0
    if S.mode == M_DYING then pose = 4
    elseif S.mode == M_VICTORY or S.mode == M_CLEAR then pose = 5
    elseif S.on_ground == 0 then pose = (S.vy < 0.0) and 3 or 4
    elseif S.skidding == 1 then pose = 2
    elseif math.abs(S.vx) > 15.0 then pose = 1 + (math.floor(S.run_anim * 0.5) % 2)
    else pose = 0 end

    local mirror = (S.facing < 0)
    local row = ((S.big == 1) and 1 or 0) + (mirror and 2 or 0)
    local dh = (S.big == 1) and 66.0 or 56.0
    local dw = dh
    local sx, sy = 1.0, 1.0
    local ang = 0.0
    if S.on_ground == 0 and S.mode == M_PLAY then
        sy = 1.0 + math.min(0.12, math.abs(S.vy) / 5400.0)
        sx = 1.0 / sy
    elseif math.abs(S.vx) > 15.0 and S.skidding == 0 then
        sy = 1.0 + math.sin(S.run_anim * 1.6) * 0.035
        sx = 1.0 - math.sin(S.run_anim * 1.6) * 0.025
    else
        sy = 1.0 + math.sin(S.clock * 2.4) * 0.015
    end
    if S.land_squash > 0.0 then
        local k = S.land_squash / 0.12
        sy = sy - 0.20 * k
        sx = sx + 0.18 * k
    end
    if S.skidding == 1 then ang = mirror and 0.16 or -0.16 end
    if S.mode == M_DYING then ang = S.mtime * 5.0 end
    dw = dw * sx
    dh = dh * sy
    local feet = S.py + S.box_h + 1.0
    local cx = S.px + BOX_W * 0.5
    if S.on_ground == 1 and S.mode ~= M_DYING then
        draw_shadow(cx, feet, dw * 0.78, 0.55)
    end
    local base = 154.0 / 160.0
    sprite_draw_rotated_tinted(S.tex_hero, pose * 160.0, row * 160.0, 160.0, 160.0,
                               cx - dw * 0.5, feet - dh * base, dw, dh, ang, dw * 0.5, dh * base,
                               1.0, 1.0, 1.0, 1.0)
end

local function draw_enemies()
    local n = ent_count(TAG_ENEMY)
    local i = 0
    while i < n do
        local id = ent_at(i, TAG_ENEMY)
        if id ~= 0 then
            local kind = math.floor(ent_num(id, SL_EXTRA) + 0.5)
            local st = ent_num(id, SL_STATE)
            local ex, ey = ent_num(id, SL_X), ent_num(id, SL_Y)
            local t = ent_num(id, SL_TIMER)
            local vx = ent_num(id, SL_VX)
            local size = (kind == E_WISP) and 46.0 or 42.0
            local cx = ex + 13.0
            local feet = ey + 28.0
            local sx, sy, ang, lift = 1.0, 1.0, 0.0, 0.0
            if kind == E_BEETLE then
                lift = -math.abs(math.sin(t * 7.0)) * 2.0
                ang = math.sin(t * 7.0) * 0.07
            elseif kind == E_BRAMBLE then
                ang = t * ((vx > 0.0) and 5.0 or -5.0)
                sy = 1.0 + math.sin(t * 9.0) * 0.05
                sx = 1.0 - math.sin(t * 9.0) * 0.05
            else
                lift = math.sin(t * 2.3) * 2.5
                ang = math.sin(t * 1.7) * 0.08
            end
            if st == 1 then sx = 1.35; sy = 0.38; ang = 0.0 end
            if kind ~= E_WISP and st ~= 1 then draw_shadow(cx, feet + 1.0, size * 0.8, 0.5) end
            if kind == E_WISP then
                draw_set_blend(1)
                sprite_draw_flip_tinted(S.tex_fx, 256.0, 0.0, 128.0, 128.0, cx - 30.0, feet - 40.0 + lift, 60.0, 60.0, 0.0, 0.0, 1.0, 0.9, 0.55, 0.35)
                draw_set_blend(0)
            end
            local dw, dh = size * sx, size * sy
            local base = 154.0 / 160.0
            local flip = (kind ~= E_BRAMBLE and vx > 0.0) and -1.0 or 1.0
            -- mirrored by negative width is not supported; draw unflipped rotated
            sprite_draw_rotated_tinted(S.tex_enemies, kind * 160.0, 0.0, 160.0, 160.0,
                                       cx - dw * 0.5, feet - dh * base + lift, dw, dh, ang,
                                       dw * 0.5, dh * base, 1.0, 1.0, 1.0, 1.0)
        end
        i = i + 1
    end
end

local function draw_world_props_and_fx()
    local cp_src = (S.cp_active == 1) and 7 or 6
    if S.cp_active == 1 then
        draw_set_blend(1)
        sprite_draw_flip_tinted(S.tex_fx, 256.0, 0.0, 128.0, 128.0, S.cp_x - 34.0, GROUND_TOP - 70.0, 68.0, 68.0, 0.0, 0.0, 1.0, 0.85, 0.4, 0.4)
        draw_set_blend(0)
    end
    draw_shadow(S.cp_x, GROUND_TOP + 1.0, 30.0, 0.45)
    draw_prop_cell(cp_src, S.cp_x - 26.0, GROUND_TOP - 56.0, 52.0, 56.0, 1.0)

    local tx = 123.0 * TILE - 6.0
    local th = 262.0
    local tw = th * 420.0 / 748.0
    local ty = GROUND_TOP + 4.0 - th
    -- sails behind the tower cap
    local scx = tx + tw * 0.5
    local scy = ty + th * 0.30
    local ss = 176.0
    sprite_draw_rotated(S.tex_sails, 0.0, 0.0, 512.0, 512.0, scx - ss * 0.5, scy - ss * 0.5, ss, ss, S.sail_angle, ss * 0.5, ss * 0.5)
    sprite_draw(S.tex_tower, tx, ty, tw, th)

    local nf = ent_count(TAG_FEATHER)
    local i = 0
    while i < nf do
        local id = ent_at(i, TAG_FEATHER)
        if id ~= 0 then
            local bob = math.sin(S.clock * 6.0) * 3.0
            local fx, fy = ent_num(id, SL_X), ent_num(id, SL_Y) + bob
            draw_set_blend(1)
            sprite_draw_flip_tinted(S.tex_fx, 256.0, 0.0, 128.0, 128.0, fx - 10.0, fy - 10.0, 48.0, 48.0, 0.0, 0.0, 1.0, 0.9, 0.5, 0.45)
            draw_set_blend(0)
            draw_prop_cell(3, fx - 6.0, fy - 8.0, 40.0, 40.0, 1.0)
        end
        i = i + 1
    end

    local npt = ent_count(TAG_PART)
    i = 0
    while i < npt do
        local id = ent_at(i, TAG_PART)
        if id ~= 0 then
            local kind = math.floor(ent_num(id, SL_EXTRA) + 0.5)
            local px, py = ent_num(id, SL_X), ent_num(id, SL_Y)
            if kind == P_DUST then
                sprite_draw_flip_tinted(S.tex_fx, 256.0, 128.0, 64.0, 64.0, px - 6.0, py - 6.0, 12.0, 12.0, 0.0, 0.0, 0.98, 0.95, 0.86, 0.7)
            elseif kind == P_SPLINTER then
                draw_quad(px - 4.0, py - 3.0, 8.0, 6.0, 0.78, 0.52, 0.28, 0.95)
            elseif kind == P_RIBBON then
                draw_quad(px - 5.0, py - 2.0, 10.0, 4.0, 1.0, 0.86, 0.32, 0.92)
            else
                draw_set_blend(1)
                sprite_draw_flip_tinted(S.tex_fx, 256.0, 0.0, 128.0, 128.0, px - 8.0, py - 8.0, 16.0, 16.0, 0.0, 0.0, 1.0, 0.94, 0.52, 0.9)
                draw_set_blend(0)
            end
        end
        i = i + 1
    end

    local np = ent_count(TAG_POPUP)
    i = 0
    while i < np do
        local id = ent_at(i, TAG_POPUP)
        if id ~= 0 then
            local val = math.floor(ent_num(id, SL_EXTRA) + 0.5)
            draw_text_shadow("+" .. istr(val), ent_num(id, SL_X), ent_num(id, SL_Y), 0.56, 1.5, 1.5, 0.25, 0.14, 0.05, 0.7, 1.0, 0.94, 0.45, 1.0)
        end
        i = i + 1
    end
end

local function draw_dandelion_seeds(left, top, vw, vh)
    local i = 0
    while i < 14 do
        local sx = left + math.fmod(i * 113.0 + S.clock * (22.0 + (i % 4) * 7.0), vw + 80.0) - 40.0
        local sy = top + 40.0 + math.fmod(i * 67.0 + math.sin(S.clock * 1.4 + i) * 26.0, vh - 90.0)
        sprite_draw_flip_tinted(S.tex_fx, 256.0, 128.0, 64.0, 64.0, sx - 3.0, sy - 3.0, 7.0, 7.0, 0.0, 0.0, 1.0, 0.99, 0.90, 0.8)
        i = i + 1
    end
end

local function draw_pill(x, y, w, h, r, g, b, a)
    sprite_draw_flip_tinted(S.tex_fx, 384.0, 0.0, 128.0, 64.0, x + 2.0, y + 3.0, w, h, 0.0, 0.0, 0.20, 0.12, 0.05, 0.35 * a)
    sprite_draw_flip_tinted(S.tex_fx, 384.0, 0.0, 128.0, 64.0, x, y, w, h, 0.0, 0.0, r, g, b, a)
end

local function draw_hud(left, top, vw)
    local y = top + 10.0
    local h = 38.0
    -- lives
    draw_pill(left + 14.0, y, 104.0, h, 1.0, 0.96, 0.86, 0.94)
    sprite_draw_region(S.tex_hero, 0.0, (S.big == 1) and 160.0 or 0.0, 160.0, 160.0, left + 16.0, y - 1.0, 40.0, 40.0)
    draw_text_shadow("x" .. istr(S.lives), left + 60.0, y + 10.0, 0.66, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.36, 0.22, 0.10, 1.0)
    -- emblems
    draw_pill(left + 126.0, y, 96.0, h, 1.0, 0.96, 0.86, 0.94)
    draw_prop_cell(2, left + 134.0, y + 5.0, 28.0, 28.0, 1.0)
    draw_text_shadow("x" .. istr(S.emblems), left + 168.0, y + 10.0, 0.66, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.62, 0.40, 0.08, 1.0)
    -- score / best
    draw_pill(left + 230.0, y, 250.0, h, 1.0, 0.96, 0.86, 0.94)
    draw_text_shadow("SCORE " .. istr(S.score), left + 246.0, y + 11.0, 0.56, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.36, 0.22, 0.10, 1.0)
    draw_text_shadow("BEST " .. istr(S.best), left + 372.0, y + 11.0, 0.52, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.30, 0.46, 0.36, 1.0)
    -- timer
    draw_pill(left + vw - 132.0, y, 118.0, h, 1.0, 0.96, 0.86, 0.94)
    draw_text_shadow("TIME " .. istr(S.time_left), left + vw - 116.0, y + 11.0, 0.56, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.36, 0.22, 0.10, 1.0)
    if S.cp_active == 1 then
        draw_pill(left + vw - 214.0, y, 74.0, h, 0.86, 0.98, 0.90, 0.94)
        draw_text_shadow("VANE", left + vw - 198.0, y + 11.0, 0.52, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.16, 0.48, 0.30, 1.0)
    end
end

local function draw_banner(left, top, vw, vh, title, sub)
    local bw, bh = 480.0, 124.0
    local bx = left + (vw - bw) * 0.5
    local by = top + (vh - bh) * 0.45
    draw_pill(bx, by, bw, bh, 1.0, 0.96, 0.86, 0.96)
    draw_text_shadow(title, bx + 36.0, by + 26.0, 0.95, 1.5, 1.5, 1.0, 1.0, 1.0, 0.7, 0.62, 0.36, 0.08, 1.0)
    draw_text_shadow(sub, bx + 36.0, by + 76.0, 0.55, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.36, 0.22, 0.10, 1.0)
end

-- ---------------------------------------------------------------------------
-- Mode transitions (Death & Windmill Clear)
-- ---------------------------------------------------------------------------
local function start_win()
    if S.mode ~= M_PLAY then return end
    S.mode = M_VICTORY
    S.mtime = 0.0
    S.vx = 0.0
    S.vy = 0.0
    S.sail_speed = 4.6
    emit_ribbons(123.0 * TILE + 80.0, GROUND_TOP - 150.0, 14)
    audio_play("win", 0.55)
    log_number(300020)
end

local function finish_death()
    S.lives = S.lives - 1
    if S.test_die3 == 1 and S.die3_left > 0 then S.die3_left = S.die3_left - 1 end
    if S.lives <= 0 then
        S.mode = M_GAMEOVER
        S.mtime = 0.0
        save_best(S.score)
        log_number(300015)
    else
        reset_level(S.cp_active == 1)
        log_number(300014)
    end
end

-- ---------------------------------------------------------------------------
-- Main frame entry point
-- ---------------------------------------------------------------------------
function update(dt)
    if S.seeded == nil then
        S.seeded = 1
        S.frame_n = 0; S.clock = 0.0
        S.lives = 3; S.score = 0; S.emblems = 0; S.best = load_best()
        S.spawn_x = START_X; S.spawn_y = GROUND_TOP
        S.cp_x = CHECKPOINT_X; S.cp_y = CHECKPOINT_Y; S.cp_active = 0
        S.human_seen = 0; S.ai_hold = 0.0
        S.sail_angle = 0.0; S.sail_speed = 0.65
        S.skidding = 0; S.land_squash = 0.0
        S.test_death  = env_int("WINDMILL_TEST_DEATH", -1)
        S.test_win    = env_int("WINDMILL_TEST_WIN", -1)
        S.test_die3   = env_int("WINDMILL_TEST_DIE3", 0)
        S.test_jump   = env_int("WINDMILL_TEST_JUMP", 0)
        S.test_phys   = env_int("WINDMILL_TEST_PHYS", 0)
        S.test_blocks = env_int("WINDMILL_TEST_BLOCKS", 0)
        S.die3_left = 3; S.die3_checked = 0
        S.map_id = map_load("assets/windmill.json")
        S.tex_hero    = sprite_load("assets/art/windmill_hero.png")
        S.tex_enemies = sprite_load("assets/art/windmill_enemies.png")
        S.tex_props   = sprite_load("assets/art/windmill_props.png")
        S.tex_tower   = sprite_load("assets/art/windmill_tower.png")
        S.tex_sails   = sprite_load("assets/art/windmill_sails.png")
        S.tex_sky     = sprite_load("assets/art/windmill_sky.png")
        S.tex_hills   = sprite_load("assets/art/windmill_hills_far.png")
        S.tex_terrain = sprite_load("assets/art/windmill_terrain.png")
        S.tex_fx      = sprite_load("assets/art/windmill_fx.png")
        S.tex_slopes  = sprite_load("assets/art/windmill_slopes.png")
        local n_en = reset_level(false)
        audio_music("windmill_bgm", 0.20, 0.0)
        log_number(100000 + map_cols(S.map_id))
        log_number(101000 + n_en)
    end

    local sdt = math.min(dt, 0.05)
    S.frame_n = S.frame_n + 1
    S.clock = S.clock + sdt
    S.sail_angle = S.sail_angle + S.sail_speed * sdt

    if S.hitstop > 0.0 then
        S.hitstop = S.hitstop - sdt
    elseif S.mode == M_PLAY then
        S.time_left = math.max(0.0, S.time_left - sdt)
        if S.time_left <= 0.0 then
            S.big = 0
            hurt_player()
        elseif S.test_phys == 1 then
            run_phys_mode(sdt)
        elseif S.test_blocks == 1 then
            run_blocks_mode(sdt)
        else
            local ix, run, jp, jh = build_intent(sdt)
            step_player(sdt, ix, run, jp, jh)
            update_enemies(sdt)
            update_feathers(sdt)
            if S.px >= TOWER_TRIG_X then start_win() end
        end
    elseif S.mode == M_DYING then
        S.vy = S.vy + GRAV * sdt
        S.py = S.py + S.vy * sdt
        S.mtime = S.mtime + sdt
        if S.py > GROUND_TOP + 200.0 and not S.death_done then
            S.death_done = true
            finish_death()
        end
    elseif S.mode == M_VICTORY then
        S.mtime = S.mtime + sdt
        S.px = math.min(TOWER_DOOR_X, S.px + 95.0 * sdt)
        S.py = GROUND_TOP - S.box_h
        if S.mtime >= 1.4 then
            S.mode = M_CLEAR
            S.mtime = 0.0
            local bonus = math.floor(S.time_left) * 10
            S.win_bonus = bonus
            S.score = S.score + bonus
            save_best(S.score)
            log_number(300022)
            log_number(300023 + bonus)
        end
    elseif S.mode == M_GAMEOVER then
        S.mtime = S.mtime + sdt
        if input_key_pressed("space") or input_key_pressed("w") or input_key_pressed("up")
            or input_pad_pressed(0, "a") or S.test_jump == 1 then
            full_reset()
        elseif S.human_seen == 0 and S.mtime > 4.5 then
            full_reset()
            log_number(300030)
        end
    elseif S.mode == M_CLEAR then
        S.mtime = S.mtime + sdt
        if input_key_pressed("space") or input_key_pressed("w") or input_key_pressed("up")
            or input_pad_pressed(0, "a") then
            reset_level(false)
        elseif S.human_seen == 0 and S.mtime > 4.5 then
            reset_level(false)
            log_number(300031)
        end
    end

    -- Forced test hooks
    if S.test_death >= 0 and S.frame_n == S.test_death and S.mode == M_PLAY then
        S.mode = M_DYING; S.mtime = 0.0; S.death_done = false; S.vy = -200.0; S.py = GROUND_TOP + 40.0
    end
    if S.test_win >= 0 and S.frame_n == S.test_win and S.mode == M_PLAY then
        start_win()
    end
    if S.test_die3 == 1 and S.die3_left > 0 and S.mode == M_PLAY then
        S.mode = M_DYING; S.mtime = 0.0; S.death_done = false; S.vy = -200.0; S.py = GROUND_TOP + 40.0
    end
    if S.test_die3 == 1 and S.die3_left == 0 and S.mode == M_PLAY and S.die3_checked == 0 and S.frame_n > 30 then
        if S.lives == 3 and S.score == 0 and math.floor(S.time_left) >= 299
            and ent_count(TAG_ENEMY) == 9 and map_tile(S.map_id, 11, 9) == G_CHEST then
            S.die3_checked = 1
            log_number(840000)
        end
    end

    update_fx(sdt)
    cam_update(sdt)

    local left = camera_x()
    local top = camera_y()
    local vw = camera_viewport_w()
    local vh = camera_viewport_h()

    -- 4-Layer Sunlit Parallax Background
    draw_background(left, top, vw, vh)

    -- HD terrain & props (tilemap sheet is transparent; collision unchanged)
    draw_terrain(left, vw)

    -- World props, Grand Windmill Tower, enemies, Pip, particles
    draw_world_props_and_fx()
    draw_enemies()
    draw_hero()

    -- Foreground meadow grass & drifting dandelion seeds
    draw_dandelion_seeds(left, top, vw, vh)

    -- Icon-backed HUD
    draw_hud(left, top, vw)

    if S.frame_n < 180 and S.mode == M_PLAY then
        local hint = "A/D MOVE    SHIFT RUN    SPACE JUMP    ESC QUIT"
        local hw = text_width(hint, 0.50) + 44.0
        draw_pill(left + (vw - hw) * 0.5, top + 56.0, hw, 30.0, 1.0, 0.96, 0.86, 0.88)
        draw_text_shadow(hint, left + (vw - hw) * 0.5 + 22.0, top + 63.0, 0.50, 1.0, 1.0, 1.0, 1.0, 1.0, 0.6, 0.36, 0.22, 0.10, 1.0)
    end

    if S.mode == M_GAMEOVER then
        draw_banner(left, top, vw, vh, "TRAIL PAUSED", "PRESS SPACE TO TRY AGAIN")
    elseif S.mode == M_CLEAR then
        draw_banner(left, top, vw, vh, "WINDMILL REACHED!",
                    "SCORE " .. istr(S.score) .. "   BONUS " .. istr(S.win_bonus) .. "   SPACE TO REPLAY")
    end

    -- Deterministic headless verification markers
    if S.frame_n == 90 or S.frame_n == 200 or S.frame_n == 300 or S.frame_n == 400 or S.frame_n == 600 then
        log_number(200000 + S.frame_n)
        log_number(201000 + S.mode)
        log_number(202000 + S.lives)
        log_number(203000 + S.score)
        log_number(204000 + math.floor(S.px))
        log_number(205000 + ent_count(TAG_ENEMY))
    end

    return 0
end
