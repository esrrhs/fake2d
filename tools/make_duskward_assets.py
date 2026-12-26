#!/usr/bin/env python3
"""Generate original DUSKWARD skeletal rig, sprite sheet, and environment art.

Outputs:
  assets/skeleton/duskward_walker.png
  assets/skeleton/duskward_walker.json
  assets/art/duskward_bg.png
  assets/art/duskward_cover.png
  assets/art/duskward_ground.png
  assets/art/duskward_tree.png
  assets/art/duskward_ruin.png
  assets/art/duskward_rope.png
  assets/art/duskward_water.png
"""
from __future__ import annotations

import json
import math
import os
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_rgba(c0, c1, t: float):
    return tuple(int(round(lerp(c0[i], c1[i], t))) for i in range(4))


# ---------------------------------------------------------------------------
# 1. Skeletal Character Sheet: assets/skeleton/duskward_walker.png (1024x512)
#    2x supersampled per 128x128 cell for crisp anti-aliased silhouettes.
# ---------------------------------------------------------------------------
CELL = 128
SS = 2  # supersample factor
SC = CELL * SS

BODY_DARK = (16, 21, 34, 255)
BODY_MID = (26, 35, 54, 255)
BODY_LIGHT = (40, 54, 80, 255)
CLOAK_DARK = (24, 38, 58, 255)
CLOAK_MID = (36, 56, 84, 255)
RIM_COOL = (150, 196, 232, 235)
RIM_WARM = (238, 178, 92, 215)
EYE_GLOW = (225, 246, 255, 255)
EYE_HALO = (140, 210, 245, 130)
BRASS = (182, 138, 66, 255)
LANTERN_FRAME = (22, 26, 36, 255)
LANTERN_CORE = (255, 206, 108, 255)
LANTERN_HOT = (255, 246, 210, 255)
BOOT_DARK = (14, 18, 28, 255)


def make_cell(draw_fn) -> Image.Image:
    im = Image.new("RGBA", (SC, SC), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    draw_fn(im, d)
    return im.resize((CELL, CELL), Image.Resampling.LANCZOS)


def draw_torso(im, d):
    cx, cy = SC // 2, SC // 2
    # Traveler coat silhouette (upright)
    poly = [
        (cx - 34, cy - 66),
        (cx + 32, cy - 66),
        (cx + 42, cy - 16),
        (cx + 48, cy + 56),
        (cx - 46, cy + 58),
        (cx - 38, cy - 12),
    ]
    d.polygon(poly, fill=BODY_MID)
    # Inner shading
    inner = [
        (cx - 24, cy - 58),
        (cx + 22, cy - 58),
        (cx + 30, cy + 48),
        (cx - 34, cy + 48),
    ]
    d.polygon(inner, fill=BODY_DARK)
    # Collar / scarf wrap
    d.rounded_rectangle((cx - 38, cy - 76, cx + 36, cy - 48), radius=14, fill=CLOAK_MID)
    # Cool moonlit rim on back (left) edge
    d.line([(cx - 34, cy - 66), (cx - 38, cy - 12), (cx - 46, cy + 56)], fill=RIM_COOL, width=7)
    d.line([(cx - 36, cy - 72), (cx + 32, cy - 72)], fill=RIM_COOL, width=5)
    # Warm lantern catchlight on front (right) edge
    d.line([(cx + 32, cy - 58), (cx + 42, cy - 14), (cx + 46, cy + 48)], fill=RIM_WARM, width=5)
    # Belt + brass buckle
    d.rounded_rectangle((cx - 40, cy + 12, cx + 42, cy + 28), radius=5, fill=(18, 22, 32, 255))
    d.rounded_rectangle((cx + 6, cy + 10, cx + 24, cy + 30), radius=4, fill=BRASS)


def draw_head(im, d):
    cx, cy = SC // 2, SC // 2 + 8
    # Tousled twilight hair tufts on back/top
    tufts = [
        [(cx - 58, cy - 18), (cx - 82, cy - 36), (cx - 42, cy - 44)],
        [(cx - 44, cy - 46), (cx - 64, cy - 76), (cx - 18, cy - 64)],
        [(cx - 18, cy - 62), (cx - 14, cy - 88), (cx + 16, cy - 62)],
        [(cx + 12, cy - 60), (cx + 34, cy - 76), (cx + 42, cy - 44)],
        [(cx - 62, cy + 6), (cx - 78, cy + 18), (cx - 48, cy + 26)],
    ]
    for t in tufts:
        d.polygon(t, fill=BODY_DARK)
    # Skull
    d.ellipse((cx - 58, cy - 62, cx + 56, cy + 50), fill=BODY_DARK)
    # Slight hood/cheek volume
    d.ellipse((cx - 48, cy - 52, cx + 48, cy + 42), fill=BODY_MID)
    # Cool rim arc along top-back
    d.arc((cx - 60, cy - 64, cx + 56, cy + 50), start=155, end=310, fill=RIM_COOL, width=7)
    # Warm subtle chin/brow catchlight on right
    d.arc((cx - 54, cy - 58, cx + 56, cy + 48), start=-35, end=40, fill=RIM_WARM, width=4)


def draw_eyes_open(im, d):
    cx, cy = SC // 2 + 18, SC // 2 + 4
    # Soft glow layer
    glow = Image.new("RGBA", (SC, SC), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow, "RGBA")
    gd.ellipse((cx - 26, cy - 16, cx + 2, cy + 14), fill=EYE_HALO)
    gd.ellipse((cx + 8, cy - 15, cx + 34, cy + 13), fill=EYE_HALO)
    glow = glow.filter(ImageFilter.GaussianBlur(radius=7))
    im.alpha_composite(glow)
    # Crisp bright eye cores
    d.ellipse((cx - 20, cy - 10, cx - 4, cy + 8), fill=EYE_GLOW)
    d.ellipse((cx + 14, cy - 9, cx + 28, cy + 7), fill=EYE_GLOW)


def draw_eyes_blink(im, d):
    cx, cy = SC // 2 + 18, SC // 2 + 6
    d.arc((cx - 22, cy - 6, cx - 2, cy + 10), start=10, end=170, fill=EYE_GLOW, width=5)
    d.arc((cx + 12, cy - 5, cx + 30, cy + 9), start=10, end=170, fill=EYE_GLOW, width=5)


def draw_cloak_upper(im, d):
    # Horizontal along +x (pivot at left x=28, cy=SC//2)
    cy = SC // 2
    poly = [
        (24, cy - 28),
        (SC - 20, cy - 42),
        (SC - 12, cy + 38),
        (24, cy + 26),
    ]
    d.polygon(poly, fill=CLOAK_MID)
    d.polygon([(36, cy - 16), (SC - 26, cy - 26), (SC - 20, cy + 24), (36, cy + 16)], fill=CLOAK_DARK)
    d.line([(26, cy - 28), (SC - 20, cy - 42)], fill=RIM_COOL, width=6)


def draw_cloak_lower(im, d):
    # Horizontal tapered flowing tail along +x
    cy = SC // 2
    poly = [
        (20, cy - 38),
        (SC - 30, cy - 22),
        (SC - 10, cy - 6),
        (SC - 42, cy + 6),
        (SC - 16, cy + 22),
        (SC - 46, cy + 36),
        (20, cy + 36),
    ]
    d.polygon(poly, fill=CLOAK_MID)
    d.polygon([(30, cy - 22), (SC - 46, cy - 10), (SC - 54, cy + 20), (30, cy + 22)], fill=CLOAK_DARK)
    d.line([(22, cy - 38), (SC - 30, cy - 22), (SC - 10, cy - 6)], fill=RIM_COOL, width=6)


def draw_arm_upper(im, d):
    # Horizontal along +x: pivot at x=36, distal at x=SC-32
    cy = SC // 2
    d.rounded_rectangle((28, cy - 24, SC - 26, cy + 24), radius=22, fill=BODY_MID)
    d.rounded_rectangle((36, cy - 16, SC - 34, cy + 16), radius=14, fill=BODY_DARK)
    d.line([(42, cy - 23), (SC - 38, cy - 23)], fill=RIM_COOL, width=5)


def draw_arm_lower(im, d):
    # Horizontal forearm + cuff + hand along +x
    cy = SC // 2
    d.rounded_rectangle((26, cy - 20, SC - 48, cy + 20), radius=18, fill=BODY_MID)
    # Cuff
    d.rounded_rectangle((SC - 68, cy - 22, SC - 46, cy + 22), radius=6, fill=CLOAK_MID)
    # Gloved hand
    d.ellipse((SC - 54, cy - 18, SC - 18, cy + 18), fill=BODY_DARK)
    d.line([(36, cy - 19), (SC - 56, cy - 19)], fill=RIM_COOL, width=5)
    d.arc((SC - 54, cy - 18, SC - 18, cy + 18), start=-60, end=60, fill=RIM_WARM, width=5)


def draw_leg_upper(im, d):
    # Horizontal thigh along +x
    cy = SC // 2
    d.rounded_rectangle((24, cy - 28, SC - 24, cy + 28), radius=24, fill=BODY_MID)
    d.rounded_rectangle((34, cy - 18, SC - 34, cy + 18), radius=16, fill=BODY_DARK)
    d.line([(40, cy - 26), (SC - 36, cy - 26)], fill=RIM_COOL, width=5)


def draw_leg_lower(im, d):
    # Horizontal shin along +x, boot at right end pointing -y (so when bone rot=90 pointing down, boot toe points +x!)
    cy = SC // 2
    d.rounded_rectangle((24, cy - 20, SC - 48, cy + 20), radius=16, fill=BODY_MID)
    # Boot ankle & toe (toe points toward -y in local bone space => +x when hanging down at rot=90)
    boot = [
        (SC - 66, cy - 22),
        (SC - 22, cy - 22),
        (SC - 18, cy - 48),  # toe tip pointing toward -y
        (SC - 44, cy - 44),
        (SC - 54, cy - 22),
    ]
    d.rounded_rectangle((SC - 68, cy - 24, SC - 20, cy + 24), radius=12, fill=BOOT_DARK)
    d.polygon(boot, fill=BOOT_DARK)
    d.line([(36, cy - 19), (SC - 58, cy - 19)], fill=RIM_COOL, width=5)
    d.line([(SC - 22, cy - 22), (SC - 18, cy - 48)], fill=RIM_COOL, width=4)


def draw_lantern(im, d):
    # Horizontal along +x: handle ring at left (x=28), lantern body hanging toward +x
    cy = SC // 2
    # Warm glow aura baked softly into sprite
    glow = Image.new("RGBA", (SC, SC), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow, "RGBA")
    gd.ellipse((78, cy - 66, 214, cy + 66), fill=(255, 178, 72, 115))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=16))
    im.alpha_composite(glow)

    # Bail ring + stem
    d.ellipse((20, cy - 18, 56, cy + 18), outline=LANTERN_FRAME, width=7)
    d.line([(54, cy), (84, cy)], fill=LANTERN_FRAME, width=8)
    # Top cap
    d.polygon([(80, cy - 36), (104, cy - 24), (104, cy + 24), (80, cy + 36)], fill=LANTERN_FRAME)
    # Glowing glass chamber
    d.rounded_rectangle((100, cy - 32, 186, cy + 32), radius=12, fill=LANTERN_CORE)
    d.ellipse((118, cy - 20, 170, cy + 20), fill=LANTERN_HOT)
    # Iron cage bars
    d.rounded_rectangle((98, cy - 34, 188, cy + 34), radius=12, outline=LANTERN_FRAME, width=7)
    d.line([(100, cy - 12), (186, cy - 12)], fill=LANTERN_FRAME, width=5)
    d.line([(100, cy + 12), (186, cy + 12)], fill=LANTERN_FRAME, width=5)
    # Bottom base finial
    d.polygon([(186, cy - 30), (208, cy - 16), (208, cy + 16), (186, cy + 30)], fill=LANTERN_FRAME)
    d.ellipse((204, cy - 9, 222, cy + 9), fill=BRASS)


def draw_shadow_base(im, d):
    glow = Image.new("RGBA", (SC, SC), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow, "RGBA")
    gd.ellipse((20, SC // 2 - 28, SC - 20, SC // 2 + 28), fill=(5, 8, 14, 155))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=14))
    im.alpha_composite(glow)


def build_skeleton_sheet() -> None:
    sheet = Image.new("RGBA", (CELL * 8, CELL * 2), (0, 0, 0, 0))
    parts = [
        ("torso", 0, 0, draw_torso),
        ("head", 1, 0, draw_head),
        ("eyes_open", 2, 0, draw_eyes_open),
        ("eyes_blink", 3, 0, draw_eyes_blink),
        ("cloak_upper", 4, 0, draw_cloak_upper),
        ("cloak_lower", 5, 0, draw_cloak_lower),
        ("arm_upper", 6, 0, draw_arm_upper),
        ("arm_lower", 7, 0, draw_arm_lower),
        ("leg_upper", 0, 1, draw_leg_upper),
        ("leg_lower", 1, 1, draw_leg_lower),
        ("lantern", 2, 1, draw_lantern),
        ("shadow_base", 3, 1, draw_shadow_base),
    ]
    for _name, gx, gy, fn in parts:
        sheet.paste(make_cell(fn), (gx * CELL, gy * CELL))

    out_png = ROOT / "assets" / "skeleton" / "duskward_walker.png"
    out_png.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_png)

    # Build Spine-compatible JSON rig for SkeletonSystem
    regions = [
        {"name": name, "x": gx * CELL, "y": gy * CELL, "w": CELL, "h": CELL}
        for name, gx, gy, _ in parts
    ]

    bones = [
        {"name": "root"},
        {"name": "pelvis", "parent": "root", "x": 0, "y": -34},
        {"name": "torso", "parent": "pelvis", "x": 0, "y": -14, "length": 22},
        {"name": "cloak_upper", "parent": "torso", "x": -6, "y": -11, "rot": 122, "length": 18},
        {"name": "cloak_lower", "parent": "cloak_upper", "x": 16, "y": 0, "rot": -10, "length": 20},
        {"name": "head", "parent": "torso", "x": 1, "y": -20, "length": 16},
        {"name": "arm_back_upper", "parent": "torso", "x": -5, "y": -10, "rot": 102, "length": 14},
        {"name": "arm_back_lower", "parent": "arm_back_upper", "x": 13, "y": 0, "rot": -14, "length": 13},
        {"name": "arm_front_upper", "parent": "torso", "x": 5, "y": -10, "rot": 66, "length": 14},
        {"name": "arm_front_lower", "parent": "arm_front_upper", "x": 13, "y": 0, "rot": -48, "length": 13},
        {"name": "lantern", "parent": "arm_front_lower", "x": 13, "y": 1, "rot": 72, "length": 18},
        {"name": "leg_back_upper", "parent": "pelvis", "x": -3, "y": 1, "rot": 94, "length": 15},
        {"name": "leg_back_lower", "parent": "leg_back_upper", "x": 14, "y": 0, "rot": -4, "length": 15},
        {"name": "leg_front_upper", "parent": "pelvis", "x": 3, "y": 1, "rot": 86, "length": 15},
        {"name": "leg_front_lower", "parent": "leg_front_upper", "x": 14, "y": 0, "rot": 4, "length": 15},
    ]

    attachments = [
        {"name": "shadow_base", "region": "shadow_base", "w": 54, "h": 18, "ox": 0, "oy": -2},
        {"name": "cloak_upper", "region": "cloak_upper", "w": 30, "h": 26, "ox": 10, "oy": 0},
        {"name": "cloak_lower", "region": "cloak_lower", "w": 32, "h": 26, "ox": 11, "oy": 0},
        {"name": "arm_upper", "region": "arm_upper", "w": 22, "h": 22, "ox": 7, "oy": 0},
        {"name": "arm_lower", "region": "arm_lower", "w": 22, "h": 22, "ox": 7, "oy": 0},
        {"name": "leg_upper", "region": "leg_upper", "w": 24, "h": 24, "ox": 8, "oy": 0},
        {"name": "leg_lower", "region": "leg_lower", "w": 25, "h": 25, "ox": 8, "oy": -1},
        {"name": "torso", "region": "torso", "w": 40, "h": 42, "ox": 0, "oy": 0},
        {"name": "head", "region": "head", "w": 34, "h": 34, "ox": 0, "oy": -5},
        {"name": "eyes_open", "region": "eyes_open", "w": 34, "h": 34, "ox": 0, "oy": -5},
        {"name": "eyes_blink", "region": "eyes_blink", "w": 34, "h": 34, "ox": 0, "oy": -5},
        {"name": "lantern", "region": "lantern", "w": 32, "h": 32, "ox": 10, "oy": 0},
    ]

    # Slot draw order (back to front)
    slots = [
        {"name": "shadow_slot", "bone": "root", "attachment": "shadow_base"},
        {"name": "cloak_lower_slot", "bone": "cloak_lower", "attachment": "cloak_lower"},
        {"name": "cloak_upper_slot", "bone": "cloak_upper", "attachment": "cloak_upper"},
        {"name": "arm_back_upper_slot", "bone": "arm_back_upper", "attachment": "arm_upper"},
        {"name": "arm_back_lower_slot", "bone": "arm_back_lower", "attachment": "arm_lower"},
        {"name": "leg_back_upper_slot", "bone": "leg_back_upper", "attachment": "leg_upper"},
        {"name": "leg_back_lower_slot", "bone": "leg_back_lower", "attachment": "leg_lower"},
        {"name": "torso_slot", "bone": "torso", "attachment": "torso"},
        {"name": "leg_front_upper_slot", "bone": "leg_front_upper", "attachment": "leg_upper"},
        {"name": "leg_front_lower_slot", "bone": "leg_front_lower", "attachment": "leg_lower"},
        {"name": "head_slot", "bone": "head", "attachment": "head"},
        {"name": "eyes_slot", "bone": "head", "attachment": "eyes_open",
         "attachments": [{"name": "eyes_open"}, {"name": "eyes_blink"}]},
        {"name": "lantern_slot", "bone": "lantern", "attachment": "lantern"},
        {"name": "arm_front_upper_slot", "bone": "arm_front_upper", "attachment": "arm_upper"},
        {"name": "arm_front_lower_slot", "bone": "arm_front_lower", "attachment": "arm_lower"},
    ]

    EASE = [0.42, 0.0, 0.58, 1.0]

    def rot_keys(pairs):
        out = []
        for i, (t, deg) in enumerate(pairs):
            k = {"time": t, "angle": deg}
            if i < len(pairs) - 1:
                k["curve"] = EASE
            out.append(k)
        return out

    def tr_keys(triples):
        out = []
        for i, (t, x, y) in enumerate(triples):
            k = {"time": t, "x": x, "y": y}
            if i < len(triples) - 1:
                k["curve"] = EASE
            out.append(k)
        return out

    # Redesigned expressive clips. NOTE: SkeletonSystem rotation keys are
    # ABSOLUTE local bone angles and translate keys are ABSOLUTE local
    # positions (they replace the setup pose), so every clip keys the
    # pelvis at its setup height (-34) and every limb at its real angle.
    # Boot soles land at local y = 0 in idle / walk / run contact poses.
    animations = {
        "idle": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -34.0), (1.2, 0.0, -35.4), (2.4, 0.0, -34.0)])},
                "torso": {"rotate": rot_keys([(0, 1.0), (1.2, 3.0), (2.4, 1.0)])},
                "head": {"rotate": rot_keys([(0, -2.0), (1.2, -4.0), (2.4, -2.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 128.0), (0.8, 134.0), (1.6, 124.0), (2.4, 128.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, -6.0), (1.0, 4.0), (1.8, -10.0), (2.4, -6.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 100.0), (1.2, 103.0), (2.4, 100.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -12.0), (1.2, -15.0), (2.4, -12.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 62.0), (1.2, 60.0), (2.4, 62.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -38.0), (1.2, -36.0), (2.4, -38.0)])},
                "lantern": {"rotate": rot_keys([(0, 62.0), (0.9, 66.0), (1.8, 60.0), (2.4, 62.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 86.0), (2.4, 86.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 4.0), (2.4, 4.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 94.0), (2.4, 94.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, -4.0), (2.4, -4.0)])},
            },
            "slots": {
                "eyes_slot": {
                    "attachment": [
                        {"time": 0.0, "name": "eyes_open"},
                        {"time": 1.68, "name": "eyes_blink"},
                        {"time": 1.82, "name": "eyes_open"},
                        {"time": 2.4, "name": "eyes_open"},
                    ]
                }
            },
        },
        "walk": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -33.4), (0.1, 0.0, -32.4), (0.2, 0.0, -33.8), (0.3, 0.0, -35.2), (0.4, 0.0, -33.4), (0.5, 0.0, -32.4), (0.6, 0.0, -33.8), (0.7, 0.0, -35.2), (0.8, 0.0, -33.4)])},
                "torso": {"rotate": rot_keys([(0, 5.0), (0.1, 6.0), (0.2, 5.0), (0.3, 4.0), (0.4, 5.0), (0.5, 6.0), (0.6, 5.0), (0.7, 4.0), (0.8, 5.0)])},
                "head": {"rotate": rot_keys([(0, -3.0), (0.1, -4.0), (0.2, -3.0), (0.3, -2.0), (0.4, -3.0), (0.5, -4.0), (0.6, -3.0), (0.7, -2.0), (0.8, -3.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 138.0), (0.1, 144.0), (0.2, 140.0), (0.3, 134.0), (0.4, 138.0), (0.5, 144.0), (0.6, 140.0), (0.7, 134.0), (0.8, 138.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 4.0), (0.1, 12.0), (0.2, 6.0), (0.3, -2.0), (0.4, 4.0), (0.5, 12.0), (0.6, 6.0), (0.7, -2.0), (0.8, 4.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 62.0), (0.1, 72.0), (0.2, 88.0), (0.3, 104.0), (0.4, 118.0), (0.5, 104.0), (0.6, 86.0), (0.7, 66.0), (0.8, 62.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 4.0), (0.1, 22.0), (0.2, 6.0), (0.3, 4.0), (0.4, 30.0), (0.5, 62.0), (0.6, 48.0), (0.7, 18.0), (0.8, 4.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 118.0), (0.1, 104.0), (0.2, 86.0), (0.3, 66.0), (0.4, 62.0), (0.5, 72.0), (0.6, 88.0), (0.7, 104.0), (0.8, 118.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 30.0), (0.1, 62.0), (0.2, 48.0), (0.3, 18.0), (0.4, 4.0), (0.5, 22.0), (0.6, 6.0), (0.7, 4.0), (0.8, 30.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 122.0), (0.1, 112.0), (0.2, 100.0), (0.3, 88.0), (0.4, 80.0), (0.5, 88.0), (0.6, 100.0), (0.7, 112.0), (0.8, 122.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -22.0), (0.1, -18.0), (0.2, -14.0), (0.3, -12.0), (0.4, -10.0), (0.5, -12.0), (0.6, -14.0), (0.7, -18.0), (0.8, -22.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 58.0), (0.1, 60.0), (0.2, 63.0), (0.3, 66.0), (0.4, 68.0), (0.5, 66.0), (0.6, 63.0), (0.7, 60.0), (0.8, 58.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -36.0), (0.1, -34.0), (0.2, -38.0), (0.3, -42.0), (0.4, -44.0), (0.5, -42.0), (0.6, -38.0), (0.7, -34.0), (0.8, -36.0)])},
                "lantern": {"rotate": rot_keys([(0, 60.0), (0.1, 66.0), (0.2, 62.0), (0.3, 56.0), (0.4, 60.0), (0.5, 66.0), (0.6, 62.0), (0.7, 56.0), (0.8, 60.0)])},
            },
        },
        "run": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -33.0), (0.07, 0.0, -31.6), (0.14, 0.0, -35.0), (0.21, 0.0, -36.6), (0.28, 0.0, -33.0), (0.35, 0.0, -31.6), (0.42, 0.0, -35.0), (0.49, 0.0, -36.6), (0.56, 0.0, -33.0)])},
                "torso": {"rotate": rot_keys([(0, 16.0), (0.07, 18.0), (0.14, 16.0), (0.21, 14.0), (0.28, 16.0), (0.35, 18.0), (0.42, 16.0), (0.49, 14.0), (0.56, 16.0)])},
                "head": {"rotate": rot_keys([(0, -10.0), (0.07, -11.0), (0.14, -10.0), (0.21, -9.0), (0.28, -10.0), (0.35, -11.0), (0.42, -10.0), (0.49, -9.0), (0.56, -10.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 150.0), (0.07, 156.0), (0.14, 150.0), (0.21, 146.0), (0.28, 150.0), (0.35, 156.0), (0.42, 150.0), (0.49, 146.0), (0.56, 150.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 14.0), (0.07, 22.0), (0.14, 14.0), (0.21, 8.0), (0.28, 14.0), (0.35, 22.0), (0.42, 14.0), (0.49, 8.0), (0.56, 14.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 48.0), (0.07, 62.0), (0.14, 86.0), (0.21, 112.0), (0.28, 132.0), (0.35, 112.0), (0.42, 84.0), (0.49, 56.0), (0.56, 48.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 10.0), (0.07, 34.0), (0.14, 10.0), (0.21, 8.0), (0.28, 60.0), (0.35, 100.0), (0.42, 80.0), (0.49, 30.0), (0.56, 10.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 132.0), (0.07, 112.0), (0.14, 84.0), (0.21, 56.0), (0.28, 48.0), (0.35, 62.0), (0.42, 86.0), (0.49, 112.0), (0.56, 132.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 60.0), (0.07, 100.0), (0.14, 80.0), (0.21, 30.0), (0.28, 10.0), (0.35, 34.0), (0.42, 10.0), (0.49, 8.0), (0.56, 60.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 128.0), (0.07, 116.0), (0.14, 104.0), (0.21, 94.0), (0.28, 86.0), (0.35, 94.0), (0.42, 104.0), (0.49, 116.0), (0.56, 128.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -70.0), (0.07, -62.0), (0.14, -55.0), (0.21, -48.0), (0.28, -42.0), (0.35, -48.0), (0.42, -55.0), (0.49, -62.0), (0.56, -70.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 52.0), (0.07, 55.0), (0.14, 58.0), (0.21, 61.0), (0.28, 64.0), (0.35, 61.0), (0.42, 58.0), (0.49, 55.0), (0.56, 52.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -50.0), (0.07, -48.0), (0.14, -46.0), (0.21, -44.0), (0.28, -42.0), (0.35, -44.0), (0.42, -46.0), (0.49, -48.0), (0.56, -50.0)])},
                "lantern": {"rotate": rot_keys([(0, 70.0), (0.07, 76.0), (0.14, 72.0), (0.21, 66.0), (0.28, 70.0), (0.35, 76.0), (0.42, 72.0), (0.49, 66.0), (0.56, 70.0)])},
            },
        },
        "jump": {
            "loop": False,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -32.5), (0.12, 0.0, -36.0), (0.45, 0.0, -35.0)])},
                "torso": {"rotate": rot_keys([(0, 10.0), (0.15, -4.0), (0.45, -2.0)])},
                "head": {"rotate": rot_keys([(0, -6.0), (0.15, -8.0), (0.45, -4.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 130.0), (0.18, 112.0), (0.45, 118.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 0.0), (0.18, -16.0), (0.45, -8.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 70.0), (0.18, 40.0), (0.45, 52.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 20.0), (0.18, 95.0), (0.45, 80.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 110.0), (0.18, 125.0), (0.45, 118.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 30.0), (0.18, 50.0), (0.45, 42.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 120.0), (0.18, 175.0), (0.45, 160.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -20.0), (0.18, -10.0), (0.45, -14.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 50.0), (0.18, 20.0), (0.45, 30.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -40.0), (0.18, -30.0), (0.45, -34.0)])},
                "lantern": {"rotate": rot_keys([(0, 60.0), (0.18, 50.0), (0.45, 55.0)])},
            },
        },
        "fall": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -35.0), (0.3, 0.0, -34.2), (0.6, 0.0, -35.0)])},
                "torso": {"rotate": rot_keys([(0, 6.0), (0.3, 9.0), (0.6, 6.0)])},
                "head": {"rotate": rot_keys([(0, 2.0), (0.3, 5.0), (0.6, 2.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 160.0), (0.3, 172.0), (0.6, 160.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 20.0), (0.3, 32.0), (0.6, 20.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 62.0), (0.3, 56.0), (0.6, 62.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 30.0), (0.3, 24.0), (0.6, 30.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 112.0), (0.3, 120.0), (0.6, 112.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 26.0), (0.3, 36.0), (0.6, 26.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 150.0), (0.3, 165.0), (0.6, 150.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -16.0), (0.3, -10.0), (0.6, -16.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 40.0), (0.3, 32.0), (0.6, 40.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -30.0), (0.3, -24.0), (0.6, -30.0)])},
                "lantern": {"rotate": rot_keys([(0, 55.0), (0.3, 48.0), (0.6, 55.0)])},
            },
        },
        "swing": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -36.0), (0.45, 0.0, -35.0), (0.9, 0.0, -36.0)])},
                "torso": {"rotate": rot_keys([(0, -6.0), (0.45, 8.0), (0.9, -6.0)])},
                "head": {"rotate": rot_keys([(0, -8.0), (0.45, 2.0), (0.9, -8.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 140.0), (0.45, 160.0), (0.9, 140.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 8.0), (0.45, 26.0), (0.9, 8.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, -20.0), (0.45, -12.0), (0.9, -20.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -8.0), (0.45, -4.0), (0.9, -8.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, -6.0), (0.45, 4.0), (0.9, -6.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -14.0), (0.45, -8.0), (0.9, -14.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 112.0), (0.45, 128.0), (0.9, 112.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 40.0), (0.45, 52.0), (0.9, 40.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 126.0), (0.45, 140.0), (0.9, 126.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 34.0), (0.45, 46.0), (0.9, 34.0)])},
                "lantern": {"rotate": rot_keys([(0, 30.0), (0.45, 40.0), (0.9, 30.0)])},
            },
        },
        "swim": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -64.0), (0.48, 0.0, -67.0), (0.96, 0.0, -64.0)])},
                "torso": {"rotate": rot_keys([(0, 8.0), (0.48, 4.0), (0.96, 8.0)])},
                "head": {"rotate": rot_keys([(0, -8.0), (0.48, -5.0), (0.96, -8.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 150.0), (0.48, 164.0), (0.96, 150.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 16.0), (0.48, 30.0), (0.96, 16.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 66.0), (0.48, 104.0), (0.96, 66.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 40.0), (0.48, 20.0), (0.96, 40.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 108.0), (0.48, 76.0), (0.96, 108.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 20.0), (0.48, 44.0), (0.96, 20.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 60.0), (0.48, 120.0), (0.96, 60.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -30.0), (0.48, -16.0), (0.96, -30.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 50.0), (0.48, 30.0), (0.96, 50.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -40.0), (0.48, -50.0), (0.96, -40.0)])},
                "lantern": {"rotate": rot_keys([(0, 60.0), (0.48, 66.0), (0.96, 60.0)])},
            },
        },
    }

    rig = {
        "skeleton": {
            "texture": "duskward_walker.png",
            "author": "fake2d",
            "height": 74,
        },
        "regions": regions,
        "bones": bones,
        "attachments": attachments,
        "slots": slots,
        "animations": animations,
    }
    out_json = ROOT / "assets" / "skeleton" / "duskward_walker.json"
    out_json.write_text(json.dumps(rig, indent=2) + "\n", encoding="utf-8")


# ---------------------------------------------------------------------------
# 2. Atmospheric Environment Art (assets/art/duskward_*.png)
# ---------------------------------------------------------------------------
def build_bg(w: int, h: int, path: Path, cover_mode: bool = False) -> None:
    im = Image.new("RGBA", (w, h), (12, 18, 34, 255))
    px = im.load()
    # Vertical twilight indigo -> misty slate gradient
    top_c = (10, 15, 30, 255)
    mid_c = (24, 38, 62, 255)
    bot_c = (56, 78, 104, 255)
    for y in range(h):
        t = y / max(1, h - 1)
        if t < 0.58:
            c = lerp_rgba(top_c, mid_c, t / 0.58)
        else:
            c = lerp_rgba(mid_c, bot_c, (t - 0.58) / 0.42)
        for x in range(w):
            px[x, y] = c

    # Moon + soft atmospheric halo
    mx = int(w * (0.72 if not cover_mode else 0.70))
    my = int(h * (0.24 if not cover_mode else 0.28))
    halo = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    hd = ImageDraw.Draw(halo, "RGBA")
    r_big = int(min(w, h) * 0.36)
    hd.ellipse((mx - r_big, my - r_big, mx + r_big, my + r_big), fill=(120, 165, 210, 58))
    r_mid = int(min(w, h) * 0.17)
    hd.ellipse((mx - r_mid, my - r_mid, mx + r_mid, my + r_mid), fill=(175, 212, 240, 90))
    halo = halo.filter(ImageFilter.GaussianBlur(radius=28))
    im.alpha_composite(halo)

    d = ImageDraw.Draw(im, "RGBA")
    r_moon = int(min(w, h) * 0.068)
    d.ellipse((mx - r_moon, my - r_moon, mx + r_moon, my + r_moon), fill=(228, 240, 252, 235))

    # Distant misty mountain ridges
    ridge1 = [(0, h)]
    for x in range(0, w + 16, 16):
        y = int(h * 0.60 - math.sin(x * 0.008) * h * 0.07 - math.cos(x * 0.019) * h * 0.035)
        ridge1.append((x, y))
    ridge1.append((w, h))
    d.polygon(ridge1, fill=(22, 33, 52, 215))

    # Midground forest treeline ridge
    ridge2 = [(0, h)]
    for x in range(0, w + 8, 8):
        spire = abs(math.sin(x * 0.055)) * h * 0.05 + abs(math.sin(x * 0.13 + 1.2)) * h * 0.025
        y = int(h * 0.72 - math.sin(x * 0.012 + 0.8) * h * 0.04 - spire)
        ridge2.append((x, y))
    ridge2.append((w, h))
    d.polygon(ridge2, fill=(15, 23, 38, 235))

    # Soft ground mist band
    mist = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    md = ImageDraw.Draw(mist, "RGBA")
    md.rectangle((0, int(h * 0.68), w, h), fill=(110, 148, 182, 42))
    mist = mist.filter(ImageFilter.GaussianBlur(radius=24))
    im.alpha_composite(mist)

    if cover_mode:
        # Cover card focal composition: stone arch, pine silhouettes, warm lantern glow
        dc = ImageDraw.Draw(im, "RGBA")
        # Foreground ground
        dc.rectangle((0, int(h * 0.82), w, h), fill=(10, 14, 24, 255))
        # Ancient stone arch silhouette on left-center
        ax = int(w * 0.34)
        ay = int(h * 0.82)
        dc.rectangle((ax - 54, ay - 138, ax - 32, ay), fill=(16, 22, 36, 255))
        dc.rectangle((ax + 32, ay - 138, ax + 54, ay), fill=(16, 22, 36, 255))
        dc.arc((ax - 54, ay - 186, ax + 54, ay - 90), start=180, end=360, fill=(16, 22, 36, 255), width=22)
        dc.arc((ax - 54, ay - 186, ax + 54, ay - 90), start=195, end=345, fill=(112, 152, 192, 150), width=3)
        # Warm lantern glow in archway
        lg = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        lgd = ImageDraw.Draw(lg, "RGBA")
        lx, ly = ax + 8, ay - 46
        lgd.ellipse((lx - 86, ly - 86, lx + 86, ly + 86), fill=(255, 176, 76, 130))
        lgd.ellipse((lx - 34, ly - 34, lx + 34, ly + 34), fill=(255, 228, 150, 200))
        lg = lg.filter(ImageFilter.GaussianBlur(radius=18))
        im.alpha_composite(lg)
        dc = ImageDraw.Draw(im, "RGBA")
        dc.ellipse((lx - 6, ly - 6, lx + 6, ly + 6), fill=(255, 248, 220, 255))
        # Tall framing pines
        for px0, pw, ph in [(int(w * 0.08), 54, 240), (int(w * 0.90), 62, 260)]:
            for tier in range(5):
                ty = ay - int(ph * (0.25 + tier * 0.16))
                tw = int(pw * (1.0 - tier * 0.15))
                dc.polygon([(px0, ty - 52), (px0 - tw, ty + 18), (px0 + tw, ty + 18)], fill=(11, 16, 28, 255))

    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


def build_ground(path: Path) -> None:
    w, h = 512, 128
    im = Image.new("RGBA", (w, h), (13, 18, 29, 255))
    d = ImageDraw.Draw(im, "RGBA")
    # Stratified mossy earth & dark flagstones
    d.rectangle((0, 0, w, 18), fill=(24, 34, 50, 255))
    d.rectangle((0, 18, w, 46), fill=(17, 24, 37, 255))
    # Subtle stone blocks
    for i in range(8):
        x0 = i * 64 + 4
        d.rounded_rectangle((x0, 10, x0 + 54, 34), radius=6, fill=(26, 36, 54, 255), outline=(11, 15, 24, 255), width=2)
        d.line([(x0 + 6, 12), (x0 + 48, 12)], fill=(95, 134, 168, 130), width=2)
    # Grass/moss rim along top edge
    for x in range(0, w, 6):
        gh = 5 + (x * 13 % 9)
        d.polygon([(x, 12), (x + 3, 12 - gh), (x + 6, 12)], fill=(38, 56, 76, 255))
    # Crisp moonlit horizon rim
    d.line([(0, 10), (w, 10)], fill=(110, 152, 188, 165), width=2)
    im.save(path)


def build_tree(path: Path) -> None:
    w, h = 256, 512
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    cx = w // 2
    # Tapered trunk
    d.polygon([(cx - 14, h), (cx - 7, 86), (cx + 7, 86), (cx + 15, h)], fill=(15, 21, 34, 255))
    d.line([(cx + 7, 92), (cx + 14, h)], fill=(78, 112, 146, 140), width=3)
    # Tiered ancient pine boughs
    tiers = [
        (72, 24, 62),
        (126, 46, 76),
        (190, 68, 86),
        (262, 86, 94),
        (340, 102, 100),
    ]
    for ty, hw, th in tiers:
        poly = [(cx, ty - th), (cx - hw, ty + 14), (cx - hw * 0.45, ty + 6), (cx, ty + 20), (cx + hw * 0.45, ty + 6), (cx + hw, ty + 14)]
        d.polygon(poly, fill=(13, 19, 32, 250))
        d.line([(cx, ty - th), (cx + hw, ty + 14)], fill=(96, 138, 176, 135), width=3)
    im.save(path)


def build_ruin(path: Path) -> None:
    w, h = 256, 384
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    cx = w // 2
    # Left & right weathered stone pillars
    d.rectangle((cx - 84, 118, cx - 44, h), fill=(21, 29, 44, 255))
    d.rectangle((cx + 44, 118, cx + 84, h), fill=(21, 29, 44, 255))
    # Archway
    d.arc((cx - 84, 42, cx + 84, 194), start=180, end=360, fill=(21, 29, 44, 255), width=38)
    # Stone mortar seams & moonlit rim
    for y in range(148, h, 38):
        d.line([(cx - 84, y), (cx - 44, y)], fill=(12, 16, 26, 220), width=3)
        d.line([(cx + 44, y), (cx + 84, y)], fill=(12, 16, 26, 220), width=3)
    d.arc((cx - 84, 42, cx + 84, 194), start=192, end=348, fill=(116, 158, 196, 175), width=4)
    d.line([(cx + 82, 118), (cx + 82, h)], fill=(110, 150, 186, 145), width=3)
    # Hanging moss tendrils
    for mx, ml in [(cx - 48, 36), (cx - 16, 48), (cx + 22, 32), (cx + 50, 40)]:
        d.line([(mx, 92), (mx - 3, 92 + ml)], fill=(38, 62, 76, 190), width=4)
    im.save(path)


def build_rope(path: Path) -> None:
    w, h = 64, 64
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    d.rounded_rectangle((20, 2, 44, 62), radius=10, fill=(84, 72, 58, 255), outline=(28, 24, 20, 255), width=3)
    for y in range(8, 56, 12):
        d.line([(22, y), (42, y + 8)], fill=(142, 124, 98, 210), width=4)
    im.save(path)


def build_water(path: Path) -> None:
    w, h = 256, 128
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    px = im.load()
    for y in range(h):
        t = y / max(1, h - 1)
        r = int(lerp(66, 14, t))
        g = int(lerp(116, 28, t))
        b = int(lerp(148, 48, t))
        a = int(lerp(175, 225, t))
        for x in range(w):
            shimmer = 18 if y < 6 else 0
            px[x, y] = (min(255, r + shimmer), min(255, g + shimmer), min(255, b + shimmer), a)
    im.save(path)


def main() -> None:
    build_skeleton_sheet()
    art = ROOT / "assets" / "art"
    build_bg(960, 540, art / "duskward_bg.png", cover_mode=False)
    build_bg(640, 360, art / "duskward_cover.png", cover_mode=True)
    build_ground(art / "duskward_ground.png")
    build_tree(art / "duskward_tree.png")
    build_ruin(art / "duskward_ruin.png")
    build_rope(art / "duskward_rope.png")
    build_water(art / "duskward_water.png")
    print("Generated all DUSKWARD assets successfully.")


if __name__ == "__main__":
    main()
