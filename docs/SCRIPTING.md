# Fake2D Scripting Guide

How to author gameplay with FakeLua scripts on the Fake2D engine. Entry point:
`scripts/<your>.lua` (set `EngineConfig::script_entry`, default `scripts/game.lua`). Hello demo sources live in `examples/hello/scripts/` and are copied to the runtime `scripts/` directory on build.

Run:

```bash
./build/bin/fake2d_hello                 # runs scripts/game.lua (breakout sample)
./build/bin/fake2d_hello --hot-reload    # recompiles the script on every save
./build/bin/fake2d_hello --headless --frames 3000   # no window, N frames, then exit
```

---

## The per-frame model

The engine calls `update(dt)` once per frame:

```
PollEvents → physics/particle/animation update → BeginFrame(clear) → update(dt) → arena Reset → [C++ frame hook] → flush → SwapBuffers
```

Everything the script allocates during `update` — tables, closures, varargs —
lives in a linear arena that is reset the instant the frame ends. That is the
zero-GC contract: allocate freely per frame, and never pay for a garbage
collector. In exchange, the script obeys the state rules below.

Hot reload re-compiles the entry script into the live state on save. All
script state resets on reload (game data lives in C++ by design); a broken
edit keeps the previous program running and reports the compile error once.

---

## State rules (read this before writing game logic)

Persistent script storage is **file-level `local` scalars only**, and the JIT
code generator (FakeLua 2.0) imposes restrictions that are easy to trip over.
Each rule below was verified empirically against the installed FakeLua 2.0.0:

1. **Only definitions are allowed at file level** — `local x = ...` and
   `function/ local function` definitions. A bare call such as `start_game()`
   at the bottom of the file is rejected by semantic analysis. Do one-time
   setup on the first `update` instead (see `inited` in `examples/hello/scripts/game.lua`).

2. **File-level locals must have an initializer.** `local lives` alone is
   rejected ("global constant must be initialize").

3. **File-level locals are const bindings.** A file-level `local` cannot be
   reassigned from a function after initialisation, whatever the initializer
   looks like — `local score = 0` and `local score = 0 + 0` are both rejected
   with `cannot reassign file-level constant 'score'`. Treat every file-level
   local as a constant (`local MAX = 640`), and keep cross-frame mutable state
   in a **NativeObject**, whose fields read and write like an ordinary table:

   ```lua
   local S = new_global_obj("game", "state")   -- const binding, mutable object

   -- in update():
   S.score = S.score + 10
   S.state = ST_PLAY
   ```

   `new_global_obj(key, type)` / `get_global_obj(key)` are FakeLua's object
   module; the object lives on the C++ side, so it survives the arena reset.
   `examples/hello/scripts/launcher.lua` is the reference for this pattern, and every demo in
   `examples/hello/scripts/` now follows it (`tools/migrate_state.py` did the conversion).
   ⚠️ Writing fields on a NativeObject needs a FakeLua that permits native
   table mutation. `FAKELUA_REF` in `.github/workflows/build.yml` is pinned to
   such a commit; an older one rejects these writes with `attempt to modify a
   const table`.

4. **File-level tables are deep-const.** A table built at file level — literal
   or returned by a function — is read-only data: writing a field throws
   `attempt to modify a const table`. That is exactly what you want for static
   lookup data (the demo catalogue in `examples/hello/scripts/launcher.lua`, sprite clip
   tables, palettes). Anything that changes belongs in a NativeObject (rule 3)
   or in C++ (`EntityStore`).

5. **Globals are not supported.** Assignments to undeclared names fail the
   JIT compile. Everything is a file-level `local` (upvalue).

6. **`update(dt)` must return an integer** (e.g. `return 0`). The host reads
   the return value as `int`; returning a float throws
   "FakeluaToNativeInt failed, type is Float".

7. **Per-frame tables are free.** Build, iterate, and discard tables inside
   `update` as much as you like — the arena reclaims them at the frame
   boundary. Rebuild derived data every frame instead of caching it in
   persistent tables.

### The persistent-state checklist

```lua
local W, H = 960, 540        -- constants: literals are fine (never reassigned)
local ST_READY, ST_PLAY = 1, 2

local S = new_global_obj("game", "state")  -- ALL mutable cross-frame state
local MAX = 640              -- read-only constant
local CLIPS = {...}          -- read-only lookup table

-- in update(dt):  S.score = S.score + 10, S.state = ST_PLAY, ...
```

---

## Native API reference

All functions are globals registered by the engine. Coordinates are in
screen pixels with a **top-left origin, y grows downward**, unless a camera
function says otherwise.

### Drawing

| Function | Description |
|---|---|
| `draw_quad(x, y, w, h, r, g, b, a)` | Solid color quad; channels 0–1. |
| `draw_quad_rgb(x, y, w, h, r, g, b)` | Same, alpha = 1. |
| `sprite_load(path) -> handle` | Load (or fetch from cache) a PNG; returns an integer handle, `0` on failure. Cached by path — loading again returns the same texture. |
| `sprite_load_nearest(path) -> handle` | Same, but sampled with **nearest** filtering. Use it for pixel art scaled 2–4x (`sprite_load` is linear and would blur it). |
| `sprite_free(handle)` | Drop one reference to the texture. |
| `sprite_width(handle) -> n` / `sprite_height(handle) -> n` | Texture size in pixels; `0` for a stale handle. |
| `sprite_draw(handle, x, y, w, h)` | Draw a sprite; `w/h <= 0` uses the texture size. |
| `sprite_draw_tinted(handle, x, y, w, h, r, g, b, a)` | Sprite multiplied by a tint color (white texture + color = tinted shapes). |
| `sprite_draw_region(handle, sx, sy, sw, sh, dx, dy, dw, dh)` | Sub-rectangle of the texture. |
| `sprite_draw_rotated(handle, sx, sy, sw, sh, dx, dy, dw, dh, angle_rad, ox, oy)` | Region drawn rotated; `(ox, oy)` is the rotation origin inside the destination quad. |
| `sprite_draw_rotated_tinted(handle, sx, sy, sw, sh, dx, dy, dw, dh, angle_rad, ox, oy, r, g, b, a)` | Rotated region with a tint — the combination a tumbling wooden block or a tinted debris sprite needs. |
| `sprite_draw_flip(handle, sx, sy, sw, sh, dx, dy, dw, dh, flip_x, flip_y)` | Region mirrored horizontally/vertically (pass `1`/`0`). Mirroring only swaps UVs — one right-facing asset covers both walk directions without breaking the batch. |
| `sprite_draw_flip_tinted(handle, ..., flip_x, flip_y, r, g, b, a)` | Mirrored region plus a tint: palette-swapped enemies and white hit flashes from one sheet. |
| `sprite_draw_stack(handle, sx, sy, sw, sh, count, stride_x, stride_y, x, y, w, h, yaw, tilt, spacing)` | Sprite stacking: draw `count` slices from a strip or grid in one atlas (`stride_*` is the pixel step to the next slice). `position` `(x, y)` is the centre of layer 0; `yaw` rotates every slice; `tilt` lifts later slices up the screen by `spacing * sin(tilt)` (spacing is in source pixels and scales with `w`). `tilt = 0` is a flat top-down view. |
| `sprite_draw_stack_tinted(..., yaw, tilt, spacing, r, g, b, a)` | The same stack with a tint applied to every slice. |
| `sprite_draw_corners(handle, sx, sy, sw, sh, x0, y0, x1, y1, x2, y2, x3, y3, r, g, b, a)` | Source rectangle (`sw/sh <= 0` = whole texture) mapped onto four free corners (TL, TR, BR, BL) with a tint: the quad primitive for script-side deform meshes. |


Draw calls are batched into one vertex stream; texture switches flush the
batch, so grouping draws by texture keeps draw calls low.

### Batch control (draw-call optimization)

By default the batch flushes in **submission order** whenever the texture or
blend mode changes — draw order is exactly script order, but a scene that
hops between textures pays one draw call per hop. Sorted mode instead
collects the whole frame and reorders by

```
layer  →  z  →  blend mode  →  texture
```

merging every quad that shares a texture into one draw call. Contract:
inside one `(layer, z)` bucket you may not rely on submission order *across
different textures* (overlapping same-texture quads keep their order). Split
overlapping content into different layers instead.

| Function | Description |
|---|---|
| `batch_set_sorted(bool)` | Enable/disable deferred sorted batching for subsequent frames (stays set across frames). |
| `draw_set_layer(n)` | Integer layer of subsequent draws; lower layers draw first. Default 0. |
| `draw_set_z(z)` | Float depth inside the layer; smaller z draws first. Default 0. |
| `draw_set_blend(mode)` | `0` = normal alpha blending, `1` = additive (`SRC_ALPHA, ONE`) for glow/fire/particles, `2` = multiply (`DST_COLOR, ZERO`) for masks: the incoming quad scales what is already there channel by channel, so white is a no-op, black erases, and greys dim. Note the source **RGB** drives the result and its alpha does not gate it — modulate the colour, not the opacity. Unknown modes fall back to alpha. |

Layer, z and blend reset at the start of each frame. The C++ scene graph
already sorts itself automatically; these functions are for script-driven
immediate drawing.

**2.5D brawler pattern**: keep gameplay coordinates as `(x, depth, height)`,
draw at `screen_y = ground_y + depth * slope - height` and size every
character by `1 + depth * gain`, then set `draw_set_z(depth + x * 1e-5)`
before drawing that character. Enable `batch_set_sorted(true)` at the start
of the world pass and turn it off before the HUD: same-texture parts of one
actor keep submission order, while actors at different depths sort correctly.
See `examples/hello/scripts/beat_em_up_demo.lua` for a full implementation (state machine,
attack windows, hit/hurt boxes, hit-stop, waves and a boss).

**Vertical shooter pattern**: leave the camera at `(0, 0)` — the camera position
is the top-left of the view, so world coordinates then equal screen coordinates
for a fixed shooter. Pool every entity in `EntityStore` by tag (player bullets,
enemy bullets, enemies, pickups, effects) and advance them with `ent_at` loops;
cull with a `while` loop that only increments the index when the entity survives.
See `examples/hello/scripts/shmup_demo.lua` for scrolling backgrounds, weapons, bombs, waves and
a multi-pattern boss.

**Billiards / snooker pattern**: keep every ball in `EntityStore` with x, y,
vx, vy, colour, pocketed flag and side/top spin, then advance the whole set in
fixed substeps (5 per frame here) rather than per frame. For ball-ball
contacts, rewind the overlapping pair to the exact contact instant by solving
the quadratic `|Δp + Δv·t|² = (2r)²` — the normal at that instant (not the
overlapped one) decides where the object ball travels, which is what makes
pots repeatable. Cushions reflect the normal velocity component, pockets test a
radius, and rolling friction is a constant deceleration; a shot is resolved only
once every ball is at rest. See `examples/hello/scripts/snooker_demo.lua` for the solver, the
ghost-ball aim line and a full snooker frame.

**Run-and-gun pattern**: build the stage from persistent platform rows (solid
ground segments and one-way beams) and resolve actors with two swept helpers:
`move_x_for` pushes out of solid columns, `move_y_for` lands on tops and stops
head bumps. Keep player state in file-level scalars (position, velocity,
coyote/jump buffers, crouch height, aim vector) and enemies/bullets in
`EntityStore` tags; update bullets with `while` loops so destroying one does not
skip the next. A quantized aim vector gives the 8-way feel for the player while
the attract AI may use a free vector so it can hit turrets above the ground line.
See `examples/hello/scripts/contra_demo.lua` for the full jungle stage, weapon capsules and the
fortress boss.

**City-simulation pattern**: keep the mutable world in a Tiled tilemap —
roads, zone plots, parks and power pads are gids changed with `map_set_tile` —
and keep only the buildings in `EntityStore` (col, row, type, level, pop, jobs,
powered, connected, growth counters). Once per month, flood-fill the road
network from the map entrance into a per-frame table (numeric `t[r * cols + c]`
writes only), bake power coverage into another table, then run three small
passes: buildings (growth/abandonment + totals), budget/demand, and empty-plot
development. A frame-driven clock (`month_frames += speed` every frame) keeps
headless runs deterministic even though `dt` is wall-clock. HUD panels are
screen-space: read `camera_screen_to_world_x/y(0, 0)` as the view origin and
draw at `origin + px / zoom` with `px / zoom` sizes and text scales, because the
renderer and UI both transform through the camera. See
`examples/hello/scripts/city_demo.lua` for the full budget, RCI, power and attract-mayor loop.

**RTS pattern**: keep units, structures and projectiles in `EntityStore` by
tag; store the selected flag, target id, destination and cooldown in numeric
slots. Rebuild a 2x2 building-occupancy table once per frame and steer units
with a center-cell test plus x/y slide and tangent fallback — testing a sprite
radius against tile corners traps units on the edge of a single tree. Seed a
selection with a drag box, issue right-click orders by target priority
(enemy unit → enemy building → ore → own refinery → terrain), and implement
attack-move as "always advance toward the destination, fire at what is in
range, and switch to a focused attack at the destination building" so waves do
not stall chasing individual defenders. All ids read back from entity slots are
floats: pass them through `to_int` before `ent_active`, `ent_tag`, `ent_num`,
`ent_destroy` or any id-taking helper. See `examples/hello/scripts/rts_demo.lua` for the
harvester economy, power-gated production, enemy commander and victory loop.

**Visual-novel pattern**: keep scene data in file-level functions that return a
small table (`{bg, girl, who, expr, lines, opts, gains}`) — one branch per
scene — and let the dialogue runner own only scalars (line index, typewriter
counter, choice flag). Typewriter output needs UTF-8-aware slicing: count code
points with `string.byte` (4/3/2/1-byte lead bytes) and use `string.sub` on the
byte boundary, never on raw character counts. Load a CJK font from the usual
platform candidates with `font_load(path, 30)` before drawing Chinese dialogue.
The title, calendar and dialogue box are plain screen-space quads (camera at
`0, 0`), with `sprite_draw_region` cropping the portrait head for the small
character cards. Quick save/load uses `storage_reset`, `storage_set_num` per
stat and `storage_save("vn_quick")`. The shipped VN art is AI-illustrated and
tracked under `assets/vn/`; `EnsureVnAssets` still contains the procedural
painters as a fallback if those files are absent. See
`examples/hello/scripts/vn_demo.lua` for the full four-heroine schedule, chat/date/festival
branches, affection and ending.

### Debug lines

Thin 1px outlines, accumulated in a separate line stream and drawn after
all quads:

| Function | Description |
|---|---|
| `draw_line(x1, y1, x2, y2, r, g, b, a)` | One line segment. |
| `draw_rect_outline(x, y, w, h, ...)` | Rectangle outline (4 segments). |
| `draw_circle_outline(cx, cy, radius, segments, ...)` | Polygonal circle. |

`camera_shake(trauma)` adds trauma in 0..1 to the camera: screen shake
scales with trauma squared and decays automatically (small rotation +
offset, deterministic).

### Text

The engine rasterizes one default font at startup: a system TTF (DejaVu /
Arial / Helvetica / Menlo candidates) at 28px, falling back to the embedded
public-domain 8x8 bitmap font on fontless hosts (e.g. minimal CI containers).
Glyph quads go through the same `SpriteBatch` as everything else.

Text is **UTF-8**: every draw call decodes codepoints, invalid byte sequences
render as U+FFFD instead of corrupting the line, and vector fonts grow their
glyph atlas on demand (1024×1024 RGBA, shelf-packed, one `glTexSubImage2D`
per new glyph), so CJK/Japanese/Korean text needs no pre-baked ASCII-only
sheets. The embedded bitmap fallback stays ASCII-only.

| Function | Description |
|---|---|
| `draw_text(text, x, y, scale, r, g, b, a)` | Draw `text` with top-left at `(x, y)`; `scale` multiplies the 28px raster size (`1.0` ≈ 28px tall). Returns the pen x after the last glyph. Channels 0–1. |
| `text_width(text, scale) -> w` | Measured string width (UTF-8 aware), for centering/right-align. |
| `text_line_height() -> h` | Font line height; use it for manual row stepping. |
| `font_load(path, pixel_height) -> bool` | Replace the UI font with a TTF/OTF/TTC (the first face of a collection). Returns false when the file is not a usable font; the previous font stays. |
| `draw_text_ex(text, x, y, scale, r, g, b, a, align, wrap_w) -> end_y` | Aligned, word-wrapped text. `align`: 0 left / 1 center / 2 right; (x, y) is the top-left of the layout box and `wrap_w` its width (0 = a single line aligned around x). **CJK breaks between characters; Latin text breaks at spaces** (overlong words break hard). Leading spaces on a wrapped line are dropped. Returns the y just below the last line — stack blocks by feeding it back as y. |
| `draw_text_fit(text, x, y, max_w, scale, min_scale, r, g, b, a) -> w` | Single line that shrinks uniformly until it fits `max_w`, never below `min_scale`. Returns the drawn width. |
| `draw_text_rotated(text, x, y, scale, angle, r, g, b, a) -> w` | Single line rotated `angle` radians around `(x, y)` (clockwise for positive values). |
| `draw_text_shadow(text, x, y, scale, dx, dy, sr, sg, sb, sa, r, g, b, a) -> w` | Text with an offset drop shadow drawn underneath (shadow colour first, fill colour last). |
| `draw_text_outline(text, x, y, scale, thickness, or, og, ob, oa, r, g, b, a) -> w` | Text ringed by an 8-direction outline of `thickness` logical pixels (under the fill). |
| `font_add_fallback(path, pixel_height) -> bool` | Append a fallback face: glyphs missing from the primary font are rasterized from it into the same atlas. Faces are tried in load order (primary first). |
| `font_clear_fallbacks()` | Drop every fallback face (the primary stays). |
| `font_face_count() -> n`, `font_face_path(i) -> s` | Loaded faces (0 = primary) for diagnostics. |
| `font_has_glyph(text) -> bool` | Whether the first codepoint of `text` is renderable by any loaded face. |

Latin text is **kerned** when the font carries a `kern` table; CJK line
breaking applies 禁则处理 — closing marks (`，。！？、）】`) never start a line and
opening brackets (`（【「`) never end one.

```lua
local w = text_width("YOU WIN!", 1.6)
draw_text("YOU WIN!", W * 0.5 - w * 0.5, H * 0.5 - 30, 1.6, 1, 0.85, 0.35, 1)

-- centered help block, 400px wide; the returned y stacks the next block:
local y = draw_text_ex(help_text, 40.0, 60.0, 0.6, 1, 1, 1, 1, 1, 400.0)
draw_text_ex("press ESC", 40.0, y + 8.0, 0.6, 1, 1, 1, 1, 1, 400.0)

-- CJK + Latin in one box; the mixed paragraph wraps per character / per word.
font_load("/System/Library/Fonts/Hiragino Sans GB.ttc", 30.0)
draw_text_ex(i18n_t("Help"), 40.0, 120.0, 0.7, 1, 1, 1, 1, 0, 420.0)
```

Number concatenation works directly: `"SCORE " .. score`.

### Clipping & nine-slice panels

| Function | Description |
|---|---|
| `draw_set_clip(x, y, w, h)` | Restrict drawing to a screen-space rectangle (logical points, top-left origin). Setting/clearing flushes the pending batch first, so the rect clips exactly the draws submitted while active. Cleared automatically each frame. |
| `draw_clear_clip()` | Remove the clip. |
| `draw_nine_slice_white(handle, sx, sy, sw, sh, dx, dy, dw, dh, cx, cy)` | Nine-slice panel from a texture region: the four `cx × cy` source corners keep their pixel size, edges stretch along one axis, the center stretches both — dialog frames at any size without corner blur. |
| `draw_nine_slice(handle, ..., r, g, b, a)` | Same with a tint. |

```lua
-- dialog frame from a 48x48 panel texture with 12px corners:
draw_nine_slice_white(panel, 0, 0, 48, 48, 40, 40, 400, 220, 12, 12)
local y = draw_text_ex(body, 60, 60, 0.6, 0.1, 0.1, 0.1, 1, 0, 360.0)

-- minimap viewport: clip everything between set/clear to the panel area
draw_set_clip(map_x, map_y, map_w, map_h)
draw_world_minimap()
draw_clear_clip()
```

### Offscreen render targets

A render target is an offscreen surface you can draw into and then blit like
any sprite. Two patterns cover almost every use: **bake once** (procedural
backgrounds, prerendered text — build it on the first frame, blit it every
frame at any size) and **accumulate** (motion trails, fog of war: never clear
the target, just fade it and draw the new state on top).

Inside a target, coordinates are the target's own pixels with `(0,0)` at its
top-left, independent of the window camera. Targets are a fixed pool of 8,
addressed by a 1-based id (`0` means the window, which is never a valid
target).

| Function | Description |
|---|---|
| `rt_create(w, h) -> id` | Allocate an RGBA surface; returns `0` when the pool is full, the size is out of range (1..8192), or the context has no framebuffer objects. |
| `rt_valid(id) -> bool` | True when the slot holds a usable target. |
| `rt_width / rt_height(id) -> n` | Size in pixels (`0` for an unknown id). |
| `rt_begin(id) -> bool` | Redirect every following draw into the target. Flushes the pending batch first, so nothing already submitted leaks into it. Returns false for id `0`, unknown/destroyed ids, and while another target is already bound (targets do not nest). |
| `rt_end()` | Flush and return to the window. Called for you at the end of the frame if you forget. |
| `rt_camera(x, y) -> bool` | Aim the **bound** target's canvas camera at a world offset. A fresh target starts at `(0,0)`; pointing it at `camera_x(), camera_y()` is what makes a whole-world draw (`map_draw`) render the camera's *view* into the target for a post pass. Returns false when no target is bound — the window camera belongs to the game, not to this call. |
| `rt_clear(r, g, b, a)` | Clear the **bound** surface to a solid colour — the target while one is bound, the screen otherwise. |
| `rt_draw(id, x, y, w, h)` | Blit the target into a screen/world rect. The vertical flip FBOs need is applied for you, so what you drew is what you get. Drawing a target into itself is ignored. |
| `rt_present(id, shader)` | Blit the target across the **whole** of whatever is being drawn into — the screen, or another target for a ping-pong pass. `shader` overrides the program for this one blit (`0` = no override) and does not touch `draw_use_shader`'s state, so the rest of the frame keeps its shader. This is the post-processing present: render the world into a target, then `rt_present(scene, fx)`. |
| `rt_active() -> id` | Currently bound target, `0` for the window. |
| `rt_copy(src, dst, shader) -> bool` | One ping-pong pass: blit `src` across the whole canvas of target `dst`, optionally through a shader (`0` = none). Equivalent to `rt_begin(dst)` + `rt_present(src)` + `rt_end()`, but it cannot be got wrong — refuses `src == dst` (a surface cannot be sampled while it is being drawn into), the window as either side, and any nesting. `dst` is not cleared first; clear it manually when the source is translucent. |
| `rt_resize(id, w, h) -> bool` | Reallocate a target at a new pixel size; the old contents are lost. Half- and quarter-resolution passes are why this exists — a blur over a downsampled surface costs a fraction of the taps. Refused while that target is bound, and a refused resize never destroys the target. |
| `rt_sample(id, x, y) -> number` | Read one pixel back out as a single scalar (luminance, 0..1). The query side of a mask: "has this world point been revealed?" becomes game state instead of pixels nobody can inspect. Returns **-1** for anything that is not a real sample (unknown id, out-of-bounds coordinates), so `0` always means a genuine black pixel. `x`/`y` are integer target pixels, top-left origin, matching what was drawn. Per-pixel `glReadPixels` is slow — sample a coarse grid on a period, not every texel every frame. |
| `rt_destroy(id)` | Free the slot. Releases the target first if it is the bound one; destroying twice is safe. |

```lua
-- bake once: expensive art built a single time, blitted every frame
if bake_id == 0 then
    bake_id = rt_create(256, 256)
    rt_begin(bake_id)
    rt_clear(0.03, 0.04, 0.09, 1)
    for i = 0, 200 do draw_quad(star_x(i), star_y(i), 2, 2, 1, 1, 1, 1) end
    draw_text("BAKED ONCE", 56, 116, 1.0, 0.55, 0.92, 0.94, 1.0)
    rt_end()
end
rt_draw(bake_id, 60, 100, 256, 256)   -- and again at half size, same texture
rt_draw(bake_id, 60, 392, 128, 128)

-- accumulate: fade instead of clear, so motion leaves a decaying tail
rt_begin(trail_id)
draw_quad(0, 0, 480, 320, 0.02, 0.03, 0.06, 0.09)
draw_quad(px - 7, py - 7, 14, 14, 1.0, 0.78, 0.25, 1.0)
rt_end()
rt_draw(trail_id, 400, 100, 480, 320)
```

Notes: targets hold GPU memory, so create them once (not per frame) and
destroy what you no longer need. A target's contents survive between frames,
which is exactly what makes accumulating effects possible — but it also means
you must `rt_clear` explicitly if you want a clean slate.

**Post-processing** is the third pattern: draw the world into a target, then
present it through a shader. The HUD goes *after* the present, so the UI
stays crisp while the picture is graded.

```lua
-- once: scene_rt = rt_create(960, 540); fx = shader_load(...)
rt_begin(scene_rt)
rt_clear(0.05, 0.07, 0.12, 1)
rt_camera(camera_x(), camera_y())   -- the target's canvas follows the view
map_draw(map_id)                    -- whole-world draws render the camera's view
draw_quad(px, py, 28, 28, 1, 0.78, 0.25, 1)
rt_end()
rt_present(scene_rt, fx)            -- graded, full-screen
draw_text("HUD", 16, 16, 1.0, 1, 1, 1, 1)   -- drawn after: never graded
```

`assets/post_grade.{vert,frag}` is a ready-made grade pass (desaturate,
brightness, vignette, scanlines) where every uniform defaults to "unchanged";
`examples/hello/scripts/post_demo.lua` (`--post-demo`) wires it to sliders and a baked
minimap.

**Multi-pass chains** go further: blur, bloom, ping-pong passes, each reading
one target and writing another, with `rt_copy` doing the plumbing and
`rt_resize` running passes at reduced resolution.

```lua
-- once: glow = rt_create(192, 108) (half resolution); blur = shader_load(...)
rt_copy(scene_rt, glow, 0)                          -- downsample
shader_set_vec2(blur, "u_dir", 2 / 192, 0)          -- horizontal step in UV
rt_copy(glow, glow2, blur)
shader_set_vec2(blur, "u_dir", 0, 2 / 108)          -- vertical step
rt_copy(glow2, glow, blur)
rt_present(scene_rt, 0)                             -- the sharp scene
draw_set_blend(1)                                   -- glow on top, additively
rt_draw(glow, 0, 0, 960, 540)
draw_set_blend(0)
```

`assets/fx_blur.{vert,frag}` is a ready-made separable Gaussian: `u_dir` is
the step in UV (so `0,0` is a straight copy), and `u_dim` scales the pass for
an additive composite. `examples/hello/scripts/fx_demo.lua` (`--fx-demo`) builds a bloom out
of it and shows a split-screen mode; `EngineContracts.fx` asserts the whole chain with
pixel probes.

**Auto uniforms**: the renderer stamps two uniforms onto every loaded custom
shader each frame, and a shader that does not declare them is untouched —

- `u_time` — seconds, the frame clock. An animated pass declares it and moves
  on its own; no script feeds a clock. `fx_wave.*` uses it for a travelling
  sine (heat shimmer / water wobble), whose `u_amp` is in *pixels*.
- `u_resolution` — pixels of the surface being drawn into: the target's own
  size inside a pass, the window's outside one. This is what makes a
  pixel-space parameter mean the same thing at any resolution, which
  `EngineContracts.fx` proves by running the same wave at 128 and at 64 and measuring
  the same displacement.

`assets/fx_bright.{vert,frag}` is the threshold a bloom starts with: keep the
highlights, drop everything else (`u_threshold`, `u_knee`; `0/0` is a straight
copy). `--fx-demo` wires both into its chain — bloom only picks up what
survives the bright pass, and the wave wobbles the skyline.

**Masks and fog** need neither shader nor ping-pong: a coverage value is just
a picture, and `draw_set_blend(2)` applies it in place. Draw the scene into a
target, then blit a grayscale mask over it under the same camera transform —
explored areas stay bright, unexplored ones go black. Because it is an
ordinary batch blend it composites *inside* a bound target, which `rt_copy`
cannot do (it refuses any nesting). Keep the mask in its own accumulation
target that nothing ever clears, stamp it additively as the viewer moves, and
sample it back with `rt_sample` when gameplay needs to ask about it.

```lua
-- every frame: reveal, composite, query
rt_begin(mask_rt)                                   -- accumulate, never clear
draw_set_blend(1)
draw_quad(px / 8.0 - 13.0, py / 8.0 - 13.0, 26.0, 26.0, 0.35, 0.35, 0.35, 1.0)
draw_set_blend(0)
rt_end()

rt_begin(scene_rt)
rt_camera(camx, camy)                               -- the view the player sees
draw_world()
draw_set_blend(2)                                   -- scene x coverage
rt_draw(mask_rt, 0.0, 0.0, WORLD_W, WORLD_H)        -- one blit, whole world
draw_set_blend(0)
rt_end()
rt_present(scene_rt, 0)
```

`examples/hello/scripts/fog_demo.lua` (`--fog-demo`) builds a full fog-of-war world out of
this — accumulating reveal, a baked minimap multiplied by the same mask, a
click-to-jump map, and an "explored %" readout driven by `rt_sample`.

### Lighting

A 2D game still has light sources. A light is a position, a radius and a
colour; `light_render()` stamps every light into an offscreen buffer, cuts a
hard projected shadow behind each caster, and multiplies the result over
whatever the frame has already drawn — so every pixel of every sprite answers
to the lights, and a torch that moves sweeps its shadow across the crates in
front of it. No shaders and no per-object work: one generated falloff sprite,
one blit, and the geometry does the rest.

Call it **after the world and before the HUD**, or the interface gets dimmed
with the room.

```lua
-- once, at setup
local lantern = light_create()
light_set_color(lantern, 1.0, 0.78, 0.45, 1.15)   -- rgb + intensity
light_set_radius(lantern, 235.0)
local crate = occluder_add_rect(150.0, 330.0, 62.0, 62.0)

-- every frame
light_set_position(lantern, px, py)               -- the pool and shadow follow
occluder_set_rect(crate, bx, by, 62.0, 62.0)      -- same id, new place
draw_world()
light_render()                                    -- the whole pass: ~4 draw calls
draw_hud()                                        -- stays at full brightness
```

Ids are 1-based and stay valid across frames, which is what lets a script keep
them in its state object. `0` means the pool is full (256 lights, 256 casters).

| call | what it does |
| --- | --- |
| `light_create()` → id | a new light at the origin, radius 220, warm white |
| `light_destroy(id)` | frees the slot |
| `light_valid(id)` / `light_count()` | is the id alive / how many are |
| `light_set_position(id, x, y)` | where it is |
| `light_set_radius(id, r)` | how far it reaches (>= 1) |
| `light_set_color(id, r, g, b, i)` | hue and intensity; `i` scales the pool |
| `light_set_shadows(id, on)` | cast, or fill the room without casting |
| `light_set_enabled(id, on)` | off without losing the id |
| `occluder_add_rect(x, y, w, h)` → id | an axis-aligned caster |
| `occluder_add_poly(x1..y4)` → id | a four-corner caster |
| `occluder_add_body(body)` → id | a caster that tracks a physics body (polygons only) |
| `occluder_set_rect(id, x, y, w, h)` | move/resize in place, id survives |
| `occluder_set_poly(id, x1..y4)` | re-shape it, for casters that rotate |
| `occluder_sync_bodies()` | pull fresh polygons out of the world; call once a frame |
| `occluder_destroy(id)` / `occluder_set_enabled(id, on)` / `occluder_count()` | as they read |
| `light_set_ambient(r, g, b, a)` | the light that exists where no light does |
| `light_set_shadow_darkness(keep)` | how much survives behind a caster, 0 = black |
| `light_set_core(scale, intensity)` | the bright dot at the source itself |
| `light_set_on(on)` | the master toggle |
| `light_stat(which)` | 1 lights, 2 in view, 3 casting, 4 casters, 5 quads, 6 budget-clipped, 7 draw calls |

`light_stat` is the readout to watch: a shadow is two triangles per
light-facing edge, and the count is what the budget caps.

**Cost is bounded by design.** Lights outside the view are skipped, casters
outside a light's reach are never looked at, and only the edges that *face* the
light are extruded — which is both the correct silhouette and 3/4 of the
geometry saved. `fake2d_benchmarks --benchmark_filter=LightingTrace` runs 64 moving lights against all 256 caster
slots and gates the result: the draw-call count stays flat in the number of
lights, and pulling the budget in lowers the frame cost rather than raising it.
`EngineContracts.light` reads the light buffer back and proves the geometry from the
other side: a pool is bright exactly as far as its radius, a shadow is dark
behind its caster, and no shadow lands outside the circle of the light that
cast it.

A shadow is confined to its own light's circle on purpose. That is what lets a
fill light be added after the shadow pass — an opaque crate stops the lantern,
not the ceiling lamp behind it — without a single light being able to black out
its neighbour.

`examples/hello/scripts/light_demo.lua` (`--light-demo`) is a cavern with a lantern a soldier
paces about, a flickering wall torch, an orbiting orb, a shadowless fill, a
rotating beam and crates that drag their shadows as they slide — one of them is
a kinematic *physics* body bound with `occluder_add_body`, so its shadow comes
out of the simulated polygon rather than a re-uploaded rect. `SPACE` bursts 24
more lights into the same buffer for 24 frames.

### Skeletal animation

A rig, not a film strip. `AnimationSystem` swaps whole pre-drawn frames; a
skeleton stores *bones* and moves them, so the same eight body parts give an
idle that breathes, a run that plants its feet, a shot that kicks the gun, a hit
that snaps the body and a death that folds him over — and switching between them
cross-fades instead of popping. One asset is shared by any number of instances,
which is what makes a crowd affordable.

Author the rig in JSON, load it once, spawn instances, play clips:

```lua
local rig = skel_load("assets/skeleton/soldier.json")   -- bones + slots + clips
local hero = skel_create(rig)
skel_set_mix(hero, 0.22)                                -- default cross-fade
skel_play(hero, "idle", 0.0)

-- every frame, after the engine has advanced the clock for you
if walking then skel_play(hero, "run", 0.22) end        -- fades idle out
skel_aim(hero, "gun", input_mouse_x(), input_mouse_y()) -- one-bone aim
skel_draw(hero, x, y, 1.0, facing, 1.0, 1.0, 1.0, 1.0)  -- one draw call
if skel_finished(hero) then skel_play(hero, "idle", 0.2) end
```

Instances advance on the engine's own clock, like frame animations and physics,
so hit-stop and time scale stop a rig and a sprite sheet together.

**The asset.** Angles are **degrees** throughout (this is the animation
authoring convention; the physics bindings use radians, so check which layer you
are in). Positions are pixels, y down, with the root usually at the feet.

| block | what it holds |
| --- | --- |
| `skeleton.texture` | the sheet every region is cut from, resolved next to the JSON |
| `bones` | `{name, parent, x, y, rot, scaleX, scaleY, length}` — **parent first** |
| `regions` | named rectangles on the sheet |
| `attachments` | a region plus `w, h, ox, oy, rot`, or a `type: mesh` / `linkedmesh` with `uvs`, `triangles`, weighted `vertices` |
| `slots` | draw order, one bone each, plus the alternate attachments a skin picks between |
| `skins` | `{slot = attachment}` substitutions applied in one call |
| `animations` | per bone `rotate`/`translate`/`scale` key lists, per slot `color`, mesh `deform`, and `events` |

A key is `{time, angle}` / `{time, x, y}` and may carry a Spine-style curve:
`"curve": "stepped"` holds the previous pose until the next key; `"curve": [cx1,
cy1, cx2, cy2]` is a cubic bezier on the *outgoing* segment in unit time/value
space (same controls Spine exports). Omit the field for linear. A clip's
duration is the last authored moment unless `duration` says otherwise.

**Transform constraints.** Top-level `"transform"` or `"transformConstraints"`
arrays accept Spine-style objects `{name, bone|bones, target, rotate, x, y,
scaleX, scaleY, offsetRotation, offsetX, offsetY, offsetScaleX, offsetScaleY,
local, relative}`. Mix fields may be 0..1 or Spine percentages 0..100. Applied
after each pose sample (and after `SetTime`). Path constraints and clipping
attachments are still out of scope.

```json
"animations": { "run": { "loop": true, "bones": {
  "hip_r":  { "rotate": [ {"time": 0.0, "angle": 52}, {"time": 0.36, "angle": 126} ] },
  "knee_r": { "rotate": [ {"time": 0.0, "angle": -14}, {"time": 0.18, "angle": -52} ] }
}, "events": [ {"time": 0.02, "name": "footstep", "data": 1} ] } }
```

**Bone tracks are absolute**, not additive: the key says what the bone's local
angle *is*, and the setup pose is what a track with no key falls back to. That
makes clips independent of each other, which is what lets a cross-fade lerp two
poses instead of accumulating two deltas.

**Events** fire between the previous and the new clock value, so a footstep
lands on the frame it was authored for even when the frame was long, and a
looping clip fires the tail and the head of the seam in the right order. Read
them once per frame:

```lua
for i = 0, skel_event_count(hero) - 1 do
    if skel_event_name(hero, i) == "muzzle" then
        part_emit(flash, 4, skel_bone_x(hero, muzzle), skel_bone_y(hero, muzzle))
    end
end
```

**IK.** `skel_ik(id, root, mid, tip, x, y, bend)` solves a two-bone chain
analytically: the *tip's end* (its origin plus `length`) lands on the target, the
chain straightens exactly when the target is out of reach, and `bend` picks the
elbow or knee side. `skel_aim(id, bone, x, y)` is the one-bone version — rotate a
bone until its +x axis points at a world position, which is all a gun needs when
the hand already follows the arm.

**Cost.** Per instance per frame: `bones` matrix multiplies and `slots` quads.
Every part comes off one sheet, so a whole character is **one draw call** and the
batch coalesces identically-textured characters into one more — `EngineContracts.skeleton`
draws a rank of twelve and asserts the call count does not move. `skel_stat`
prints the live numbers: 1 assets, 2 instances, 3 bones posed, 4 parts drawn,
5 draw calls, 6 events fired, 7 clips. The draw-call figure is the last completed
frame's, because a quad still sitting in the batch has not cost a call yet.

`EngineContracts.skeleton` builds a rig in code whose expected numbers are known exactly,
then loads the shipped soldier and checks the same shapes through the JSON path:
hierarchy composition through a rotated parent, linear versus stepped keys, a
cross-fade that keeps the outgoing clip running while it fades, one-shot
`Finished()` reporting exactly once, events fired once per pass, IK landing on
the target and straightening when it cannot reach, `ResetPose` returning every
bone to its authored setup values, and the draw-call numbers above measured
against the renderer's own counter. Phase 49 adds bind-pose identity for a
weighted mesh, a known-weight lerp under a 90° bone, deform keys at t=0/mid/end,
and rejection of malformed weight / triangle indices with an error that names
the offending attachment.

`examples/hello/scripts/skeleton_demo.lua` (`--skeleton-demo`) is a soldier on a wall with a
rank of six more instances of the same rig marching behind him: LEFT/RIGHT walk,
SPACE shoot, H take a hit, K die, R revive, B overlays the bones so you can see
the rig steering the art, N swaps the skin. With nobody at the keyboard it works
through the whole clip set on its own.

**Soft-skinned meshes (Phase 49).** An attachment may be `"type": "mesh"` (or
`linkedmesh` referencing another mesh by `parent`, optionally `"skin": "otherSkin"`
when the parent lives under a different skin) instead of a region. Skins may also
**embed** attachment objects (Spine-style `skins[name][slot][att] = {type:...}` or
a `skins: [{name, attachments}]` array); embedded meshes and linkedmeshes join the
slot's attachment list so `skel_skin` can select them. A broken link fails the load
with the linked attachment's name in the error. Mesh fields:

| field | meaning |
| --- | --- |
| `uvs` | interleaved floats, either 0..1 inside a named `region` or already sheet-normalized |
| `triangles` | index triples into the UV / vertex list |
| `vertices` | Spine-compatible: flat `[x,y,...]` for an unweighted mesh in the slot bone's space, or packed `[boneCount, boneIndex, x, y, weight, ...]` per vertex for soft bind relative to the setup pose |
| `hull` | optional outline vertex count (stored, not required to draw) |

Deform timelines live under `animations.<clip>.deform.<slot>.<attachment>` as a
key list `{time, vertices, offset?, curve?}`. Keys are **additive** onto the
bind stream by default; wrap them in `{ "absolute": true, "keys": [...] }` to
replace bind positions. Deform mixes with rotate/translate/scale on the same
clip and across a cross-fade the same way bone tracks do.

Lua mirrors the rigid API shape:

```lua
if skel_mesh(id, att) then
    local n = skel_mesh_vertex_count(id, att)
    local w = skel_mesh_weight_count(id, att, 0)
    local bone = skel_mesh_weight_bone(id, att, 0, 0)
    local wx = skel_mesh_x(id, att, 0)   -- skinned world
    skel_mesh_deform(id, att, 0.5)       -- force-sample for tests
end
```

Meshes submit through `SpriteBatch::DrawTriangles` (indexed triangle stream with
a dynamic IBO). In immediate mode, consecutive same-sheet meshes coalesce into
one draw. **Phase 51:** when a skeleton mixes region and mesh attachments on one
sheet, region slots are submitted as triangle quads on that same stream so the
character does not thrash topology every slot (typically one draw call). A
region-only rig still uses the static quad IBO and still measures as one draw
call per sheet. In **sorted** mode (layers / z), meshes are deferred and sorted
with quads by `(layer, z, blend, texture, sequence)` so soft-skin respects layer
order. If the mesh IBO is unavailable the batch falls back to degenerate quads
via `DrawVertices` (those already participate in sorting).

`linkedmesh` parent chains (`tip -> mid -> base`) resolve in any declaration
order; a circular link fails the load with a path such as
`linkedmesh cycle: 'a' -> 'b' -> 'a'`. **Phase 51:** a linkedmesh **shares** the
parent's `MeshGeometry` (UVs, triangles, weights, bind positions) instead of
duplicating those buffers. Ownership lifetime: the asset's attachments hold
`shared_ptr`s to the geometry; destroying the asset (or the last attachment that
references it) frees the bind data. Instances never own bind geometry — they
only own per-attachment **deform sample** float streams, so two instances of the
same asset (or two linked attachments) can sample independent deform clocks
while sharing one bind.

Hull / lighting helpers (Phase 50):

```lua
local n = skel_hull_count(id, att)          -- authored hull, or all verts
local hx = skel_hull_x(id, att, 0)          -- instance-local skinned
local bx = skel_bounds_x(id)               -- instance-local AABB
-- Push the mesh hull into a LightSystem occluder under the same root as draw:
skel_sync_occluder(id, occ, att, x, y, scale, facing)
```

`examples/hello/scripts/skeleton_mesh_demo.lua` (`--skeleton-mesh-demo`) flies a weighted flag
with a deform flutter; `examples/hello/scripts/skeleton_light_demo.lua`
(`--skeleton-light-demo`) puts that flag under the Phase 46 lighting pass so the
hull casts a shadow; `assets/skeleton/linkskin.json` covers skins-nested mesh +
cross-skin linkedmesh; `assets/skeleton/linkchain.json` covers parent chains.
`EngineContracts.skeleton` (Phase 51) also gates shared bind keys across linkedmesh /
instances, independent deform samples on two instances, and mixed region+mesh
draw-call coalesce on `softskin.json` (pole region + flag mesh).

### Audio

A mixer, not a fire-and-forget player. Clips are mono float PCM registered
from C++ (`AudioEngine::AddClip` / `AddClipWav`, see the `MakeTone`
synthesizer and `EnsureAudioDemoMusic` in `examples/hello/main.cpp` for
asset-free examples). The mixer is **independent of the device**: buses,
fades and the voice pool are pure mixing state, so on hosts without an audio
device nothing is lost — the script runs unchanged (and `EngineContracts.audio` can
drive `AudioEngine::Mix` itself to assert envelopes offline), but
`audio_peak()` stays 0 because no device is consuming the output.

| Function | Description |
|---|---|
| `audio_play(name, volume)` | Play a registered clip once (`volume` 0–1) on the **sfx bus**. Overflow beyond the 32-voice pool drops the newest request. |
| `audio_play_pitched(name, volume, pitch)` | One-shot with a playback-rate multiplier (1 = normal, 2 = octave up; clamped to 0.25–4). Randomise pitch slightly for repeated SFX so they do not sound mechanical. |
| `audio_loop(name, volume, pitch)` | Looping non-music voice (ambience, machinery); stop it with `audio_stop`. |
| `audio_stop(name)` | Stop every live voice using that clip name (music included). |
| `audio_play_at(name, volume, x, y)` | Play a one-shot **at a world position**: panned left/right and attenuated by its distance to the listener, and re-evaluated on every `audio_listener` call — so a sound heard while walking past an emitter moves with you. |
| `audio_listener(x, y)` / `audio_range(d)` | Where the ears are, and the distance at which a placed voice goes silent (`d` ≤ 0 is ignored). Full stereo separation is reached at **half** of `d`, so a hard-panned voice still has half its level. Default range: 1000 world units. |
| `audio_enabled() -> bool` | Whether a playback device was opened (mixing still runs without one). |
| `audio_music(name, volume, fade)` | Start (or restart) the looping music track on the **music bus**. `fade` > 0 cross-fades: the incoming track ramps up from silence while the outgoing one ramps down to 0 and frees its voice when it gets there; `fade` = 0 cuts over in place. |
| `audio_music_stop(fade)` | Stop the music. With `fade` > 0 the track fades out first and is still audible (and still `audio_music_playing()`) until the ramp ends. |
| `audio_music_fade(volume, seconds)` | Ramp the music's gain to `volume` over `seconds`; `seconds` = 0 sets it immediately. |
| `audio_music_playing() -> bool` | Whether any music voice is alive (a fading-out track still counts). |
| `audio_music_name() -> str` | Name of the current music track (empty when stopped/silent). |
| `audio_bus_set(bus, volume)` / `audio_bus_get(bus)` | Bus gains: `0` master, `1` sfx, `2` music. Effective loudness is `voice × bus × master`; values clamp to 0–1. |
| `audio_pause(paused)` / `audio_paused() -> bool` | Freeze the mix: silence out and neither cursors nor fades advance, so resuming picks up exactly where it stopped. |
| `audio_peak() -> number` | Loudest sample (0–1) of the last block the device consumed — drives VU meters. Reads 0 headless. |
| `audio_peak_l() / audio_peak_r() -> number` | The same peak per output channel; their difference *is* the stereo image, which is how a panned mix gets metered. |
| `audio_load_file(name, path) -> bool` | Decode **any** file miniaudio's decoder reads (WAV, FLAC, MP3, OGG/Vorbis) downmixed to mono at the mixer rate, then register it as a playable clip. Whole file sits in memory. |
| `audio_stream(name, path) -> bool` | Register the same kinds of files as a **streamed** clip: the decoder stays open and an 8192-frame window (~0.19 s) is refilled on demand while the mixer plays, so a 3-minute track costs kilobytes instead of megabytes. |
| `audio_clip_len(name) -> number` | Duration of a registered clip or stream in seconds (the file's full length, streamed or not; 0 for unknown names). |
| `audio_clip_cached(name) -> number` | Frames of a clip currently held in memory — the whole file for decoded clips, at most one window for a stream. Feeds "buffered" read-outs. |

`examples/hello/scripts/audio_demo.lua` (`--audio-demo`) is a mixer front panel: bus sliders,
two looping themes with a live cross-fade slider, SFX buttons on the sfx bus,
a pause checkbox, a segment VU meter, and a file-playback section that runs the
same `assets/music.wav` both decoded and streamed with a "buffered" read-out
comparing what each path holds in memory. `examples/hello/scripts/spatial_demo.lua`
(`--spatial-demo`) demonstrates placement: emitters fire one-shots at fixed
world positions while you move the listener (WASD/arrows/mouse) through them,
with L/R meters and a balance indicator fed by the per-channel peaks.


### Particles

A fixed pool of 16 emitters (1-based integer ids) and 8192 particles lives in
C++; there is **no per-frame allocation** regardless of burst size, and
emitting past the cap recycles the oldest particle. A config snapshot is
copied into each particle at emission, so changing an emitter only affects
later bursts.

| Function | Description |
|---|---|
| `part_create() -> id` | Allocate an emitter (`0` if the pool is full). |
| `part_set_lifetime(id, min, max)` | Life in seconds, uniform random. |
| `part_set_speed(id, min, max)` | Initial speed px/s, uniform random. |
| `part_set_direction(id, angle, spread)` | Center angle radians (0 = right, `-pi/2` = up) ± half-angle. |
| `part_set_size(id, start, end)` | Quad side at birth/death, linear interpolation. |
| `part_set_color(id, r, g, b, a_start, a_end)` | Tint and alpha fade over life. |
| `part_set_gravity(id, gx, gy)` | Constant acceleration px/s². |
| `part_set_drag(id, drag)` | Exponential velocity damping per second (0 = none). |
| `part_set_spin(id, spin)` | Magnitude of randomized angular velocity rad/s. |
| `part_emit(id, count, x, y)` | Spawn a burst at a position. |
| `part_draw()` | Submit every live particle to the batch at this point in the draw order. |

The engine advances all particles once per frame before `update`; scripts
only configure, emit, and draw. Typical pattern — one shared emitter whose
color is reconfigured per burst:

```lua
fx = part_create()
part_set_lifetime(fx, 0.25, 0.6)
part_set_speed(fx, 80, 260)
part_set_direction(fx, -1.57, 3.14)
part_set_size(fx, 7, 0)
part_set_gravity(fx, 0, 420)
part_set_color(fx, 1, 0.4, 0.3, 1, 0)
-- on an event:
part_emit(fx, 10, x, y)
-- once per frame, at the desired draw depth:
part_draw()
```

Particles are white-texture quads, so drawing them flushes the previous
textured batch once; group bursts and call `part_draw()` at one point.

### Camera

`camera_x()` / `camera_y()` return the **top-left** of the visible world rect
(not its center) at zoom 1 without rotation or shake. In that case,
`draw_quad(camera_x(), camera_y(), camera_viewport_w(),
camera_viewport_h(), ...)` paints exactly the visible area.
At every zoom, the world center is the camera position plus half of the
unzoomed viewport; use `camera_screen_to_world_x/y(0, 0)` to get the actual
visible top-left.

| Function | Description |
|---|---|
| `camera_set_position(x, y)` / `camera_move(dx, dy)` | Pan the world (top-left semantics; never clamped). |
| `camera_set_zoom(z)` | `> 1` zooms in, `< 1` out. |
| `camera_set_rotation(rad)` | Rotate the view around its center. |
| `camera_x() / camera_y() / camera_zoom() / camera_rotation()` | Current values. |
| `camera_screen_to_world_x(sx, sy) -> x` / `camera_screen_to_world_y(sx, sy) -> y` | Inverse transforms for input handling and HUD anchoring. |
| `camera_world_to_screen_x(wx, wy) -> x` / `camera_world_to_screen_y(wx, wy) -> y` | World → screen. |
| `camera_viewport_w() / camera_viewport_h()` | Viewport size in pixels (for clamping follow cameras / world HUDs). |
| `camera_shake(trauma)` | Add trauma 0..1; shake scales with trauma² and decays automatically. |

#### Follow & bounds

The engine owns the common follow-camera math; scripts supply the target only.

| Function | Description |
|---|---|
| `camera_set_bounds(x, y, w, h)` | World rectangle the view may never leave (the visible world area, accounting for zoom, is clamped; a level smaller than the view on an axis is centred on it). |
| `camera_clear_bounds()` | Remove the clamp. |
| `camera_deadzone(hw, hh)` | Half-size of a box around the view centre: a target inside it does not move the camera (0 = track tightly). |
| `camera_smoothing(rate)` | Exponential follow rate (higher = snappier); 0 snaps instantly. Frame-rate independent. |
| `camera_forward_only(bool)` | SMB scroll lock: while following, the camera never moves left. `camera_snap` / `camera_set_position` still move freely, so level resets work. |
| `camera_follow(x, y)` | Track a world point (usually the player centre) with deadzone + smoothing, then clamp to bounds. The engine supplies the frame delta. |
| `camera_snap(x, y)` | Jump straight to a position (still clamped to bounds). |

```lua
-- platformer-style follow, clamped to the level:
camera_smoothing(10.0)
camera_set_bounds(0.0, 0.0, map_w, map_h)
camera_follow(player_cx, player_cy)

-- Forward-only side-scroll lock: never scrolls back, snaps instantly:
camera_forward_only(true)
camera_smoothing(0.0)
camera_set_bounds(0.0, 0.0, map_w, map_h)
camera_follow(player_cx, player_cy)
camera_snap(0.0, 0.0)   -- on every level reset
```

### Input (per-frame snapshot)

| Function | Description |
|---|---|
| `input_key_down(name) -> bool` | Key held this frame. |
| `input_key_pressed(name) -> bool` | Key went down **this** frame. |
| `input_key_released(name) -> bool` | Key came up this frame. |
| `input_has_external_touch_controls() -> bool` | True while the web page displays its own touch controls; games can hide duplicate in-game controls. |
| `input_mouse_x() / input_mouse_y()` | Cursor position in pixels. |
| `input_mouse_dx() / input_mouse_dy()` | Per-frame cursor movement — what a drag needs: a window, a scrollbar or a node editor moves by the delta, not to the position. |
| `input_mouse_down(button) -> bool` / `input_mouse_pressed(button) -> bool` | Button: `0` left, `1` right, `2` middle. |
| `input_mouse_wheel()` | Wheel delta accumulated this frame. |
| `input_bind(action, key)` | Bind one key to a named action (call again to add a second key). |
| `input_actions_clear([action])` | Remove one action's bindings, or every binding when empty. |
| `input_action_down/pressed/released(action) -> bool` | Same semantics as the key readers, over every bound key. |
| `ai_mode() -> bool` | True when the run started with `--ai`. A demo with its own attract policy uses it to take the wheel; demos without one never call it, because the host is already pressing their keys. |

Key names: `"a"`–`"z"`, `"0"`–`"9"`, `"f1"`–`"f12"`, `"space"`, `"enter"`,
`"escape"`, `"tab"`, `"backspace"`, `"insert"`, `"delete"`, `"up"`, `"down"`,
`"left"`, `"right"`, `"page_up"`, `"page_down"`, `"home"`, `"end"`,
`"caps_lock"`, `"left_shift"`, `"right_shift"`, `"left_control"`,
`"right_control"`, `"left_alt"`, `"right_alt"`, `"left_super"`,
`"right_super"`, `"menu"`, and punctuation `"-" "=" "[" "]" "\\" ";" "'" "\`" "," "." "/"`.

#### Attract mode (`--ai`)

`--ai` is how a demo plays itself, for a launcher left running or a CI screenshot
that has to show something other than a start screen. There are two halves, and
a demo belongs to exactly one of them:

- **The host presses the keys.** For a demo with no policy, the host holds an
  arrow for a beat at a time, taps the action keys, and walks the pointer
  across a coarse raster clicking as it goes. The keys arrive through
  `Input`'s AI overlay, which is merged into *every* frame — so a windowed run
  reads them exactly like a player, which `Input::InjectFrame` (wiped by the
  next real poll) cannot do. The demo needs no code for this and never sees
  `ai_mode()`.
- **The script drives.** A demo that can actually read its own level — where
  the wall is, which ball to pocket — beats any rhythm, so it keeps its policy
  and gates it on `ai_mode()`. `examples/hello/main.cpp` lists those demos in
  `AiScriptDriven` and injects nothing for them; a demo added to that list must
  read `ai_mode()` or it will sit still under `--ai`.

Attract mode is a launch option, not something a demo falls into after nobody
has typed for a second: the idle-takeover timers this replaced read the host's
injected keys as a player arriving, which handed the demo straight back to an
empty chair.

#### Deterministic input recording & replay (`--record` / `--replay`)

Phase 52 adds a fixture-driven path for the same Input snapshot scripts already
read. Samples are keyed by `Engine::FrameIndex()` (one per loop iteration under
the fixed-dt accumulator) and stored in a versioned binary container (`F2IR`,
format version 1). Unknown versions are rejected on load.

```bash
# Capture whatever the device / `--ai` overlay produced for N frames:
./build/bin/fake2d_hello --headless --ai --windmill-demo --frames 120 \
    --record /tmp/windmill_attract.f2ir

# Drive the same demo from the fixture (device poll skipped):
./build/bin/fake2d_hello --headless --windmill-demo --frames 120 \
    --replay /tmp/windmill_attract.f2ir

# Self-test: synthetic record → save → load → identical reads + hash
./build/bin/fake2d_engine_tests --gtest_filter=EngineContracts.replay
```

`--record` and `--replay` are mutually exclusive. Past the last sample the last
one is held, so a short fixture can keep an attract loop alive. The recorder
pre-reserves its sample buffer so Capture does not heap-allocate on the hot
path while capacity remains. CI attract modes can check in an `.f2ir` next to a
demo and pass `--replay` instead of relying on a live policy.

#### Gameplay-state determinism (`--rng-seed` / `EngineContracts.determinism`)

Phase 53 pins the engine RNG and exposes a world/state hash so two runs with
the same input stream **and** seed produce a matching digest:

```bash
# Pin the splitmix64 stream at Init (scripts may still call rng_seed later):
./build/bin/fake2d_hello --headless --ai --windmill-demo --frames 120     --rng-seed 0xC0FFEE --record /tmp/windmill.f2ir

# Self-test: two identically seeded synthetic sessions → matching hashes
./build/bin/fake2d_engine_tests --gtest_filter=EngineContracts.determinism
```

`world_hash()` (and `Engine::WorldHash()`) mixes RNG state, every alive physics
body in slot order, every active entity slot, camera position/zoom/rotation,
the particle pool (emitter configs, ring cursor, pool RNG, every slot) and the
audio mixer state (buses, pause, listener, every voice slot — clip PCM and
output peaks excluded). Viewport and content-scale are omitted so a Retina CI
box matches a 1x host when gameplay state matches. The hash is a probe — keep
it off the per-frame hot path.

#### Gamepad

Polled every frame through GLFW's standard gamepad mapping (Xbox layout);
`pad` is a 0-based slot (`0` is the first controller). A disconnected pad
reads as fully neutral, so no guard beyond `input_pad_connected` is needed.

| Function | Description |
|---|---|
| `input_pad_connected(pad) -> bool` | A gamepad with a recognized mapping is present. |
| `input_pad_down(pad, button) -> bool` / `input_pad_pressed(...)` / `input_pad_released(...)` | Button held / edge-down / edge-up. |
| `input_pad_axis(pad, axis) -> number` | Stick axes return `-1..1` (radial dead-zone 0.20 removed, rescaled); triggers return `0..1`. |
| `input_pad_name(pad) -> string` | OS/driver-reported controller name (`""` when absent). |

Buttons: `"a"`, `"b"`, `"x"`, `"y"`, `"left_bumper"`, `"right_bumper"`,
`"back"`, `"start"`, `"guide"`, `"left_thumb"`, `"right_thumb"`,
`"dpad_up"`, `"dpad_right"`, `"dpad_down"`, `"dpad_left"`.
Axes: `"left_x"`, `"left_y"`, `"right_x"`, `"right_y"`,
`"left_trigger"`, `"right_trigger"`. Hot-unplug mid-frame simply reads
neutral; pressed/released edges are produced against the previous snapshot.

### Window

| Function | Description |
|---|---|
| `window_quit()` | Ask the host window to close after the current frame; ends `Run()`. |
| `window_set_title(text)` | Update the OS title bar text. |
| `window_set_fullscreen(flag)` | Enter/leave borderless fullscreen on the primary monitor; the windowed geometry is saved and restored on exit. |
| `window_fullscreen() -> bool` | Current fullscreen state. |
| `window_width() / window_height() -> n` | Logical window size in points. |
| `window_set_size(w, h)` | Resize the OS window; the renderer follows on the next frame. |
| `window_resizable() -> bool`, `window_set_resizable(flag)` | Toggle user resizing (and query it). |
| `window_set_min_size(w, h)` | Minimum user-resizable size (0 = no constraint on that axis). |
| `window_cursor(shape)` | Cursor shape: 0 arrow, 1 ibeam, 2 crosshair, 3 hand, 4 hresize, 5 vresize. |
| `window_set_vsync(flag)` / `window_vsync() -> bool` | Toggle vertical sync (`glfwSwapInterval`). |
| `window_focused() -> bool` | OS input focus (false when headless). |
| `window_pump()` | One-shot `PollEvents` + `SwapBuffers` (loading frames). |
| `window_video_mode_count() -> n` | Primary-monitor mode count. |
| `window_video_mode_w/h/hz(i) -> n` | Mode `i` width / height / refresh. |
| `window_set_icon(rgba_bytes, w, h) -> bool` | Window icon from a flat RGBA byte string of length `w*h*4`. |

These are safe no-ops in headless/CI runs (no window surface exists), except
queries that simply return empty/false.

### Typed settings & key bindings

JSON document at `paths_config_path()` (`settings.json`). Numbers clamp on write;
bindings live under the `"bindings"` object as `action -> key` and can be pushed
onto `Input` with `settings_apply_bindings()`.

| Function | Description |
|---|---|
| `settings_load()` / `settings_save() -> bool` | Load/save the config path. |
| `settings_set_bool(key, v)` / `settings_get_bool(key, fallback)` | Bool values. |
| `settings_set_int(key, v, lo, hi)` / `settings_get_int(key, fallback)` | Int with clamp. |
| `settings_set_float(key, v, lo, hi)` / `settings_get_float(key, fallback)` | Float with clamp. |
| `settings_set_str(key, v)` / `settings_get_str(key, fallback)` | String values. |
| `settings_bind(action, key)` / `settings_binding(action) -> key` | Persist a key binding. |
| `settings_apply_bindings()` | `ClearActions` + rebind from the stored table. |
| `settings_clear_bindings()` | Drop every stored binding. |

### Random, easing & stats

| Function | Description |
|---|---|
| `rng_seed(n)`, `rng_state() -> n` | Seed / read the engine's deterministic stream (splitmix64: same seed → same sequence on every platform). Host CLI `--rng-seed N` pins the same stream at `Init` before the first script frame. |
| `rng_float() -> [0,1)`, `rng_range(lo, hi) -> [lo,hi)`, `rng_int(lo, hi) -> n` | Uniform draws; `rng_int` is inclusive. |
| `rng_chance(p) -> bool` | True with probability `p` (0 = never, ≥1 = always). |
| `world_hash() -> int` | FNV-1a digest over RNG state + physics body poses + entity-store slots + camera pose + particle pool + audio mixer state (Phases 53/73). Returns the full 64-bit value as a signed integer so comparisons stay bit-exact. Not sampled every frame — call when you need a probe. |
| `ease(name, t) -> n` | Easing curve at `t` in [0,1]: `linear`, `in_quad`, `out_quad`, `inout_quad`, `in_cubic`, `out_cubic`, `inout_cubic`, `out_back`, `out_elastic`. |
| `lerp(a, b, t)`, `clamp01(t)`, `smoothstep(a, b, t)`, `approach(current, target, rate, dt)` | Interpolation helpers; `approach` closes `1 - exp(-rate·dt)` of the gap without overshooting. |
| `stats_fps()`, `stats_frame_ms()`, `stats_draw_calls()` | Smoothed FPS, last frame duration in ms, and the renderer's draw calls — for a debug overlay. |

### Time

| Function | Description |
|---|---|
| `time_delta()` | Seconds since the previous frame (same value as `dt`). |
| `time_elapsed()` | Seconds since `Engine::Init`. |
| `time_frame()` | Frame index (0-based counter). |
| `time_sim_dt()` | The physics step actually simulated: the fixed step (default 1/60), or the frame delta when fixed stepping is off (`--variable-step`). |
| `time_steps()` | How many physics steps ran this frame (0 when the accumulator had not reached a whole step yet). |
| `time_alpha()` | Render interpolation factor [0,1] between the last two physics steps (1 = no interpolation). |
| `time_set_scale(s)` | Global gameplay speed multiplier. `0` freezes the world, `1` is real time, `2` doubles it (clamped to 0..100). The scaled delta drives `dt`, physics, animations, particles, tiles and camera effects; input and rendering keep running. |
| `time_get_scale() -> s` | Current multiplier (hit-stop does not change it — check the returned `dt` instead). |
| `time_hitstop(seconds)` | Freeze gameplay for that many **real** seconds, then resume at the current scale. Overlapping calls extend the freeze. Use 0.04–0.10 s on every impact for arcade hit-stop; the spark still draws while the world is frozen. |

### Physics

A small built-in **rigid-body** world, auto-stepped before `update` with a
**fixed timestep** (accumulator + spiral-of-death guard, 4 substeps per step,
semi-implicit Euler): the simulation advances in whole 1/60 s increments no
matter the frame rate, so results never depend on how fast frames render.
Frames that do not reach a whole step still refresh the contact buffers with
a zero-dt pass.

Bodies are circles, oriented boxes or convex polygons (up to 8 vertices) and
are static, dynamic or kinematic. Mass and rotational inertia derive from
`density` and shape, so an off-centre hit spins the body. Collision uses SAT
plus face clipping (two contact points for face contacts); a sequential-impulse
solver resolves normal and Coulomb friction impulses with warm starting, and a
split-impulse position pass fixes overlap without adding energy.

Dynamic bodies can damp their velocity, lock rotation, or fall asleep once they
stay quiet (and wake automatically when something hits them). Joints connect
two bodies: a fixed distance, a rope (max distance only), a revolute hinge
(optional motor and angular limits) or a rigid weld. Fast bodies get extra
physics substeps and a swept broadphase so they do not tunnel through thin
colliders — this is substepped anti-tunneling, not exact time-of-impact.
Everything remains dependency-free and allocation-light.

| Function | Description |
|---|---|
| `phys_create_box(x, y, hw, hh) -> id` / `phys_create_circle(x, y, r) -> id` | Dynamic body; ids are integers, 0 invalid. |
| `phys_set_static(id, bool)` | Static bodies have infinite mass and don't move (set before play). |
| `phys_set_sensor(id, bool)` | Sensors report contacts but never collide/respond. |
| `phys_create_poly(x, y, x1, y1, x2, y2, ...) -> id` | Convex polygon (3–8 vertices, local space). Vertices are recentered on their centroid, so `position` is the centre of mass. Boxes/circles are convenience shapes; a polygon wins over `radius`/`half_extents`. |
| `phys_set_restitution(id, e)` | Bounciness 0–1 (the pair uses the smaller value). |
| `phys_set_friction(id, c)` / `phys_friction(id) -> n` | Coulomb friction coefficient (pair value is `sqrt(a*b)`; 0 = frictionless, default 0.4). |
| `phys_set_density(id, d)` / `phys_mass(id) -> n` | Density (mass = density × area) and the derived mass; static bodies report 0. Inertia follows the shape automatically. |
| `phys_set_gravity_scale(id, s)` | 0 = weightless. |
| `phys_set_pos / phys_set_vel(id, x, y)` | Teleport / set velocity. |
| `phys_set_rot(id, rad)` / `phys_set_ang_vel(id, rad_per_s)` | Orientation and angular velocity. Positive angles turn clockwise on screen (+y points down). |
| `phys_set_user(id, n)` | Game tag (e.g. a brick index) surfaced on contacts. |
| `phys_x / phys_y / phys_vx / phys_vy(id) -> n` | Current state, read after the engine stepped. |
| `phys_rot / phys_ang_vel(id) -> n` | Orientation (radians) and angular velocity. |
| `phys_vertex_count(id) -> n` / `phys_vertex_x / phys_vertex_y(id, i) -> n` | World-space polygon vertices (rotated + translated) for debug draw; circles report 0, boxes 4. |
| `phys_apply_impulse(id, ix, iy, px, py)` | Momentum impulse at a world point: off-centre hits add spin. |
| `phys_apply_force(id, fx, fy, px, py)` / `phys_apply_torque(id, t)` | Force/torque accumulated until the next step. |
| `phys_set_kinematic(id, bool)` | Infinite mass like a static body, but its velocity is integrated — a script-driven moving platform that carries riders through friction and is never pushed back. |
| `phys_set_damping(id, linear, angular)` | Per-second damping: `v /= 1 + d*dt` (0 = none). |
| `phys_set_fixed_rot(id, bool)` | Ignore torque and angular velocity (upright characters, sliding blocks). |
| `phys_wake(id)` / `phys_sleeping(id) -> bool` / `phys_set_sleep(bool)` | Sleeping: quiet dynamic bodies stop simulating until touched, hit, or woken. `phys_set_sleep` toggles it globally (off wakes everything). `phys_set_pos` / `phys_set_vel` / impulses wake automatically; direct C++ config edits should call `WakeBody`. |
| `phys_set_max_substeps(n)` / `phys_substeps() -> n` | Cap for the anti-tunneling substep budget (default 16) and the count the last advancing step used. |
| `phys_smooth_x / phys_smooth_y / phys_smooth_rot(id) -> n` | Render-interpolated transform between the last two fixed steps (`time_alpha()`); equals the raw value when no step was skipped. Draw with these to remove fixed-step judder. |
| `phys_destroy(id)` | Remove a body (attached joints go with it). |
| `phys_gravity(gx, gy)` | World gravity (default `0, 900`). |
| `phys_contact_count() -> n` | Pairs that **began** touching this step. |
| `phys_contact_user_a / phys_contact_user_b(i) -> n` | User tags of began pair `i`. |
| `phys_stay_count() -> n` | Pairs that kept touching through this step. |
| `phys_stay_user_a / phys_stay_user_b(i) -> n` | User tags of stayed pair `i`. |
| `phys_end_count() -> n` | Pairs that **stopped** touching this step (including a destroyed body's last contacts). |
| `phys_end_user_a / phys_end_user_b(i) -> n` | User tags of ended pair `i`. |
| `phys_contact_px / phys_contact_py(i) -> n` | World-space contact point of began pair `i` (already-scaled values of the first manifold point). |

#### Joints

Joint anchors are world coordinates at creation time; the engine stores them
in each body's local space, so they keep following the bodies afterwards.

| Function | Description |
|---|---|
| `phys_joint_distance(a, b, ax, ay, bx, by) -> jid` | Rigid rod between the two world anchors (length taken from the initial pose). |
| `phys_joint_rope(a, b, ax, ay, bx, by, max_len) -> jid` | Rope: pulls when longer than `max_len`, ignores slack. `max_len <= 0` uses the initial distance. |
| `phys_joint_revolute(a, b, ax, ay, bx, by) -> jid` | Hinge: both anchors coincide, relative rotation is free. |
| `phys_joint_weld(a, b, ax, ay, bx, by) -> jid` | Rigid: anchors coincide and relative rotation is locked. |
| `phys_joint_motor(jid, speed, max_torque)` | Revolute/weld motor: target relative angular speed, `max_torque <= 0` disables it. |
| `phys_joint_limit(jid, lower, upper)` | Revolute angular limits relative to the creation pose (radians). |
| `phys_joint_length(jid) -> n` / `phys_joint_count() -> n` | Current anchor distance and the number of live joints. |
| `phys_joint_destroy(jid)` | Remove a joint. |

Connected bodies do not collide with each other by default (`collide_connected`
in `JointConfig` re-enables it from C++).

```lua
local anchor = phys_create_circle(320, 120, 6)
phys_set_static(anchor, true)

local arm = phys_create_box(420, 120, 40, 6)   -- horizontal arm
local hinge = phys_joint_revolute(anchor, arm, 380, 120, 380, 120)
phys_joint_limit(hinge, -1.2, 0.4)             -- stops the swing

local chandelier = phys_create_circle(600, 120, 10)
local rope = phys_joint_rope(anchor, chandelier, 320, 120, 600, 120, 180)
```

Contact buffers cover **the whole frame** (physics runs before your `update`):
began pairs transitioned free→touching, stayed pairs were already touching and
still are, ended pairs transitioned touching→free. Iterate them every frame;
they are cleared at the start of the next frame.

The engine advances physics in fixed 1/60 s steps, so a slow frame can run
two or more steps before your `update` — events from *every* step of the frame
accumulate (a given pair is reported at most once per buffer), so a `began`
that fired on the first of four steps is never lost.

#### Queries (ray casts & overlaps)

Immediate-mode spatial queries against the current body snapshot. Static
bodies, dynamic bodies and sensors are all tested.

| Function | Description |
|---|---|
| `phys_raycast(x1, y1, x2, y2) -> bool` | Cast a segment; returns true on the nearest hit. A ray starting inside a collider hits it at distance 0 with the normal opposing the ray. |
| `phys_ray_hit_x / phys_ray_hit_y() -> n` | Hit point. |
| `phys_ray_hit_nx / phys_ray_hit_ny() -> n` | Surface normal (opposes the ray). |
| `phys_ray_hit_dist() -> n` | Distance from the ray origin. |
| `phys_ray_hit_user() -> n` | User tag of the hit body (0 after a miss). |
| `phys_overlap_circle(x, y, r) -> n` | Count of bodies intersecting the circle; results stay buffered. |
| `phys_overlap_box(x, y, hw, hh) -> n` | Count of bodies intersecting the AABB; results stay buffered. |
| `phys_overlap_id(i) -> id` | Buffered hit body id by index (0 when out of range). |
| `phys_overlap_user(i) -> n` | Buffered hit user tag by index (0 when out of range). |

Each query replaces the buffered result of the previous one, so read the
hit list before issuing the next query:

```lua
if phys_raycast(eye_x, eye_y, target_x, target_y) then
    local u = phys_ray_hit_user()
    local d = phys_ray_hit_dist()
    -- ...
end
local n = phys_overlap_circle(x, y, 24)
for i = 0, n - 1 do
    local hit_user = phys_overlap_user(i)
    -- ...
end
```

#### Collision filtering (categories & masks)

Every body carries a 16-bit `category` (which buckets it belongs to) and a
16-bit `mask` (which buckets it interacts with). A pair interacts — collides,
reports contacts, shows up in queries — only when **each** body's category
passes the other's mask. Defaults are `category = 1` (bit 0) and
`mask = 0xFFFF` (everything), so scenes that never touch the filter behave
exactly as before.

| Function | Description |
|---|---|
| `phys_create_box_cat(x, y, hw, hh, cat, mask) -> id` | Box body with an explicit filter (then `phys_set_static` etc. as usual). |
| `phys_create_circle_cat(x, y, r, cat, mask) -> id` | Circle body with an explicit filter. |
| `phys_set_category(id, cat)` / `phys_set_mask(id, mask)` | Change the filter at runtime; widening a mask re-enables an already-overlapping pair on the next step. |
| `phys_category(id) -> n` / `phys_mask(id) -> n` | Read the current filter (0 when the id is dead). |
| `phys_raycast_cat(x1, y1, x2, y2, mask) -> bool` | Ray cast that only hits bodies whose category intersects `mask`; read the hit with the usual `phys_ray_hit_*`. |
| `phys_overlap_circle_cat(x, y, r, mask) -> n` | Masked circle overlap (buffered). |
| `phys_overlap_box_cat(x, y, hw, hh, mask) -> n` | Masked box overlap (buffered). |

```lua
local CAT_PLAYER = 1   -- bit 0
local CAT_ENEMY  = 2   -- bit 1
local CAT_WALL   = 4   -- bit 2

-- Walls are in their own bucket but still collide with everything.
local wall = phys_create_box_cat(200, 400, 60, 16, CAT_WALL, 0xFFFF)
phys_set_static(wall, true)

-- A player that ignores enemies (e.g. while dashing): keep bit 0 and the
-- wall bit, drop the enemy bit from the mask.
local player = phys_create_circle_cat(200, 380, 10, CAT_PLAYER, CAT_WALL + CAT_PLAYER)
-- ...later:
phys_set_mask(player, 0xFFFF)          -- dash ends, enemies hit again

-- Only look for walls under the cursor, ignoring actors entirely:
if phys_raycast_cat(mx, my, mx, my + 200, CAT_WALL) then
    local d = phys_ray_hit_dist()
end
```

> Filtering happens in the broadphase, before any pair is inserted, so a
> filtered pair costs one bitmask test and nothing else. Bodies that are
> filtered out are also invisible to masked ray casts and overlaps.

```lua
ball = phys_create_circle(100, 100, 10)
phys_set_restitution(ball, 0.7)
ground = phys_create_box(100, 300, 200, 10); phys_set_static(ground, true)
-- every frame after the auto-step:
sprite_draw(ball_tex, phys_x(ball) - 10, phys_y(ball) - 10, 20, 20)
for i = 0, phys_contact_count() - 1 do ... end
```

### Frame animation

| Function | Description |
|---|---|
| `anim_create() -> id` / `anim_destroy(id)` | Allocate/free a clip (pool of 128, 64 frames each). |
| `anim_frame(id, tex, sx, sy, sw, sh)` | Append a texture sub-rectangle frame. |
| `anim_fps(id, fps)` | Playback rate. |
| `anim_loop(id, bool)` | Loop, or freeze on the last frame. |
| `anim_play(id)` / `anim_stop(id)` | Restart at frame 0 / halt and rewind to frame 0. |
| `anim_pause(id)` / `anim_resume(id)` | Freeze keeping the current frame/clock / continue without rewinding. |
| `anim_set_frame(id, i)` | Pin the clip to an explicit frame (clipped to the clip). |
| `anim_frame_index(id) -> int` | Current frame index (-1 when invalid/empty). |
| `anim_finished(id) -> bool` | One-shot clip ran to completion. |
| `anim_draw(id, x, y, w, h)` | Draw the current frame; the engine advances time itself. |
| `anim_draw_flip(id, x, y, w, h, flip_x, flip_y)` | Same, mirrored in UV space (character facing). |

Two usage styles:

```lua
-- 1) decorative auto-loop: build once, the engine advances forever
coin = anim_create()
anim_frame(coin, tex, 0, 0, 16, 16); anim_frame(coin, tex, 16, 0, 16, 16)
anim_fps(coin, 9); anim_loop(coin, true); anim_play(coin)
anim_draw(coin, x, y, 20, 20)

-- 2) stateful character: paused clip, gameplay picks the frame each update
hero = anim_create()                       -- idle / step A / step B / airborne
for f = 0, 3 do anim_frame(hero, tex, f * fw, 0, fw, fh) end
anim_pause(hero)
...
local fr = airborne and 3 or (moving and gait_frame() or 0)
anim_set_frame(hero, fr)
anim_draw_flip(hero, px, py, fw, fh, facing < 0, false)
```

Animations live in a fixed C++ pool (like `ent_*`), so they survive the
per-frame Lua arena reset; pair every `anim_create` with an `anim_destroy`
when the owner despawns. The windmill demo stores enemy state in
entity number slot 7 and destroys both together.

### Tilemap

Load an orthogonal map exported by [Tiled](https://www.mapeditor.org/) as JSON.
Tile custom properties with `solid = true` (boolean) mark collidable tiles.

| Function | Description |
|---|---|
| `map_load(path) -> id` | Loads tileset images relative to the JSON (cached); 0 on failure. |
| `map_draw(id)` | Draw all visible layers (internally sorted, one draw per tilesheet). Inside a render target it follows the target's canvas camera, so `rt_camera(camera_x(), camera_y())` renders the camera's view. |
| `map_draw_scaled(id, scale)` | The whole map at a uniform `scale` about its origin, parallax and layer offsets dropped, image layers skipped — the minimap bake. Draw it inside a target left at `rt_camera(0, 0)`. |
| `map_solid(id, col, row) -> bool` | Solid cell test. |
| `map_oneway(id, col, row) -> bool` | One-way platform cell (solid when landing from above). |
| `map_slope_dir(id, col, row) -> int` | Slope cell: 0 none, 1 rises toward +x, 2 lowers toward +x. |
| `map_ground_y(id, world_x, reach_y) -> float` | Highest walkable surface y in the ±1-tile window around `reach_y` (solid tops + interpolated slopes), or -1. |
| `map_tile(id, col, row) -> gid` | Raw tile gid at a cell (0 = empty); rewrite gameplay with `map_set_tile`. |
| `map_set_tile(id, col, row, gid)` | Overwrite one cell (coin pickups, breakable blocks). |
| `map_cols(id) / map_rows(id) -> n` | Map dimensions in cells. |
| `map_tilew(id) / map_tileh(id) -> n` | Cell size in pixels. |
| `map_layer_count(id) -> n` | Number of parsed layers (tile + image + object, in Tiled order). |
| `map_layer_parallax_x/y(id, idx) -> f` | Layer parallax factors (defaults 1.0). |
| `map_anim_time(id) -> number` | Seconds on the map's tile-animation clock. The engine advances every loaded map once per frame — animated tiles play with no script bookkeeping. |
| `map_anim_count(id, gid) -> n` | Frames of a tile's Tiled `animation` (0 = static or unknown). |
| `map_anim_cycle(id, gid) -> number` | Length of one animation cycle in seconds (0 = static). |
| `map_anim_index(id, gid) -> n` | Which frame the tile is showing right now (-1 = static). |
| `map_anim_gid(id, gid) -> gid` | The gid currently **drawn** for a base gid — `gid` itself when static. Only the picture moves: `map_solid` and friends keep reading the base gid, so an animated tile cannot open a hole in the floor. |
| `map_anim_reset(id)` | Put the animation clock back to zero. |

`col`/`row` are accepted as floats and truncated to int at the native
boundary, so passing `math.floor(x / map_tilew(id))` directly is safe
(FakeLua's `math.floor` returns a float).

#### Slope tiles (kinematic controllers)

Mark a Tiled tile with the custom properties `slope` (string `"up"`/`"down"`,
relative to +x) and optional `slope_rise` (int pixels, default = tile height:
full-height 45° triangle; e.g. `slope_rise = 16` makes a shallow bump).
Slope tiles are **not** solid: `map_solid` returns false for them, so they
neither fill the physics world nor block horizontal movement. Walk on them
with two queries:

- `map_slope_dir` lets the horizontal sweep skip slope cells (never treat a
  slope as a wall).
- `map_ground_y(x, reach_y)` returns the interpolated surface height, taking
  both solid cell tops and slopes; probe the box's back/center/front and snap
  the feet to the highest reachable surface. Step up at most ~8px per frame
  when walking uphill, and snap down while falling onto a downhill surface.

Slope tiles sit in the cell **above** the ground whose surface they meet:
an `up` slope placed on row r rises from the top of row r+1 to the top of
row r; pair it with a `down` tile at the next cell for a pyramid bump. The
platformer demo (`examples/hello/scripts/platformer_demo.lua`) ships a complete, tested
implementation of this controller (`ground_hint`, `move_x`, `move_y`).

##### Building a multi-cell hill

A slope's surface spans `slope_rise` pixels, anchored at
`cell_bottom + rise - tile`. With the default rise (one cell) that is just the
cell bottom, so a ramp's surface stays inside its own cell, and a run of ramps
chains only if each column starts where the previous one ended: step the ramps
**up one row per column** (col 3 on row 12 runs 416 → 384, col 4 on row 11 runs
384 → 352, ...). The walkable surface is then a clean continuous diagonal.
Ramps in the **same row** never chain: they all start at the same height and
repeat one identical incline, whatever `slope_rise` is.

`slope_rise` taller than a cell steepens the ramp and stretches its sprite
(`Tilemap::Draw` draws it over `rise` pixels so art and physics agree), but
chaining scales with it: consecutive columns must step up `rise / tile_height`
rows (two rows per column for `slope_rise = 64`). `map_slope_rise(id, col, row)`
returns the span so a script can check it. For a plain 45° hill the default rise
with one-row-per-column is the simple, correct choice.

**Do not cap the crest with a solid cell.** An `up` ramp's upper end and the
`down` ramp's lower end already meet exactly across a column boundary (col 5
ends at 320, col 6 starts at 320), so no cap is needed. A cap is actively
harmful: the player's box is 28px tall and the ramp only lifts it 1px per px, so
the body still covers the crest's row when the feet are at ramp height, and the
horizontal sweep is blocked by the very cell it is standing on. On a 45° hill
the resulting step is ~10px and a step-up assist can carry it; on a `rise = 64`
hill it is 20px, which a 16px assist cannot, and the player stops dead halfway
up. (A cap *within one cell* — `up` then `down` in the same column — is the
V-notched pyramid and does need a flat top.)

**Never mark a slope cell `solid`, and never mark the fill under one either.**
The query keeps the *lowest* candidate in its window, so a solid cell's top
(`row * tile_height`) both pins `map_ground_y` to flat ground and — because
`box_hits_solid` sees it too — blocks the player's horizontal sweep at the first
column boundary. A hill whose body is packed with solid dirt is unwalkable: the
player walks two steps and stalls. Pack the body with **decorative** dirt (no
`solid` property at all) and let `map_ground_y` carry the player's weight.

Two more things that decide how the hill looks:

- **Pack the body with unpatterned dirt, starting below the ramp's whole span.**
  A ramp only covers its own span, so the cells it passes through need a body,
  and the pack must start `rise / tile_height` rows below the ramp's row — a
  `rise = 64` ramp is drawn over two rows, so packing from one row below
  overdraws its lower half and cuts a horizontal seam across the hill. Do not
  use a brick-patterned fill either: a mortar course directly beneath the lit
  edge draws a square shoulder right beside the diagonal, which is most of what
  makes a hill look like steps.
- **Fill the sprite on the underside of the diagonal.** For `up`, the surface
  runs from the cell's bottom edge at `t=0` to its top edge at `t=1`, so the
  material is the lower-right triangle (larger tile-local y). Filling the sky
  side instead leaves a see-through notch right under the walked surface and
  makes the hill read as floating steps — this, not the geometry, is what
  turned the first hill into a staircase.

`GroundYAt` also only scans the rows within one tile of `reach_y` and rejects
candidates outside `[reach_y - tile, reach_y + tile]`. A single query with
`reach_y` at the feet therefore misses a ramp cell one row up — which is
exactly the cell you are climbing onto. Probe both sides and keep the nearer
answer:

```lua
local function ground_probe(wx, feet)
    local lo = map_ground_y(map_id, wx, feet - TILE)   -- ramp above the feet
    local hi = map_ground_y(map_id, wx, feet + TILE)   -- ground below
    if lo >= 0.0 and hi >= 0.0 then
        if hi < lo then return hi end
        return lo
    end
    if lo >= 0.0 then return lo end
    return hi
end
```

A reach far from the feet (e.g. `feet + 96`) puts the real surface outside the
window and returns -1 for every column, which reads as "no ground" rather than
as a bug. Keep the reach within a tile or two. The snap that consumes this probe
should be gated on the **window only**, not on "is there a slope cell in the
feet's row": a `rise = 64` ramp's cell sits two rows *above* the feet while the
player is still at the bottom of the climb, so a slope-cell check silently
disables the snap and the hill cannot be climbed at all.

`--slope-demo` (`examples/hello/scripts/slope_demo.lua`) is the reference implementation and a
walkthrough: three hills (45°, `rise = 64`, and a long 45°), a HUD that shows
the live `col / feet / slope / rise` readout, and **V** to overlay the surface
the engine reports — red dots sampled straight from `map_ground_y`, which makes
the interpolation visible along each diagonal. `SLOPE_TEST_RIGHT=1` drives it
headless and logs the feet height every 30 frames so a climb can be verified
without a keyboard. The platformer demo
(`examples/hello/scripts/platformer_demo.lua`, `ground_hint`) is the reference controller.

#### Parallax and image layers

Tiled layer properties are honored automatically by `map_draw`:

- Tile layers read `parallaxx`/`parallaxy` (default 1.0) and
  `offsetx`/`offsety`; factors below 1 scroll slower than the camera (far
  background), above 1 faster (foreground).
- Image layers (`type: "imagelayer"`) are drawn interleaved in the layer
  order of the Tiled JSON; `repeatx`/`repeaty` tiles the image across the
  viewport. Missing images drop the layer without breaking the map.

Parallax is a 2D translate effect: it is exact at zoom 1 with no camera
rotation or trauma shake; non-unit zoom scales the effective rate, rotated
cameras rotate parallax layers, and shake does not move them. Keep camera
zoom/rotation at identity for levels that rely on pixel-exact parallax.
Image layers are visual only — cell queries (`map_solid`, `map_ground_y`,
…) skip them.

#### Object layers (data-driven spawns & zones)

Tiled object groups (`type: "objectgroup"`) are parsed as pure data: the
engine never draws or collides with them, so they are the right place for
spawn points, triggers, patrol paths, zone rectangles, and other level
markup. Layers are identified by index (Tiled order) or by name:

| Function | Description |
|---|---|
| `map_find_layer(id, name) -> idx` | First layer with this name, or -1. |
| `map_layer_type(id, idx) -> int` | 0 tile, 1 image, 2 object; -1 if `idx` is out of range. |
| `map_obj_count(id, layer) -> n` | Number of objects in the layer (0 for a non-object layer). |
| `map_obj_id(id, layer, i) -> int` | Tiled object id. |
| `map_obj_name(id, layer, i) -> s` | Object `name` (`""` if unset). |
| `map_obj_class(id, layer, i) -> s` | Object `class`/`type` (`""` if unset). |
| `map_obj_x/y(id, layer, i) -> f` | Position in **world pixels** (Tiled's top-left convention for rects/ellipses; points are the point position). |
| `map_obj_w/h(id, layer, i) -> f` | Size in pixels (0 for a point). |
| `map_obj_rotation(id, layer, i) -> f` | Rotation in degrees, clockwise (Tiled convention). |
| `map_obj_visible(id, layer, i) -> bool` | Object visibility flag. |
| `map_obj_shape(id, layer, i) -> int` | 0 rectangle, 1 point, 2 ellipse, 3 polyline, 4 polygon. |
| `map_obj_point_count(id, layer, i) -> n` | Vertices of a polyline/polygon (0 for other shapes). |
| `map_obj_point_x/y(id, layer, i, p) -> f` | Vertex `p` in **world pixels** (object origin already applied). |
| `map_obj_has_prop(id, layer, i, name) -> bool` | Whether the object has a custom property. |
| `map_obj_prop_bool(id, layer, i, name) -> bool` | Bool property (false if missing or not a bool). |
| `map_obj_prop_num(id, layer, i, name) -> f` | Int/float property (0.0 if missing/non-numeric). |
| `map_obj_prop_str(id, layer, i, name) -> s` | String property; `file`/`color` properties are returned as strings (`""` if missing). |

A typical spawn read at level boot — the windmill demo reads its `"spawns"`
layer exactly like this and parks the results in the entity store so level
resets never rescan the map:

```lua
local layer = map_find_layer(map_id, "spawns")
if layer >= 0 then
    for i = 0, map_obj_count(map_id, layer) - 1 do
        local nm = map_obj_name(map_id, layer, i)
        local x = map_obj_x(map_id, layer, i)
        local y = map_obj_y(map_id, layer, i)
        if nm == "beetle" then
            spawn_enemy(E_BEETLE, x, y, -52.0, 0.0)
        elseif nm == "player_start" then
            player_start_x, player_start_y = x, y
        end
    end
end
```

Notes:

- Polyline/polygon vertices are already converted to absolute world
  coordinates; add no further offset. A closed polygon does not repeat its
  first vertex.
- Object groups are skipped by every cell query and by `map_draw`, exactly
  like image layers are skipped by physics.
- Tiled writes object positions from the top/left except for polygons/points;
  the parser normalizes everything to the same top-left origin used by the
  engine.

### Grid path finding (A*)

`map_find_path` runs A* over the map's solidity grid. World endpoints snap to
cells; either endpoint being solid or out of bounds fails. 8-way movement
never cuts a solid corner. The result is string-pulled (redundant waypoints
dropped) and buffered on the map — read it right after the call.

| Function | Description |
|---|---|
| `map_find_path(id, sx, sy, gx, gy, diagonal) -> bool` | Search; false when unreachable or an endpoint is blocked. `diagonal = false` keeps every grid step (tile-stepping movement), `true` pulls straight runs into single segments. |
| `map_path_count(id) -> n` | Waypoints of the last successful search (0 after a failure). |
| `map_path_x(id, i) -> x` / `map_path_y(id, i) -> y` | Waypoint `i` in world coordinates (cell centres). |
| `map_clear_path(id)` | Drop the buffered path. |

```lua
-- chaser AI: re-path to the player twice a second, walk the waypoints
if map_find_path(map_id, cx, cy, px, py, true) then
    local n = map_path_count(map_id)
    local i = 1
    while i < n do
        -- move toward (map_path_x(map_id, i), map_path_y(map_id, i)) ...
        i = i + 1
    end
end
```

### Flow fields (many-unit steering)

When dozens of units chase the same goal, one A* per unit is wasteful. A
**flow field** is a single Dijkstra rooted at the goal cell: afterwards every
reachable cell knows its cost-to-go, and each unit just follows the local
steepest descent — the same legality rules as `map_find_path` (solidity grid,
no corner cutting on diagonals). Build once per goal move, steer every unit
per frame.

| Function | Description |
|---|---|
| `map_flow_build(id, gx, gy, diagonal) -> bool` | Build the field toward a world goal; false when the goal cell is blocked/off-map (any previous field is dropped). `diagonal` picks 8-way/4-way like `map_find_path`. |
| `map_flow_has(id) -> bool` | A field is currently built. `map_flow_clear(id)` drops it; `map_set_tile` also invalidates it. |
| `map_flow_cost(id, x, y) -> n` | Integrated cost-to-go in cell units (diagonal step = √2) at a world position; -1 off-map, inside a wall, or unreachable from the goal. |
| `map_flow_dir(id, x, y) -> bool` | Unit direction toward the lowest-cost legal neighbour (steepest descent). False off-map/unreachable or already inside the goal cell. Buffers the vector for the readers below. |
| `map_flow_dir_x(id)` / `map_flow_dir_y(id)` | Components of the last `map_flow_dir` result (0 after a failure). |

```lua
-- RTS wave: one field per objective, every unit steers by descent
if not flow_ready and map_flow_build(nav, tx, ty, true) then
    flow_ready = true
end
if flow_ready then
    for _, u in ipairs(units) do
        if map_flow_dir(nav, u.x, u.y) then
            u.x = u.x + map_flow_dir_x(nav) * u.speed * dt
            u.y = u.y + map_flow_dir_y(nav) * u.speed * dt
        end
    end
end
```

### Save storage

Persistent number/string key/value slots, written as JSON under the engine
save directory (default `AppPaths::SavesDir()` — the per-user platform
directory — configurable via `EngineConfig.save_dir`; `storage_dir()` reports
the resolved value). Slot names are restricted to `[A-Za-z0-9_-]{1,32}` —
saves cannot escape the save directory, and illegal names return false.

| Function | Description |
|---|---|
| `storage_load(slot) -> bool` | Replace memory with `<save_dir>/<slot>.json`; a missing file loads as an empty store. |
| `storage_save(slot) -> bool` | Atomically write memory to the slot file. |
| `storage_set_num(key, v)` / `storage_set_str(key, s)` | Write a value (overwrites type). |
| `storage_get_num(key, default) -> n` | Read; missing/wrong-type keys return `default`. |
| `storage_get_str(key, default) -> s` | Same for strings. |
| `storage_has(key) -> bool`, `storage_delete(key)`, `storage_reset()` | Presence, erase key, clear memory. |

Typical use: call `storage_load("slot1")` once at first frame, read settings
throughout play, and `storage_save("slot1")` on level/score changes.

#### Binary save containers (v2)

Key/value JSON slots are great for settings; full game saves usually want an
opaque payload plus metadata. Blob slots write
`F2SV | container version | game version | header length | header | CRC32 | payload`
to `<dir>/<slot>.sav` (tmp file + rename) and verify the magic and CRC on
load. A legacy file without the `F2SV` magic still loads, as game version 0.

| Function | Description |
|---|---|
| `storage_blob_write(slot, dir, payload, header, game_version) -> bool` | Write a container. `header` is free-form UTF-8 (conventionally `key=value;...`: slot name, timestamp, map id); `game_version` is your save-schema number. |
| `storage_blob_read(slot, dir) -> payload` | Verified payload; "" when the file is missing or corrupted. |
| `storage_blob_version(slot, dir) -> n` | Game version recorded in the container (0 for legacy). |
| `storage_blob_header(slot, dir) -> s` | Header text ("" when missing). |
| `storage_blob_size(slot, dir) -> n` | Payload byte count. |
| `storage_blob_backup_used(slot, dir) -> bool` | True when the last load fell back to `<slot>.sav.bak` (corrupt/missing primary). |
| `storage_slot_count(dir) -> n` | Number of slots (both `.json` and `.sav`), sorted and de-duplicated. |
| `storage_slot_name(dir, index) -> s` | Slot name at a sorted index ("" when out of range). |
| `storage_slot_delete(slot, dir) -> bool` | Delete both container files (and the `.bak`) of a slot; true when nothing remains. |
| `storage_slot_rename(from, to, dir) -> bool` | Rename both files; false when `to` already exists or a rename fails. |

Every save keeps the previous container as `<slot>.sav.bak`; a corrupt or
missing primary loads the backup and reports `storage_blob_backup_used`.
`storage_dir()` returns the engine's default save directory (see below).

```lua
local dir = paths_saves_dir()
storage_blob_write("slot1", dir, payload, "map=forest;turn=42", 7)
local data = storage_blob_read("slot1", dir)          -- CRC-checked
local ver  = storage_blob_version("slot1", dir)        -- 7
```

### Localization (i18n)

Language packs are TSV files with the **source English text as the key**, one
file per language, named `<code>.tsv` (`zh.tsv`, `en.tsv`, `ja.tsv`, ...). A
`# name: 中文` first line sets the display name. Keys are looked up verbatim,
so code stays readable: `i18n_t("Save")`. Unknown keys return the key itself,
which makes partial packs safe. `zh`/`ja`/`ko` codes are reported as CJK by
`i18n_is_cjk()`, so a UI can pick a CJK font and per-character wrapping.

| Function | Description |
|---|---|
| `i18n_load(dir, default_code) -> bool` | Load every `*.tsv` in `dir`; `default_code` becomes active (falls back to the first pack). |
| `i18n_add_file(path, code) -> n` | Merge/adjust one pack (mods, DLC, hot-reload); returns its entry count. |
| `i18n_set_language(code) -> bool` | Switch at runtime; the next frame draws the new language. |
| `i18n_language() -> code` | Active language code. |
| `i18n_t(text) -> s` | Translate `text` through the active pack. |
| `i18n_t_seg(text) -> s` | `i18n_t` plus segmented fallback: on an exact miss, CJK source text is scanned codepoint by codepoint and dictionary entries are longest-matched piecewise (full-width punctuation maps west, spaces appear at script boundaries). Pack entries containing `%` or `\n`, identity translations and keys over 120 bytes stay whole-string only. Returns the input unchanged for CJK packs, non-CJK input, or when nothing matches. Results are memoized per language. |
| `i18n_has(text) -> bool` | Whether the active pack defines `text`. |
| `i18n_is_cjk([code]) -> bool` | Whether the given (or active) language is CJK. |
| `i18n_language_count() -> n`, `i18n_language_code(i) -> s`, `i18n_language_name(i) -> s` | Enumerate packs (sorted by code) for a language picker. |
| `i18n_entry_count() -> n` | Entries in the active pack. |
| `i18n_missing_count() -> n`, `i18n_missing_key(i) -> s` | Source strings the active pack does not define (deduplicated, capped at 512) — a release-build "untranslated" report. |
| `i18n_clear_missing()`, `i18n_set_track_missing(on)` | Reset the report / disable recording. |
| `i18n_set_format_guard(on)`, `i18n_format_guard() -> bool` | Toggle/query printf format-string validation (on by default). A translation whose ordered conversion sequence differs from its source key is dropped at load time, so a `%s`/`%d` mismatch falls back to the source string instead of crashing at the call site. Turn it off for packs that use `{0}` / `$name` placeholders. |
| `i18n_format_signature(text) -> s` | Ordered conversion sequence of a format string: `"Save %s, %d left"` → `"sd"`. Flags, width, precision, length modifiers and positional arguments (`%1$s`) are skipped; `%%` and a stray percent followed by ordinary text (`15% done`) contribute nothing. Use it to lint packs offline. |
| `i18n_rejected_count() -> n`, `i18n_rejected_key(i) -> s`, `i18n_clear_rejected()` | Entries the guard dropped since the last full `i18n_load` (the key list is capped at 512) — a release-build "bad translation" report. |

TSV values support `\n`, `\t` and `\\` escapes, and a UTF-8 BOM on the first
line is ignored (editors on Windows write one). `i18n_load` replaces the
current pack set (an empty/missing directory returns false and falls back to
the keys themselves); use `i18n_add_file` to merge extra packs afterwards.
The engine loads `<resource root>/assets/lang` automatically at startup when
that directory exists (or `EngineConfig.localization_dir`, activating
`EngineConfig.language`), so most games need no explicit `i18n_load`.

Format strings are guarded at load time: a translation that changes the
ordered `printf` conversions (`"Sold %d"` → `"Sold %s"`) is dropped, leaving
the key to render verbatim. That is the safe failure mode — the mismatch
would otherwise be undefined behaviour in the caller's `snprintf`. Only the
ordered sequence is compared, so reordering words, changing width/precision
(`%.2f` → `%.1f`) or translating argument text is fine.

### App paths & user data

All paths are UTF-8 strings and work on macOS, Windows and Linux. The
resource root is auto-detected: `FAKE2D_ROOT` env override → current directory
when it contains `assets/` → the executable's directory (a packaged macOS
`.app` looks in `Contents/Resources`). The user directory defaults to
`%APPDATA%/Fake2D` (Windows), `~/Library/Application Support/Fake2D` (macOS)
or `$XDG_DATA_HOME/fake2d` (Linux), with `FAKE2D_USER_DIR` as an override;
files are created on demand.

| Function | Description |
|---|---|
| `paths_resource_root() -> dir` | Detected (or overridden) asset root. |
| `paths_resolve(relative) -> path` | Join a relative asset path onto the resource root. |
| `paths_user_dir() -> dir` | Per-user data directory. |
| `paths_saves_dir()`, `paths_logs_dir()`, `paths_config_path()`, `paths_mods_dir()` | Conventional sub-paths under the user directory (`saves/`, `logs/`, `settings.json`, `mods/`). |
| `paths_set_resource_root(dir)`, `paths_set_user_dir(dir)` | Override detection (portable installs, tests, mods); the user dir is created. |
| `paths_ensure_dir(dir) -> bool` | Create a directory tree. |

`EngineConfig.save_dir` defaults to `AppPaths::SavesDir()` — the per-user
platform directory — so `storage_load/save` (which use the engine's default)
already write where the platform expects; set an explicit path for portable
builds. `storage_dir()` exposes the resolved value to scripts.

### Steamworks adapter

The engine ships a stub backend that compiles with zero dependencies:
`steam_available()` returns false, `steam_init()` returns false and
`steam_language()` returns `"english"`, so game code can call these
unconditionally. Configure with `-DFAKE2D_WITH_STEAM=ON
-DFAKE2D_STEAM_SDK=<path-to-sdk>` to link the real SDK; then achievements,
Rich Presence and the Steam language come from Steam.

| Function | Description |
|---|---|
| `steam_init(app_id) -> bool` | Start Steam (restart required by the SDK when not running is reported as false). |
| `steam_available() -> bool` | True when the SDK backend initialized. |
| `steam_shutdown()`, `steam_tick()` | Shut down / pump callbacks once per frame. |
| `steam_unlock(id)`, `steam_rich(key, value)` | Achievement / Rich Presence; no-ops in the stub. |
| `steam_language() -> code` | Steam UI language (e.g. `schinese`); map it onto an i18n pack. |
| `steam_backend() -> s` | `"steamworks"` when the SDK backend is compiled in, `"stub"` otherwise. |
| `steam_restart_if_necessary(app_id) -> bool` | Standard startup guard: true means Steam relaunched the process and the game must exit immediately. |
| `steam_cloud_enabled()`, `steam_set_cloud(on)` | Cloud-save flag owned by game settings. |

### Achievements

`ach_*` keeps a local mirror (`AppPaths::UserDir()/achievements.txt` by
default) so unlocks work offline and without the SDK; `ach_sync()` pushes the
whole set to Steam the next time it is available. Unlocks are idempotent and
forwarded automatically when Steam is present.

| Function | Description |
|---|---|
| `ach_unlock(id) -> bool` | Record an unlock; true only the first time. |
| `ach_unlocked(id) -> bool` | Local state (loads the mirror on first use). |
| `ach_count() -> n`, `ach_id(i) -> s` | Unlocked ids, sorted. |
| `ach_sync()` | Push every local unlock to Steam (no-op in the stub). |
| `ach_path() -> s`, `ach_set_path(path)` | Mirror location. |
| `ach_clear()` | Forget everything (rewrites the mirror empty). |

### Mods

A mod is a directory with a `mod.json` manifest
(`{"name": ..., "version": ..., "enabled": true, "load_order": 10}`). The
manager discovers, orders (stable by `load_order`), enables/disables and
resolves files (later load order wins, then the base directory), and merges
each active mod's `lang/*.tsv` into the I18n table. Game-specific data formats
stay in the game.

| Function | Description |
|---|---|
| `mods_scan(dir) -> n`, `mods_scan_more(dir) -> n` | Replace / append the scanned list (one root per call). |
| `mods_count() -> n`, `mods_name(i)`, `mods_version(i)`, `mods_path(i)`, `mods_order(i)`, `mods_enabled(i)` | Manifest listing in load order. |
| `mods_active_count() -> n`, `mods_active_name(i)` | Enabled mods only. |
| `mods_set_enabled(name, on) -> bool` | Toggle one mod. |
| `mods_base_dir(dir)`, `mods_resolve(relative) -> path` | Final fallback directory and mod-aware file lookup. |
| `mods_load_lang() -> n` | Merge active mod languages (returns parsed entries). |
| `mods_report() -> s` | One line per mod for logs / a mod screen. |

### Logging & crash reports

The host opts in (`log::Init` with `AppPaths::LogsDir()`); messages mirror to
stderr and rotate `game.log` → `game.prev.log`. Fatal signals/unhandled
exceptions then write `crash-<timestamp>.txt` with a native backtrace.

| Function | Description |
|---|---|
| `log_info(text)`, `log_warn(text)`, `log_error(text)` | Append a timestamped line. |
| `log_active() -> bool`, `log_path() -> s` | Whether a file log is open, and its path. |

### Entity store

A C++-owned fixed-slot database that survives FakeLua's per-frame arena
reset: it is the recommended storage for dynamic game objects (enemies,
pickups, moving platforms) — 512 slots, each with an integer tag, 16 number
slots and 4 string slots. Ids are 64-bit packed (slot + generation); 0 is
invalid, and destroyed generations report inactive.

| Function | Description |
|---|---|
| `ent_create(tag) -> id` | Allocate (returns 0 when full). |
| `ent_destroy(id)`, `ent_clear()` | Free one / all (generation bumped). |
| `ent_active(id) -> bool` | False for stale/destroyed handles. |
| `ent_tag(id) -> t`, `ent_set_tag(id, t)` | Integer group label. |
| `ent_num(id, slot) -> n`, `ent_set_num(id, slot, v)` | 16 double fields (0..15); out of range reads 0. Values come back as floats — wrap a stored body/joint handle in `to_int(...)` before handing it to `phys_destroy` / `phys_joint_destroy`, which need an integer type. |
| `to_int(v) -> n` | Round a float to an integer type (the cast entity readers and `math.floor` results need for handle APIs). |
| `ent_str(id, slot) -> s`, `ent_set_str(id, slot, s)` | 4 string fields (0..3); out of range reads `""`. |
| `ent_count([tag]) -> n` | Active entities, optionally filtered by tag; pass -1 for all. |
| `ent_at(index[, tag]) -> id` | Stable slot-order enumeration (0-based); pass tag -1 for all. |
| `ent_snapshot() -> s` | Serialise every active entity (slot, tag, 16 numbers, 4 strings) as one text blob; doubles round-trip exactly and strings escape tabs/newlines. |
| `ent_restore(data) -> bool` | Replace the store from a snapshot; malformed data returns false and leaves it empty. Handles from before the restore go stale. |
| `ent_save(slot, dir) -> bool`, `ent_load(slot, dir) -> bool` | Same snapshot through the v2 save container (`F2SV`, CRC-checked). |

Pattern: on the first frame `ent_create` your level population once; every
frame enumerate with `ent_count`/`ent_at` (allocation-free), run AI/phys on
the numeric fields, and draw per entity. Do **not** cache derived tables
across frames — cache the ids (numbers) only.

### Custom shaders

Per-draw GLSL shaders for tint/effect work. Eight slots; 0 means the default
shader. A custom shader must match the built-in vertex contract: vertex
attributes `a_pos` (vec2, loc 0), `a_uv` (vec2, loc 1), `a_color` (vec4,
loc 2); uniforms `u_view_projection` (mat4) and `u_texture` (sampler2D,
bound to unit 0 automatically). Declare your own uniforms on top.

| Function | Description |
|---|---|
| `shader_load(vert_path, frag_path) -> id` | Compile from files; returns 0 on failure (error printed to stderr). |
| `shader_destroy(id)` | Free the slot. |
| `shader_set_float(id, name, v)`, `shader_set_int(...)`, `shader_set_vec2(id, name, x, y)`, `shader_set_vec4(id, name, r, g, b, a)` | Set uniforms; unknown names are silently ignored. |
| `draw_use_shader(id)` | Route subsequent draws through the shader; pass 0 to restore the default. |

`draw_use_shader` flushes the current batch immediately, so scope it tightly
around the objects that need the effect and avoid calling it per sprite.
Switching restarts the batch, which resets blend/layer/z draw state — set
`draw_set_blend` again afterwards if needed. The override never carries
across frames (each frame starts on the default shader). For whole-screen
effects, render into a target and present it with `rt_present(id, shader)`
instead of routing every sprite through the override.

A worked example lives in `assets/flag_shimmer.{vert,frag}` and is used by
`examples/hello/scripts/windmill.lua` to make the goal pole shimmer: the fragment stage computes
a wrapped distance to a band that travels along the quad diagonal, driven by
`u_time` / `u_speed` / `u_width`, and re-tintable per level via `u_tint`.

```lua
local fx = shader_load("assets/flag_shimmer.vert", "assets/flag_shimmer.frag")
shader_set_float(fx, "u_speed", 0.35)
shader_set_float(fx, "u_width", 0.14)
shader_set_vec4(fx, "u_tint", 1.0, 0.96, 0.78, 1.0)

function update(dt)
    shader_set_float(fx, "u_time", time_frame())
    draw_use_shader(fx)
    draw_quad(px, py, 6.0, 288.0, 1.0, 1.0, 1.0, 0.55)
    draw_use_shader(0)   -- back to the default program
end
```

### UI

**Breaking change in 1.47.0 (Phases 54–56): one cursor/box API.**
The old `ui_label` / `ui_label_fit` entry points are removed: use `ui_text`
with `wrap` / `shrink` respectively. The old `ui_scroll` estimated-height
interface is removed: use `ui_scroll_begin` / `ui_scroll_end`. All widgets
have lost their `anchor, ox, oy, w` arguments: position a root `ui_push`,
then let its cursor and rows/columns place its children. There are no
compatibility shims or retained-mode widget trees. Low-level rendering
primitives (`draw_text_ex`, `draw_text_fit`, etc.) remain rendering APIs,
not a parallel UI layout system.

Coordinates and dimensions are logical points. A root push is absolute;
a nested push's x/y is relative to the parent's **current cursor**. Padding
shrinks its content rectangle. Pop reserves `y + h` in the parent (h<=0 is content-sized in 1.48). Text and
widgets consume height; Panel and Window decorate the current content box
without advancing. Values/selections/open state remain in the caller.
An unmatched end or a widget outside a box is a no-op. Balance all scopes
in the frame; NewFrame clears layout scopes, rectangles and pending draws.

**1.49 interaction migration:** the recommended explicit `ui_begin` / `ui_end`
contract and post-End result queries are documented below. Widget return-value
descriptions in the table describe legacy unscoped calls; declaration-time returns
are false/unchanged. New demos use the current-frame contract, with no script replay.

| Function | Description |
|---|---|
| `ui_push(x, y, w, h, pad=0)` / `ui_pop()` | Local origin, content width/height and intersecting clip stack. A disjoint intersection draws nothing. |
| `ui_text(text, scale=0 (theme .6), overflow="wrap", align=0, r=1, g=1, b=1, a=1, min_scale=0.35) -> height` | Measure, draw, register a rectangle and advance the cursor. Align 0/1/2 is left/center/right **inside the box**. |
| `ui_avail_w() -> width` | Current content width (0 outside a box). |
| `ui_last_rect(field) -> number` | Read `"x"`, `"y"`, `"w"`, `"h"` of the last text/widget in layout coordinates. Single-field access matches FakeLua native return conventions; C++ returns a Rect. |
| `ui_row(gap=0, col1, col2, ...)` | Optional same-frame template: positive=fixed pixels, negative=flex weight, zero=zero width. Space after fixed slots and gaps is split by weights. Oversubscribed slots clamp to remaining width. |
| `ui_col(fixed_w=0)` / `ui_col_end()` | Enter next template slot; without a template, pack fixed-width columns left-to-right (0 consumes the remainder). No previous-frame width cache or ambiguous `ui_col_flex`. |
| `ui_row_end()` | Advance parent by maximum measured column height, including wrapped cells. |
| `ui_scroll_begin(key, view_h)` / `ui_scroll_end() -> content_h` | Always measure cursor height; reserve viewport height in parent. Content has viewport width minus a 12-point scrollbar gutter. All UI draws are deferred until the outermost scroll closes, so first-frame offsets and shortened lists clamp using this frame's height. |
| `ui_scroll_content_h(key)` / `ui_scroll_offset(key)` | Read measured height / clamped persistent offset. Wheel step is 40 points; thumb can be dragged. |
| `ui_layout_token(name)` / `ui_set_layout_token(name, value) -> bool` | `panel_width`=600, `sidebar_inset`=410 (typical screen width minus inset), `menu_icon_spacing_cap`=64. Overrides persist; unknown names, negative or non-finite values are rejected (unknown reads return 0). |
| `ui_set_audit(enabled)` / `ui_overflow_count()` | Enable `[UI_OVERFLOW]` logs / read overflow count. Text, widgets and pushed boxes use the same per-frame ledger (C++ AuditRects()). A pushed box is audited against its parent/screen; hidden scroll content is not overflow. |
| `ui_panel(r,g,b,a)` | Decorate current box; does not consume cursor height. |
| `ui_button(key,h,text,scale=0 (theme .6)) -> bool` | Current width; advances h; returns click-release. Label shrinks to minimum 0.35 then ellipsizes, with pixel clipping even for tiny controls. |
| `ui_slider(key,h,value,min,max) -> number` | Caller-owned value, clamped; drag thumb or click track. |
| `ui_checkbox(key,size,checked,label="",scale=0 (theme .6)) -> bool` | Consume max(size,line height), clipped/ellipsized caption; returns click-release. |
| `ui_radio(key,size,selected,label="",scale=0 (theme .6)) -> bool` | Same layout as checkbox; caller owns group selection. |
| `ui_text_input(key,h,max_chars=24) -> bool` | UTF-8 field; 0 means unlimited codepoints; returns text change. |
| `ui_text_get(key)` / `ui_text_set(key,text)` / `ui_text_focused()` | Field content / focus access. |
| `ui_bar(h,value,r,g,b,a)` | Current-width progress bar; value clamped to 0..1; advances h. |
| `ui_combo(key,h,label,open,scale=0 (theme .6)) -> bool` | Header; caller owns open state; release outside also toggles an opened gesture. |
| `ui_combo_item(key,h,label,selected,scale=0 (theme .6)) -> bool` | One popup row; caller owns selection. |
| `ui_window(key,title,scale=0 (theme .6)) -> bool` | Decorate current box; true while dragging title, not on initial grab. Caller updates root push position from mouse delta. |
| `ui_tab(key,h,label,active,scale=0 (theme .6)) -> bool` | Click-release; caller owns active index. Unlike the old API, no pixels extend below the declared box. |
| `ui_tree(key,h,label,open,scale=0 (theme .6)) -> bool` | Disclosure row; caller toggles open and conditionally draws children. |
| `ui_tip(text)` / `ui_tip_draw()` | Attach hover tooltip to LastRect; draw it last. |
| `ui_set_tip_delay(seconds)` / `ui_hovered(key)` | Hover delay (default .3 s) / widget hover state. |
| `ui_set_origin(x,y)` | World-HUD input origin; defaults to 0. Translation-only world HUDs use the same coordinate space as their renderer camera (zoom 1, rotation 0). |

Overflow policies:
- **wrap** (body default): the existing Font::DrawTextEx / MeasureTextEx
  CJK-per-character, Latin-at-space algorithm; height advances by measurement.
  In 1.48, Latin words wider than the whole column hard-break at UTF-8 glyph
  boundaries in both DrawTextEx and MeasureTextEx. Glyph bearings and oversized
  individual glyphs are always scissored.
- **ellipsis** (recommended for headers/table cells): UTF-8-safe prefix + `…`
  fits the width; if even `…` cannot fit, draw nothing.
- **shrink**: reduce scale no lower than min_scale (clamped to 0..scale), then
  ellipsize. Never draw an overlong centered sentence at the scale floor.
- **clip**: accept crop, but register the natural rectangle so genuine overflow
  remains auditable. Properly fitted text must not warn. All modes clip pixels.

All UI content inside a scroll must use this API: direct renderer draws are
not cursor-measured or deferred. Do not mix `draw_set_clip` with active UI
scopes; the UI owns and restores its own intersection stack. No culling or
virtualization is performed by ordinary Scroll; every submitted element contributes
to height. Use fixed-row or 1.49 variable-row List APIs below for virtualization.

```lua
function update(dt)
    ui_begin()
    local w = math.min(ui_layout_token("panel_width"), camera_viewport_w() - 40)
    ui_root_begin(20, 20, w, 460, 12, true)
        ui_panel(0.10, 0.12, 0.18, 1)
        ui_next_height("grow")
        ui_vstack(8, 0, "stretch")
            ui_text("能吏抚恤百姓，长句自动换行并推动下一行。")
            ui_table_begin("goods_tbl", 8, 4, 120, "grow", "grow")
                ui_table_row("center")
                    ui_cell() ui_text("江南长名称货物") ui_cell_end()
                    ui_cell() ui_text("现价(时价偏离)", 0.6, "ellipsis") ui_cell_end()
                    ui_cell() ui_text("产出涌入", 0.6, "ellipsis") ui_cell_end()
                ui_table_row_end()
            ui_table_end()
            ui_scroll("list", 240)
                local i = 0 + 0
                while i < 24 do
                    ui_text("row " .. string.format("%d", i + 1))
                    i = i + 1
                end
            ui_scroll_end()
        ui_vstack_end()
    ui_root_end()
    ui_end()
    return 0
end
```

`--ui-demo` is the migration template (long CJK, flex columns, caller-owned
controls, auto-height scroll and shared tokens); `--ui2-demo` / `--ui3-demo`
exercise bars/radios/combos and draggable windows/tabs/trees using box scopes.
`EngineContracts.ui` includes pixel containment, empty/nested intersections, UTF-8 fit,
rectangle audit, same-frame columns, auto scroll growth/shrink and input tests.

#### 1.48 game-UI primitives (Phases 57–62)

The 1.47 box API is retained. `ui_push(..., h<=0)` now means **content height**,
not an empty box: children are measured, `ui_pop` resolves height (including
padding), clips deferred paint to it, and advances the parent. It can grow **and
shrink in the same frame**; `ui_last_rect` after this pop is the resolved outer
box. Auto boxes, rows and scrolls share a deferred paint queue: an enclosing
measurement scope must close before painting. Panel backgrounds follow the
resolved height, not an old cached estimate. Direct renderer/sprite/text calls
are still not measured, scaled or deferred by the UI.

All functions below also have C++ methods on `UISystem` (see `ui.h` for exact
C++ types/defaults). Lua returns one value; rectangles/colors use field getters.

| Lua API | Contract / C++ method |
|---|---|
| `ui_constrain(min_w,max_w,min_h=0,max_h=1e9)` | Constraints for **next** Push or Col, then reset. Actual slot width and packing both respect limits, capped to remaining width. Max height clips/audits oversized content. `Constrain(...)`. |
| `ui_row_align(align)` | After Row, before Col: 0 top / 1 center / 2 bottom. Paint waits until max cell height is known. `RowAlign(int)`. |
| `ui_flow_begin(gap=-1,line_gap=-1)` / `ui_flow_item(width)` / `ui_flow_item_end()` / `ui_flow_end()` | Content-height items pack left-to-right, wrap on insufficient space, advance by tallest line + line gap. -1 uses theme spacing. `FlowBegin/FlowItem/FlowItemEnd/FlowEnd`. |
| `ui_grid_begin(columns,gap=-1,col1=-1,col2=-1,...)` / `ui_grid_cell()` / `ui_grid_cell_end()` / `ui_grid_end()` | Implicit rows in N columns, optional fixed/flex widths with Row conventions, measured row heights. Practical game grid, **not CSS Grid**. `GridBegin(int,float,vector<float>)/GridCell/GridCellEnd/GridEnd`. |
| `ui_splitter(key,h,initial,minimum=24) -> offset` | Reserve two-pane area, draw/drag divider, persist offset by key. Caller places panes relative to the returned split (see features demo). Keyboard/pad adjustment when focused. `Splitter(...)`. |
| `ui_scale(ref_w,ref_h,mode="contain") -> bool` / `ui_scale_get()` | Set reference scaler before root pushes; saved configuration recomputes on NewFrame/viewport resize. Modes `width`, `height`, `contain`, `expand`. Nonpositive reference disables. Unknown mode/invalid numbers rejected. `SetScale/Scale`. |
| `ui_remember(id)` / `ui_rect(id,field)` | Name LastRect **this frame**, query x/y/w/h; unknown = zero rect. `Remember/NamedRect`. |
| `ui_push_related(target,edge,offset,w,h,pad=0,right_inset=-1) -> bool` | Enter overlay box relative to named target, or `""` = parent content edges. `left/right/top/bottom/center_x/center_y`; offset on that axis. Optional right inset stretches width to parent's right edge. Balance Pop only if true. Does not reserve flow height. Missing/later targets are rejected: **declare targets first**, never stale one-frame registry data. `PushRelated(...)`. |
| `ui_theme_metric(name)` / `ui_set_theme_metric(name,value) -> bool` | Persistent `padding=8`, `spacing=8`, `font_scale=.6`, `min_font_scale=.35`, `border=2`. Use metrics explicitly when composing custom containers; negative flow/grid gaps use spacing. `ThemeMetric/SetThemeMetric`. |
| `ui_theme_color(name,component)` / `ui_set_theme_color(name,r,g,b,a) -> bool` | Persistent panel/button/hover/pressed/text/accent/border/field/track/check palette. Components r/g/b/a. Default matches 1.47. Unknown names rejected, metric values must be finite/nonnegative, colors finite. `ThemeColor/SetThemeColor`. |
| `ui_panel()` | Themed panel; explicit RGBA still overrides fill. `ThemedPanel()` or `Panel(color,border)`. |
| `ui_panel_slice(texture,sx,sy,sw,sh,corner_x,corner_y)` | Set theme nine-slice, 0 clears it. Calls Renderer::DrawNineSlice; scaled corners and intersecting clip. Solid default. `SetPanelSlice(const Texture2D*,Rect,float,float)`. |
| `ui_image(texture,sx,sy,sw,sh,h,r=1,g=1,b=1,a=1)` | Current-width image, advances height; clipped/deferred/scaled like controls. `Image(const Texture2D*,Rect,float,Color)`. |
| `ui_image_button(key,texture,sx,sy,sw,sh,h,label="") -> bool` | Leading square icon plus normal button label/interaction. `ImageButton(...)`. |
| `ui_rich_icon(name,texture,sx,sy,sw,sh)` / `ui_rich_text(markup,scale=0) -> link_id` | Register inline image; parse color/bold/image/link subset; empty result unless link activated. `SetRichIcon/RichText`. |
| `ui_text_area(key,h,max_chars=4096) -> changed` | Wrapped multiline editable input; Enter inserts newline. `TextArea(...)`; single-line `TextInput` remains, Enter unfocuses. Same TextValue/SetTextValue storage. |
| `ui_disabled_begin(disabled=true)` / `ui_disabled_end()` | Nested logical-OR scopes: disabled ancestors cannot be re-enabled by children. Ignore hover/press/drag/focus/text/navigation; dim interactive widget/image paint. `DisabledBegin/DisabledEnd`. |
| `ui_modal_open(key)` / `ui_modal_close()` | Activate input block; one active modal. In an explicit frame, may be declared after underlying controls but before End. `OpenModal/CloseModal`. |
| `ui_modal_begin(key,w,h) -> bool` / `ui_modal_end()` | Conditional body, centered reference-space dialog, full-screen dimming, fresh overlay clip. Escape / pad B cancels. Close explicit or button. Draw after base UI. `ModalBegin/ModalEnd`. |
| `ui_popup_open(key,x,y)` / `ui_popup_close()` | One active popup; blocks underlying input while open. Coordinates in reference points. `OpenPopup/ClosePopup`. |
| `ui_context_menu(key) -> open` | Open on right press over visible LastRect. `ContextMenu(key)`. |
| `ui_popup(key,w,item_h,item1,item2,...) -> index` | Draw menu last (inside modal scope if modal owns it), choose 0-based index or -1; up/down/Tab/pad, Enter/A; outside press/Escape/B dismiss. `Popup(key,vector<string>,w=180,item_h=28)`. |
| `ui_focus() -> key` | Focus ring for buttons, slider, checkbox, radio, combo/items, tabs, trees, inputs, image buttons, splitter and button-backed list rows. `FocusedWidget()`. |
| `ui_list_begin(key,view_h,item_count,item_h) -> first` / `ui_list_count() -> visible_count` / `ui_list_end()` | Fixed-height virtualization: request only `[first,first+count)` (0-based); extent = count * item_h; resolve wheel/drag before returning slice. Caller's rows must consume exactly item_h. C++ returns `ListRange{first,count}` from ListBegin. Nested clip intersects, known extent clamps immediately on item-count shrink. |
| `ui_set_scroll_offset(key,offset)` | Programmatic scroll position, clamped at next measured scroll/list. `SetScrollOffset`. |
| `ui_tween(key,target,seconds,dt,easing="linear") -> value` | Persistent float; first call initializes at target; retarget from current value, advance using **explicit dt**. All engine `ease` names plus `smooth`/`in`/`out`. Use for color channels/offset/alpha as floats. `Tween(...)`. |
| `ui_set_page(controller,index)` / `ui_page(controller)` | Persistent integer page/index, default 0. `SetPage/Page`. |
| `ui_page_begin(controller,index) -> active` / `ui_page_end()` | **Caller must conditionally skip inactive body**, as with Tree/Combo/Modal. No layout/input/state evaluation for skipped code. `PageBegin/PageEnd`; not editor gears or a retained state machine. |

**Scale mapping:** Camera2D viewport and GLFW mouse positions already use logical
window points (HiDPI framebuffer conversion happens in Renderer). With logical
viewport V and reference R, scale is Vw/Rw (`width`), Vh/Rh (`height`), min of
both (`contain`, letterbox), or max (`expand`, fill/crop). The reference canvas
is centered. UI point p draws at `p * scale + offset`; mouse applies the exact
inverse before hit-testing. Font/image/corner sizes and intersected scissors
use the same mapping. Never multiply by framebuffer scale again. Layout tokens,
LastRect, relations, scroll offsets and splitter values remain reference points.
For draggable Windows, divide mouse deltas by `ui_scale_get()` before moving a
reference-space root. World HUD mode remains translation-only (camera zoom 1,
rotation 0); keep screen UI at world origin 0. Calling SetScale inside a box is
rejected so one deferred batch cannot mix transforms.

**Focus:** Tab/Shift-Tab and arrows traverse current submitted controls; pad dpad
or left-stick threshold crossing navigates, A activates, B cancels overlays/editing.
Sliders/splitters use horizontal keys/pad to adjust. Mouse press moves focus;
focused controls show an accent outline. With the **1.49 explicit boundary below**,
discovery and aligned hit rectangles use this frame's resolved geometry, including
first appearance, resize, auto-height and scroll clamp. Disabled/clipped/removed
controls and lower modal layers cannot keep stale focus. Focused fields own their
caret arrows/Home/End/Enter. LastRect is declaration geometry; query WidgetRect
after End for the finalized transformed rectangle. Legacy unscoped calls retain
1.48 discovery semantics for compatibility, not the new same-frame guarantee.

**Rich text syntax:** `[color=#rrggbb]...[/color]` or #rrggbbaa, `[b]...[/b]`
(fake-bold), `[img=registered_name]`, `[link=id]...[/link]`. Color scopes nest;
bold/link scopes are simple on/off, not arbitrary HTML. Inline items wrap at
glyph boundaries, images use one line-height square; all glyphs remain scissored.
Unknown tags render literally; unknown icons draw nothing. A clicked/activated
link returns id; no automatic network or navigation action. Keep theme slice/
icon texture resources alive until the deferred frame closes; clear styles before
freeing a texture. Lua texture arguments use handles from `sprite_load`.

**Editing/IME:** UTF-8 codepoint caret, Shift+left/right/up/down/Home/End selection,
Backspace/Delete, Ctrl/Cmd A/C/X/V (GLFW clipboard), mouse placement; multiline
wraps and keeps caret visible. Single-line paste drops newlines/control chars.
0 max_chars = unlimited. Tests without a native window use an in-memory Input
clipboard adapter. **GLFW 3.4** still has no public preedit callback, so composition
is bridged with platform hooks: **macOS** swizzles Cocoa `setMarkedText` /
`unmarkText` / `insertText` on GLFW's content view; **Windows** subclasses the
Win32 WndProc for `WM_IME_COMPOSITION` / `WM_IME_ENDCOMPOSITION` and reads
`ImmGetCompositionStringW(GCS_COMPSTR)`. The UTF-8 preedit string is stored on
`Input::CompositionText()` and drawn in the focused field at the caret with an
underline; it is **never** written into the field until committed codepoints arrive
through `glfwSetCharCallback` / `TextCodepoints()`. **Candidate-window positioning**
is already wired (macOS `firstRectForCharacterRange`, Windows
`ImmSetCompositionWindow` / `ImmSetCandidateWindow`); **Linux/X11/Wayland** still
has no composition string bridge (GLFW builds the XIM with `XIMPreeditNothing`),
so Linux gets candidate positioning only where the OS falls back, not inline
preedit. Headless tests may `Input::SetComposition` to exercise drawing/state;
that is not a real-desktop IME acceptance pass. No shaping/RTL or platform-native
text view. Undo/redo is added in 1.49 below.

**Runnable acceptance templates** (real FakeLua, real OFL CJK fallback asset):

```sh
./build/bin/fake2d_hello --ui-layout-demo
./build/bin/fake2d_hello --headless --frames 240 --ui-layout-demo
./build/bin/fake2d_hello --ui-features-demo
./build/bin/fake2d_hello --headless --frames 240 --ui-features-demo
```

Dynamic layout cycles every 40 **frames**: short → long Chinese → short, then
English with an unbreakable word; digit growth, narrower columns, actual window
resize/reference mapping, child height + next-sibling position, fixed/flex market
rows, scroll growth/scrolled shrink without stale blank tail. SPACE toggles auto;
N text / L language / D digits / W width / R resize / A audit. Metrics stay visible.
Features cycles three pages: flow/grid/constraints/alignment/splitter/relations;
theme/nine-slice/image/rich text/link/single/multiline input; disabled/focus/pad/
modal/menu/1000-row virtualization/tween/page. 1/2/3 select pages, SPACE auto.
Automatic mode also toggles theme/skin, opens/closes overlays and scrolls the list.
Both scenarios are registered in launcher/CLI, docs/CI/package checks; check-docs
requires transition markers, real screenshots, no update exceptions or overflow.
`EngineContracts.ui` separately asserts dynamic geometry, pixels, grow/shrink offsets,
Latin splitting, selection/clipboard, modality, focus/gamepad and virtual ranges.
No UI Builder, visual editor, CSS engine or arbitrary-tree virtualization ships.

#### 1.49 interaction boundary, variable rows and editing (Phases 63–67)

**Use an explicit declaration boundary for same-frame interaction.** The caller
executes once; there is no hidden second Lua `update`, user callback replay, or
re-execution of purchases/gameplay/audio side effects. Declare all widgets between
`ui_begin()` and `ui_end()`, then consume their results. Auto heights, row alignment,
outer scroll clamping, overlay precedence, reference mapping and the **current**
focus ring are resolved before hit-testing. First appearance, removal, reorder and
disabled controls do not depend on a previous ring or previous aligned rectangle.
Internal native widget painters run after layout, at their original paint insertion
points; a later panel/modal still paints over earlier controls and scrollbars.

During declaration, boolean widgets return false and numeric widgets return the
unchanged value (a splitter returns its saved/initial offset). Their old direct
return descriptions apply only to source-compatible **legacy unscoped** calls;
that path retains 1.48 discovery semantics and is not the same-frame contract.
All in-repository interactive UI demos now use the explicit boundary. An action
which changes the UI structure takes effect at the **next declaration**: e.g.
`if ui_clicked("open") then ui_modal_open("dialog") end` after End opens the
next frame's dialog. Declare a modal before End if it must block this frame,
even when the declaration comes after underlying controls. Likewise, read edited
`ui_text_value` after End; a dependent paragraph/panel uses that new value at the
next declaration. Programmatic text known before Begin is measured immediately.
This explicit event boundary is not a promise to replay dependent caller layout.
Popup outside-click /
Escape dismissal consumes the gesture rather than clicking through below it.
Apply theme/scale/data changes before declaration, keep texture resources alive
through End, and do not change camera/render target halfway through a deferred UI.

| Lua API | C++ method / semantics |
|---|---|
| `ui_begin() -> bool` / `ui_end() -> bool` | `BeginFrameUI()/EndFrameUI()`. Once per NewFrame; all boxes/rows/scrolls must balance. End resolves and paints; queries remain valid until NewFrame. A second Begin cannot accidentally replay the completed frame. |
| `ui_clicked(key) -> bool` | `Clicked(key)`: boolean-return widgets' activation/change result. Do **not** use it for sliders/splitters (a nonzero numeric value is not a click). |
| `ui_result(key,fallback=0) -> number` | `ResultNumber(key,fallback)`: slider/splitter value, or popup parent key's selected 0-based index; use fallback -1 for menus. Window drag returns 0/1. |
| `ui_activated() -> key` / `ui_link_clicked() -> id` | `ActivatedWidget()/ClickedLink()`: last activated focusable non-text/non-adjustable widget, or rich-link id; empty if none. Useful for button-backed virtual rows without scanning all items. No automatic navigation/network actions. |
| `ui_widget_rect(key,field) -> number` | `WidgetRect(key)` after End: final **transformed, unclipped** reference-point rect (x/y/w/h), including row alignment and scroll; missing/removed key = zero rect. LastRect remains declaration-space geometry. |
| `ui_frame_stat(name) -> number` | `Stats()` / `FrameStats`: nodes, visible (eligible intersecting interaction nodes, not row count), draw_commands, tree_steps, measured_rows, layout_ms, interaction_ms. Unknown reads = 0. These are counters/CPU timers, **not allocation or GPU timings**. |
| `ui_list_view(key,h) -> bool` | `ListView(key,h)`: reserve a fixed viewport at its normal place in a row/auto box/scroll; retain clips, transform identities, disabled/overlay scope and paint insertion point. Unique key per frame. |
| `ui_layout_end() -> bool` | `EndLayout()`: optional balanced layout barrier, before visible-row declaration. Resolve parent auto sizes/alignment/scroll input once, without painting or replaying caller code. |
| `ui_list_view_begin(key) -> bool` / `ui_list_view_end() -> bool` | `ListViewBegin/End`: after the barrier, re-enter that finalized viewport once. Declare a fixed or variable list inside; End restores the outer declaration state. Missing/unreserved key returns false. |

The list-view barrier matters when the final viewport is only known after a later
column or outer auto/scroll closes. It lets wheel/drag choose the **new** visible
slice before the caller submits any rows. Place all main-layout views and overlays,
close scopes, call `ui_layout_end`, fill the views, then `ui_end` discovers focus
across all submitted controls. A reserved list owns the wheel over its viewport
(no scroll chaining to its parent). The original direct `ui_list_begin` and new
`ui_vlist_begin` remain useful when their viewport/ancestor offsets are already
known; use ListView for the general reflowing/aligned/nested-scroll case. Do not
request a slice against a still-unresolved parent and expect hidden caller replay.
The focus order is widget submission order (including the late visible-row phase);
only submitted, visible, enabled rows are focus stops. Offscreen selection policy
is application-owned, not arbitrary-tree virtualization.

**Variable-height virtual lists:**

| Lua API | C++ signature / contract |
|---|---|
| `ui_vlist_configure(key,ids_csv,estimate=24,revision="") -> bool` | `ConfigureVariableList(key,vector<string> ids,float estimate=24,string_view revision={})`. Call on data mutation, **not per-frame over thousands of IDs**. Nonempty unique stable IDs; Lua IDs cannot contain comma (empty CSV clears). Reject duplicate/empty IDs, invalid estimate (<1/nonfinite), and mutation of an active list. |
| `ui_vlist_invalidate(key,row_id="")` | `InvalidateVariableList(key,row_id={})`. Clear one row's measurement or all measurements; no-op inside an active row/list. Keep the visible ID/inset anchor. |
| `ui_vlist_begin(key,view_h,pin_bottom=false) -> bool` | `VariableListBegin(...)`: configure first; enter a normal measured/intersecting scroll. Default preserves the visible anchor; true intentionally pins to bottom. |
| `ui_vlist_next() -> index` | `VariableListNext()`: open one auto-height row; -1 means done. Zero-based index into configured IDs. Must close each returned row. May request predecessors after bottom-pinned estimates shrink: **do not assume monotonically increasing indices**. Each index is requested at most once in a frame. |
| `ui_vlist_row_end() -> measured_h` / `ui_vlist_end()` | `VariableListRowEnd()/VariableListEnd()`: measure actual consumed height (minimum 1), update offsets and row transforms, continue requesting enough rows to fill the view **this frame**, close scroll. |
| `ui_vlist_id(key,index) -> id` | `VariableListID(key,int)`: bounded lookup, unknown/out of range = empty. |
| `ui_vlist_height(key,id) -> h` / `ui_vlist_measured(key,id) -> bool` | `VariableListHeight/Measured`: distinguish current estimate from a known measurement. |
| `ui_vlist_total(key)` / `ui_vlist_anchor(key)` | `VariableListTotal/Anchor`: estimated+measured extent and current top visible stable row ID. Existing scroll height/offset getters also work. |

An O(N) ID/offset rebuild happens on configuration or invalidation; Fenwick prefix,
range lookup and measurement updates are O(log N). Normal frames submit only the
visible window, not all 1200 rows. Each ID caches its last measured height. Width,
`theme.font_scale`, and Font's revision (load/reset/fallback changes) invalidate
measurements automatically. Change `revision`, or invalidate affected IDs, for
application text/content changes, explicit per-row font-scale changes, or other
custom row style/padding changes. Unvisited heights are **estimates**, not claims
of measuring unseen content; total extent converges as those rows are visited.

Before mutation/remeasurement, retain top visible ID + intra-row offset; restore
its new prefix sum afterward. An unknown anchor's inset is retained until its
actual height is known, not prematurely clamped to a too-small estimate. Expansion,
collapse, insertion/deletion above and width/font remeasurement do not jump the
known anchor. Deleting that ID chooses its nearest surviving successor (then
predecessor), inset 0; legal end-of-content clamping takes precedence. Bottom pin
explicitly opts out of the top anchor; shrinking estimates can request preceding
rows in the same frame. Per-row transforms keep already-submitted rows aligned
when those preceding measurements change. No full traversal of arbitrary trees.

```lua
local S = new_global_obj("example", "ui")
function update(dt)
    if S.ready == nil then
        S.ready = true
        ui_vlist_configure("log", "stable-a,stable-b,stable-c", 32, "data-v1")
    end
    ui_begin()
    ui_root_begin(20, 20, 400, 240, 8, true)
        ui_vstack(6, 0, "stretch")
            ui_next_height(28)
            ui_button("clear", "Clear selection")
            ui_list_view("log", 180)
        ui_vstack_end()
    ui_root_end()
    ui_layout_end()
    if ui_list_view_begin("log") then
        ui_vlist_begin("log", 180)
        local row = ui_vlist_next()
        while row >= 0 do
            local id = ui_vlist_id("log", row)
            ui_text("田亩 / variable wrapped text for " .. id)
            ui_next_height(24)
            ui_button("select/" .. id, id)
            ui_vlist_row_end()
            row = ui_vlist_next()
        end
        ui_vlist_end()
        ui_list_view_end()
    end
    ui_end()
    if ui_clicked("clear") then S.selected = "" end
    local key = ui_activated()
    if string.sub(key, 1, 7) == "select/" then S.selected = string.sub(key, 8) end
    return 0
end
```

**Editing polish:** `ui_password(key,h,max_chars=128)` / C++ `TextPassword` shares
single-line UTF-8 storage but draws one `*` per codepoint, never writes masks into
the value. Ctrl/Cmd-C leaves clipboard unchanged; X deletes without exporting;
V pastes normally. The raw value and undo history remain ordinary process memory,
not a credential vault or secure-memory promise; do not log them. Ctrl/Cmd-Z undo,
Shift-Z or Y redo, and `ui_undo(key)` / `ui_redo(key)` (C++ `Undo/Redo`) share bounded
128-transaction per-field history (one text-changing frame per transaction).
A new edit clears redo; `ui_text_set` resets history and selection. History actions
restore the UTF-8 value/caret/anchor. `ui_selection(key,end=false)` / C++
`Selection(key,bool end)` returns ordered byte offsets (false start, true end),
always codepoint boundaries for valid UTF-8. Mouse drag selects; double-click
selects ASCII alnum/underscore words or a contiguous CJK run (basic word classes,
not ICU linguistic segmentation). Mouse placement precedes committed characters
in the same input snapshot. C++ `SetInteractionClock(function<double()>)` can
supply monotonic seconds for deterministic recording/tests; empty uses steady
clock. Focused fields keep their caret keys; Enter/A can re-activate a blurred
text focus stop, Escape/pad B cancels editing. Clipboard still uses GLFW, with a
headless in-memory adapter for tests; no claim of an OS clipboard on no-window runs.

**IME status (1.56):** GLFW 3.4 still exposes no portable preedit API. Fake2d now
hooks the platform backends that *do* expose composition: Cocoa marked-text
swizzles and Win32 `WM_IME_COMPOSITION`, feeding `Input::CompositionText()` for
inline underlined preview. Candidate caret rects were already pushed on macOS /
Windows. Linux remains without a composition-string bridge because GLFW's X11
path uses `XIMPreeditNothing | XIMStatusNothing`. Committed characters, selection,
clipboard and undo continue to work on all platforms. Shaping/RTL/platform-native
text views remain outside this UI's scope.

**New runnable acceptance/measurement commands:**

```sh
./build/bin/fake2d_hello --ui-variable-demo
./build/bin/fake2d_hello --headless --frames 240 --ui-variable-demo
./build/bin/fake2d_hello --ui-stress-demo
./build/bin/fake2d_hello --headless --frames 240 --ui-stress-demo
./build/bin/fake2d_engine_tests --gtest_filter=EngineContracts.ui
./build/bin/fake2d_engine_tests --gtest_filter=Seeds/UIStress.states/Seed42
./build/bin/fake2d_ui_benchmark --benchmark_out=ui-bench.json --benchmark_out_format=json
```

Variable demo: 1200 mixed Chinese/English rows, keyed expansion, insertion/deletion,
width/reference changes, bottom pin, large-to-three-row shrink, live text-driven
auto panel, multiline undo/redo and masked input. SPACE auto; L language; E expand;
W width/reference; I insert; D shrink; B bottom; A audit. It scripts six 40-frame
states, including short → long Chinese → short and long English. Stress demo:
seeded 30-frame short → long → short transitions with font/width/reference changes,
measured auto panels, bottom-aligned hit targets, nested scrolls, first-frame modal
precedence, visible geometry/hit metrics and audit toggle; SPACE pause, N step,
R reset seed, A audit. `EngineContracts.ui` adds focused regressions plus 90 seeded states;
CTest adds two 300-frame seeds. Failures report seed/frame/state for reproduction.
The existing layout/features demos remain the market/digit/scale and full-widget
migration templates. All four 240-frame demos compile/run through real FakeLua in
check-docs/CI/package verification, not just static screenshots. The docs gate
also compiles and executes three-frame smoke runs of all 13 other migrated UI
callers (including ui/ui2/ui3 and game/audio HUDs). Existing standalone gameplay
fixtures remain a separate, non-rendering gate: their exact-arity Lua stubs receive
explicit nil padding for omitted native UI options in generated copies only; real
demo sources continue to use the documented optional arguments.

`fake2d_ui_benchmark` uses Google Benchmark, warms up eight frames and measures 30 samples for fixed 1000-row and
variable 1200-row lists, 64 rich links, and nested scroll/auto panels. Output is
stable `UI_BENCH_CONFIG`, `UI_BENCH_CONTEXT`, and `UI_BENCH key=value` records: actual
CPU layout/interaction/total timing, submitted/eligible nodes, measured rows,
Fenwick lookup/update steps (not prefix-sum traversals), queued draw commands,
renderer draw calls/batches and quads. Initial
ID configuration is outside timed normal frames. Wall times vary by hardware,
build and contention; CI gates deterministic workloads/complexity counters, **not
absolute milliseconds**. Allocations are explicitly not instrumented; GPU timing
is not measured. Host samples are machine-specific and are not checked in as
portable guarantees. No visual editor or UI Builder.

### Debugging

| Function | Description |
|---|---|
| `log_number(v)` | Print a number to stderr — the script-side printf for headless testing. |

The host binary also accepts `--entry <relpath>` to run any script instead
of a shipped demo (dev/test hook), e.g.
`./fake2d_hello --headless --entry scripts/my_smoke.lua --frames 300`.

---

## Performance best practices

1. **Allocate freely per frame, persist nothing per frame.** Tables built
   inside `update` cost arena bumps, not GC pressure. A per-frame table of
   50 entries is cheaper than trying to keep it alive across frames.
2. **Flatten persistent state into numbers.** A bitmask beats a table of
   flags (see `brick_mask`); parallel scalars beat an entity table.
3. **Group draws by texture.** The batch flushes when the texture changes:
   draw all bricks, then all effects, then HUD — not interleaved.
4. **Prefer `sprite_draw_tinted` over per-color textures.** One white shape
   texture + tint covers every palette need with a single texture bind.
5. **Cache sprite handles, not paths.** `sprite_load` is cached, but the
   lookup still costs a string compare; load once (first frame), store the
   handle in a file-level local.
6. **Edge-triggered input** (`input_key_pressed`) for one-shot actions,
   level-triggered (`input_key_down`) for movement.
7. **Enable sorted batching for texture-hopping scenes** with
   `batch_set_sorted(true)` and separate overlapping elements via
   `draw_set_layer`; the benchmark shows ~674 → 8 draw calls for 768 sprites
   across 8 textures. Keep it off when a frame deliberately interleaves
   opaque overlays across textures (e.g. full-screen dim panels).
8. **Use additive blending for glow** — `draw_set_blend(1)` around fire,
   sparks and explosions, then back to `0`; remember blend state resets to
   alpha on every frame.

---

## Known FakeLua pitfalls (engine version 2.0.0)

> **Status (2026-10-04, fakelua `a55a4bf` installed):** all five previously
> recorded codegen bugs are fixed upstream, and the two workarounds that existed
> only to dodge them have been **reverted** in `examples/hello/scripts/platformer_demo.lua`:
> `build_intent(frame)` now takes its frame argument again (the multi-return
> type-specialization bug is gone), and the hoisted `shake_amt` / `up_row` /
> `down_row` temporaries are gone (the trailing-argument codegen bug is gone).
> The `bool`/`va_start` UB and the `main` symbol clash were fixed earlier.
>
> The persistence rules 1–4 below are **not** bug workarounds — they are current
> FakeLua 2.0 semantics and still required. In particular the `+ 0` idiom
> remains necessary: `local x = 0` compiles to a `static const` and reassigning
> it is rejected with "cannot reassign file-level constant". See
> "Not a bug" below for the full classification.

Collected while building the samples, so you don't have to rediscover them:

- The GCC JIT backend takes ~0.3–1 s per compile — hot reload trades save
  latency for runtime speed. The TCC backend is fastest but cannot find
  system headers on many hosts (fake2d defaults to GCC, falls back to the
  interpreter).
- The strict native-call typing bites in both directions: `int` vs `float`
  return types are not interchangeable (see rule 6 above), and a native
  function's registered signature must match the call exactly.
- Compile errors from the JIT point at generated temp files
  (`/tmp/.../fakelua_jit_*.c`); the accompanying `.gcc.log` name in the
  error message is the useful one.
- **`math.floor`/`math.ceil` return floats.** Tile indices derived from
  pixel coordinates are therefore doubles; every `map_*` cell binding
  accepts floats and truncates natively, but a Lua-side `for r = r0, r1 do`
  over them works too because the bounds are whole numbers.
- **A table stored on a `NativeObject` keeps its fields read-only, and the
  write is dropped without an error.** `S.list = {}` then `S.list[i] = v`
  leaves `S.list[i]` as `nil` — no `attempt to modify a const table`, nothing
  logged. The failure surfaces later as a type error wherever the nil lands,
  which is why it is easy to misread as an engine crash: `examples/hello/scripts/skeleton_demo.lua`
  kept its marching-rank instance ids in such a table, and every
  `skel_draw(S.soldiers[i], ...)` died on `FakeluaToNativeDouble failed, type
  is Nil` with a JIT stack trace that pointed into the interpreter, not at the
  assignment. Store per-item state in flat fields (`S["soldier_" .. i] = id`)
  or in one field per item; `#S.list` on such a table is unreliable for the
  same reason.
- Semantics differ from stock Lua where listed above; when in doubt, test
  the pattern headlessly first:
  `./build/bin/fake2d_hello --headless --frames 100` plus `log_number`.

### Not a bug: current FakeLua 2.0 semantics

These look like workarounds and get mistaken for stale bug fixes, so they carry
their own heading. **All verified against `a55a4bf` on 2026-10-04 — do not
"clean them up".**

- **A literal `local x` at file level is a read-only constant.** Reassigning it
  fails with `cannot reassign file-level constant 'x'`, *not* the older GCC
  `const-qualified type` error. Use an expression initializer (`0 + 0`) for
  anything mutable. This is why the `+ 0` idiom appears on every mutable
  numeric in the samples — 60 occurrences across the 5 scripts.
- **A table built from an empty constructor and then field-assigned is
  const.** `local t = {}` followed by `t.hp = 10` throws
  `attempt to modify a const table`, *including inside* `update` — so this is
  not the "per-frame tables are free" case (rule 7). It is a type-inference
  artifact, and the shape matters:

  ```lua
  local t = {}          ; t.hp = 10     -- ERROR: const table
  local t = {a = 1}     ; t.b = 2       -- ok
  local t = {}          ; t[1] = 5      -- ok (index write)
  local t = {}          ; table.insert(t, 7)  -- ok (native write)
  ```

  `examples/hello/scripts/game.lua:build_powers()` relies on the `t[i] = v` form and is
  correct — do not "fix" it to a field write.

  Additional file-level findings (GCC JIT, verified 2026-10-06 while building
  a native-API test harness): when a file-level empty table is mutated from
  another function (an upvalue), only a **dynamic key** write is allowed:

  ```lua
  local t = {}
  function set(k, v) t[k] = v end     -- ok: k is a variable
  set("a", 1)                         -- ok
  function bad()  t["a"] = 1  end     -- ERROR: string-literal bracket key
                                      -- is the same as t.a = 1 (field write)
  function del(k) t[k] = nil end     -- ERROR: deleting also modifies const
  ```

  Use numeric/boolean marker values (e.g. store a frame id, compare later)
  instead of inserting/deleting keys, or keep the state in C++ slots
  (`ent_set_num` / `SaveStore`).
- **A file-level `local` with no initializer is rejected**
  ("global constant must be initialized").
- **Undeclared names are a hard compile error** now
  (`unknown variable 'x'; fakelua has no implicit globals`) rather than
  silently miscompiling to `kNil`. This is the intended fix for the old
  bug 5, so the sample scripts' universal `local` discipline is required
  style, not a workaround.
- **The `+ 0` idiom is not needed for bools** — `local done = false` and
  then `done = true` works.
- **Very large functions can fail the interpreter fallback.** The interpreter
  codegen has narrow instruction operands: a monolithic `update(dt)` with a
  thousand statements can compile under GCC JIT and still throw
  `interpreter: instruction operand out of range` during `CompileFile`, which
  aborts the script. Split rendering, input and simulation into file-level
  helper functions (the city demo keeps `update` down to ~20 statements) and
  keep per-function local counts modest. Re-declaring the same local name twice
  in one function body is another GCC codegen error (`redefinition of 'sbx'`) —
  use distinct names or separate helper functions.
- **Ids read from numeric slots are floats.** `ent_set_num(id, SLOT, target)`
  round-trips a 64-bit handle as a double; passing that value straight back to
  `ent_active(target)` throws `FakeluaToNativeLonglong failed, type is Float`.
  Convert with `local e = to_int(target)` before every id-taking native call,
  and make small helpers (`entity_x`, `entity_y`) do it internally.
- **Do not fill a file-level `{}` table from `update` for resource handles.**
  A `local textures = {}` populated inside the setup function with
  `textures[i] = sprite_load(...)` can read back `nil` in later frames, which
  surfaces as `FakeluaToNativeLonglong failed, type is Nil` on `sprite_draw`.
  Persistent handles belong in file-level scalars (the VN demo keeps 8
  background and 16 portrait handles and looks them up with if-chains).

### Reverted (were bug workarounds, no longer needed)

Kept for reference so the old code is recognizable in review or in older
branches:

- ~~Multi-return helpers must take no typed parameters.~~ **Reverted** —
  `598632f` added return-shape eligibility checks, so a multi-return local
  function with typed parameters is safe again. `build_intent(frame)` in
  `examples/hello/scripts/platformer_demo.lua` now takes the argument.
- ~~Hoist arithmetic out of a call's trailing-argument slot.~~ **Reverted** —
  `ef43eae` made `CompileExp` evaluate into a local before emitting, so
  `camera_shake(math.min(0.5, impact / 1200.0))` and
  `map_solid(map_id, ahead, feet_row - 1)` both compile fine again.



#### 1.50 rich batching, convergence and migration (Phases 68–72)

`RichText` now submits consecutive same-style glyphs as a run, split at markup,
line wraps and icons. A link has one hit rectangle/underline per style/line run,
not one per character. Color, bold overdraw, image textures, clip intersection and
text audit still apply; texture/shader/clip changes remain SpriteBatch boundaries.
Glyph advances are reused at the same scale/font revision (bounded cache), while
markup/layout is still evaluated every declaration. `ui_frame_stat("rich_batches")`
and `rich_glyphs` expose logical runs and decoded glyphs, not GPU batches.
Rich runs preserve the original independently positioned glyph advances (no new
cross-glyph kerning). Font/Renderer `DrawText` and `MeasureText` accept an optional
`kerning` flag (default true); ordinary text behavior is unchanged.
`fake2d_ui_benchmark` also prints quads/draw calls and rejects the fixed 64-link fixture
above 320 logical runs or 400 draw calls; there is **no wall-clock gate**.

Optional exact-text variable-list metadata:

```cpp
ui.ConfigureVariableList("history", ids, 24, "content-revision");
for (std::size_t i = 0; i < ids.size(); ++i)
    ui.SetVariableRowText("history", ids[i], paragraphs[i], .55f, 22);
ui.SetVariableMeasureBudget(64); // candidate rows/frame/list; default 64, 0 disables
// At the resolved ListView position, declare rows normally:
ui.VariableListBegin("history", 260);
for (int i = ui.VariableListNext(); i >= 0; i = ui.VariableListNext()) {
    ui.Text(paragraphs[i], .55f); // same wrap width/scale as metadata
    ui.Button(ids[i], 22, "Open");
    ui.VariableListRowEnd();
}
ui.VariableListEnd();
```

FakeLua: `ui_vlist_text(key, stable_id, text, scale=0, extra_height=0)` returns
success; `ui_vlist_budget(candidate_rows)` selects a global per-list budget.
Lua budgets are clamped to 0–4096; non-finite values leave the budget unchanged.
Set metadata after `ui_vlist_configure`, outside open list scopes, **only when
content changes**, not for every row every frame. Scale 0 follows theme font scale.
The extra height is fixed adornment height, not a second variable paragraph.
`ui_frame_stat("premeasured_rows")` reports background exact measurements.
The cyclic cursor visits at most budget candidates per frame (including cached
candidates), so 1200 text rows settle within 19 passes with budget 64. Width,
theme/font revision, content revision and explicit invalidation invalidate heights;
stable IDs preserve metadata across insertion/deletion. Changed text metadata
invalidates that row automatically. Deleted metadata is removed. Visible-row
measurement remains authoritative. Arbitrary custom control rows **without this
metadata still use estimates**; this is not automatic replay of caller code.

The existing visible ID + intra-row anchor is restored after background updates.
The 1200-row mixed Chinese/English fixture measured **0.022461 logical pixels**
maximum anchor displacement during convergence (floating-point prefix rounding),
not an exact-zero promise. Unmeasured jumps to an arbitrary scrollbar fraction may
still land on a different *semantic* row than a fully measured list; clamping when
the anchor shrinks/deletes or the whole content becomes shorter than the viewport
is intentional. Pin-bottom follows the changing total; short content clamps to 0.
`--ui-variable-demo` shows the background count and changing total/anchor.

**Caller order and warning.** A UISystem emits `[UI_UNSCOPED]` once per instance on
its first unscoped interactive widget. It explains that legacy unscoped calls keep
old discovery semantics and asks for `BeginFrameUI/EndFrameUI` (`ui_begin/ui_end`).
It is not emitted once per widget/frame and does not change legacy behavior.
`UnscopedWarnings()` is diagnostic-only. Properly scoped calls remain silent.
Read `Clicked`, `ResultNumber`, `ClickedLink`, `ActivatedWidget` only after End:

```cpp
// BEFORE (unscoped discovery; unsafe for current-frame dynamic geometry)
if (ui.Button("save", 24, "Save")) Save();
// AFTER: one declaration, then one resolution, then business effects
ui.BeginFrameUI();
ui.Push(10, 10, 300, 200);
ui.Button("save", 24, "Save");
ui.Slider("volume", 24, volume, 0, 1);
ui.Pop();
ui.EndFrameUI();
if (ui.Clicked("save")) Save();
volume = ui.ResultNumber("volume", volume);
const auto link = ui.ClickedLink();
const auto activated = ui.ActivatedWidget();
```

```lua
-- BEFORE: if ui_button("save", 24, "Save") then save() end
ui_begin()
ui_push(10, 10, 300, 200)
ui_button("save", 24, "Save")
ui_slider("volume", 24, S.volume, 0, 1)
ui_pop()
ui_end()
if ui_clicked("save") then save() end
S.volume = ui_result("volume", S.volume)
local link = ui_link_clicked()
local activated = ui_activated()
```

For 国朝纪事 / immediate-mode `Gui` wrappers: own Begin/End at the outer frame,
not once per widget; defer business side effects and value write-back until End;
keep stable IDs; declare dynamic text before later siblings; use resolved ListView
slots for scrolling; do not rely on widget return values inside declaration. No
changes to the game repository are included.

**Cross-platform verification / IME evidence (1.50):** The Build workflow
requires the same shared gates on Linux (Xvfb/llvmpipe), macOS (CGL FBO) and
Windows (Mesa llvmpipe): CTest (all 31 `--*-test` suites, UI stress seeds 42
and 1492026, the Google Benchmark `fake2d-ui-bench` complexity counters, and `fake2d-win-macro-compat`),
`tools/check_ui_demos.py` (layout/features/variable/stress marker, grow/shrink/
scroll metrics, overflow and screenshot colour floors, plus migrated-caller
smokes), `tools/run_demo_scripts.py` (every catalog demo, exit code and
`syntax error` / `CompileFile` / `update()` log scan), mid-length JIT/GL smoke
in `tools/run_gpu_smoke.py`, and `tools/verify-consumer.sh`
(`find_package(fake2d 1.50)` plus the 1.50 UI APIs). Long gameplay milestone
screenshots and full staged-package `tools/verify-package.sh` remain Linux-only
on Build; the Release workflow still stages packages on all three OSes.
Headless `Input` clipboard tests use the engine's in-memory path and cover
UTF-8 roundtrip, password copy suppression, cut-without-export and paste.
These are portable and not evidence that an OS desktop clipboard or a
physical gamepad was exercised on Mac/Windows; neither was physically
tested, and this CI work does not claim a real-desktop manual pass.

CPM remains pinned to GLFW **3.4** (`CMakeLists.txt`, `GIT_TAG 3.4`). Its public
headers still have no preedit callback. Fake2d 1.56 adds platform-native composition
bridges on **macOS** and **Windows** (see Editing/IME above) plus the existing
candidate-rect hooks; **Linux** still cannot surface a composition string through
GLFW's `XIMPreeditNothing` context. Headless CI injects composition for draw/state
coverage and does **not** claim a real-desktop IME pass. Committed Chinese input
is still delivered only as `glfwSetCharCallback` codepoints.

## Live2D 2.5D layered portraits (`--live2d-demo`)

`--live2d-demo` runs a layered anime bust driven by a small Lua runtime (the
first section of `examples/hello/scripts/live2d_demo.lua`). Every layer is a
**deform mesh**: a grid of textured quads drawn with

| `sprite_draw_corners(handle, sx, sy, sw, sh, x0, y0, x1, y1, x2, y2, x3, y3, r, g, b, a)` | Draws the source rectangle (`sw/sh <= 0` = the whole texture) onto four free screen-space corners ordered TL, TR, BR, BL, multiplied by a tint. A grid of these quads lets a script bend, compress and shear a sprite per vertex. |

Each frame the runtime moves the mesh vertices for head yaw / pitch / roll
(parallax by layer `depth`, cylindrical compression and far-side squeeze),
breathing, expression shapes and secondary spring physics, and draws iris
layers clipped to the eye white.

Controls: move the mouse (or touch) to turn the head — after 3 s without
pointer movement a gentle idle patrol takes over; `1`-`4` or the buttons pick
Neutral / Happy / Surprised / Wink; `E` exploded layer view; `W` deform-mesh
wireframe; `A` auto patrol; `Space` blink; `Esc` quit.

### Import format: `model.json` + transparent PNG layers

The model is a directory with `model.json` and one full-canvas transparent PNG
per layer, back to front — the same layout AI layer-separation tools such as
See-through export. The bundled model is the 25-layer **Dafeiyu whale maid**
rig imported by
`python3 tools/import_dafeiyu_live2d.py <nano-banana-3-live2d-rig> [out_dir]`
(needs Pillow) and committed under `assets/live2d/`. It comes from
[fanhhh1103/nano-banana-3-live2d-rig](https://github.com/fanhhh1103/nano-banana-3-live2d-rig)
by Evan (@evanpunk2077) under the MIT license; see
`assets/live2d/THIRD_PARTY_NOTICE.md` and `assets/live2d/LICENSE.dafeiyu.txt`.
The earlier procedural 35-layer bust can still be painted with
`python3 tools/make_live2d_layers.py [out_dir]` (default
`build/live2d_procedural`) and loaded with `LIVE2D_MODEL=<dir>`.

`~json
{
  "format": "fake2d-live2d-layers",
  "canvas": {"width": 800, "height": 1000},
  "pivot": {"head": [400, 420], "neck": [400, 620]},
  "eyes": {"left": [328, 386], "right": [472, 386], "travel": [12, 7]},
  "layers": [
    {"name": "hair_back", "file": "hair_back.png", "order": 1, "depth": -0.45,
     "group": "hair_back", "mesh": {"cols": 10, "rows": 12},
     "anchor": [400, 420], "bounds": [131, 104, 669, 992],
     "physics": {"stiffness": 30, "damping": 6.5, "swing": 0.8}},
    {"name": "iris_l", "file": "iris_l.png", "depth": 0.08, "group": "iris_l"}
  ]
}
`~

* `file` (or `image` / `src` / `path`) is relative to the model directory; it
  defaults to `<name>.png`. Layers are drawn in array order, back to front.
* `depth` is the parallax depth: negative is behind the face, positive in
  front. When missing, depth is spread evenly from -0.5 to +0.5.
* `group` selects behaviour: `body`, `neck`, `ear_l/r`, `eye_l/r`, `iris_l/r`
  (follows gaze, closes on blink), `eyelid_l/r` (shown when closed),
  `brow_l/r`, `mouth_open`, `mouth_line`, `blush_l/r`, `bangs`, `hair_back`,
  `ahoge`, `ribbon`. Unknown groups behave like plain face parts.
  Models with separate closed-eye art use `closed_l/r` (shown when the eye is
  closed) and `lid_l/r` (a skin-coloured lid shown while the eye is half
  closed); models with extra mouths use `mouth_pout` (Wink) and
  `mouth_surprised` (Surprised) next to `mouth_line` (Neutral) and
  `mouth_open` (Happy).
* Optional model fields: `motion_scale` multiplies every pixel offset of the
  pose, springs and brows (use it when the face is much smaller than a bust,
  e.g. a full-body model), `mouth: [x, y]` is the mouth centre, and
  `eyes.clip: [half_width, half_height]` is the iris clip box around each eye.
* `mesh.cols/rows` is the deform grid (default 8 x 10), `anchor` is the root
  of a spring layer, `bounds` (optional, canvas pixels) limits the mesh to the
  opaque area, and `physics` enables secondary spring motion.
* Load another model with `LIVE2D_MODEL=<dir>`; `LIVE2D_VIEW=explode|wire|happy|surprised|wink|left|right` pins a view for screenshots.
