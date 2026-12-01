-- fake2d sprite-stacking demo (--stack-demo).
--
-- A car is a stack of 20 horizontal slice images. Each slice is drawn at the
-- same yaw; the camera tilt lifts later slices up the screen so the pile
-- reads as a 3D object. There is no mesh — only SpriteBatch quads.
--
-- FakeLua notes: file-level locals must be initialised, and native calls are
-- strict-arity. Mutable state lives in a NativeObject (SCRIPTING.md rule 3).

local SLICE = 64 + 0
local LAYERS = 20 + 0
local SPACING = 1.45 + 0
local SCALE = 6.0 + 0

local S = new_global_obj("stack_demo", "state")

local function reset_state()
    S.tex = 0 + 0
    S.yaw = 0.70 + 0
    S.tilt = 1.05 + 0
    S.auto = true
    S.drag = false
    S.failed = false
    S.freeze = false
    local y = os.getenv("STACK_YAW")
    local ti = os.getenv("STACK_TILT")
    if y ~= nil then
        S.yaw = tonumber(y) + 0
        S.auto = false
        S.freeze = true
    end
    if ti ~= nil then
        S.tilt = tonumber(ti) + 0
        S.auto = false
        S.freeze = true
    end
end

local function istr(n)
    return string.format("%d", n)
end

local function two_dp(v)
    local sign = ""
    if v < 0 then
        sign = "-"
        v = -v
    end
    local hundredths = math.floor(v * 100.0 + 0.5)
    local whole = math.floor(hundredths / 100)
    local frac = hundredths - whole * 100
    if frac < 10 then
        return sign .. istr(whole) .. ".0" .. istr(frac)
    end
    return sign .. istr(whole) .. "." .. istr(frac)
end

local function clamp(v, lo, hi)
    if v < lo then
        return lo
    end
    if v > hi then
        return hi
    end
    return v
end

local function draw_ground(cx, cy, scale)
    -- A simple tarmac ellipse under the car, plus a heading tick.
    local rx = 22.0 * scale
    local ry = 12.0 * scale
    draw_quad(cx - rx, cy - ry + 16, rx * 2, ry * 2, 0.12, 0.13, 0.16, 1.0)
    local ang = S.yaw
    local tx = cx + math.sin(ang) * 26.0 * scale * 0.15
    local ty = cy - math.cos(ang) * 14.0
    draw_quad(tx - 3, ty - 3, 6, 6, 0.95, 0.85, 0.3, 0.8)
end

local function update_body(dt)
    if S.seeded == nil then
        S.seeded = true
        reset_state()
        S.tex = sprite_load_nearest("assets/art/stack_car.png")
        if S.tex == 0 then
            S.failed = true
        end
    end

    if S.failed then
        draw_text("failed to load assets/art/stack_car.png", 40, 40, 1.0,
                  1.0, 0.4, 0.4, 1.0)
        return 0
    end

    local yaw_speed = 1.35
    local tilt_speed = 1.1
    if input_key_down("a") or input_key_down("left") then
        S.yaw = S.yaw - yaw_speed * dt
        S.auto = false
    end
    if input_key_down("d") or input_key_down("right") then
        S.yaw = S.yaw + yaw_speed * dt
        S.auto = false
    end
    if input_key_down("w") or input_key_down("up") then
        S.tilt = S.tilt + tilt_speed * dt
        S.auto = false
    end
    if input_key_down("s") or input_key_down("down") then
        S.tilt = S.tilt - tilt_speed * dt
        S.auto = false
    end
    if input_key_pressed("space") then
        if S.auto then
            S.auto = false
        else
            S.auto = true
        end
    end
    if input_key_pressed("r") then
        S.yaw = 0.70 + 0
        S.tilt = 1.05 + 0
        S.auto = true
        S.freeze = false
    end

    if input_mouse_pressed(0) then
        S.drag = true
        S.auto = false
    end
    if not input_mouse_down(0) then
        S.drag = false
    end
    if S.drag then
        S.yaw = S.yaw + input_mouse_dx() * 0.008
        S.tilt = S.tilt - input_mouse_dy() * 0.008
    end

    -- Headless / idle: keep spinning so the 3D read is obvious on a still frame.
    if (S.auto or ai_mode()) and not S.freeze then
        S.yaw = S.yaw + 0.55 * dt
    end
    S.tilt = clamp(S.tilt, 0.05, 1.45)

    local vw = camera_viewport_w()
    local vh = camera_viewport_h()
    draw_quad(0, 0, vw, vh, 0.10, 0.12, 0.18, 1.0)

    local dw = SLICE * SCALE
    local dh = SLICE * SCALE
    local cx = vw * 0.5
    local body_half = 24.5 * SCALE
    local cy = vh - 36.0 - body_half
    draw_ground(cx, cy, SCALE)
    sprite_draw_stack(S.tex, 0, 0, SLICE, SLICE, LAYERS, 0, SLICE,
                      cx, cy, dw, dh, S.yaw, S.tilt, SPACING)

    draw_text("SPRITE STACKING", 32, 24, 1.15, 1.0, 0.95, 0.9, 1.0)
    draw_text("A/D yaw   W/S tilt   drag mouse   SPACE auto   R reset", 32, 58, 0.7,
              0.75, 0.78, 0.85, 1.0)
    draw_text("yaw " .. two_dp(S.yaw) .. "   tilt " .. two_dp(S.tilt) .. "   " ..
              istr(LAYERS) .. " slices", 32, 84, 0.7, 0.9, 0.85, 0.55, 1.0)
    draw_text("20 layered images, no 3D mesh", 32, vh - 40, 0.65,
              0.6, 0.65, 0.7, 1.0)
    return 0
end

function update(dt)
    return update_body(dt)
end
