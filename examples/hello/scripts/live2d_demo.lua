-- fake2d Live2D runtime: a reusable 2.5D layered-portrait driver in pure Lua.
--
-- Input is a model.json plus a directory of full-canvas transparent PNG layers
-- (the layout AI layer-separation tools such as See-through export). Each layer
-- is drawn as a DeformMesh: a cols x rows grid of textured quads submitted with
-- sprite_draw_corners, whose vertices are moved every frame by
--   * head yaw / pitch / roll with depth parallax and perspective compression,
--   * breathing (chest, shoulders, collar, head bob),
--   * secondary spring physics for hair, ahoge and ribbons,
--   * expression bindings (blink, wink, brows, mouth, blush),
--   * the explode view that spreads layers along the depth axis.
--
-- FakeLua has no file-level statements other than definitions, so the module
-- publishes its API on a NativeObject from live2d_register(), which the demo
-- calls once on its first frame.

local M = new_global_obj("live2d", "runtime")

local function clamp(v, lo, hi)
    if v < lo then
        return lo
    end
    if v > hi then
        return hi
    end
    return v
end

local function lerp(a, b, t)
    return a + (b - a) * t
end

local function approach_k(cur, target, rate, dt)
    local k = 1.0 - math.exp(-rate * dt)
    return cur + (target - cur) * k
end

local function read_file(path)
    local f = io.open(path, "r")
    if f == nil then
        return nil
    end
    local s = f:read("*a")
    f:close()
    return s
end

local function num(v, fallback)
    if v == nil then
        return fallback
    end
    if type(v) == "number" then
        return v
    end
    local n = tonumber(v)
    if n == nil then
        return fallback
    end
    return n
end

local function live2d_reset()
    M.t = 0.0
    M.yaw, M.pitch, M.roll = 0.0, 0.0, 0.0
    M.gaze_x, M.gaze_y = 0.0, 0.0
    M.breath = 0.0
    M.blink = 0.0
    M.blink_timer = 2.4
    M.blink_phase = -1.0
    M.expr = 0
    M.expr_w = 1.0
    M.expr_from = 0
    M.explode = 0.0
    M.explode_target = 0.0
    M.wire = 0
    for k = 1, M.count do
        M["spx" .. k] = 0.0
        M["spy" .. k] = 0.0
        M["svx" .. k] = 0.0
        M["svy" .. k] = 0.0
    end
end

-- Accepts the native schema and a loose See-through-like schema:
--   { "layers": [ { "name", "file" | "image" | "src", "depth"?, "order"? } ] }
-- Missing depth is spread evenly from back (-0.5) to front (+0.5).
local function live2d_load_layers(list)
    local n = #list
    local loaded = 0
    for i = 1, n do
        local RT = list[i]
        local name = RT.name or ("layer" .. i)
        local file = RT.file or RT.image or RT.src or RT.path or (name .. ".png")
        local depth = RT.depth
        if depth == nil then
            depth = RT.z
        end
        local d = 0.0
        if depth == nil then
            if n > 1 then
                d = -0.5 + (i - 1) / (n - 1)
            end
        else
            d = num(depth, 0.0)
        end
        local group = RT.group or name
        local cols, rows = 8, 10
        if type(RT.mesh) == "table" then
            cols = math.floor(num(RT.mesh.cols, cols))
            rows = math.floor(num(RT.mesh.rows, rows))
        end
        cols = math.floor(clamp(cols, 1, 24))
        rows = math.floor(clamp(rows, 1, 24))
        local bx0, by0, bx1, by1 = 0.0, 0.0, M.cw, M.ch
        if type(RT.bounds) == "table" and #RT.bounds >= 4 then
            bx0 = num(RT.bounds[1], 0.0)
            by0 = num(RT.bounds[2], 0.0)
            bx1 = num(RT.bounds[3], M.cw)
            by1 = num(RT.bounds[4], M.ch)
        end
        local ax, ay = M.head_x, M.head_y
        if type(RT.anchor) == "table" then
            ax = num(RT.anchor[1], ax)
            ay = num(RT.anchor[2], ay)
        end
        local stiff, damp, swing = 0.0, 0.0, 0.0
        if type(RT.physics) == "table" then
            stiff = num(RT.physics.stiffness, 40.0)
            damp = num(RT.physics.damping, 6.0)
            swing = num(RT.physics.swing, 1.0)
        end
        local tex = sprite_load(M.dir .. "/" .. file)
        if tex == 0 then
            log_warn("live2d: missing layer image " .. M.dir .. "/" .. file)
        else
            loaded = loaded + 1
            local k = loaded
            M["name" .. k] = name
            M["tex" .. k] = tex
            M["depth" .. k] = d
            M["group" .. k] = group
            M["cols" .. k] = cols
            M["rows" .. k] = rows
            M["ax" .. k] = ax
            M["ay" .. k] = ay
            M["stiff" .. k] = stiff
            M["damp" .. k] = damp
            M["swing" .. k] = swing
            M["spx" .. k] = 0.0
            M["spy" .. k] = 0.0
            M["svx" .. k] = 0.0
            M["svy" .. k] = 0.0
            M["bx0" .. k] = bx0
            M["by0" .. k] = by0
            M["bx1" .. k] = bx1
            M["by1" .. k] = by1
            M["idx" .. k] = loaded - 1
            M["tw" .. k] = sprite_width(tex) + 0.0
            M["th" .. k] = sprite_height(tex) + 0.0
        end
    end
    M.count = loaded
end

local function live2d_load(dir)
    M.ok = 0
    M.dir = dir
    M.count = 0
    local text = read_file(dir .. "/model.json")
    if text == nil then
        log_warn("live2d: cannot read " .. dir .. "/model.json")
        return 0
    end
    local ok, model = true, json.decode(text)
    if not ok or type(model) ~= "table" or type(model.layers) ~= "table" then
        log_warn("live2d: model.json is not a layer model")
        return 0
    end
    M.model = model
    local cw, ch = 800.0, 1000.0
    if type(model.canvas) == "table" then
        cw = num(model.canvas.width, cw)
        ch = num(model.canvas.height, ch)
    elseif model.width ~= nil then
        cw = num(model.width, cw)
        ch = num(model.height, ch)
    end
    M.cw = cw
    M.ch = ch
    M.head_x, M.head_y = cw * 0.5, ch * 0.42
    M.neck_x, M.neck_y = cw * 0.5, ch * 0.62
    if type(model.pivot) == "table" then
        if type(model.pivot.head) == "table" then
            M.head_x = num(model.pivot.head[1], M.head_x)
            M.head_y = num(model.pivot.head[2], M.head_y)
        end
        if type(model.pivot.neck) == "table" then
            M.neck_x = num(model.pivot.neck[1], M.neck_x)
            M.neck_y = num(model.pivot.neck[2], M.neck_y)
        end
    end
    M.eye_lx, M.eye_ly = cw * 0.41, ch * 0.386
    M.eye_rx, M.eye_ry = cw * 0.59, ch * 0.386
    M.eye_tx, M.eye_ty = 12.0, 7.0
    M.motion = num(model.motion_scale, 1.0)
    M.mouth_y = M.head_y + 96.0 * M.motion
    if type(model.mouth) == "table" then
        M.mouth_y = num(model.mouth[2], M.mouth_y)
    end
    M.clip_hw, M.clip_hh = 47.0, 33.0
    M.lid_drop = 24.0
    if type(model.eyes) == "table" then
        if type(model.eyes.left) == "table" then
            M.eye_lx = num(model.eyes.left[1], M.eye_lx)
            M.eye_ly = num(model.eyes.left[2], M.eye_ly)
        end
        if type(model.eyes.right) == "table" then
            M.eye_rx = num(model.eyes.right[1], M.eye_rx)
            M.eye_ry = num(model.eyes.right[2], M.eye_ry)
        end
        if type(model.eyes.travel) == "table" then
            M.eye_tx = num(model.eyes.travel[1], M.eye_tx)
            M.eye_ty = num(model.eyes.travel[2], M.eye_ty)
        end
        if type(model.eyes.clip) == "table" then
            M.clip_hw = num(model.eyes.clip[1], M.clip_hw)
            M.clip_hh = num(model.eyes.clip[2], M.clip_hh)
            M.lid_drop = M.clip_hh * 0.75
        end
    end

    live2d_load_layers(model.layers)
    M.ok = M.count > 0 and 1 or 0
    M.has_closed = 0
    M.has_alt_mouth = 0
    for k = 1, M.count do
        local g = M["group" .. k]
        if g == "closed_l" or g == "closed_r" then
            M.has_closed = 1
        end
        if g == "mouth_pout" or g == "mouth_surprised" then
            M.has_alt_mouth = 1
        end
    end
    live2d_reset()
    log_info("live2d: loaded " .. M.count .. "/" .. #model.layers .. " layers from " .. dir)
    return M.ok
end

-- expr: 0 neutral, 1 happy, 2 surprised, 3 wink
-- which: 1 eye_open_l, 2 eye_open_r, 3 brow dy, 5 mouth_open, 6 blush
local function expr_param(e, which)
    if which == 1 then
        if e == 1 then return 0.10 end
        if e == 2 then return 1.15 end
        return 1.0
    elseif which == 2 then
        if e == 1 then return 0.10 end
        if e == 2 then return 1.15 end
        if e == 3 then return 0.0 end
        return 1.0
    elseif which == 3 then
        if e == 1 then return 6.0 end
        if e == 2 then return -16.0 end
        if e == 3 then return 3.0 end
        return 0.0
    elseif which == 5 then
        if e == 1 then return 0.6 end
        if e == 2 then return 1.0 end
        return 0.0
    elseif which == 6 then
        if e == 1 then return 1.0 end
        if e == 3 then return 0.8 end
        return 0.45
    end
    return 0.0
end

local function live2d_set_expression(e)
    if e < 0 or e > 3 then
        return
    end
    if e ~= M.expr then
        M.expr_from = M.expr
        M.expr = e
        M.expr_w = 0.0
    end
end

local function expr_value(which)
    local a = expr_param(M.expr_from, which)
    local b = expr_param(M.expr, which)
    local w = M.expr_w
    w = w * w * (3.0 - 2.0 * w)
    return lerp(a, b, w)
end

local function live2d_blink()
    if M.blink_phase < 0.0 then
        M.blink_phase = 0.0
    end
end

-- target_x/target_y: desired look direction in [-1, 1]; use_target == 0 uses
-- the idle patrol instead.
local function live2d_update(dt, target_x, target_y, use_target)
    if dt > 0.05 then
        dt = 0.05
    end
    M.t = M.t + dt
    local tx, ty = target_x, target_y
    if use_target == 0 then
        local t = M.t
        tx = 0.55 * math.sin(t * 0.37) + 0.25 * math.sin(t * 0.91 + 1.3)
        ty = 0.30 * math.sin(t * 0.53 + 0.6) + 0.12 * math.sin(t * 1.27)
    end
    tx = clamp(tx, -1.0, 1.0)
    ty = clamp(ty, -1.0, 1.0)
    local prev_yaw = M.yaw
    M.yaw = approach_k(M.yaw, tx, 6.0, dt)
    M.pitch = approach_k(M.pitch, ty, 6.0, dt)
    M.roll = approach_k(M.roll, -tx * 0.10 + 0.015 * math.sin(M.t * 0.7), 4.0, dt)
    local yaw_v = 0.0
    if dt > 0.0 then
        yaw_v = (M.yaw - prev_yaw) / dt
    end
    M.gaze_x = approach_k(M.gaze_x, tx, 10.0, dt)
    M.gaze_y = approach_k(M.gaze_y, ty, 10.0, dt)

    M.breath = 0.5 + 0.5 * math.sin(M.t * 1.6)

    M.blink_timer = M.blink_timer - dt
    if M.blink_timer <= 0.0 and M.blink_phase < 0.0 then
        M.blink_phase = 0.0
    end
    if M.blink_phase >= 0.0 then
        M.blink_phase = M.blink_phase + dt
        local p = M.blink_phase / 0.22
        if p >= 1.0 then
            M.blink_phase = -1.0
            M.blink = 0.0
            M.blink_timer = 2.2 + 2.6 * (0.5 + 0.5 * math.sin(M.t * 2.3))
            if math.sin(M.t * 7.1) > 0.85 then
                M.blink_timer = 0.18
            end
        else
            M.blink = math.sin(p * math.pi)
        end
    end

    if M.expr_w < 1.0 then
        M.expr_w = math.min(1.0, M.expr_w + dt * 4.0)
    end
    M.explode = approach_k(M.explode, M.explode_target, 5.0, dt)

    for k = 1, M.count do
        local stiff = M["stiff" .. k]
        if stiff > 0.0 then
            local swing = M["swing" .. k]
            local damp = M["damp" .. k]
            local goal_x = (-yaw_v * 26.0 - M.yaw * 10.0) * swing * M.motion
            local goal_y = ((M.breath - 0.5) * 6.0 * swing + M.pitch * 4.0 * swing) * M.motion
            local px = M["spx" .. k]
            local py = M["spy" .. k]
            local vx = M["svx" .. k]
            local vy = M["svy" .. k]
            vx = vx + (-stiff * (px - goal_x) - damp * vx) * dt
            vy = vy + (-stiff * (py - goal_y) - damp * vy) * dt
            M["spx" .. k] = px + vx * dt
            M["spy" .. k] = py + vy * dt
            M["svx" .. k] = vx
            M["svy" .. k] = vy
        end
    end
end

-- Maps a canvas point of layer k to canvas space after the 2.5D pose.
-- axis 0 = x, axis 1 = y. Split into small passes to keep the interpreter's
-- register budget low. Scratch results live in M.dx / M.dy.

-- Pass 1: breathing, gaze, expression shapes (canvas space).
local function deform_local(k, x, y)
    local group = M["group" .. k]
    local hx = M.head_x
    local px, py = x, y
    local br = (M.breath - 0.5)
    if group == "body" then
        py = py - br * 7.0 * M.motion
        px = hx + (px - hx) * (1.0 + br * 0.012)
    elseif group == "neck" then
        py = py - br * 4.0 * M.motion
    else
        py = py - br * 5.0 * M.motion
    end
    if group == "iris_l" or group == "iris_r" then
        px = px + M.gaze_x * M.eye_tx
        py = py + M.gaze_y * M.eye_ty
    end
    local is_eye_l = group == "eye_l" or group == "iris_l"
    local is_eye_r = group == "eye_r" or group == "iris_r"
    if is_eye_l or is_eye_r then
        local open = expr_value(1)
        local lid = M.eye_ly - M.lid_drop
        if is_eye_r then
            open = expr_value(2)
            lid = M.eye_ry - M.lid_drop
        end
        local o = clamp(open, 0.05, 1.3) * (1.0 - 0.92 * M.blink)
        py = lid + (py - lid) * o
    end
    if group == "brow_l" or group == "brow_r" then
        py = py - expr_value(3) * M.motion
    end
    if group == "mouth_open" then
        local my = M.mouth_y
        py = my + (py - my) * (0.6 + 0.4 * expr_value(5))
    end
    M.dx = px
    M.dy = py
end

-- Pass 2: head yaw / pitch parallax and perspective.
local function deform_head(k)
    local d = M["depth" .. k]
    local group = M["group" .. k]
    local hx, hy = M.head_x, M.head_y
    local yaw, pitch = M.yaw, M.pitch
    local px, py = M.dx, M.dy
    local body = 1.0
    if group == "body" or group == "neck" then
        body = 0.35
    end
    local nx = (px - hx) / (M.cw * 0.25)
    local ms = M.motion
    local shift = yaw * (26.0 + d * 95.0) * body * ms
    if group == "ear_l" or group == "ear_r" then
        shift = shift - yaw * 22.0 * ms
    end
    px = px + shift
    local compress = 1.0 - 0.16 * math.abs(yaw) * body
    local far = 1.0 - 0.10 * yaw * nx * body
    px = hx + (px - hx) * compress * far
    px = px - yaw * 10.0 * nx * nx * d * body * ms

    py = py + pitch * (14.0 + d * 48.0) * body * ms
    local ny = (py - hy) / (M.ch * 0.25)
    py = hy + (py - hy) * (1.0 - 0.08 * math.abs(pitch))
    py = py + pitch * 6.0 * ny * d * ms
    py = py + math.abs(yaw) * 4.0 * nx * nx * body * ms
    M.dx = px
    M.dy = py
end

-- Pass 3: roll around the neck, spring swing, explode offset.
local function deform_finish(k, x, y, axis, ex_d)
    local group = M["group" .. k]
    local px, py = M.dx, M.dy
    local roll = M.roll
    if roll ~= 0.0 and group ~= "body" then
        local a = roll * 0.6
        local c, s = math.cos(a), math.sin(a)
        local rx = M.neck_x + (px - M.neck_x) * c - (py - M.neck_y) * s
        local ry = M.neck_y + (px - M.neck_x) * s + (py - M.neck_y) * c
        px, py = rx, ry
    end
    if M["swing" .. k] > 0.0 then
        local ddx, ddy = x - M["ax" .. k], y - M["ay" .. k]
        local w = clamp(math.sqrt(ddx * ddx + ddy * ddy) / (380.0 * M.motion), 0.0, 1.0)
        w = w * w * (3.0 - 2.0 * w)
        px = px + M["spx" .. k] * w
        py = py + M["spy" .. k] * w
    end
    if axis == 0 then
        return px + ex_d * M["depth" .. k] * 520.0
    end
    return py - ex_d * M["depth" .. k] * 300.0
end

local function deform(k, x, y, axis, ex_d)
    deform_local(k, x, y)
    deform_head(k)
    return deform_finish(k, x, y, axis, ex_d)
end

-- Mouth shapes. Models with extra mouth art (mouth_pout / mouth_surprised)
-- map Neutral -> closed smile, Happy -> open smile, Surprised -> "o" mouth,
-- Wink -> pout; simpler models cross-fade mouth_line and mouth_open.
local function mouth_weight(group, e)
    if M.has_alt_mouth == 1 then
        if group == "mouth_line" then
            if e == 0 then return 1.0 end
            return 0.0
        elseif group == "mouth_open" then
            if e == 1 then return 1.0 end
            return 0.0
        elseif group == "mouth_pout" then
            if e == 3 then return 1.0 end
            return 0.0
        elseif group == "mouth_surprised" then
            if e == 2 then return 1.0 end
            return 0.0
        end
        return 0.0
    end
    local open = clamp(expr_param(e, 5) * 1.6, 0.0, 1.0)
    if group == "mouth_open" then
        return open
    end
    return 1.0 - open
end

local function mouth_alpha(group)
    local w = M.expr_w
    w = w * w * (3.0 - 2.0 * w)
    return lerp(mouth_weight(group, M.expr_from), mouth_weight(group, M.expr), w)
end

local function is_mouth(group)
    return group == "mouth_open" or group == "mouth_line" or group == "mouth_pout" or group == "mouth_surprised"
end

local function eye_closed_amount(side_r)
    local eo = expr_value(1)
    if side_r then
        eo = expr_value(2)
    end
    return math.max(M.blink, 1.0 - clamp(eo, 0.0, 1.0))
end

local function layer_alpha(k)
    local group = M["group" .. k]
    local blink = M.blink
    if is_mouth(group) then
        return mouth_alpha(group)
    elseif group == "closed_l" or group == "closed_r" then
        local closed = eye_closed_amount(group == "closed_r")
        return clamp((closed - 0.45) / 0.4, 0.0, 1.0)
    elseif group == "lid_l" or group == "lid_r" then
        -- skin-coloured upper lid cover, only while the eye is half closed
        local closed = eye_closed_amount(group == "lid_r")
        if M.has_closed == 1 then
            return clamp(1.0 - math.abs(closed - 0.45) / 0.3, 0.0, 1.0) * 0.9
        end
        return 0.0
    elseif group == "blush_l" or group == "blush_r" then
        return clamp(expr_value(6) + 0.25, 0.0, 1.0)
    elseif group == "eyelid_l" or group == "eyelid_r" then
        local closed = eye_closed_amount(group == "eyelid_r")
        return clamp((closed - 0.45) / 0.4, 0.0, 1.0)
    elseif group == "eye_l" or group == "iris_l" or group == "eye_r" or group == "iris_r" then
        local closed = eye_closed_amount(group == "eye_r" or group == "iris_r")
        return 1.0 - clamp((closed - 0.55) / 0.3, 0.0, 1.0)
    end
    return 1.0
end

-- Draws the model with canvas (0,0) at (ox, oy), one canvas pixel = scale px.
-- Per-layer draw parameters, computed once per layer (register budget).
-- Assembled pose: canvas origin at (ox, oy), scale. Exploded pose: every
-- layer moves to its own cell of a staggered contact sheet (back-to-front,
-- left-to-right, rows offset) and is fitted to the cell by its bounds.
local function layer_setup(k, ox, oy, scale)
    local ex = M.explode
    local n = M.count
    local idx = M["idx" .. k]
    local s = scale
    local dx, dy = ox, oy
    if ex > 0.001 then
        local cols = 7
        if n <= 25 then
            cols = 5
        end
        local rows = math.ceil(n / cols)
        -- contact sheet sits between the left info card (ends at x=260) and
        -- the right button column (starts at view_w-128), below the header
        local ax0, ay0 = 272.0, 70.0
        local aw, ah = M.view_w - 215.0 - ax0, M.view_h - 40.0 - ay0
        local cw, ch = aw / cols, ah / rows
        local col = idx % cols
        local row = math.floor(idx / cols)
        local ccx = ax0 + (col + 0.5) * cw
        local ccy = ay0 + (row + 0.5) * ch
        local bx0, by0 = M["bx0" .. k], M["by0" .. k]
        local bw = math.max(1.0, M["bx1" .. k] - bx0)
        local bh = math.max(1.0, M["by1" .. k] - by0)
        local fit = math.min(cw * 0.78 / bw, ch * 0.62 / bh)
        -- small pieces (eyes, mouths, brows) are enlarged so they read in the
        -- sheet; big pieces keep roughly their assembled size
        fit = math.min(fit, scale * 3.0)
        local bcx, bcy = bx0 + bw * 0.5, by0 + bh * 0.5
        local gx = ccx - bcx * fit
        local gy = ccy - bcy * fit - ch * 0.06
        local e = ex * ex * (3.0 - 2.0 * ex)
        s = scale + (fit - scale) * e
        dx = ox + (gx - ox) * e
        dy = oy + (gy - oy) * e
    end
    M.ds = s
    M.dox = dx
    M.doy = dy
end

local function cell_clip_eye(k, group)
    local ecx, ecy = M.eye_lx, M.eye_ly
    if group == "iris_r" then
        ecx, ecy = M.eye_rx, M.eye_ry
    end
    local hw, hh = M.clip_hw, M.clip_hh
    local s = M.ds
    local ex0 = M.dox + deform(k, ecx - hw, ecy - hh, 0, 0.0) * s
    local ey0 = M.doy + deform(k, ecx - hw, ecy - hh, 1, 0.0) * s
    local ex1 = M.dox + deform(k, ecx + hw, ecy + hh, 0, 0.0) * s
    local ey1 = M.doy + deform(k, ecx + hw, ecy + hh, 1, 0.0) * s
    draw_set_clip(math.min(ex0, ex1), math.min(ey0, ey1), math.abs(ex1 - ex0), math.abs(ey1 - ey0))
end

-- One deform-mesh cell: cx0..cy1 in canvas pixels.
local function draw_cell(k, cx0, cy0, cx1, cy1, alpha, edge_r, edge_b)
    local s = M.ds
    local fx, fy = M["tw" .. k] / M.cw, M["th" .. k] / M.ch
    local x00 = M.dox + deform(k, cx0, cy0, 0, 0.0) * s
    local y00 = M.doy + deform(k, cx0, cy0, 1, 0.0) * s
    local x10 = M.dox + deform(k, cx1, cy0, 0, 0.0) * s
    local y10 = M.doy + deform(k, cx1, cy0, 1, 0.0) * s
    local x11 = M.dox + deform(k, cx1, cy1, 0, 0.0) * s
    local y11 = M.doy + deform(k, cx1, cy1, 1, 0.0) * s
    local x01 = M.dox + deform(k, cx0, cy1, 0, 0.0) * s
    local y01 = M.doy + deform(k, cx0, cy1, 1, 0.0) * s
    sprite_draw_corners(M["tex" .. k], cx0 * fx, cy0 * fy, (cx1 - cx0) * fx, (cy1 - cy0) * fy,
        x00, y00, x10, y10, x11, y11, x01, y01,
        1.0, 1.0, 1.0, alpha)
    if M.wire == 1 then
        draw_line(x00, y00, x10, y10, 0.15, 0.39, 0.92, 0.55)
        draw_line(x00, y00, x01, y01, 0.15, 0.39, 0.92, 0.55)
        if edge_r then
            draw_line(x10, y10, x11, y11, 0.15, 0.39, 0.92, 0.55)
        end
        if edge_b then
            draw_line(x01, y01, x11, y11, 0.15, 0.39, 0.92, 0.55)
        end
    end
end

local function draw_layer(k, ox, oy, scale)
    local ex = M.explode
    if ex > 0.3 then
        -- exploded: a faint card behind each piece keeps white parts (shirt,
        -- collar) readable on the light studio background
        layer_setup(k, ox, oy, scale)
        local ca = (ex - 0.3) / 0.7
        local x0 = M.dox + M["bx0" .. k] * M.ds - 8.0
        local y0 = M.doy + M["by0" .. k] * M.ds - 8.0
        local x1 = M.dox + M["bx1" .. k] * M.ds + 8.0
        local y1 = M.doy + M["by1" .. k] * M.ds + 8.0
        draw_quad(x0, y0, x1 - x0, y1 - y0, 0.925, 0.929, 0.938, ca)
        draw_rect_outline(x0, y0, x1 - x0, y1 - y0, 0.84, 0.85, 0.87, ca)
    end
    local alpha = layer_alpha(k)
    local group = M["group" .. k]
    if ex > 0.01 and (is_mouth(group) or group == "eyelid_l" or group == "eyelid_r"
        or group == "lid_l" or group == "lid_r" or group == "closed_l" or group == "closed_r") then
        alpha = 1.0
    end
    if alpha <= 0.01 then
        return
    end
    layer_setup(k, ox, oy, scale)
    local cols, rows = M["cols" .. k], M["rows" .. k]
    local bx0, by0 = M["bx0" .. k], M["by0" .. k]
    local bw, bh = M["bx1" .. k] - bx0, M["by1" .. k] - by0
    local clipped = false
    if ex < 0.5 and (group == "iris_l" or group == "iris_r") then
        cell_clip_eye(k, group)
        clipped = true
    end
    for r = 0, rows - 1 do
        for c = 0, cols - 1 do
            draw_cell(k, bx0 + bw * c / cols, by0 + bh * r / rows,
                      bx0 + bw * (c + 1) / cols, by0 + bh * (r + 1) / rows,
                      alpha, c == cols - 1, r == rows - 1)
        end
    end
    if clipped then
        draw_clear_clip()
    end
end

local function live2d_draw(ox, oy, scale)
    for k = 1, M.count do
        if M["tex" .. k] ~= 0 then
            draw_layer(k, ox, oy, scale)
        end
    end
end

function live2d_register()
    M.load = live2d_load
    M.reset = live2d_reset
    M.update = live2d_update
    M.draw = live2d_draw
    M.set_expression = live2d_set_expression
    M.blink_now = live2d_blink
end

-- Live2D 2.5D layered portrait demo (--live2d-demo).
--
-- The reusable runtime (layer loading, DeformMesh pose, springs, expressions)
-- is the first section of this file; the demo below drives it.
-- and drives a bust portrait: the head follows the mouse / touch, eyes track
-- and blink, the body breathes, hair and ribbons sway with spring physics,
-- keys 1-4 switch expressions, E explodes the layers along depth, W overlays
-- the deform mesh wireframe and A toggles the idle auto patrol.
--
-- Screenshot / test hooks (environment):
--   LIVE2D_VIEW=explode | wire | happy | surprised | wink | left | right
--   LIVE2D_MODEL=<dir>  load another model directory

local S = new_global_obj("live2d_demo", "state")
local Live = new_global_obj("live2d", "runtime")

local BTN_W = 104.0
local BTN_H = 32.0
local BTN_GAP = 8.0

local function button_x(i, ww)
    -- right aligned column of buttons
    return ww - 24.0 - BTN_W
end

local function button_y(i)
    return 96.0 + i * (BTN_H + BTN_GAP)
end

local function inside(mx, my, x, y, w, h)
    return mx >= x and mx <= x + w and my >= y and my <= y + h
end

local function setup()
    S.frame = 0
    S.ready = 0
    S.auto = 1
    S.last_mx = -1.0
    S.last_my = -1.0
    S.idle = 99.0
    S.sized = 0
    S.view = ""
    local v = os.getenv("LIVE2D_VIEW")
    if v ~= nil then
        S.view = v
    end
    live2d_register()
    local dir = "assets/live2d"
    local m = os.getenv("LIVE2D_MODEL")
    if m ~= nil then
        dir = m
    end
    S.ready = live2d_load(dir)
    if S.view == "explode" then
        Live.explode_target = 1.0
        Live.explode = 1.0
    elseif S.view == "wire" then
        Live.wire = 1
        live2d_set_expression(3)
    elseif S.view == "happy" then
        live2d_set_expression(1)
    elseif S.view == "surprised" then
        live2d_set_expression(2)
    elseif S.view == "wink" then
        live2d_set_expression(3)
    end
    Live.expr_w = 1.0
    window_set_title("fake2d - Live2D 2.5D layered portrait")
end

local function toggle_explode()
    if Live.explode_target > 0.5 then
        Live.explode_target = 0.0
    else
        Live.explode_target = 1.0
    end
end

local function handle_input(ww, wh)
    if input_key_pressed("escape") then
        window_quit()
    end
    if input_key_pressed("1") then live2d_set_expression(0) end
    if input_key_pressed("2") then live2d_set_expression(1) end
    if input_key_pressed("3") then live2d_set_expression(2) end
    if input_key_pressed("4") then live2d_set_expression(3) end
    if input_key_pressed("e") then toggle_explode() end
    if input_key_pressed("w") then
        if Live.wire == 1 then Live.wire = 0 else Live.wire = 1 end
    end
    if input_key_pressed("a") then
        if S.auto == 1 then S.auto = 0 else S.auto = 1 end
    end
    if input_key_pressed("space") or input_key_pressed("b") then
        live2d_blink()
    end

    local mx, my = input_mouse_x(), input_mouse_y()
    local moved = math.abs(mx - S.last_mx) + math.abs(my - S.last_my) > 0.5
    if S.last_mx < 0.0 then
        moved = false
    end
    S.last_mx = mx
    S.last_my = my
    if moved then
        S.idle = 0.0
    end

    if input_mouse_pressed(0) then
        local hit = -1
        for i = 0, 7 do
            if inside(mx, my, button_x(i, ww), button_y(i), BTN_W, BTN_H) then
                hit = i
            end
        end
        if hit >= 0 and hit <= 3 then
            live2d_set_expression(hit)
        elseif hit == 4 then
            toggle_explode()
        elseif hit == 5 then
            if Live.wire == 1 then Live.wire = 0 else Live.wire = 1 end
        elseif hit == 6 then
            if S.auto == 1 then S.auto = 0 else S.auto = 1 end
        elseif hit == 7 then
            live2d_blink()
        else
            live2d_blink()
        end
    end
    -- keyboard look also nudges idle off
    return mx, my
end

local function draw_button(i, ww, label, active, mx, my)
    local x, y = button_x(i, ww), button_y(i)
    local hover = inside(mx, my, x, y, BTN_W, BTN_H)
    if active then
        draw_quad(x, y, BTN_W, BTN_H, 0.145, 0.145, 0.165, 1.0)
    elseif hover then
        draw_quad(x, y, BTN_W, BTN_H, 0.955, 0.955, 0.96, 1.0)
    else
        draw_quad(x, y, BTN_W, BTN_H, 1.0, 1.0, 1.0, 1.0)
    end
    if active then
        draw_rect_outline(x, y, BTN_W, BTN_H, 0.145, 0.145, 0.165, 1.0)
    else
        draw_rect_outline(x, y, BTN_W, BTN_H, 0.83, 0.83, 0.85, 1.0)
    end
    local tw = text_width(label, 0.42)
    -- draw_text takes the top-left of the line box, so centre that box in the button.
    local ty = y + (BTN_H - text_line_height() * 0.42) * 0.5
    if active then
        draw_text(label, x + (BTN_W - tw) * 0.5, ty, 0.42, 1.0, 1.0, 1.0, 1.0)
    else
        draw_text(label, x + (BTN_W - tw) * 0.5, ty, 0.42, 0.25, 0.25, 0.28, 1.0)
    end
end

local EXPR_NAMES = {"Neutral", "Happy", "Surprised", "Wink"}

local function draw_panel(ww, wh, mx, my)
    -- header
    draw_quad(0.0, 0.0, ww, 64.0, 1.0, 1.0, 1.0, 1.0)
    draw_line(0.0, 64.0, ww, 64.0, 0.886, 0.894, 0.91, 1.0)
    -- Centre both header lines vertically in the 64px header bar.
    local lh = text_line_height()
    draw_text("Live2D 2.5D", 24.0, (64.0 - lh * 0.72) * 0.5, 0.72, 0.094, 0.094, 0.106, 1.0)
    draw_text("Layered portrait runtime  -  DeformMesh parallax, springs, expressions", 176.0, (64.0 - lh * 0.42) * 0.5, 0.42, 0.44, 0.44, 0.48, 1.0)

    -- left info card
    local cx, cy, cw, ch = 24.0, 96.0, 236.0, 250.0
    draw_quad(cx, cy, cw, ch, 1.0, 1.0, 1.0, 1.0)
    draw_rect_outline(cx, cy, cw, ch, 0.886, 0.894, 0.91, 1.0)
    draw_text("MODEL", cx + 16.0, cy + 28.0, 0.38, 0.55, 0.55, 0.6, 1.0)
    draw_text("assets/live2d/model.json", cx + 16.0, cy + 50.0, 0.40, 0.15, 0.15, 0.18, 1.0)
    draw_text(string.format("%d transparent layers", Live.count), cx + 16.0, cy + 72.0, 0.40, 0.35, 0.35, 0.4, 1.0)

    draw_text("POSE", cx + 16.0, cy + 106.0, 0.38, 0.55, 0.55, 0.6, 1.0)
    draw_text(string.format("yaw   %+0.2f", Live.yaw), cx + 16.0, cy + 128.0, 0.40, 0.2, 0.2, 0.24, 1.0)
    draw_text(string.format("pitch %+0.2f", Live.pitch), cx + 16.0, cy + 148.0, 0.40, 0.2, 0.2, 0.24, 1.0)
    draw_text(string.format("roll  %+0.2f", Live.roll), cx + 16.0, cy + 168.0, 0.40, 0.2, 0.2, 0.24, 1.0)

    draw_text("STATE", cx + 16.0, cy + 200.0, 0.38, 0.55, 0.55, 0.6, 1.0)
    local mode = "tracking"
    if S.auto == 1 and S.idle > 3.0 then
        mode = "auto patrol"
    end
    if S.auto == 0 then
        mode = "mouse"
    end
    draw_text("look: " .. mode, cx + 16.0, cy + 222.0, 0.40, 0.2, 0.2, 0.24, 1.0)
    draw_text("expression: " .. EXPR_NAMES[Live.expr + 1], cx + 110.0, cy + 222.0, 0.40, 0.2, 0.2, 0.24, 1.0)

    -- right buttons
    -- Keep a clear gap between the caption and the first button (top at 96).
    draw_text("EXPRESSION", button_x(0, ww), 96.0 - 10.0 - text_line_height() * 0.36, 0.36, 0.55, 0.55, 0.6, 1.0)
    for i = 0, 3 do
        draw_button(i, ww, string.format("%d  %s", i + 1, EXPR_NAMES[i + 1]), Live.expr == i, mx, my)
    end
    draw_button(4, ww, "E  Explode", Live.explode_target > 0.5, mx, my)
    draw_button(5, ww, "W  Mesh", Live.wire == 1, mx, my)
    draw_button(6, ww, "A  Auto", S.auto == 1, mx, my)
    draw_button(7, ww, "Space  Blink", false, mx, my)

    -- footer
    draw_line(0.0, wh - 36.0, ww, wh - 36.0, 0.886, 0.894, 0.91, 1.0)
    draw_text("Move the mouse to turn the head   1-4 expressions   E explode   W mesh   A auto   Space blink   Esc quit",
              24.0, wh - 36.0 + (36.0 - text_line_height() * 0.40) * 0.5, 0.40, 0.44, 0.44, 0.48, 1.0)
end

local function draw_explode_labels(ox, oy, scale)
    local ex = Live.explode
    if ex < 0.6 then
        return
    end
    local a = (ex - 0.6) / 0.4
    local n = Live.count
    for k = 1, n do
        layer_setup(k, ox, oy, scale)
        local name = Live["name" .. k]
        local cxp = (Live["bx0" .. k] + Live["bx1" .. k]) * 0.5
        local px = Live.dox + cxp * Live.ds
        local ly = Live.doy + Live["by1" .. k] * Live.ds + 15.0
        draw_text(name, px - text_width(name, 0.30) * 0.5, ly, 0.30, 0.3, 0.3, 0.36, a)
    end
end

function update(dt)
    if S.frame == nil then
        setup()
    end
    S.frame = S.frame + 1
    local ww, wh = window_width() + 0.0, window_height() + 0.0
    Live.view_w = ww
    Live.view_h = wh
    draw_quad(0.0, 0.0, ww, wh, 0.965, 0.969, 0.973, 1.0)
    if S.ready ~= 1 then
        draw_text("Live2D model assets/live2d/model.json could not be loaded", 40.0, 80.0, 0.6, 0.6, 0.1, 0.1, 1.0)
        return 0
    end
    S.idle = S.idle + dt
    local mx, my = handle_input(ww, wh)

    -- layout: portrait fitted between header and footer
    local top, bottom = 72.0, wh - 44.0
    local scale = (bottom - top) / Live.ch * 1.02
    local ox = ww * 0.5 - Live.cw * 0.5 * scale
    local oy = top - 8.0 * scale

    local tx = (mx - ww * 0.5) / (ww * 0.42)
    local ty = -((my - (oy + Live.head_y * scale)) / (wh * 0.40))
    local use_target = 1
    if S.auto == 1 and S.idle > 3.0 then
        use_target = 0
    end
    if S.view == "left" then
        tx, ty, use_target = -0.9, 0.1, 1
    elseif S.view == "right" then
        tx, ty, use_target = 0.9, -0.1, 1
    elseif S.view ~= "" then
        tx, ty, use_target = 0.45, -0.12, 1
    end
    -- explode view flattens the pose so the layers read clearly
    if Live.explode > 0.5 then
        tx, ty = tx * (1.0 - Live.explode), ty * (1.0 - Live.explode)
    end
    live2d_update(dt, tx, ty, use_target)
    -- subtle studio grid behind the model
    for gx = 0, 16 do
        local x = gx * ww / 16.0
        draw_line(x, 64.0, x, wh - 36.0, 0.90, 0.905, 0.915, 0.55)
    end
    for gy = 0, 10 do
        local y = 64.0 + gy * (wh - 100.0) / 10.0
        draw_line(0.0, y, ww, y, 0.90, 0.905, 0.915, 0.55)
    end
    live2d_draw(ox, oy, scale)
    draw_explode_labels(ox, oy, scale)
    draw_panel(ww, wh, mx, my)
    return 0
end
