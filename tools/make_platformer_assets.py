#!/usr/bin/env python3
"""Generate the Celeste-inspired snow-mountain art for the platformer demo.

Outputs (committed, shipped under assets/art/):
  platformer_sky.png        starry twilight sky with a faint aurora
  platformer_peaks_far.png  distant snow peaks in moonlit mist (tileable)
  platformer_peaks_mid.png  nearer ridge + pine silhouettes (tileable)
  platformer_ruins.png      ancient stone ruin silhouettes (tileable)
  platformer_terrain.png    snow-capped slate masonry, fill, bridge, crumble
  platformer_hero.png       hooded climber poses (8 frames, hair drawn in Lua)
  platformer_props.png      spring, crystal, strawberry, spikes, lantern, camp
  platformer_cover.png      launcher card
"""
from pathlib import Path
import math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "assets" / "art"
OUT.mkdir(parents=True, exist_ok=True)
rng = np.random.default_rng(20270101)


def save(img, name):
    img.save(OUT / name)
    print("wrote", OUT / name, img.size)


def vgrad(w, h, stops):
    """stops: list of (t, (r,g,b))."""
    ys = np.linspace(0.0, 1.0, h)
    cols = np.zeros((h, 3), np.float32)
    for i in range(len(stops) - 1):
        t0, c0 = stops[i]
        t1, c1 = stops[i + 1]
        m = (ys >= t0) & (ys <= t1)
        f = np.clip((ys - t0) / max(1e-6, t1 - t0), 0, 1)[:, None]
        cols[m] = (np.array(c0) * (1 - f) + np.array(c1) * f)[m]
    arr = np.repeat(cols[:, None, :], w, axis=1)
    return arr


def noise(w, h, scale, seed):
    r = np.random.default_rng(seed)
    sw, sh = max(2, w // scale), max(2, h // scale)
    small = Image.fromarray((r.random((sh, sw)) * 255).astype(np.uint8))
    big = small.resize((w, h), Image.BICUBIC)
    return np.asarray(big).astype(np.float32) / 255.0


# ---------------------------------------------------------------- sky
def make_sky():
    W, H = 960, 540
    arr = vgrad(W, H, [
        (0.0, (10, 12, 34)),
        (0.45, (26, 30, 72)),
        (0.75, (52, 48, 104)),
        (1.0, (86, 70, 124)),
    ])
    yy, xx = np.mgrid[0:H, 0:W]
    # aurora ribbons
    for k, (base, amp, col, a) in enumerate([
        (120, 26, (70, 220, 190), 0.20),
        (160, 34, (120, 150, 255), 0.16),
        (95, 18, (190, 120, 230), 0.10),
    ]):
        cy = base + amp * np.sin(xx / 150.0 + k * 1.7) + 10 * np.sin(xx / 47.0 + k)
        band = np.exp(-((yy - cy) / (22.0 + 8 * k)) ** 2)
        fade = np.clip(1.0 - yy / 330.0, 0, 1)
        for c in range(3):
            arr[..., c] += band * fade * col[c] * a
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").convert("RGBA")
    d = ImageDraw.Draw(img)
    r = np.random.default_rng(7)
    for i in range(260):
        x = int(r.integers(0, W)); y = int(r.integers(0, 380))
        b = int(r.integers(120, 255))
        s = 1 if r.random() < 0.85 else 2
        fade = 1.0 - y / 420.0
        d.rectangle([x, y, x + s - 1, y + s - 1], fill=(b, b, min(255, b + 20), int(255 * fade)))
    # moon
    mx, my, mr = 740, 96, 30
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([mx - 90, my - 90, mx + 90, my + 90], fill=(170, 190, 255, 60))
    glow = glow.filter(ImageFilter.GaussianBlur(28))
    img = Image.alpha_composite(img, glow)
    d = ImageDraw.Draw(img)
    d.ellipse([mx - mr, my - mr, mx + mr, my + mr], fill=(232, 236, 255, 255))
    d.ellipse([mx - mr + 10, my - mr - 4, mx + mr + 10, my + mr - 4], fill=(0, 0, 0, 0))
    # crescent: cut with sky colour
    sky_col = tuple(int(v) for v in arr[my - 10, mx + 12]) + (255,)
    d.ellipse([mx - mr + 12, my - mr - 6, mx + mr + 14, my + mr - 6], fill=sky_col)
    save(img, "platformer_sky.png")


def ridge(w, base, peaks, rough, seed, period_scale=1.0):
    r = np.random.default_rng(seed)
    xs = np.arange(w)
    ys = np.full(w, float(base))
    for (cx, hw, hh) in peaks:
        # periodic distance
        dx = np.abs(((xs - cx + w / 2) % w) - w / 2)
        tri = np.clip(1.0 - dx / hw, 0, 1)
        ys = np.minimum(ys, base - hh * tri ** 1.15)
    n = noise(w, 1, 6, seed + 1)[0]
    ys = ys + (n - 0.5) * rough
    return ys


def tileable_layer(W, H, ys, body, snow, snow_depth, alpha_bottom=255, mist=None):
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = np.zeros((H, W, 4), np.uint8)
    yy = np.arange(H)[:, None]
    top = ys[None, :]
    inside = yy >= top
    depth = yy - top
    n = noise(W, H, 5, 99)
    for c in range(3):
        col = body[c] + (n - 0.5) * 10
        px[..., c] = np.clip(col, 0, 255)
    snowy = inside & (depth < snow_depth + (n - 0.5) * 8)
    for c in range(3):
        px[..., c] = np.where(snowy, snow[c] + (n - 0.5) * 8, px[..., c])
    # moonlit rim
    rim = inside & (depth < 2.5)
    for c in range(3):
        px[..., c] = np.where(rim, min(255, snow[c] + 20), px[..., c])
    px[..., 3] = np.where(inside, 255, 0)
    if mist is not None:
        f = np.clip((yy - mist[0]) / max(1, H - mist[0]), 0, 1)
        for c in range(3):
            px[..., c] = px[..., c] * (1 - f * mist[2]) + mist[1][c] * f * mist[2]
    return Image.fromarray(px, "RGBA")


def make_peaks():
    W, H = 960, 380
    peaks = [(80, 150, 210), (250, 120, 170), (420, 190, 250), (610, 130, 180),
             (790, 170, 230), (930, 110, 160)]
    ys = ridge(W, 300, peaks, 10, 11)
    img = tileable_layer(W, H, ys, (58, 62, 104), (176, 188, 226), 46,
                         mist=(230, (120, 116, 170), 0.55))
    save(img, "platformer_peaks_far.png")

    W, H = 960, 340
    peaks = [(40, 170, 150), (230, 140, 120), (470, 200, 170), (700, 150, 130), (880, 160, 150)]
    ys = ridge(W, 250, peaks, 8, 23)
    img = tileable_layer(W, H, ys, (34, 36, 68), (120, 130, 176), 26,
                         mist=(250, (70, 66, 110), 0.35))
    d = ImageDraw.Draw(img)
    # pine silhouettes along the ridge base
    r = np.random.default_rng(5)
    x = 0
    while x < W:
        base = int(min(H - 1, ys[x] + r.integers(40, 80)))
        h = int(r.integers(26, 58))
        w = h // 3
        col = (20, 20, 42, 255)
        for k in range(3):
            top = base - h + k * h // 4
            ww = w * (k + 1) // 3 + 2
            d.polygon([(x, top), (x - ww, top + h // 3 + 4), (x + ww, top + h // 3 + 4)], fill=col)
        d.rectangle([x - 1, base - 4, x + 1, base + 6], fill=col)
        x += int(r.integers(22, 46))
    save(img, "platformer_peaks_mid.png")


def make_ruins():
    W, H = 960, 300
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    col = (24, 24, 50, 255)
    lite = (40, 40, 76, 255)
    snow = (118, 128, 172, 255)
    def tower(x, top, w, broken):
        d.rectangle([x, top, x + w, H], fill=col)
        d.rectangle([x, top, x + 3, H], fill=lite)
        if broken:
            d.polygon([(x, top), (x + w * 0.4, top + 10), (x + w * 0.6, top - 4), (x + w, top + 14), (x + w, top + 20), (x, top + 20)], fill=col)
        # snow cap
        d.rectangle([x - 2, top - 4, x + w + 2, top + 2], fill=snow)
        # window slits
        for wy in range(top + 30, H - 10, 46):
            d.rectangle([x + w // 2 - 3, wy, x + w // 2 + 3, wy + 16], fill=(12, 12, 28, 255))
    def arch(x0, x1, top):
        d.rectangle([x0, top, x1, H], fill=col)
        cx = (x0 + x1) / 2
        d.pieslice([x0 + 18, top + 30, x1 - 18, top + 30 + (x1 - x0 - 36)], 180, 360, fill=(0, 0, 0, 0))
        d.rectangle([x0 + 18, top + 30 + (x1 - x0 - 36) // 2, x1 - 18, H], fill=(0, 0, 0, 0))
        d.rectangle([x0 - 2, top - 4, x1 + 2, top + 2], fill=snow)
    tower(60, 120, 54, False)
    tower(150, 170, 40, True)
    arch(250, 380, 190)
    tower(470, 90, 62, True)
    d.rectangle([532, 210, 700, H], fill=col)
    d.rectangle([530, 206, 702, 212], fill=snow)
    for x in range(540, 700, 26):
        d.rectangle([x, 196, x + 12, 210], fill=col)
    tower(760, 140, 48, False)
    tower(860, 190, 70, True)
    save(img, "platformer_ruins.png")


# ---------------------------------------------------------------- terrain
def make_terrain():
    # atlas 4 columns x 2 rows of 32px tiles, drawn at 2x (64px) for detail
    T = 64
    img = Image.new("RGBA", (T * 4, T * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    r = np.random.default_rng(3)

    def masonry(ox, oy, base, mortar, lite):
        d.rectangle([ox, oy, ox + T - 1, oy + T - 1], fill=base)
        bh = 16
        for row in range(0, T, bh):
            d.line([ox, oy + row, ox + T, oy + row], fill=mortar, width=2)
            off = 0 if (row // bh) % 2 == 0 else 16
            for x in range(off, T + 1, 32):
                d.line([ox + x, oy + row, ox + x, oy + row + bh], fill=mortar, width=2)
            for x in range(off, T, 32):
                d.line([ox + x + 3, oy + row + 3, ox + x + 14, oy + row + 3], fill=lite)
        for i in range(18):
            x = int(r.integers(0, T)); y = int(r.integers(0, T))
            d.point((ox + x, oy + y), fill=mortar)

    stone = (52, 56, 84, 255)
    mortar = (30, 32, 54, 255)
    lite = (74, 80, 112, 255)
    snow = (222, 230, 246, 255)
    snow_sh = (168, 182, 216, 255)
    snow_deep = (128, 142, 186, 255)

    # (0,0) top surface with snow
    masonry(0, 0, stone, mortar, lite)
    d.rectangle([0, 0, T - 1, 9], fill=snow)
    for x in range(0, T, 8):
        d.ellipse([x - 2, 6, x + 10, 16 + (x // 8) % 2 * 3], fill=snow)
    d.rectangle([0, 15, T - 1, 17], fill=snow_sh)
    for x in range(2, T, 14):
        d.line([x, 18, x + 1, 24], fill=snow_deep, width=2)
    # (1,0) fill
    masonry(T, 0, (42, 45, 70, 255), (26, 28, 46, 255), (58, 62, 90, 255))
    # (2,0) deep fill darker
    masonry(2 * T, 0, (32, 34, 56, 255), (20, 21, 36, 255), (44, 47, 72, 255))
    # (3,0) wooden one-way bridge
    ox = 3 * T
    d.rectangle([ox, 0, ox + T - 1, 16], fill=(112, 78, 52, 255))
    d.rectangle([ox, 0, ox + T - 1, 3], fill=(226, 232, 246, 255))
    d.line([ox, 9, ox + T, 9], fill=(78, 52, 36, 255), width=2)
    for x in (10, 40):
        d.ellipse([ox + x, 5, ox + x + 3, 8], fill=(60, 40, 28, 255))
    d.polygon([(ox + 6, 16), (ox + 14, 16), (ox + 14, 30), (ox + 6, 26)], fill=(84, 58, 40, 255))
    d.polygon([(ox + 50, 16), (ox + 58, 16), (ox + 58, 26), (ox + 50, 30)], fill=(84, 58, 40, 255))
    # (0,1) crumble block
    ox, oy = 0, T
    d.rectangle([ox + 1, oy + 4, ox + T - 2, oy + T - 3], fill=(78, 74, 104, 255))
    d.rectangle([ox + 1, oy + 1, ox + T - 2, oy + 8], fill=snow)
    d.rectangle([ox + 1, oy + 4, ox + T - 2, oy + 6], fill=(236, 242, 252, 255))
    d.line([ox + 14, oy + 10, ox + 22, oy + 30, ox + 16, oy + 44, ox + 26, oy + T - 4], fill=(40, 38, 60, 255), width=2)
    d.line([ox + 44, oy + 9, ox + 38, oy + 26, ox + 48, oy + 40], fill=(40, 38, 60, 255), width=2)
    d.rectangle([ox + 1, oy + 4, ox + T - 2, oy + T - 3], outline=(120, 116, 150, 255), width=2)
    # (1,1) cliff face left edge highlight (wall)
    masonry(T, T, stone, mortar, lite)
    d.rectangle([T, T, T + 4, 2 * T - 1], fill=(96, 104, 140, 255))
    # (2,1) snow pile decoration (small drift) transparent bg
    ox, oy = 2 * T, T
    d.ellipse([ox + 2, oy + 36, ox + 62, oy + 64], fill=snow_sh)
    d.ellipse([ox + 6, oy + 32, ox + 56, oy + 58], fill=snow)
    # (3,1) hanging icicles strip
    ox, oy = 3 * T, T
    for i, x in enumerate(range(2, T - 4, 9)):
        L = 18 + (i * 13) % 30
        d.polygon([(ox + x, oy), (ox + x + 7, oy), (ox + x + 3, oy + L)], fill=(150, 196, 230, 230))
        d.line([ox + x + 2, oy + 2, ox + x + 3, oy + L - 4], fill=(220, 240, 255, 255))
    save(img, "platformer_terrain.png")


# ---------------------------------------------------------------- hero
FW, FH = 32, 40  # frame size (drawn at 1x pixel art, displayed ~1x)
# palette
OUTL = (28, 18, 40, 255)
SKIN = (246, 206, 176, 255)
SKIN_D = (214, 160, 140, 255)
COAT = (86, 62, 140, 255)
COAT_D = (58, 40, 100, 255)
COAT_L = (120, 92, 176, 255)
PANTS = (52, 48, 84, 255)
BOOT = (40, 30, 52, 255)
HOOD = (70, 50, 120, 255)
EYE = (30, 20, 40, 255)
PACK = (150, 96, 60, 255)


def hero_frame(pose, t):
    im = Image.new("RGBA", (FW, FH), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    # anchor: feet at y=38, centre x=16. Character faces right.
    bob = 0
    lean = 0
    if pose == "idle":
        bob = 1 if t == 1 else 0
    legs = "stand"
    arms = "down"
    if pose == "run":
        legs = ["run0", "run1", "run2", "run3"][t]
        arms = "swing" if t % 2 == 0 else "swing2"
        lean = 1
        bob = 1 if t in (1, 3) else 0
    if pose == "jump":
        legs = "jump"; arms = "up"
    if pose == "fall":
        legs = "fall"; arms = "out"
    if pose == "wall":
        legs = "wall"; arms = "wall"; lean = 2
    if pose == "dash":
        legs = "dash"; arms = "back"; lean = 3

    cx = 16 + lean
    fy = 38
    top = 8 + bob  # top of hood

    # legs
    if legs == "stand":
        d.rectangle([cx - 5, fy - 11, cx - 2, fy - 3], fill=PANTS)
        d.rectangle([cx + 1, fy - 11, cx + 4, fy - 3], fill=PANTS)
        d.rectangle([cx - 6, fy - 3, cx - 1, fy], fill=BOOT)
        d.rectangle([cx + 1, fy - 3, cx + 6, fy], fill=BOOT)
    elif legs in ("run0", "run2"):
        s = 1 if legs == "run0" else -1
        d.polygon([(cx - 3, fy - 11), (cx + 1, fy - 11), (cx + 5 * s, fy - 4), (cx + 2 * s, fy - 2)], fill=PANTS)
        d.polygon([(cx - 2, fy - 11), (cx + 2, fy - 11), (cx - 4 * s, fy - 3), (cx - 7 * s, fy - 4)], fill=PANTS)
        d.rectangle([cx + 3 * s - 2, fy - 3, cx + 3 * s + 3, fy], fill=BOOT)
        d.rectangle([cx - 6 * s - 2, fy - 4, cx - 6 * s + 2, fy - 1], fill=BOOT)
    elif legs in ("run1", "run3"):
        d.rectangle([cx - 4, fy - 11, cx - 1, fy - 3], fill=PANTS)
        d.rectangle([cx + 1, fy - 11, cx + 3, fy - 4], fill=PANTS)
        d.rectangle([cx - 5, fy - 3, cx, fy], fill=BOOT)
        d.rectangle([cx + 1, fy - 4, cx + 5, fy - 2], fill=BOOT)
    elif legs == "jump":
        d.rectangle([cx - 4, fy - 12, cx - 1, fy - 6], fill=PANTS)
        d.rectangle([cx + 1, fy - 12, cx + 4, fy - 8], fill=PANTS)
        d.rectangle([cx - 5, fy - 6, cx - 1, fy - 3], fill=BOOT)
        d.rectangle([cx + 2, fy - 8, cx + 6, fy - 5], fill=BOOT)
    elif legs == "fall":
        d.rectangle([cx - 5, fy - 11, cx - 2, fy - 2], fill=PANTS)
        d.rectangle([cx + 2, fy - 11, cx + 5, fy - 3], fill=PANTS)
        d.rectangle([cx - 6, fy - 2, cx - 1, fy], fill=BOOT)
        d.rectangle([cx + 2, fy - 3, cx + 7, fy - 1], fill=BOOT)
    elif legs == "wall":
        d.rectangle([cx, fy - 11, cx + 3, fy - 4], fill=PANTS)
        d.rectangle([cx - 3, fy - 10, cx, fy - 6], fill=PANTS)
        d.rectangle([cx + 1, fy - 4, cx + 5, fy - 1], fill=BOOT)
        d.rectangle([cx - 4, fy - 6, cx, fy - 3], fill=BOOT)
    elif legs == "dash":
        d.polygon([(cx - 2, fy - 12), (cx + 2, fy - 12), (cx - 6, fy - 5), (cx - 9, fy - 6)], fill=PANTS)
        d.polygon([(cx - 1, fy - 12), (cx + 3, fy - 12), (cx - 3, fy - 4), (cx - 6, fy - 4)], fill=PANTS)
        d.rectangle([cx - 11, fy - 7, cx - 6, fy - 4], fill=BOOT)
        d.rectangle([cx - 8, fy - 5, cx - 3, fy - 2], fill=BOOT)

    # backpack
    d.rectangle([cx - 9, top + 12, cx - 5, top + 21], fill=PACK)
    d.rectangle([cx - 9, top + 15, cx - 5, top + 16], fill=(100, 62, 40, 255))

    # torso coat
    d.polygon([(cx - 5, top + 11), (cx + 5, top + 11), (cx + 6, top + 23), (cx - 6, top + 23)], fill=COAT)
    d.rectangle([cx - 6, top + 21, cx + 6, top + 23], fill=COAT_D)
    d.line([cx + 3, top + 12, cx + 4, top + 20], fill=COAT_L)

    # arms
    if arms == "down":
        d.rectangle([cx + 4, top + 12, cx + 6, top + 20], fill=COAT_D)
        d.rectangle([cx + 4, top + 19, cx + 6, top + 21], fill=SKIN)
    elif arms in ("swing", "swing2"):
        s = 1 if arms == "swing" else -1
        d.line([cx + 2, top + 13, cx + 2 + 5 * s, top + 19], fill=COAT_D, width=3)
        d.rectangle([cx + 1 + 5 * s, top + 18, cx + 3 + 5 * s, top + 20], fill=SKIN)
    elif arms == "up":
        d.rectangle([cx + 4, top + 5, cx + 6, top + 14], fill=COAT_D)
        d.rectangle([cx + 4, top + 3, cx + 6, top + 5], fill=SKIN)
    elif arms == "out":
        d.line([cx + 3, top + 13, cx + 9, top + 10], fill=COAT_D, width=3)
        d.rectangle([cx + 8, top + 8, cx + 10, top + 10], fill=SKIN)
    elif arms == "wall":
        d.line([cx + 3, top + 13, cx + 7, top + 6], fill=COAT_D, width=3)
        d.rectangle([cx + 6, top + 4, cx + 8, top + 6], fill=SKIN)
    elif arms == "back":
        d.line([cx + 1, top + 13, cx - 6, top + 16], fill=COAT_D, width=3)

    # head + hood
    d.ellipse([cx - 6, top, cx + 6, top + 12], fill=HOOD)
    d.rectangle([cx - 1, top + 3, cx + 6, top + 10], fill=SKIN)  # face opening to the right
    d.point((cx + 4, top + 6), fill=EYE)
    d.point((cx + 4, top + 7), fill=EYE)
    d.point((cx + 6, top + 8), fill=SKIN_D)
    # hood trim
    d.line([cx - 1, top + 2, cx - 1, top + 11], fill=COAT_L)
    # scarf knot at neck (hair/scarf ribbon continues procedurally in Lua)
    d.rectangle([cx - 5, top + 11, cx + 3, top + 13], fill=(236, 110, 120, 255))

    # outline
    a = np.asarray(im).copy()
    alpha = a[..., 3] > 0
    edge = np.zeros_like(alpha)
    edge[1:, :] |= alpha[:-1, :]
    edge[:-1, :] |= alpha[1:, :]
    edge[:, 1:] |= alpha[:, :-1]
    edge[:, :-1] |= alpha[:, 1:]
    edge &= ~alpha
    a[edge] = OUTL
    return Image.fromarray(a, "RGBA")


def make_hero():
    poses = [("idle", 0), ("idle", 1), ("run", 0), ("run", 1), ("run", 2), ("run", 3),
             ("jump", 0), ("fall", 0), ("wall", 0), ("dash", 0)]
    sheet = Image.new("RGBA", (FW * len(poses), FH), (0, 0, 0, 0))
    for i, (p, t) in enumerate(poses):
        sheet.paste(hero_frame(p, t), (i * FW, 0))
    save(sheet, "platformer_hero.png")


# ---------------------------------------------------------------- props
def make_props():
    # cells of 32x32, 8 columns x 2 rows
    C = 32
    img = Image.new("RGBA", (C * 8, C * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # 0 spring idle, 1 spring compressed
    for i, comp in enumerate((0, 1)):
        ox = i * C
        top = 14 + comp * 8
        d.rectangle([ox + 3, 27, ox + 29, 31], fill=(60, 62, 90, 255))
        # coil
        for k in range(3 - comp):
            y = 25 - k * 4
            d.line([ox + 9, y, ox + 23, y - 2], fill=(190, 196, 220, 255), width=2)
        d.rectangle([ox + 2, top - 5, ox + 30, top], fill=(250, 196, 64, 255))
        d.rectangle([ox + 2, top - 5, ox + 30, top - 3], fill=(255, 236, 150, 255))
        d.rectangle([ox + 2, top - 1, ox + 30, top], fill=(190, 130, 40, 255))
        d.rectangle([ox + 2, top - 5, ox + 30, top], outline=(90, 60, 30, 255))

    # 2 crystal (emerald diamond)
    ox = 2 * C
    d.polygon([(ox + 16, 2), (ox + 27, 14), (ox + 16, 30), (ox + 5, 14)], fill=(60, 220, 150, 255))
    d.polygon([(ox + 16, 2), (ox + 16, 30), (ox + 5, 14)], fill=(36, 176, 126, 255))
    d.polygon([(ox + 16, 6), (ox + 22, 14), (ox + 16, 18), (ox + 10, 14)], fill=(170, 255, 214, 255))
    d.line([ox + 16, 2, ox + 27, 14, ox + 16, 30, ox + 5, 14, ox + 16, 2], fill=(210, 255, 236, 255))

    # 3 crystal outline (respawn ghost)
    ox = 3 * C
    d.line([ox + 16, 2, ox + 27, 14, ox + 16, 30, ox + 5, 14, ox + 16, 2], fill=(150, 240, 200, 200), width=1)

    # 4 strawberry with wings
    ox = 4 * C
    d.polygon([(ox + 8, 12), (ox + 1, 6), (ox + 3, 15), (ox + 9, 17)], fill=(236, 244, 255, 255))
    d.polygon([(ox + 24, 12), (ox + 31, 6), (ox + 29, 15), (ox + 23, 17)], fill=(236, 244, 255, 255))
    d.ellipse([ox + 8, 10, ox + 24, 29], fill=(226, 48, 70, 255))
    d.ellipse([ox + 10, 12, ox + 17, 20], fill=(246, 96, 110, 255))
    for (sx, sy) in [(13, 18), (18, 16), (16, 23), (20, 21), (12, 24)]:
        d.point((ox + sx, sy), fill=(255, 226, 140, 255))
    d.polygon([(ox + 16, 11), (ox + 10, 7), (ox + 14, 10), (ox + 16, 5), (ox + 18, 10), (ox + 22, 7)], fill=(70, 170, 90, 255))

    # 5 spikes up
    ox = 5 * C
    for x in range(0, 32, 8):
        d.polygon([(ox + x, 31), (ox + x + 4, 12), (ox + x + 8, 31)], fill=(176, 214, 240, 255))
        d.polygon([(ox + x + 4, 12), (ox + x + 8, 31), (ox + x + 5, 31)], fill=(110, 160, 206, 255))
        d.line([ox + x + 4, 14, ox + x + 3, 28], fill=(236, 248, 255, 255))
    d.rectangle([ox, 29, ox + 31, 31], fill=(70, 90, 130, 255))

    # 6 lantern
    ox = 6 * C
    d.rectangle([ox + 14, 0, ox + 17, 6], fill=(50, 44, 60, 255))
    d.polygon([(ox + 9, 8), (ox + 22, 8), (ox + 24, 12), (ox + 7, 12)], fill=(60, 52, 70, 255))
    d.rectangle([ox + 9, 12, ox + 22, 26], fill=(255, 196, 110, 255))
    d.rectangle([ox + 12, 15, ox + 19, 23], fill=(255, 240, 190, 255))
    d.rectangle([ox + 8, 26, ox + 23, 29], fill=(60, 52, 70, 255))
    d.line([ox + 15, 12, ox + 15, 26], fill=(90, 70, 60, 255))

    # 7 checkpoint flag (small pennant)
    ox = 7 * C
    d.rectangle([ox + 8, 2, ox + 10, 31], fill=(90, 80, 100, 255))
    d.polygon([(ox + 10, 3), (ox + 28, 8), (ox + 10, 14)], fill=(120, 220, 200, 255))

    # row 1: campfire frames (0,1), summit pennant, icicle hazard, snow puff, shard
    for i in range(2):
        ox, oy = i * C, C
        d.ellipse([ox + 4, oy + 25, ox + 28, oy + 31], fill=(70, 66, 84, 255))
        d.line([ox + 6, oy + 28, ox + 26, oy + 24], fill=(110, 76, 50, 255), width=3)
        d.line([ox + 6, oy + 24, ox + 26, oy + 28], fill=(90, 62, 42, 255), width=3)
        if i == 0:
            d.polygon([(ox + 16, oy + 6), (ox + 23, oy + 18), (ox + 20, oy + 26), (ox + 11, oy + 26), (ox + 9, oy + 17)], fill=(255, 150, 60, 255))
            d.polygon([(ox + 16, oy + 13), (ox + 20, oy + 21), (ox + 16, oy + 26), (ox + 12, oy + 21)], fill=(255, 226, 130, 255))
        else:
            d.polygon([(ox + 15, oy + 3), (ox + 22, oy + 16), (ox + 21, oy + 26), (ox + 10, oy + 26), (ox + 10, oy + 15)], fill=(255, 150, 60, 255))
            d.polygon([(ox + 16, oy + 12), (ox + 19, oy + 20), (ox + 16, oy + 26), (ox + 12, oy + 21)], fill=(255, 226, 130, 255))
    ox, oy = 2 * C, C
    d.rectangle([ox + 6, oy + 0, ox + 8, oy + 31], fill=(120, 100, 80, 255))
    d.polygon([(ox + 8, oy + 2), (ox + 30, oy + 4), (ox + 24, oy + 9), (ox + 30, oy + 14), (ox + 8, oy + 15)], fill=(240, 120, 90, 255))
    # icicle hanging (hazard)
    ox, oy = 3 * C, C
    d.polygon([(ox + 8, oy), (ox + 24, oy), (ox + 16, oy + 31)], fill=(160, 206, 236, 255))
    d.polygon([(ox + 16, oy), (ox + 24, oy), (ox + 16, oy + 31)], fill=(104, 156, 204, 255))
    d.line([ox + 13, oy + 2, ox + 15, oy + 22], fill=(236, 248, 255, 255))
    # shard
    ox, oy = 4 * C, C
    d.polygon([(ox + 16, oy + 8), (ox + 22, oy + 16), (ox + 16, oy + 24), (ox + 10, oy + 16)], fill=(120, 240, 190, 255))
    save(img, "platformer_props.png")


def make_cover():
    W, H = 640, 360
    sky = Image.open(OUT / "platformer_sky.png").convert("RGBA").resize((W, H))
    far = Image.open(OUT / "platformer_peaks_far.png").convert("RGBA")
    mid = Image.open(OUT / "platformer_peaks_mid.png").convert("RGBA")
    img = sky
    img.alpha_composite(far.resize((W, round(far.height * 0.64)), Image.LANCZOS), (0, 82))
    img.alpha_composite(mid.resize((W, round(mid.height * 0.72)), Image.LANCZOS), (0, 126))
    d = ImageDraw.Draw(img)
    # snowy cliff platform
    d.rectangle([0, 290, W, H], fill=(44, 47, 72, 255))
    d.rectangle([0, 282, W, 294], fill=(222, 230, 246, 255))
    for x in range(0, W, 40):
        d.line([x, 300, x, 316], fill=(30, 32, 54, 255), width=2)
    d.line([0, 316, W, 316], fill=(30, 32, 54, 255), width=2)
    hero = Image.open(OUT / "platformer_hero.png").convert("RGBA")
    fr = hero.crop((6 * FW, 0, 7 * FW, FH)).resize((FW * 3, FH * 3), Image.NEAREST)
    hero_y = 282 - 39 * 3
    # coral scarf trailing from the hero's neck
    neck_y = hero_y + 20 * 3
    d.line([(286, neck_y), (260, neck_y - 3), (237, neck_y + 5), (202, neck_y - 2)], fill=(236, 92, 110, 255), width=9, joint="curve")
    img.alpha_composite(fr, (250, hero_y))
    props = Image.open(OUT / "platformer_props.png").convert("RGBA")
    straw = props.crop((4 * 32, 0, 5 * 32, 32)).resize((64, 64), Image.NEAREST)
    img.alpha_composite(straw, (420, 200))
    cry = props.crop((2 * 32, 0, 3 * 32, 32)).resize((64, 64), Image.NEAREST)
    img.alpha_composite(cry, (120, 190))
    # title
    try:
        from PIL import ImageFont
        font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 44)
        small = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 18)
    except Exception:
        font = None; small = None
    d.text((34, 26), "SNOWBOUND", font=font, fill=(240, 244, 255, 255), stroke_width=3, stroke_fill=(20, 18, 40, 255))
    d.text((36, 82), "SNOW MOUNTAIN RUINS", font=small, fill=(220, 226, 250, 255), stroke_width=3, stroke_fill=(20, 18, 40, 255))
    save(img, "platformer_cover.png")


if __name__ == "__main__":
    make_sky()
    make_peaks()
    make_ruins()
    make_terrain()
    make_hero()
    make_props()
    make_cover()
