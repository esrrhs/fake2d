#!/usr/bin/env python3
"""Build the HD illustrated WINDMILL TRAIL art from chroma-key source paintings.

Sources (JPEG, magenta chroma background) live in tools/windmill_hd_src/:
  sky.jpg hills.jpg cover.jpg tower.jpg hero.jpg enemies.jpg props.jpg terrain.jpg

Outputs (linear-filtered HD art, RGBA PNG):
  assets/art/windmill_sky.png        2048x576  seamless sky (mirrored pair)
  assets/art/windmill_hills_far.png  2560x720  seamless keyed hills/windmills/aqueduct
  assets/art/windmill_hero.png       6 cols x 4 rows of 160px cells
        row 0 normal, row 1 powered (golden glow), row 2 / row 3 = mirrored copies
        columns: idle, run A, run B, jump rise, falling, victory
  assets/art/windmill_enemies.png    3 x 160px cells: beetle, bramble, wisp
  assets/art/windmill_props.png      8 x 160px cells: crate, chest, emblem, feather,
                                     barrel, used chest, vane (idle), vane (active)
  assets/art/windmill_terrain.png    HD terrain atlas (regions listed below)
  assets/art/windmill_tower.png      Grand Windmill Tower
  assets/art/windmill_sails.png      painterly canvas-and-timber sails
  assets/art/windmill_cover.png      800x450 launcher cover
  assets/art/windmill_fx.png         shadow ellipse, sunlight shaft, glow, rounded pill
  assets/w_tiles.png                 fully transparent (world is drawn from the HD atlas)

Terrain atlas regions (x, y, w, h), documented for windmill.lua:
  grass surface strip : (0, 0, 1024, 150)    soil top sits 50px below the region top
  subsoil fill        : (0, 160, 512, 160)
  wooden bridge strip : (0, 330, 1024, 92)   deck top sits 4px below the region top
  sandstone wall      : (530, 160, 480, 128)
  grass tuft          : (1024, 330, 120, 90)

Usage: python3 tools/make_windmill_hd_assets.py [--root REPO] [--src DIR]
"""
from __future__ import annotations

import argparse
import math
from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

# ---------------------------------------------------------------------------
# Chroma key: border flood fill + magenta-hue removal + spill suppression
# ---------------------------------------------------------------------------

def rgb_to_hsv(a: np.ndarray):
    a = a / 255.0
    mx = a.max(-1)
    mn = a.min(-1)
    d = mx - mn
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    h = np.zeros_like(mx)
    m = d > 1e-6
    rm = m & (mx == r)
    gm = m & (mx == g) & ~rm
    bm = m & (mx == b) & ~rm & ~gm
    h[rm] = ((g - b)[rm] / d[rm]) % 6
    h[gm] = ((b - r)[gm] / d[gm]) + 2
    h[bm] = ((r - g)[bm] / d[bm]) + 4
    h = h * 60.0
    s = np.where(mx > 1e-6, d / np.maximum(mx, 1e-6), 0)
    return h, s, mx


def dilate(mask: np.ndarray, n: int) -> np.ndarray:
    m = mask.copy()
    for _ in range(n):
        p = np.pad(m, 1)
        m = (p[1:-1, 1:-1] | p[:-2, 1:-1] | p[2:, 1:-1] | p[1:-1, :-2] | p[1:-1, 2:]
             | p[:-2, :-2] | p[:-2, 2:] | p[2:, :-2] | p[2:, 2:])
    return m


def erode(mask: np.ndarray, n: int) -> np.ndarray:
    return ~dilate(~mask, n)


def flood_from_border(cand: np.ndarray) -> np.ndarray:
    h, w = cand.shape
    bg = np.zeros((h, w), bool)
    dq: deque = deque()
    for x in range(w):
        for y in (0, h - 1):
            if cand[y, x] and not bg[y, x]:
                bg[y, x] = True
                dq.append((y, x))
    for y in range(h):
        for x in (0, w - 1):
            if cand[y, x] and not bg[y, x]:
                bg[y, x] = True
                dq.append((y, x))
    while dq:
        y, x = dq.popleft()
        for ny, nx in ((y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)):
            if 0 <= ny < h and 0 <= nx < w and cand[ny, nx] and not bg[ny, nx]:
                bg[ny, nx] = True
                dq.append((ny, nx))
    return bg


def components(mask: np.ndarray):
    h, w = mask.shape
    seen = np.zeros_like(mask)
    out = []
    ys, xs = np.nonzero(mask)
    for y0, x0 in zip(ys.tolist(), xs.tolist()):
        if seen[y0, x0]:
            continue
        q = deque([(y0, x0)])
        seen[y0, x0] = True
        pts = []
        while q:
            y, x = q.popleft()
            pts.append((y, x))
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    ny, nx = y + dy, x + dx
                    if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                        seen[ny, nx] = True
                        q.append((ny, nx))
        out.append(pts)
    return out


def key_magenta(path: Path, t_in=28.0, t_out=95.0, band=5, spill_thr=28.0,
                erode_px=1, keep_glow=False) -> Image.Image:
    src = np.asarray(Image.open(path).convert("RGB")).astype(np.float32)
    h, w, _ = src.shape
    border = np.concatenate([src[0], src[-1], src[:, 0], src[:, -1]])
    bg = np.median(border, 0)
    dist = np.sqrt(((src - bg) ** 2).sum(-1))
    hue, sat, _ = rgb_to_hsv(src)
    mag = ((hue >= 285) & (hue <= 338) & (sat >= 0.45)
           & (src[..., 1] < 0.55 * np.minimum(src[..., 0], src[..., 2])))
    cand = (dist < t_out) | mag
    bgmask = flood_from_border(cand)
    # Enclosed chroma holes (e.g. aqueduct arches) that match the key colour.
    bgmask |= (~bgmask) & (dist < t_in * 1.3) & mag

    alpha = np.ones((h, w), np.float32)
    soft = np.clip((dist - t_in) / (t_out - t_in), 0, 1)
    alpha[bgmask] = soft[bgmask]

    r, g, b = src[..., 0], src[..., 1], src[..., 2]
    spill = np.minimum(r, b) - g
    near = dilate(alpha < 0.5, band)
    fringe = near & (spill > spill_thr) & (hue >= 285) & (hue <= 345) & (alpha >= 0.5)
    alpha[fringe] = 0
    solid = alpha >= 0.5
    if erode_px > 0:
        keep = erode(solid, erode_px)
        alpha[solid & ~keep] = 0

    am = Image.fromarray((np.clip(alpha, 0, 1) * 255).astype(np.uint8))
    am = am.filter(ImageFilter.GaussianBlur(0.7))
    alpha = np.asarray(am).astype(np.float32) / 255.0

    # Edge colour decontamination: pull colours outward from the clean interior
    # so semi-transparent silhouette pixels never carry the key colour.
    col = src.copy()
    interior = erode(alpha >= 0.9, 2)
    known = interior.copy()
    fill = col.copy()
    for _ in range(band + 4):
        unknown = ~known
        if not unknown.any():
            break
        acc = np.zeros_like(fill)
        cnt = np.zeros((h, w), np.float32)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if dy == 0 and dx == 0:
                    continue
                ks = np.roll(np.roll(known, dy, 0), dx, 1)
                fs = np.roll(np.roll(fill, dy, 0), dx, 1)
                acc += fs * ks[..., None]
                cnt += ks
        upd = unknown & (cnt > 0)
        fill[upd] = acc[upd] / cnt[upd][..., None]
        known |= upd
    edge = (alpha > 0) & ~interior
    if keep_glow:
        # Keep painted glow colours, but only where they are not magenta.
        glow_ok = ~((spill > 20) & (hue >= 285) & (hue <= 345))
        edge = edge & ~glow_ok
    col[edge] = fill[edge]

    # Final despill on silhouette pixels that still lean magenta.
    rr, gg, bb = col[..., 0], col[..., 1], col[..., 2]
    sp = np.minimum(rr, bb) - gg
    hue2, _, _ = rgb_to_hsv(col)
    m = (alpha > 0) & (sp > 18) & (hue2 >= 285) & (hue2 <= 345) & dilate(alpha < 0.5, 3)
    col[..., 0] = np.where(m, gg + (rr - gg) * 0.15, rr)
    col[..., 2] = np.where(m, gg + (bb - gg) * 0.15, bb)

    # Drop detached magenta specks left by JPEG noise.
    vis = alpha > 0.15
    for pts in components(vis):
        if len(pts) < 60:
            ys = [p[0] for p in pts]
            xs = [p[1] for p in pts]
            cols = col[ys, xs]
            if float(np.median(np.minimum(cols[:, 0], cols[:, 2]) - cols[:, 1])) > 12:
                alpha[ys, xs] = 0

    out = np.dstack([np.clip(col, 0, 255), np.clip(alpha, 0, 1) * 255]).astype(np.uint8)
    out[out[..., 3] == 0, :3] = 0
    return Image.fromarray(out, "RGBA")


def drop_small(im: Image.Image, min_area: int) -> Image.Image:
    a = np.array(im)
    mask = a[..., 3] > 24
    for pts in components(mask):
        if len(pts) < min_area:
            ys = [p[0] for p in pts]
            xs = [p[1] for p in pts]
            a[ys, xs, 3] = 0
    return Image.fromarray(a, "RGBA")


def split_columns(im: Image.Image, expect: int, min_area=400):
    a = np.asarray(im)
    mask = a[..., 3] > 40
    cols = mask.sum(0)
    runs = []
    s = None
    gap = 0
    for i, v in enumerate(cols.tolist() + [0]):
        if v >= 2:
            if s is None:
                s = i
            gap = 0
        elif s is not None:
            gap += 1
            if gap > 6:
                runs.append((s, i - gap))
                s = None
    boxes = []
    for x0, x1 in runs:
        sub = mask[:, x0:x1 + 1]
        ys = np.nonzero(sub.any(1))[0]
        if sub.sum() < min_area:
            continue
        boxes.append((x0, int(ys[0]), x1 + 1, int(ys[-1]) + 1))
    if len(boxes) != expect:
        raise SystemExit(f"expected {expect} sprites, found {len(boxes)}: {boxes}")
    return boxes


def premul_resize(im: Image.Image, size) -> Image.Image:
    return im.convert("RGBa").resize(size, Image.LANCZOS).convert("RGBA")


def save_png(im: Image.Image, path: Path, colors: int | None = None):
    path.parent.mkdir(parents=True, exist_ok=True)
    if colors:
        q = im.quantize(colors=colors, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG)
        q.save(path, optimize=True)
    else:
        im.save(path, optimize=True)
    print(f"{path}  {im.size}  {path.stat().st_size/1024:.0f} KiB")


def mirror_pair(im: Image.Image) -> Image.Image:
    w, h = im.size
    out = Image.new(im.mode, (w * 2, h))
    out.paste(im, (0, 0))
    out.paste(im.transpose(Image.FLIP_LEFT_RIGHT), (w, 0))
    return out


# ---------------------------------------------------------------------------
# Painterly helpers for sails / vane / FX
# ---------------------------------------------------------------------------

def sails_texture(size=512) -> Image.Image:
    """Four lattice sails with cream canvas panels, timber frames and a brass hub."""
    ss = 2
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    c = S / 2
    for k in range(4):
        blade = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        d = ImageDraw.Draw(blade)
        # blade drawn pointing up, then rotated
        hub_gap = S * 0.035
        length = S * 0.45
        half_w = S * 0.052
        top = c - hub_gap - length
        bot = c - hub_gap
        # canvas backing
        d.rectangle([c - half_w, top, c + half_w, bot], fill=(232, 218, 186, 255))
        # subtle canvas shading
        d.rectangle([c - half_w, top, c - half_w + S * 0.012, bot], fill=(214, 196, 160, 255))
        d.rectangle([c + half_w - S * 0.010, top, c + half_w, bot], fill=(206, 188, 152, 255))
        # lattice
        line = (128, 92, 54, 255)
        cols = 3
        for i in range(1, cols):
            x = c - half_w + 2 * half_w * i / cols
            d.line([(x, top), (x, bot)], fill=line, width=ss * 2)
        rows = 8
        for i in range(1, rows):
            y = top + (bot - top) * i / rows
            d.line([(c - half_w, y), (c + half_w, y)], fill=line, width=ss * 2)
        # timber frame
        frame = (104, 70, 40, 255)
        fw = ss * 5
        d.rectangle([c - half_w, top, c + half_w, bot], outline=frame, width=fw)
        d.line([(c - half_w + fw, top + fw), (c - half_w + fw, bot - fw)], fill=(150, 108, 64, 255), width=ss)
        blade = blade.rotate(-45 - 90 * k, resample=Image.BICUBIC, center=(c, c))
        im.alpha_composite(blade)
    d = ImageDraw.Draw(im)
    # tail pole toward lower right is omitted; hub
    hub = S * 0.040
    d.ellipse([c - hub, c - hub, c + hub, c + hub], fill=(96, 64, 36, 255), outline=(56, 36, 20, 255), width=ss * 2)
    d.ellipse([c - hub * 0.48, c - hub * 0.48, c + hub * 0.48, c + hub * 0.48], fill=(222, 176, 84, 255))
    im = im.filter(ImageFilter.GaussianBlur(ss * 0.4))
    return premul_resize(im, (size, size))


def vane_sprite(active: bool, size=160) -> Image.Image:
    ss = 3
    S = size * ss
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx = S * 0.5
    wood = (124, 84, 48, 255)
    wood_d = (82, 54, 30, 255)
    # post
    d.rounded_rectangle([cx - S * 0.035, S * 0.30, cx + S * 0.035, S * 0.97], radius=S * 0.02,
                        fill=wood, outline=wood_d, width=ss * 2)
    d.line([(cx - S * 0.012, S * 0.34), (cx - S * 0.012, S * 0.94)], fill=(160, 116, 70, 255), width=ss * 2)
    # stone footing
    d.ellipse([cx - S * 0.16, S * 0.90, cx + S * 0.16, S * 0.995], fill=(150, 140, 122, 255), outline=(96, 88, 74, 255), width=ss)
    # cross arms
    d.line([(cx - S * 0.20, S * 0.40), (cx + S * 0.20, S * 0.40)], fill=wood_d, width=ss * 3)
    # arrow
    col = (246, 196, 72, 255) if active else (214, 206, 188, 255)
    edge = (150, 104, 30, 255) if active else (120, 110, 96, 255)
    y = S * 0.27
    d.polygon([(cx - S * 0.24, y), (cx + S * 0.14, y - S * 0.035), (cx + S * 0.14, y + S * 0.035)], fill=col, outline=edge)
    d.polygon([(cx + S * 0.12, y - S * 0.09), (cx + S * 0.27, y), (cx + S * 0.12, y + S * 0.09)], fill=col, outline=edge)
    # hub cap
    d.ellipse([cx - S * 0.045, S * 0.20, cx + S * 0.045, S * 0.29], fill=(232, 184, 80, 255), outline=wood_d, width=ss)
    if active:
        glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        gd = ImageDraw.Draw(glow)
        gd.ellipse([cx - S * 0.34, S * 0.08, cx + S * 0.34, S * 0.46], fill=(255, 214, 96, 110))
        glow = glow.filter(ImageFilter.GaussianBlur(S * 0.04))
        im = Image.alpha_composite(glow, im)
    return premul_resize(im, (size, size))


def fx_texture() -> Image.Image:
    # 512x256 atlas
    # shadow ellipse (0,0,128,64); shaft (128,0,128,256); glow (256,0,128,128);
    # rounded pill (384,0,128,64) corner radius 28; soft dot (256,128,64,64)
    im = Image.new("RGBA", (512, 256), (0, 0, 0, 0))
    sh = Image.new("RGBA", (128, 64), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sh)
    sd.ellipse([10, 12, 118, 52], fill=(28, 20, 12, 150))
    sh = sh.filter(ImageFilter.GaussianBlur(6))
    im.alpha_composite(sh, (0, 0))

    shaft = np.zeros((256, 128, 4), np.float32)
    yy, xx = np.mgrid[0:256, 0:128]
    across = np.clip(1 - np.abs(xx - 64) / 60.0, 0, 1) ** 1.6
    along = np.clip(1 - yy / 255.0, 0, 1) ** 1.2
    shaft[..., 0] = 255
    shaft[..., 1] = 236
    shaft[..., 2] = 180
    shaft[..., 3] = across * along * 255
    im.alpha_composite(Image.fromarray(shaft.astype(np.uint8), "RGBA"), (128, 0))

    glow = np.zeros((128, 128, 4), np.float32)
    yy, xx = np.mgrid[0:128, 0:128]
    rr = np.sqrt((xx - 64) ** 2 + (yy - 64) ** 2) / 62.0
    glow[..., 0] = 255
    glow[..., 1] = 214
    glow[..., 2] = 110
    glow[..., 3] = np.clip(1 - rr, 0, 1) ** 2.0 * 255
    im.alpha_composite(Image.fromarray(glow.astype(np.uint8), "RGBA"), (256, 0))

    pill = Image.new("RGBA", (128 * 3, 64 * 3), (0, 0, 0, 0))
    pd = ImageDraw.Draw(pill)
    pd.rounded_rectangle([2, 2, 128 * 3 - 3, 64 * 3 - 3], radius=28 * 3, fill=(255, 255, 255, 255))
    im.alpha_composite(pill.resize((128, 64), Image.LANCZOS), (384, 0))

    dot = np.zeros((64, 64, 4), np.float32)
    yy, xx = np.mgrid[0:64, 0:64]
    rr = np.sqrt((xx - 32) ** 2 + (yy - 32) ** 2) / 30.0
    dot[..., :3] = 255
    dot[..., 3] = np.clip(1 - rr, 0, 1) ** 1.5 * 255
    im.alpha_composite(Image.fromarray(dot.astype(np.uint8), "RGBA"), (256, 128))
    return im


def golden_variant(cell: Image.Image) -> Image.Image:
    a = np.asarray(cell).astype(np.float32)
    rgb = a[..., :3]
    alpha = a[..., 3]
    warm = rgb.copy()
    warm[..., 0] = np.clip(rgb[..., 0] * 1.08 + 18, 0, 255)
    warm[..., 1] = np.clip(rgb[..., 1] * 1.02 + 10, 0, 255)
    warm[..., 2] = np.clip(rgb[..., 2] * 0.82, 0, 255)
    body = Image.fromarray(np.dstack([warm, alpha]).astype(np.uint8), "RGBA")
    glow_a = Image.fromarray(alpha.astype(np.uint8)).filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(4))
    glow = Image.new("RGBA", cell.size, (255, 206, 84, 0))
    glow.putalpha(glow_a.point(lambda v: int(v * 0.75)))
    out = Image.alpha_composite(glow, body)
    return out


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=str(Path(__file__).resolve().parents[1]))
    ap.add_argument("--src", default=None)
    args = ap.parse_args()
    root = Path(args.root)
    src = Path(args.src) if args.src else root / "tools" / "windmill_hd_src"
    art = root / "assets" / "art"

    # --- sky (opaque), downscale a bit and mirror for a seamless wrap
    sky = Image.open(src / "sky.jpg").convert("RGB").resize((1024, 576), Image.LANCZOS)
    sky = mirror_pair(sky).convert("RGBA")
    save_png(sky, art / "windmill_sky.png")

    # --- hills
    hills = drop_small(key_magenta(src / "hills.jpg", band=4, erode_px=1), 40)
    hills = mirror_pair(hills)
    save_png(hills, art / "windmill_hills_far.png", colors=256)

    # --- cover
    cover = Image.open(src / "cover.jpg").convert("RGB").resize((800, 450), Image.LANCZOS).convert("RGBA")
    save_png(cover, art / "windmill_cover.png", colors=256)

    # --- tower
    tower = drop_small(key_magenta(src / "tower.jpg", band=5, erode_px=1), 60)
    bb = tower.getbbox()
    tower = tower.crop(bb)
    tw = 420
    th = round(tower.height * tw / tower.width)
    tower = premul_resize(tower, (tw, th))
    save_png(tower, art / "windmill_tower.png", colors=256)

    save_png(sails_texture(512), art / "windmill_sails.png", colors=128)

    # --- hero: 6 poses, feet aligned, 160px cells, 4 rows
    hero = drop_small(key_magenta(src / "hero.jpg", band=5, erode_px=1), 80)
    boxes = split_columns(hero, 6)
    cell = 160
    crops = [hero.crop(b) for b in boxes]
    max_h = max(c.height for c in crops)
    max_w = max(c.width for c in crops)
    scale = min((cell - 14) / max_h, (cell - 6) / max_w)
    sheet = Image.new("RGBA", (cell * 6, cell * 4), (0, 0, 0, 0))
    baseline = cell - 6
    for i, c in enumerate(crops):
        nw, nh = max(1, round(c.width * scale)), max(1, round(c.height * scale))
        s = premul_resize(c, (nw, nh))
        x = i * cell + (cell - nw) // 2
        y = baseline - nh
        sheet.alpha_composite(s, (x, y))
        g = golden_variant(s)
        sheet.alpha_composite(g, (x, cell + y))
        sheet.alpha_composite(s.transpose(Image.FLIP_LEFT_RIGHT), (x, 2 * cell + y))
        sheet.alpha_composite(g.transpose(Image.FLIP_LEFT_RIGHT), (x, 3 * cell + y))
    save_png(sheet, art / "windmill_hero.png", colors=256)

    # --- enemies: bottom aligned
    en = drop_small(key_magenta(src / "enemies.jpg", band=5, erode_px=1), 80)
    boxes = split_columns(en, 3)
    crops = [en.crop(b) for b in boxes]
    sheet = Image.new("RGBA", (cell * 3, cell), (0, 0, 0, 0))
    for i, c in enumerate(crops):
        sc = min((cell - 10) / c.height, (cell - 6) / c.width)
        nw, nh = round(c.width * sc), round(c.height * sc)
        s = premul_resize(c, (nw, nh))
        sheet.alpha_composite(s, (i * cell + (cell - nw) // 2, baseline - nh))
    save_png(sheet, art / "windmill_enemies.png", colors=256)

    # --- props: crate, chest, emblem, feather, barrel (+ used chest, vanes)
    pr = key_magenta(src / "props.jpg", band=4, erode_px=1, keep_glow=True)
    pr = drop_small(pr, 30)
    boxes = split_columns(pr, 5, min_area=300)
    crops = [pr.crop(b) for b in boxes]
    # feather glow: shift magenta-ish glow toward warm gold so no pink halo remains
    f = np.asarray(crops[3]).astype(np.float32)
    hue, sat, _ = rgb_to_hsv(f[..., :3])
    pink = (f[..., 3] > 0) & (hue >= 290) & (hue <= 350) & (sat > 0.25) & (f[..., 0] > f[..., 1] + 20)
    lum = f[..., :3].mean(-1)
    f[..., 0] = np.where(pink, np.clip(lum * 1.15 + 30, 0, 255), f[..., 0])
    f[..., 1] = np.where(pink, np.clip(lum * 1.0 + 10, 0, 255), f[..., 1])
    f[..., 2] = np.where(pink, np.clip(lum * 0.55, 0, 255), f[..., 2])
    crops[3] = Image.fromarray(f.astype(np.uint8), "RGBA")
    sheet = Image.new("RGBA", (cell * 8, cell), (0, 0, 0, 0))

    def place(c: Image.Image, i: int, fit=cell - 12):
        sc = min(fit / c.height, fit / c.width)
        nw, nh = max(1, round(c.width * sc)), max(1, round(c.height * sc))
        s = premul_resize(c, (nw, nh))
        sheet.alpha_composite(s, (i * cell + (cell - nw) // 2, cell - 6 - nh))

    for i, c in enumerate(crops):
        place(c, i)
    used = crops[1].copy()
    ua = np.asarray(used).astype(np.float32)
    gray = ua[..., :3].mean(-1, keepdims=True)
    ua[..., :3] = ua[..., :3] * 0.35 + gray * 0.65
    ua[..., :3] *= 0.78
    # dim the crystal to a spent slate tone
    ch, cs, _ = rgb_to_hsv(ua[..., :3])
    cyan = (ch > 160) & (ch < 210) & (cs > 0.25)
    for k in range(3):
        ua[..., k] = np.where(cyan, gray[..., 0] * 0.8, ua[..., k])
    place(Image.fromarray(ua.astype(np.uint8), "RGBA"), 5)
    sheet.alpha_composite(vane_sprite(False, cell), (6 * cell, 0))
    sheet.alpha_composite(vane_sprite(True, cell), (7 * cell, 0))
    save_png(sheet, art / "windmill_props.png", colors=256)

    # --- terrain atlas
    tr = drop_small(key_magenta(src / "terrain.jpg", band=4, erode_px=1), 60)
    a = np.asarray(tr)
    mask = a[..., 3] > 40
    rows = mask.sum(1)
    runs = []
    s = None
    for i, v in enumerate(rows.tolist() + [0]):
        if v >= 4 and s is None:
            s = i
        elif v < 4 and s is not None:
            if i - s > 20:
                runs.append((s, i))
            s = None
    if len(runs) != 3:
        raise SystemExit(f"terrain strips: {runs}")
    strips = []
    for y0, y1 in runs:
        sub = mask[y0:y1]
        xs = np.nonzero(sub.any(0))[0]
        strips.append(tr.crop((int(xs[0]), y0, int(xs[-1]) + 1, y1)))
    grass, bridge, stone = strips

    atlas = Image.new("RGBA", (1152, 448), (0, 0, 0, 0))
    # grass strip: scale to width 1024; locate soil top (where the strip becomes wide/solid)
    g = premul_resize(grass, (1024, round(grass.height * 1024 / grass.width)))
    ga = np.asarray(g)[..., 3] > 128
    frac = ga.mean(1)
    soil_top = int(np.argmax(frac > 0.92))
    atlas.alpha_composite(g, (0, 50 - soil_top))
    # subsoil: pebble band under the grass, mirrored for seamless repeat
    # deeper earth: the pebble band itself, tiled vertically at uniform scale
    band_top = soil_top + 48
    band = g.crop((40, band_top, 40 + 256, g.height - 2)).convert("RGBA")
    soil = Image.new("RGBA", (256, 160), (0, 0, 0, 0))
    yy = 0
    flip = False
    while yy < 160:
        b = band.transpose(Image.FLIP_TOP_BOTTOM) if flip else band
        soil.alpha_composite(b, (0, yy))
        yy += band.height - 2
        flip = not flip
    sa = np.asarray(soil).astype(np.float32)
    shade = np.linspace(1.0, 0.72, 160, dtype=np.float32)[:, None]
    sa[..., :3] *= shade[..., None]
    soil = Image.fromarray(sa.astype(np.uint8), "RGBA")
    atlas.alpha_composite(mirror_pair(soil), (0, 160))
    # bridge
    b = premul_resize(bridge, (1024, round(bridge.height * 1024 / bridge.width)))
    ba = np.asarray(b)[..., 3] > 128
    deck_top = int(np.argmax(ba.mean(1) > 0.9))
    atlas.alpha_composite(b, (0, 330 + 4 - deck_top))
    # sandstone wall block: middle portion, mirrored
    st = premul_resize(stone, (1024, round(stone.height * 1024 / stone.width)))
    stc = st.crop((200, 2, 440, st.height - 2)).resize((240, 128), Image.LANCZOS)
    atlas.alpha_composite(mirror_pair(stc), (530, 160))
    # grass tuft decoration from the grass strip top
    tuft = g.crop((300, 0, 420, max(8, soil_top + 6)))
    tuft = premul_resize(tuft, (120, round(tuft.height * 120 / tuft.width)))
    atlas.alpha_composite(tuft, (1024, 330 + 90 - tuft.height))
    save_png(atlas, art / "windmill_terrain.png", colors=256)
    print("grass soil_top", soil_top, "deck_top", deck_top, "grass h", g.height, "bridge h", b.height)

    save_png(fx_texture(), art / "windmill_fx.png")

    # transparent tileset: collision stays in windmill.json, visuals come from the HD atlas
    Image.new("RGBA", (256, 64), (0, 0, 0, 0)).save(root / "assets" / "w_tiles.png", optimize=True)
    print("assets/w_tiles.png transparent")


def build_slopes(root: Path) -> None:
    """Slope cells with grass following the diagonal and unstretched pebble soil."""
    at = Image.open(root / "assets" / "art" / "windmill_terrain.png").convert("RGBA")
    grass = at.crop((0, 0, 1024, 137))
    soil = at.crop((0, 160, 512, 320))
    W, H, ov, cell = 107, 470, 50, 107
    sheet = Image.new("RGBA", (W * 2, H), (0, 0, 0, 0))
    g = np.asarray(grass).astype(np.float32)
    for idx, direction in enumerate(("up", "down")):
        im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        tile = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        y = 0
        while y < H:
            x = 0
            while x < W:
                tile.alpha_composite(soil.crop((0, 0, min(512, W - x), min(160, H - y))), (x, y))
                x += 512
            y += 160
        m = np.zeros((H, W), np.uint8)
        for x in range(W):
            t = x / (W - 1)
            sy = ov + cell * (1 - t) if direction == "up" else ov + cell * t
            m[int(sy):, x] = 255
        ta = np.asarray(tile).copy()
        ta[..., 3] = np.minimum(ta[..., 3], m)
        im.alpha_composite(Image.fromarray(ta, "RGBA"))
        cap = np.zeros((H, W, 4), np.float32)
        for x in range(W):
            t = x / (W - 1)
            sy = ov + cell * (1 - t) if direction == "up" else ov + cell * t
            srcx = int((x * 3 + idx * 311) % 1024)
            for yy in range(137):
                dy = int(round(sy - 50 + yy))
                if 0 <= dy < H and g[yy, srcx, 3] > 0:
                    cap[dy, x] = g[yy, srcx]
        im.alpha_composite(Image.fromarray(cap.astype(np.uint8), "RGBA"))
        sheet.alpha_composite(im, (idx * W, 0))
    save_png(sheet, root / "assets" / "art" / "windmill_slopes.png", colors=256)
    print(root / "assets" / "art" / "windmill_slopes.png", sheet.size)


if __name__ == "__main__":
    main()
    build_slopes(Path(__file__).resolve().parents[1])
