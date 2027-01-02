-- fake2d demo launcher -- pick a demo, press ENTER, and the host restarts into it.
--
-- The catalogue is not this file's business: it lives in include/fake2d/demos.h
-- and is the same table the command line parses, read back here through
-- demo_count() / demo_flag() / demo_script() / demo_category(). That is what
-- keeps the menu honest -- it can only ever offer a demo the host knows how to
-- start, and a demo added to the catalogue shows up here automatically.
-- Presentation (title, blurb, cover art) is this file's business, keyed by flag.
--
-- Choosing a demo calls app_launch(flag): the host starts `--<flag>-demo` as a
-- child process, so each demo gets a clean process with its own asset and audio
-- setup, and waits for it. Close the game and this menu is back for the next
-- pick -- the launcher does not exec into the demo and disappear.
--
-- State lives in a NativeObject, not in file-level scalars: file-level locals
-- are const bindings, so cross-frame mutable state has to be a host-side object
-- whose fields are read and written like an ordinary table (S.sel = S.sel + 1).
--
-- Controls: UP/DOWN or mouse to select, ENTER or click to launch, TAB cycles
-- the category filter, PAGEUP/PAGEDOWN and the wheel scroll, ESC quits.

local W, H = 960, 540

local ROW_H = 24.0
local LIST_X = 24.0
local LIST_W = 288.0
local LIST_TOP = 112.0
local LIST_ROWS = 15

local PANEL_X = 332.0
local PANEL_W = 604.0

-- Category filter values; index into CATS.
local CATS_ALL, CATS_GAME, CATS_ENGINE = 0, 1, 2

local CATS = {
    {id = "all", label = "ALL"},
    {id = "game", label = "GAMES"},
    {id = "engine", label = "ENGINE"},
}

-- Presentation records, in the order the menu lists them. `cover` is shipped
-- art from assets/; a missing or unreadable cover falls back to a flat panel.
local INFO = {
    {flag = "breakout", title = "BRICK BREAKER", cat = CATS_GAME,
     blurb = "Neon arcade breakout: three stages, armor and bomb bricks, power-ups and combos.",
     controls = "MOUSE / ARROWS move   SPACE launch",
     cover = "assets/arcade/bg.png"},
    {flag = "slingshot", title = "SLINGSHOT SIEGE", cat = CATS_GAME,
     blurb = "Original siege physics: launch stone, split and bomb orbs to topple fortresses and clear slimes.",
     controls = "DRAG slingshot + release   TAP/SPACE ability   R restart",
     cover = "assets/art/slingshot_cover.png"},
    {flag = "duskward", title = "DUSKWARD", cat = CATS_GAME,
     blurb = "Twilight physics sandbox: skeletal lantern walker, rope, bridge & buoyant water.",
     controls = "A/D move  SHIFT run  SPACE jump  E rope  K sever  R reset",
     cover = "assets/art/duskward_cover.png"},
    {flag = "platformer", title = "SNOWBOUND", cat = CATS_GAME,
     blurb = "Precision climb through snowy ruins: dash, wall-jump, spring pads and strawberries.",
     controls = "A/D move   SPACE jump   J/K/SHIFT dash   R restart",
     cover = "assets/art/platformer_cover.png"},
    {flag = "windmill", title = "WINDMILL TRAIL", cat = CATS_GAME,
     blurb = "Sunlit valley adventure: dual routes, rune chests, 3 critters & windmill tower.",
     controls = "A/D move   SHIFT run   SPACE jump   ESC quit",
     cover = "assets/art/windmill_cover.png"},
    {flag = "beat-em-up", title = "DINO BRAWL", cat = CATS_GAME,
     blurb = "2.5D belt-scroller: combos, hit-stop, waves and a boss on CC0 art.",
     controls = "ARROWS move   J punch   K kick   L spin",
     cover = "assets/brawler/bg/city_scitymid.png"},
    {flag = "shmup", title = "VERTICAL SHOOTER", cat = CATS_GAME,
     blurb = "Raiden-style: three upgradeable weapons, bombs, waves and a boss.",
     controls = "ARROWS fly   Z fire   X bomb",
     cover = "assets/shmup/bg/desert.png"},
    {flag = "snooker", title = "SNOOKER", cat = CATS_GAME,
     blurb = "Full frame rules on a purpose-built billiards solver with spin.",
     controls = "MOUSE aim + charge   click spin pad   R new frame",
     cover = "assets/art/snooker_table.png"},
    {flag = "contra", title = "RUN AND GUN", cat = CATS_GAME,
     blurb = "Jungle stage, weapon capsules, turrets and a fortress boss.",
     controls = "ARROWS move   SPACE jump   Z fire",
     cover = "assets/art/contra_jungle.png"},
    {flag = "city", title = "CITY BUILDER", cat = CATS_GAME,
     blurb = "Zone, power and pave a growing town; monthly economy and demand.",
     controls = "1-7 tools   LMB paint   WASD pan   wheel zoom",
     cover = "assets/city/city_tiles.png"},
    {flag = "rts", title = "REAL-TIME STRATEGY", cat = CATS_GAME,
     blurb = "Harvest ore, build a base, train an army and break the enemy's.",
     controls = "LMB select   RMB order   1-5 build   6-9 units",
     cover = "assets/rts/tiles.png"},
    {flag = "vn", title = "DATING SIM", cat = CATS_GAME,
     blurb = "Fourteen days, four heroines, illustrated portraits and endings.",
     controls = "MOUSE choose   clicks advance dialogue",
     cover = "assets/vn/bg/gate.png"},
    {flag = "skeleton", title = "SKELETAL ANIMATION", cat = CATS_ENGINE,
     blurb = "One rig, every pose: keyframed bones, cross-fades, IK aiming and events driving a soldier built from parts.",
     controls = "MOVE walk   SPACE shoot   H hit   K die   R revive   B bones   N skin",
     cover = "assets/skeleton/soldier.png"},
    {flag = "skeleton-mesh", title = "SOFT-SKIN MESH", cat = CATS_ENGINE,
     blurb = "Weighted mesh deformation: a flag whose tip verts follow a bone and whose root edge soft-binds across two bones, plus a deform flutter.",
     controls = "LEFT/RIGHT sway   SPACE wave   B bones",
     cover = "assets/skeleton/softskin.png"},
    {flag = "skeleton-light", title = "SOFT-SKIN LIGHTING", cat = CATS_ENGINE,
     blurb = "A soft-skinned flag under real-time lights: mesh hull drives a shadow occluder each frame so the cloth casts and receives light.",
     controls = "LEFT/RIGHT sway   SPACE wave   L lights   B bones",
     cover = "assets/skeleton/softskin.png"},
    {flag = "light", title = "2D LIGHTING", cat = CATS_ENGINE,
     blurb = "Moving lights with projected shadows: a carried lantern, torches, an orbiting orb, and a physics crate that drags its shadow.",
     controls = "LEFT/RIGHT walk   SPACE light burst   L toggle",
     cover = "assets/art/limbo_ground.png"},
    {flag = "stack", title = "SPRITE STACKING", cat = CATS_ENGINE,
     blurb = "2.5D stacked slices: a car made of layered images, spun by yaw and camera tilt.",
     controls = "A/D or arrows yaw, W/S tilt, drag the mouse, SPACE auto-spin, R reset",
     cover = "assets/art/stack_car_cover.png"},
    {flag = "scene", title = "SCENE GRAPH", cat = CATS_ENGINE,
     blurb = "C++ node tree: transforms, y-sorted batches and camera culling.",
     controls = "ARROWS pan the camera",
     cover = "assets/art/forest_canopy.png"},
    {flag = "slope", title = "SLOPE LAB", cat = CATS_ENGINE,
     blurb = "Tilemap slope traversal at any rise, with live ground probing.",
     controls = "A/D move   SPACE jump   V toggle surface overlay",
     cover = "assets/art/pine_top.png"},
    {flag = "path", title = "A* PATHFINDING", cat = CATS_ENGINE,
     blurb = "Generated maze, staggered chasers and an autopilot mode.",
     controls = "ARROWS move   P toggle autopilot",
     cover = "assets/art/stone_tex.png"},
    {flag = "map", title = "TILED OBJECTS", cat = CATS_ENGINE,
     blurb = "Tiled object layers: spawn points, triggers and per-object props.",
     controls = "ARROWS move the probe",
     cover = "assets/art/rail_wood.png"},
    {flag = "tile", title = "ANIMATED TILES", cat = CATS_ENGINE,
     blurb = "Tiled tileset cycles driven by the engine clock: water and torches.",
     controls = "watch the pond",
     cover = "assets/art/duskward_water.png"},
    {flag = "rt", title = "RENDER TARGETS", cat = CATS_ENGINE,
     blurb = "Bake-once offscreen canvas beside an accumulating motion trail.",
     controls = "MOUSE draws the trail",
     cover = "assets/art/moon.png"},
    {flag = "ui", title = "BOX LAYOUT UI", cat = CATS_ENGINE,
     blurb = "Cursor boxes, CJK wrapping, flex columns and measured scrolling.",
     controls = "MOUSE operate the widgets",
     cover = "assets/art/arcade_bg.png"},
    {flag = "ui2", title = "IMMEDIATE UI II", cat = CATS_ENGINE,
     blurb = "Progress bars, radio groups and combo popups.",
     controls = "MOUSE operate the widgets",
     cover = "assets/art/baize.png"},
    {flag = "ui-layout", title = "DYNAMIC UI", cat = CATS_ENGINE,
     blurb = "Text grows and shrinks panels, rows and scroll ranges live.",
     controls = "SPACE auto / N text / L language / D digits / W width / R resize / A audit",
     cover = "assets/art/ore.png"},
    {flag = "ui-features", title = "UI CAPABILITIES", cat = CATS_ENGINE,
     blurb = "Containers, skin, rich input, modal, focus, virtual list and transitions.",
     controls = "1/2/3 pages / SPACE auto / Tab arrows pad navigate",
     cover = "assets/art/ore.png"},
    {flag = "ui-variable", title = "VARIABLE UI LIST", cat = CATS_ENGINE,
     blurb = "1200 keyed mixed-height rows, stable scroll anchors, UTF-8 undo/redo and password input.",
     controls = "SPACE auto   L language   E expand   W resize   I insert   D shrink",
     cover = "assets/art/ore.png"},
    {flag = "ui-stress", title = "DYNAMIC UI STRESS", cat = CATS_ENGINE,
     blurb = "Seeded short-long-short text transitions, measured aligned controls, nested scrolls and modals.",
     controls = "SPACE pause   N step   R reset seed   A audit   TAB / PAD focus",
     cover = "assets/art/ore.png"},
    {flag = "ui3", title = "IMMEDIATE UI III", cat = CATS_ENGINE,
     blurb = "A draggable window, a tab bar and collapsible trees.",
     controls = "MOUSE drag the window titlebar",
     cover = "assets/art/ore.png"},
    {flag = "fog", title = "FOG OF WAR", cat = CATS_ENGINE,
     blurb = "Cumulative exploration mask multiplied over the world, plus minimap.",
     controls = "WASD explore",
     cover = "assets/art/duskward_tree.png"},
    {flag = "post", title = "POST PROCESSING", cat = CATS_ENGINE,
     blurb = "Desaturation, lift, vignette and scanlines over the whole world.",
     controls = "ARROWS pan   sliders tune the grade",
     cover = "assets/art/windmill_cover.png"},
    {flag = "fx", title = "MULTI-PASS POST FX", cat = CATS_ENGINE,
     blurb = "Downsampled separable Gaussian bloom, wave wobble, split screen.",
     controls = "keys toggle each pass",
     cover = "assets/art/night_sky.png"},
    {flag = "audio", title = "AUDIO MIXER", cat = CATS_ENGINE,
     blurb = "Three gain buses, cross-fades, a frozen mix and a 24-segment VU.",
     controls = "MOUSE drag the faders",
     cover = "assets/art/explosion.png"},
    {flag = "spatial", title = "POSITIONAL AUDIO", cat = CATS_ENGINE,
     blurb = "Four world emitters with distance rolloff, stereo pan and range rings.",
     controls = "WASD walk the listener",
     cover = "assets/art/ab_sling.png"},
    {flag = "text", title = "TEXT AND PLATFORM", cat = CATS_ENGINE,
     blurb = "UTF-8/CJK layout, live language switching, save v2 and Steam state.",
     controls = "keys switch language and exercise saves",
     cover = "assets/art/ab_ground.png"},
    {flag = "live2d", title = "LIVE2D 2.5D PORTRAIT", cat = CATS_ENGINE,
     blurb = "Layered anime bust on deform meshes: head turns toward the mouse with depth parallax, eye tracking, blinking, breathing, hair spring physics, four expressions and an exploded layer view.",
     controls = "MOUSE look   1-4 expressions   E explode   W mesh   A auto   SPACE blink",
     cover = "assets/live2d/preview.png"},
}

-- Cross-frame state: selection, category filter, scroll offset, cursor.
-- File-level locals are const bindings, so mutable state lives in a
-- NativeObject whose fields read and write like an ordinary table.
local S = new_global_obj("launcher", "state")

--- A numeric environment variable, or -1 when unset. Headless traces drive the
--- same selection, filter and click paths a player uses with a mouse.
local function env_num(name)
    local v = os.getenv(name)
    if v == nil then
        return -1
    end
    return tonumber(v)
end

local PICK = env_num("LAUNCHER_TEST_PICK")
local TEST_CAT = env_num("LAUNCHER_TEST_CAT")
local TEST_MX = env_num("LAUNCHER_TEST_MX")
local TEST_MY = env_num("LAUNCHER_TEST_MY")
local TEST_CLICK = env_num("LAUNCHER_TEST_CLICK")

--- The presentation record for a flag, or nil when the catalogue has an entry
--- this file does not describe yet (it still gets listed, just plainly).
local function info_of(flag)
    for i = 1, #INFO do
        if INFO[i].flag == flag then
            return INFO[i]
        end
    end
    return nil
end

--- Does catalogue index i pass the current filter?
local function matches(i)
    if S.cat == CATS_ALL then
        return true
    end
    local want = "game"
    if S.cat == CATS_ENGINE then
        want = "engine"
    end
    return demo_category(i) == want
end

--- Catalogue indices the filter currently shows, in catalogue order. Rebuilt
--- every frame: per-frame tables are arena memory, so this is free and there is
--- no cache to invalidate when the filter changes. The count rides along on the
--- object because the caller needs both and the loop already computes it; `#`
--- works on a table like this, it is just a second pass over it.
local function visible()
    local v = {}
    local n = 0
    for i = 0, S.total - 1 do
        if matches(i) then
            n = n + 1
            v[n] = i
        end
    end
    S.nvis = n
    return v
end

--- Move a position within the visible list, wrapping.
local function step(pos, dir, n)
    if n <= 0 then
        return 0
    end
    local p = pos + dir
    while p < 0 do
        p = p + n
    end
    return p % n
end


--- Visible logical size. Expand + square 540 design keeps desktop at 960x540
--- and turns a portrait phone into a tall canvas that fills the screen.
local function sync_view()
    viewport_set_mode("expand")
    viewport_set_design_size(540, 540)
    local lw = viewport_logical_w()
    local lh = viewport_logical_h()
    if lw == nil or lw < 1 then lw = W end
    if lh == nil or lh < 1 then lh = H end
    S.vw = lw
    S.vh = lh
    if lh > lw then
        S.portrait = 1
    else
        S.portrait = 0
    end
    local sat = safe_area_top()
    local sab = safe_area_bottom()
    if sat == nil then sat = 0 end
    if sab == nil then sab = 0 end
    S.sat = sat
    S.sab = sab
end

local function list_rows()
    if S.portrait == 1 then
        local rows = S.p_rows
        if rows == nil or rows < 1 then rows = 6 end
        return rows
    end
    return LIST_ROWS
end

--- Keep the scroll offset so the selection stays inside the visible window.
local function clamp_scroll(n)
    if S.sel < S.top then
        S.top = S.sel
    end
    if S.sel > S.top + list_rows() - 1 then
        S.top = S.sel - (list_rows() - 1)
    end
    if S.top > n - list_rows() then
        S.top = n - list_rows()
    end
    if S.top < 0 then
        S.top = 0
    end
end

--- The filter changed: the visible list is a different set, so start over.
local function refilter()
    S.sel = 0
    S.top = 0
end

local function label(text, x, y, scale, r, g, b, a)
    draw_text(text, x, y, scale, r, g, b, a)
end

--- A card background: the demo's shipped cover art, or a flat panel without it.
-- Thin 1px outline drawn as four quads.
local function frame(x, y, w, h, r, g, b)
    draw_quad(x, y, w, 1.0, r, g, b, 1.0)
    draw_quad(x, y + h - 1.0, w, 1.0, r, g, b, 1.0)
    draw_quad(x, y, 1.0, h, r, g, b, 1.0)
    draw_quad(x + w - 1.0, y, 1.0, h, r, g, b, 1.0)
end

--- A cover panel: the demo's shipped cover art, or a flat light panel without it,
--- framed by a thin neutral border.
local function card(tex, x, y, w, h, r, g, b)
    if tex ~= 0 then
        sprite_draw(tex, x, y, w, h)
    else
        draw_quad(x, y, w, h, r, g, b, 1.0)
    end
    frame(x, y, w, h, 0.831, 0.831, 0.847)
end

local function draw_list(v, n)
    for row = 0, LIST_ROWS - 1 do
        local pos = S.top + row
        if pos < n then
            local i = v[pos + 1]
            local y = LIST_TOP + row * ROW_H
            local info = info_of(demo_flag(i))
            local name = string.upper(demo_flag(i))
            local kind = demo_category(i)
            if info ~= nil then
                name = info.title
                if info.cat == CATS_GAME then
                    kind = "game"
                else
                    kind = "engine"
                end
            end
            local on = pos == S.sel
            if on then
                draw_quad(LIST_X, y - 3.0, LIST_W, ROW_H - 2.0, 0.933, 0.941, 0.953, 1.0)
                draw_quad(LIST_X, y - 3.0, 3.0, ROW_H - 2.0, 0.094, 0.094, 0.106, 1.0)
            end
            local r, g, b = 0.322, 0.322, 0.357
            if on then
                r, g, b = 0.094, 0.094, 0.106
            end
            label(name, LIST_X + 12.0, y, 0.46, r, g, b, 1.0)
            -- Muted markers: steel blue for engine showcases, warm amber for games.
            local ar, ag, ab = 0.278, 0.333, 0.412
            if kind == "game" then
                ar, ag, ab = 0.851, 0.467, 0.024
            end
            draw_quad(LIST_X + LIST_W - 14.0, y + 3.0, 8.0, 8.0, ar, ag, ab, 1.0)
        end
    end
end

local function draw_detail(v)
    local flag = demo_flag(v[S.sel + 1])
    local info = info_of(flag)
    local title = string.upper(flag)
    local blurb = "Engine showcase."
    local controls = ""
    local cover = ""
    if info ~= nil then
        title = info.title
        blurb = info.blurb
        controls = info.controls
        cover = info.cover
    end

    card(sprite_load(cover), PANEL_X, LIST_TOP, PANEL_W, 224.0, 0.957, 0.957, 0.961)

    label(title, PANEL_X + 4.0, LIST_TOP + 240.0, 0.92, 0.094, 0.094, 0.106, 1.0)
    label(blurb, PANEL_X + 4.0, LIST_TOP + 278.0, 0.46, 0.322, 0.322, 0.357, 1.0)
    -- Controls and the command line sit on quiet grey code strips.
    if controls ~= "" then
        local cw = text_width(controls, 0.42)
        draw_quad(PANEL_X + 4.0, LIST_TOP + 297.0, cw + 12.0, 18.0, 0.933, 0.941, 0.953, 1.0)
        frame(PANEL_X + 4.0, LIST_TOP + 297.0, cw + 12.0, 18.0, 0.886, 0.894, 0.910)
    end
    label(controls, PANEL_X + 10.0, LIST_TOP + 300.0, 0.42, 0.247, 0.247, 0.275, 1.0)
    local cmd = "fake2d_hello --" .. flag .. "-demo"
    local cmdw = text_width(cmd, 0.42)
    draw_quad(PANEL_X + 4.0, LIST_TOP + 325.0, cmdw + 12.0, 18.0, 0.933, 0.941, 0.953, 1.0)
    frame(PANEL_X + 4.0, LIST_TOP + 325.0, cmdw + 12.0, 18.0, 0.886, 0.894, 0.910)
    label(cmd, PANEL_X + 10.0, LIST_TOP + 328.0,
          0.42, 0.247, 0.247, 0.275, 1.0)

    local script = demo_script(v[S.sel + 1])
    local sw = text_width(script, 0.36)
    label(script, PANEL_X + PANEL_W - sw - 4.0, LIST_TOP + 328.0,
          0.36, 0.443, 0.443, 0.478, 1.0)
end

--- Left edge of category chip i, and its width.
local function chip_box(i)
    local x = LIST_X
    local k = 1
    while k < i do
        x = x + text_width(CATS[k].label, 0.44) + 20.0 + 8.0
        k = k + 1
    end
    return x, text_width(CATS[i].label, 0.44) + 20.0
end

local function draw_chips()
    for i = 1, #CATS do
        local x, w = chip_box(i)
        local on = (i - 1) == S.cat
        if on then
            draw_quad(x, 70.0, w, 26.0, 0.094, 0.094, 0.106, 1.0)
            label(CATS[i].label, x + 10.0, 76.0, 0.44, 1.0, 1.0, 1.0, 1.0)
        else
            draw_quad(x, 70.0, w, 26.0, 0.957, 0.957, 0.961, 1.0)
            frame(x, 70.0, w, 26.0, 0.831, 0.831, 0.847)
            label(CATS[i].label, x + 10.0, 76.0, 0.44, 0.322, 0.322, 0.357, 1.0)
        end
    end
end


--- Portrait phone layout geometry, recomputed every frame from the logical size.
local function portrait_geom()
    local vw = S.vw
    local vh = S.vh
    local top = S.sat
    local bot = vh - S.sab
    local g = {}
    g.pad = 20
    g.title_y = top + 16
    g.chip_y = top + 62
    g.cover_y = g.chip_y + 44
    g.cover_h = math.min(210, vw * 0.42)
    g.cover_x = g.pad
    g.cover_w = vw - g.pad * 2
    g.name_y = g.cover_y + g.cover_h + 14
    g.blurb_y = g.name_y + 40
    g.btn_y = g.blurb_y + 52
    g.btn_h = 52
    g.btn_w = 200
    g.btn_x = (vw - g.btn_w) * 0.5
    g.list_top = g.btn_y + g.btn_h + 18
    g.row_h = 46
    g.list_x = 12
    g.list_w = vw - 24
    g.footer_h = 36
    local avail = bot - g.footer_h - g.list_top
    g.rows = math.floor(avail / g.row_h)
    if g.rows < 3 then g.rows = 3 end
    S.p_rows = g.rows
    S.g_chip_y = g.chip_y
    S.g_btn_x = g.btn_x
    S.g_btn_y = g.btn_y
    S.g_btn_w = g.btn_w
    S.g_btn_h = g.btn_h
    S.g_list_top = g.list_top
    S.g_row_h = g.row_h
    S.g_list_x = g.list_x
    S.g_list_w = g.list_w
    return g
end

local function draw_portrait(v, n)
    local g = portrait_geom()
    local vw = S.vw
    local vh = S.vh
    draw_quad(0, 0, vw, vh, 0.969, 0.969, 0.973, 1.0)
    draw_quad(0, 0, vw, g.chip_y - 10, 1.0, 1.0, 1.0, 1.0)
    label("FAKE2D DEMO LAUNCHER", g.pad, g.title_y, 0.78, 0.094, 0.094, 0.106, 1.0)
    local count = tostring(n) .. " OF " .. tostring(S.total) .. " DEMOS"
    label(count, g.pad, g.title_y + 28, 0.40, 0.443, 0.443, 0.478, 1.0)

    for i = 1, #CATS do
        local x, w = chip_box(i)
        local on = (i - 1) == S.cat
        if on then
            draw_quad(x, g.chip_y, w, 30.0, 0.094, 0.094, 0.106, 1.0)
            label(CATS[i].label, x + 10.0, g.chip_y + 7.0, 0.48, 1.0, 1.0, 1.0, 1.0)
        else
            draw_quad(x, g.chip_y, w, 30.0, 0.957, 0.957, 0.961, 1.0)
            frame(x, g.chip_y, w, 30.0, 0.831, 0.831, 0.847)
            label(CATS[i].label, x + 10.0, g.chip_y + 7.0, 0.48, 0.322, 0.322, 0.357, 1.0)
        end
    end

    local flag = demo_flag(v[S.sel + 1])
    local info = info_of(flag)
    local title = string.upper(flag)
    local blurb = "Engine showcase."
    local cover = ""
    if info ~= nil then
        title = info.title
        blurb = info.blurb
        cover = info.cover
    end
    card(sprite_load(cover), g.cover_x, g.cover_y, g.cover_w, g.cover_h, 0.957, 0.957, 0.961)
    label(title, g.pad, g.name_y, 0.86, 0.094, 0.094, 0.106, 1.0)
    label(blurb, g.pad, g.blurb_y, 0.42, 0.322, 0.322, 0.357, 1.0)

    draw_quad(g.btn_x, g.btn_y, g.btn_w, g.btn_h, 0.094, 0.094, 0.106, 1.0)
    local lw = text_width("LAUNCH", 0.62)
    label("LAUNCH", g.btn_x + (g.btn_w - lw) * 0.5, g.btn_y + 15.0, 0.62, 1.0, 1.0, 1.0, 1.0)

    for row = 0, g.rows - 1 do
        local pos = S.top + row
        if pos < n then
            local i = v[pos + 1]
            local y = g.list_top + row * g.row_h
            local info2 = info_of(demo_flag(i))
            local name = string.upper(demo_flag(i))
            local kind = demo_category(i)
            if info2 ~= nil then
                name = info2.title
                if info2.cat == CATS_GAME then kind = "game" else kind = "engine" end
            end
            local on = pos == S.sel
            if on then
                draw_quad(g.list_x, y, g.list_w, g.row_h - 4.0, 0.933, 0.941, 0.953, 1.0)
                draw_quad(g.list_x, y, 4.0, g.row_h - 4.0, 0.094, 0.094, 0.106, 1.0)
            end
            local r, gg, b = 0.322, 0.322, 0.357
            if on then r, gg, b = 0.094, 0.094, 0.106 end
            label(name, g.list_x + 16.0, y + 12.0, 0.52, r, gg, b, 1.0)
            local ar, ag, ab = 0.278, 0.333, 0.412
            if kind == "game" then ar, ag, ab = 0.851, 0.467, 0.024 end
            draw_quad(g.list_x + g.list_w - 22.0, y + 16.0, 10.0, 10.0, ar, ag, ab, 1.0)
        end
    end

    local fy = vh - S.sab - g.footer_h
    draw_quad(0, fy, vw, g.footer_h + S.sab, 1.0, 1.0, 1.0, 1.0)
    draw_quad(0, fy, vw, 1.0, 0.886, 0.894, 0.910, 1.0)
    label("TAP a demo to select    LAUNCH to start    swipe to scroll",
          g.pad, fy + 10.0, 0.38, 0.443, 0.443, 0.478, 1.0)
end

local function draw(v, n)
    if S.portrait == 1 then
        draw_portrait(v, n)
        return
    end
    draw_quad(0, 0, S.vw, S.vh, 0.969, 0.969, 0.973, 1.0)
    draw_quad(0, 0, S.vw, 56.0, 1.0, 1.0, 1.0, 1.0)
    draw_quad(0, 55.0, S.vw, 1.0, 0.886, 0.894, 0.910, 1.0)
    label("FAKE2D DEMO LAUNCHER", 24.0, 16.0, 0.86, 0.094, 0.094, 0.106, 1.0)

    local count = tostring(n) .. " OF " .. tostring(S.total) .. " DEMOS"
    local cw = text_width(count, 0.44)
    label(count, S.vw - cw - 24.0, 22.0, 0.44, 0.443, 0.443, 0.478, 1.0)

    draw_chips()
    draw_list(v, n)
    draw_detail(v)

    draw_quad(0, S.vh - 30.0, S.vw, 30.0, 1.0, 1.0, 1.0, 1.0)
    draw_quad(0, S.vh - 30.0, S.vw, 1.0, 0.886, 0.894, 0.910, 1.0)
    label("UP/DOWN select    ENTER launch    TAB category    ESC quit",
          24.0, S.vh - 22.0, 0.42, 0.443, 0.443, 0.478, 1.0)
end

--- Which category chip is under the cursor, -1 for none.
local function chip_under()
    local y0 = 70.0
    local y1 = 96.0
    if S.portrait == 1 then
        y0 = S.g_chip_y or 62.0
        y1 = y0 + 30.0
    end
    if S.my < y0 or S.my > y1 then
        return -1
    end
    for i = 1, #CATS do
        local x, w = chip_box(i)
        if S.mx >= x and S.mx <= x + w then
            return i - 1
        end
    end
    return -1
end

--- Catalogue index under the cursor in the list column, or -1.
local function row_under(n)
    if S.portrait == 1 then
        local lx = S.g_list_x or 12
        local lw = S.g_list_w or (S.vw - 24)
        local lt = S.g_list_top or 400
        local rh = S.g_row_h or 46
        local rows = list_rows()
        if S.mx < lx or S.mx > lx + lw then return -1 end
        if S.my < lt or S.my > lt + rows * rh then return -1 end
        local row = math.floor((S.my - lt) / rh)
        if S.top + row < n then return S.top + row end
        return -1
    end
    if S.mx < LIST_X or S.mx > LIST_X + LIST_W then
        return -1
    end
    if S.my < LIST_TOP - 3.0 then
        return -1
    end
    if S.my > LIST_TOP + LIST_ROWS * ROW_H then
        return -1
    end
    local row = math.floor((S.my - (LIST_TOP - 3.0)) / ROW_H)
    if S.top + row < n then
        return S.top + row
    end
    return -1
end

function update(dt)
    sync_view()
    if S.portrait == 1 then
        portrait_geom()
    end
    if S.total == nil then
        S.total = demo_count()
        S.sel = 0
        S.cat = CATS_ALL
        S.top = 0
        S.frame = 0
        S.mx = 0.0
        S.my = 0.0
        window_set_title("fake2d - demo launcher")
    end
    S.frame = S.frame + 1

    -- The list shows the filtered subset, so rebuild it before anything indexes
    -- it and keep the selection inside it. Positions are within this view; the
    -- catalogue index behind a position is `v[position + 1]`.
    local v = visible()
    local n = S.nvis
    if S.sel > n - 1 then
        S.sel = n - 1
    end
    if S.sel < 0 then
        S.sel = 0
    end

    S.mx = input_mouse_x()
    S.my = input_mouse_y()
    if TEST_MX >= 0 then
        S.mx = TEST_MX
    end
    if TEST_MY >= 0 then
        S.my = TEST_MY
    end

    local wheel = input_mouse_wheel()
    if wheel > 0.5 then
        S.top = S.top - 3
    end
    if wheel < -0.5 then
        S.top = S.top + 3
    end

    -- Touch vertical drag-to-scroll on mobile/tablet (tap launches on release).
    -- A tap counts as a drag only once the finger moves farther than
    -- TAP_SLOP logical units from where it landed. Summing per-frame deltas
    -- turned ordinary finger jitter into a "drag", so the release was
    -- swallowed and the catalog never opened the demo.
    local touch_commit = false
    local TAP_SLOP = 32.0
    if input_is_touch_device() then
        if input_touch_pressed() then
            S.touch_start_x = input_mouse_x()
            S.touch_start_y = input_mouse_y()
            S.touch_scroll_acc = 0
            S.touch_dragged = 0
        end
        if S.touch_start_x ~= nil then
            local mx = input_mouse_x() - S.touch_start_x
            local my = input_mouse_y() - S.touch_start_y
            if mx * mx + my * my > TAP_SLOP * TAP_SLOP then
                S.touch_dragged = 1
            end
        end
        if input_touch_count() >= 1 then
            local dy = input_touch_dy(1)
            S.touch_scroll_acc = (S.touch_scroll_acc or 0) - dy
            while S.touch_scroll_acc >= 32 do
                S.top = S.top + 1
                S.touch_scroll_acc = S.touch_scroll_acc - 32
            end
            while S.touch_scroll_acc <= -32 do
                S.top = S.top - 1
                S.touch_scroll_acc = S.touch_scroll_acc + 32
            end
        end
        if input_touch_released() and (S.touch_dragged or 0) == 0 then
            touch_commit = true
        end
    end

    if input_key_pressed("up") then
        S.sel = step(S.sel, -1, n)
    end
    if input_key_pressed("down") then
        S.sel = step(S.sel, 1, n)
    end
    if input_key_pressed("pageup") then
        S.sel = step(S.sel, -list_rows(), n)
    end
    if input_key_pressed("pagedown") then
        S.sel = step(S.sel, list_rows(), n)
    end
    if input_key_pressed("home") then
        S.sel = 0
    end
    if input_key_pressed("tab") then
        S.cat = S.cat + 1
        if S.cat > CATS_ENGINE then
            S.cat = CATS_ALL
        end
        refilter()
    end

    local row = row_under(n)
    if row >= 0 then
        S.sel = row
    end

    clamp_scroll(n)

    if input_key_pressed("escape") then
        window_quit()
    end

    local commit = input_key_pressed("return") or input_key_pressed("space")
    local clicked = (not input_is_touch_device() and input_mouse_pressed(0))
        or touch_commit or (TEST_CLICK >= 0 and S.frame == TEST_CLICK)
    if clicked then
        local chip = chip_under()
        local on_launch = false
        if S.portrait == 1 and S.g_btn_x ~= nil then
            on_launch = S.mx >= S.g_btn_x and S.mx <= S.g_btn_x + S.g_btn_w
                and S.my >= S.g_btn_y and S.my <= S.g_btn_y + S.g_btn_h
        end
        if chip >= 0 then
            S.cat = chip
            log_info("launcher: filter " .. CATS[chip + 1].id)
            refilter()
        elseif on_launch then
            commit = true
        elseif row >= 0 then
            if S.portrait == 1 and S.sel ~= row then
                S.sel = row
            else
                S.sel = row
                commit = true
            end
        end
    end

    -- The trace changes the filter on frame 15 and commits on frame 20, so the
    -- pick sees the list as the player would after the filter has settled.
    if TEST_CAT >= 0 and S.frame == 15 and S.cat ~= TEST_CAT then
        S.cat = TEST_CAT
        log_info("launcher: filter " .. CATS[TEST_CAT + 1].id)
        refilter()
    end

    -- Headless trace: LAUNCHER_TEST_PICK=<n> commits the n-th visible entry on
    -- frame 20, so CI can prove selection and the relaunch request work without
    -- a mouse or keyboard.
    if PICK >= 0 and S.frame == 20 then
        if PICK < n then
            S.sel = PICK
            commit = true
        end
    end

    if commit then
        local flag = demo_flag(v[S.sel + 1])
        log_info("launcher: starting " .. flag)
        app_launch(flag)
    end

    draw(v, n)
    return 0
end
