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
  assets/art/duskward_cave.png
  assets/art/duskward_hills.png
  assets/art/duskward_fg_bough.png
  assets/art/duskward_fg_grass.png
  assets/art/duskward_fg_rock.png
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

# Cohesive twilight silhouette palette. Every connected body part shares the
# same base tone so the traveler reads as one shape instead of outlined pieces.
SIL_BASE = (33, 43, 66, 255)
SIL_SHADE = (25, 33, 52, 255)
SIL_DEEP = (20, 27, 43, 255)
SCARF = (44, 57, 86, 255)
SCARF_SHADE = (34, 45, 70, 255)
CLOAK_BASE = (24, 32, 51, 255)
CLOAK_SHADE = (18, 24, 39, 255)
BOOT_BASE = (22, 28, 43, 255)
# Polished dusk palette additions (cool indigo / slate / moonlit silver-blue only).
FACE_DARK = (14, 18, 30, 255)
STEEL = (126, 146, 176, 255)
RIM_FAINT = (126, 155, 194, 110)
CLOAK_FOLD = (36, 48, 74, 255)
EYE_ICE = (232, 244, 255, 255)
RIM_SOFT = (112, 150, 190, 165)

# Attachment placement of each character part (must match the rig below).
# Cell pixel <-> bone-local mapping: a bone-local point (x, y) lands at
#   ss = SC/2 + (x - ox) / w * SC   (supersampled cell pixels).
PART_PLACE = {
    "torso": (46.0, 50.0, 0.0, 1.0),
    "head": (40.0, 40.0, 0.0, -6.0),
    "cloak_upper": (38.0, 32.0, 8.0, 0.0),
    "cloak_lower": (42.0, 34.0, 10.0, 0.0),
    "arm_upper": (26.0, 26.0, 6.5, 0.0),
    "arm_lower": (28.0, 28.0, 6.0, 0.0),
    "leg_upper": (30.0, 30.0, 7.0, 0.0),
    "leg_lower": (34.0, 34.0, 8.0, -1.0),
}

# Joint radii in bone-local units. A parent segment's distal radius equals the
# child segment's proximal radius, and both caps are centred on the shared
# joint, so every bend stays a seamless round joint.
ARM_SHOULDER_R = 3.7
ARM_ELBOW_R = 3.0
ARM_WRIST_R = 2.5
LEG_HIP_R = 5.0
LEG_KNEE_R = 3.9
LEG_ANKLE_R = 3.2
CLOAK_ROOT_R = 6.0
CLOAK_MID_R = 6.6
BOOT_SOLE_X = 19.0  # bone-local x of the flat boot sole (tuned so soles sit at y = 0)


def make_cell(draw_fn) -> Image.Image:
    im = Image.new("RGBA", (SC, SC), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    draw_fn(im, d)
    return im.resize((CELL, CELL), Image.Resampling.LANCZOS)


class PartSpace:
    """Maps bone-local units of one attachment to supersampled cell pixels."""

    def __init__(self, name: str):
        self.w, self.h, self.ox, self.oy = PART_PLACE[name]

    def p(self, x: float, y: float):
        return (SC / 2 + (x - self.ox) / self.w * SC, SC / 2 + (y - self.oy) / self.h * SC)

    def r(self, radius: float) -> float:
        # Attachments are square (w == h) so circles stay circular.
        return radius / self.w * SC

    def poly(self, pts):
        return [self.p(x, y) for x, y in pts]

    def box(self, x0: float, y0: float, x1: float, y1: float):
        ax, ay = self.p(x0, y0)
        bx, by = self.p(x1, y1)
        return (ax, ay, bx, by)


def disc(d, c, r, fill):
    d.ellipse((c[0] - r, c[1] - r, c[0] + r, c[1] + r), fill=fill)


def capsule(d, p0, r0, p1, r1, fill):
    """Tapered capsule: cap of radius r0 centred on p0, cap r1 centred on p1."""
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    dist = math.hypot(dx, dy)
    ux, uy = dx / dist, dy / dist
    beta = math.acos(max(-1.0, min(1.0, (r0 - r1) / dist)))
    pts = []
    steps = 28
    # Distal cap: from +beta around the far side (+u) to -beta.
    for i in range(steps + 1):
        a = beta - (2.0 * beta) * i / steps
        ca, sa = math.cos(a), math.sin(a)
        nx, ny = ux * ca - uy * sa, ux * sa + uy * ca
        pts.append((p1[0] + r1 * nx, p1[1] + r1 * ny))
    # Proximal cap: same-side normals (+/-beta from u), swept around the back (-u).
    for i in range(steps + 1):
        a = -beta - (2.0 * math.pi - 2.0 * beta) * i / steps
        ca, sa = math.cos(a), math.sin(a)
        nx, ny = ux * ca - uy * sa, ux * sa + uy * ca
        pts.append((p0[0] + r0 * nx, p0[1] + r0 * ny))
    d.polygon(pts, fill=fill)
    disc(d, p0, r0, fill)
    disc(d, p1, r1, fill)


def smooth_poly(points, steps=10, closed=True):
    """Catmull-Rom through points, returned as a dense polygon."""
    pts = list(points)
    n = len(pts)
    out = []
    count = n if closed else n - 1
    for i in range(count):
        p0 = pts[(i - 1) % n] if closed else pts[max(i - 1, 0)]
        p1 = pts[i % n]
        p2 = pts[(i + 1) % n]
        p3 = pts[(i + 2) % n] if closed else pts[min(i + 2, n - 1)]
        for k in range(steps):
            t = k / steps
            t2 = t * t
            t3 = t2 * t
            x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2 + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3)
            y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
            out.append((x, y))
    if not closed:
        out.append(pts[-1])
    return out


def draw_torso(im, d):
    s = PartSpace("torso")
    # Traveler coat: soft shoulders under the scarf, a gently tapered waist,
    # and a curved hem that flares just past the hips so the thighs emerge
    # from underneath the coat.
    coat = [
        (-7.2, -15.0),
        (7.0, -15.0),
        (9.2, -10.5),
        (9.0, -3.0),
        (9.4, 4.0),
        (10.6, 12.0),
        (11.6, 18.6),
        (7.0, 20.6),
        (0.0, 21.2),
        (-6.6, 20.6),
        (-11.4, 18.6),
        (-10.4, 12.0),
        (-9.2, 4.0),
        (-8.8, -3.0),
        (-9.0, -10.5),
    ]
    d.polygon(s.poly(smooth_poly(coat, 8)), fill=SIL_BASE)
    # Rounded shoulders
    disc(d, s.p(-4.8, -10.2), s.r(4.4), SIL_BASE)
    disc(d, s.p(4.8, -10.2), s.r(4.4), SIL_BASE)
    # Soft shading on the back half of the coat (no outline)
    shade = [(-8.4, -9.0), (-3.4, -9.4), (-3.2, 2.0), (-4.0, 12.0), (-4.6, 19.8), (-10.4, 18.4), (-9.4, 8.0), (-8.4, -2.0)]
    d.polygon(s.poly(smooth_poly(shade, 8)), fill=SIL_SHADE)
    # Faint moonlit edge along the front of the coat
    front = smooth_poly([(8.6, -8.0), (8.5, -2.0), (9.0, 5.0), (10.2, 12.0), (11.0, 17.6)], 8, closed=False)
    d.line(s.poly(front), fill=RIM_FAINT, width=3, joint="curve")
    # Solid hip / pelvis mass under the hem, bridging both hip joints
    d.ellipse(s.box(-8.6, 11.0, 8.6, 20.6), fill=SIL_BASE)
    # Hem shadow line
    hem = smooth_poly([(-10.6, 17.4), (-5.0, 19.4), (0.0, 20.0), (5.6, 19.4), (10.8, 17.4)], 8, closed=False)
    d.line(s.poly(hem), fill=SIL_DEEP, width=3, joint="curve")
    # Scarf / collar wrapped around the neck base; the hood's neck sinks into it
    scarf = [(-8.8, -15.8), (0.0, -16.6), (8.6, -15.6), (9.4, -12.0), (8.4, -9.0), (0.0, -8.2), (-8.6, -9.0), (-9.6, -12.2)]
    d.polygon(s.poly(smooth_poly(scarf, 8)), fill=SCARF)
    # Draped scarf tail falling down the back
    tail = [(-8.8, -10.6), (-4.2, -10.0), (-5.6, -5.6), (-7.4, -1.6), (-9.8, -2.8), (-9.6, -6.8)]
    d.polygon(s.poly(smooth_poly(tail, 8)), fill=SCARF_SHADE)
    # Front scarf fold
    fold = [(2.4, -9.4), (6.6, -9.6), (7.4, -5.4), (6.6, -1.8), (4.2, -2.2), (3.6, -5.8)]
    d.polygon(s.poly(smooth_poly(fold, 8)), fill=SCARF)
    d.line(s.poly(smooth_poly([(3.0, -9.0), (3.8, -5.4), (4.4, -2.6)], 6, closed=False)), fill=SCARF_SHADE, width=3)
    # Belt + muted steel clasp (cool slate, no warm colour on the clothing)
    d.polygon(s.poly([(-9.6, 6.6), (9.8, 6.6), (10.0, 9.2), (-9.8, 9.2)]), fill=SIL_DEEP)
    d.rounded_rectangle(s.box(1.4, 6.1, 4.6, 9.7), radius=s.r(0.7), fill=STEEL)
    d.rounded_rectangle(s.box(2.3, 7.0, 3.7, 8.8), radius=s.r(0.3), fill=SIL_DEEP)


def draw_head(im, d):
    s = PartSpace("head")
    # Neck column reaching well below the head pivot (0, 0) so it stays
    # buried inside the scarf even when the head tilts.
    d.polygon(s.poly([(-3.4, -6.0), (3.6, -6.0), (3.8, 6.2), (-3.6, 6.2)]), fill=FACE_DARK)
    d.ellipse(s.box(-3.6, 4.0, 3.8, 7.0), fill=FACE_DARK)
    # Draped traveler's hood: soft peak swept back, rounded crown, a brow
    # that overhangs the shadowed face, and a lower edge tucked into the scarf.
    hood = [
        (-4.6, 1.6),
        (-9.2, -0.6),
        (-11.0, -6.0),
        (-10.6, -12.0),
        (-8.6, -17.2),
        (-7.0, -19.8),
        (-5.4, -21.0),
        (-3.2, -20.8),
        (1.0, -19.6),
        (5.6, -17.4),
        (8.8, -14.6),
        (10.0, -11.6),
        (8.6, -10.4),
        (5.0, -12.4),
        (1.2, -12.8),
        (-1.6, -11.0),
        (-2.6, -6.0),
        (-2.2, -1.0),
        (-1.6, 1.8),
    ]
    d.polygon(s.poly(smooth_poly(hood, 8)), fill=SIL_BASE)
    # Shadowed face opening under the hood
    face = [
        (8.6, -10.4),
        (5.0, -12.4),
        (1.2, -12.8),
        (-1.6, -11.0),
        (-2.6, -6.0),
        (-2.2, -1.0),
        (0.6, 0.4),
        (4.4, 0.2),
        (7.2, -2.0),
        (8.6, -6.0),
    ]
    d.polygon(s.poly(smooth_poly(face, 8)), fill=FACE_DARK)
    # Back of the hood a touch deeper for volume
    back = [(-4.4, 1.2), (-8.8, -1.0), (-10.2, -6.0), (-9.8, -12.0), (-8.0, -16.8), (-6.2, -19.6), (-5.0, -15.0), (-5.4, -8.0), (-4.6, -2.0)]
    d.polygon(s.poly(smooth_poly(back, 8)), fill=SIL_SHADE)
    # Fold running from the peak down the crown
    d.line(s.poly(smooth_poly([(-5.0, -21.2), (-5.4, -18.0), (-4.6, -14.0), (-4.0, -9.0)], 8, closed=False)), fill=SIL_DEEP, width=3, joint="curve")
    # Thin moonlit rim along the top-back curve of the hood
    rim = smooth_poly([(-10.4, -7.0), (-10.0, -12.4), (-8.2, -17.4), (-6.6, -20.2), (-5.2, -21.6)], 8, closed=False)
    d.line(s.poly(rim), fill=RIM_SOFT, width=3, joint="curve")
    rim2 = smooth_poly([(-4.6, -21.4), (-1.6, -20.4), (2.4, -18.8)], 8, closed=False)
    d.line(s.poly(rim2), fill=RIM_FAINT, width=3, joint="curve")
    # Lower hood edge tucking into the scarf
    d.line(s.poly(smooth_poly([(-9.0, -0.4), (-5.0, 1.4), (-1.8, 1.6)], 6, closed=False)), fill=SIL_DEEP, width=3)


def draw_eyes_open(im, d):
    s = PartSpace("head")
    glow = Image.new("RGBA", (SC, SC), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow, "RGBA")
    for (cx, cy, rx, ry) in ((2.3, -8.4, 1.3, 1.5), (6.0, -8.3, 1.5, 1.7)):
        ex, ey = s.p(cx, cy)
        gd.ellipse((ex - s.r(rx) * 1.7, ey - s.r(ry) * 1.6, ex + s.r(rx) * 1.7, ey + s.r(ry) * 1.6), fill=EYE_HALO)
    glow = glow.filter(ImageFilter.GaussianBlur(radius=5))
    im.alpha_composite(glow)
    d = ImageDraw.Draw(im, "RGBA")
    # Small, sharp almond eyes: pale ice-white, slightly tilted
    def almond(cx, cy, rx, ry, tilt):
        pts = []
        for i in range(40):
            a = 2 * math.pi * i / 40
            x = rx * math.cos(a)
            y = ry * math.sin(a) * (0.75 + 0.25 * math.cos(a))
            xr = x * math.cos(tilt) - y * math.sin(tilt)
            yr = x * math.sin(tilt) + y * math.cos(tilt)
            pts.append((cx + xr, cy + yr))
        return pts
    d.polygon(s.poly(almond(2.3, -8.4, 0.72, 1.05, -0.25)), fill=EYE_ICE)
    d.polygon(s.poly(almond(6.0, -8.3, 0.82, 1.18, -0.25)), fill=EYE_ICE)


def draw_eyes_blink(im, d):
    s = PartSpace("head")
    bx, by = s.p(2.3, -8.2)
    fx, fy = s.p(6.0, -8.1)
    d.arc((bx - s.r(0.9), by - s.r(0.7), bx + s.r(0.9), by + s.r(0.8)), start=15, end=165, fill=EYE_ICE, width=3)
    d.arc((fx - s.r(1.0), fy - s.r(0.7), fx + s.r(1.0), fy + s.r(0.8)), start=15, end=165, fill=EYE_ICE, width=3)


def draw_cloak_upper(im, d):
    s = PartSpace("cloak_upper")
    # Flowing cloth: narrow where it clasps under the collar, widening toward
    # the joint with the lower cloak. Local -y is the outer (moonlit) edge;
    # the body-facing edge stays close to the spine so the tucked back arm
    # never meets the cloth.
    cloth = [
        (-1.0, -3.4),
        (3.0, -5.4),
        (8.0, -7.4),
        (12.5, -9.0),
        (17.0, -10.2),
        (17.6, -5.0),
        (17.4, 0.0),
        (17.0, 3.4),
        (12.0, 3.2),
        (7.0, 2.8),
        (2.5, 2.4),
        (-1.2, 2.2),
        (-3.4, -0.4),
    ]
    d.polygon(s.poly(smooth_poly(cloth, 8)), fill=CLOAK_BASE)
    # Inner fold shading toward the body
    shade = [(1.0, 0.6), (7.0, 1.0), (12.0, 1.4), (17.2, 1.6), (17.0, 3.4), (12.0, 3.2), (7.0, 2.8), (2.5, 2.4), (0.0, 2.2)]
    d.polygon(s.poly(smooth_poly(shade, 8)), fill=CLOAK_SHADE)
    # Subtle fold lines
    d.line(s.poly(smooth_poly([(3.0, -2.6), (8.0, -3.2), (12.5, -3.6), (16.8, -3.8)], 8, closed=False)), fill=CLOAK_SHADE, width=3, joint="curve")
    d.line(s.poly(smooth_poly([(6.0, -5.4), (10.5, -6.4), (15.5, -7.2)], 8, closed=False)), fill=CLOAK_FOLD, width=2, joint="curve")
    # Thin cool moonlit edge highlight on the outer curve
    d.line(s.poly(smooth_poly([(1.0, -4.4), (5.0, -6.2), (9.5, -8.0), (13.5, -9.4), (16.8, -10.2)], 8, closed=False)), fill=RIM_SOFT, width=3, joint="curve")


def draw_cloak_lower(im, d):
    s = PartSpace("cloak_lower")
    # Lower cloth continues widening toward the outer edge, ending in a softly
    # curved draped hem with a gentle wave.
    cloth = [
        (-1.0, -10.0),
        (5.0, -11.4),
        (10.0, -12.4),
        (15.0, -12.8),
        (19.0, -12.0),
        (21.8, -9.0),
        (22.8, -4.4),
        (22.2, 0.2),
        (20.6, 2.8),
        (17.6, 3.8),
        (12.0, 3.8),
        (6.0, 3.6),
        (1.0, 3.4),
        (-1.4, 3.3),
    ]
    d.polygon(s.poly(smooth_poly(cloth, 8)), fill=CLOAK_BASE)
    shade = [(0.0, 1.2), (6.0, 1.6), (12.0, 1.8), (17.0, 1.8), (20.8, 1.4), (20.6, 2.8), (17.6, 3.8), (12.0, 3.8), (6.0, 3.6), (1.0, 3.4), (-1.4, 3.3)]
    d.polygon(s.poly(smooth_poly(shade, 8)), fill=CLOAK_SHADE)
    # Fabric folds flowing toward the hem
    d.line(s.poly(smooth_poly([(1.0, -4.2), (7.0, -4.8), (13.0, -4.8), (18.5, -4.0)], 8, closed=False)), fill=CLOAK_SHADE, width=3, joint="curve")
    d.line(s.poly(smooth_poly([(2.0, -1.2), (8.0, -1.2), (14.0, -0.8), (19.0, -0.2)], 8, closed=False)), fill=CLOAK_FOLD, width=3, joint="curve")
    d.line(s.poly(smooth_poly([(5.0, -8.2), (11.0, -9.0), (16.5, -8.8)], 8, closed=False)), fill=CLOAK_FOLD, width=2, joint="curve")
    # Moonlit outer edge and hem edge
    d.line(s.poly(smooth_poly([(0.0, -10.2), (5.0, -11.5), (10.0, -12.5), (15.0, -12.9), (18.8, -12.1)], 8, closed=False)), fill=RIM_SOFT, width=3, joint="curve")
    d.line(s.poly(smooth_poly([(21.6, -8.8), (22.6, -4.4), (22.0, 0.2), (20.4, 2.6)], 8, closed=False)), fill=RIM_FAINT, width=3, joint="curve")


def draw_arm_upper(im, d):
    s = PartSpace("arm_upper")
    capsule(d, s.p(0.0, 0.0), s.r(ARM_SHOULDER_R), s.p(13.0, 0.0), s.r(ARM_ELBOW_R), SIL_BASE)
    # Sleeve shading along the underside
    d.line([s.p(2.0, 2.2), s.p(12.0, 1.8)], fill=SIL_SHADE, width=4)


def draw_arm_lower(im, d):
    s = PartSpace("arm_lower")
    capsule(d, s.p(0.0, 0.0), s.r(ARM_ELBOW_R), s.p(12.0, 0.0), s.r(ARM_WRIST_R), SIL_BASE)
    d.line([s.p(1.5, 1.9), s.p(10.5, 1.5)], fill=SIL_SHADE, width=3)
    # Cuff and a slender hand, overlapping the wrist so no seam shows
    d.polygon(s.poly([(-0.0 + 10.2, -2.7), (12.2, -2.7), (12.2, 2.7), (10.2, 2.7)]), fill=SCARF_SHADE)
    hand = [(11.6, -2.2), (13.6, -2.4), (15.6, -1.6), (16.2, 0.2), (15.4, 2.0), (13.4, 2.5), (11.6, 2.2)]
    d.polygon(s.poly(smooth_poly(hand, 8)), fill=SIL_BASE)


def draw_leg_upper(im, d):
    s = PartSpace("leg_upper")
    capsule(d, s.p(0.0, 0.0), s.r(LEG_HIP_R), s.p(14.0, 0.0), s.r(LEG_KNEE_R), SIL_BASE)
    d.line([s.p(3.0, 3.0), s.p(13.0, 2.4)], fill=SIL_SHADE, width=4)


def draw_leg_lower(im, d):
    s = PartSpace("leg_lower")
    capsule(d, s.p(0.0, 0.0), s.r(LEG_KNEE_R), s.p(14.5, 0.0), s.r(LEG_ANKLE_R), SIL_BASE)
    # Boot: ankle cuff overlapping the shin, flat sole at BOOT_SOLE_X, toe toward -y
    boot = [
        (13.0, -3.4),
        (BOOT_SOLE_X - 0.4, -3.6),
        (BOOT_SOLE_X, -5.6),
        (BOOT_SOLE_X, -8.0),
        (BOOT_SOLE_X - 1.6, -8.9),
        (BOOT_SOLE_X - 3.4, -7.6),
        (BOOT_SOLE_X - 3.8, -5.0),
        (13.0, -4.2),
    ]
    d.polygon(s.poly(smooth_poly(boot, 6)), fill=BOOT_BASE)
    d.rounded_rectangle(s.box(12.8, -3.8, BOOT_SOLE_X - 0.2, 3.6), radius=s.r(1.2), fill=BOOT_BASE)
    d.line([s.p(BOOT_SOLE_X - 5.0, -3.4), s.p(BOOT_SOLE_X - 5.0, 3.2)], fill=SIL_SHADE, width=3)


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
        {"name": "cloak_upper", "parent": "torso", "x": -3, "y": -11, "rot": 122, "length": 18},
        {"name": "cloak_lower", "parent": "cloak_upper", "x": 16, "y": 0, "rot": -10, "length": 20},
        {"name": "head", "parent": "torso", "x": 1, "y": -13, "length": 16},
        {"name": "arm_back_upper", "parent": "torso", "x": 5, "y": -10, "rot": 102, "length": 14},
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
        {"name": "cloak_upper", "region": "cloak_upper", "w": 38, "h": 32, "ox": 8, "oy": 0},
        {"name": "cloak_lower", "region": "cloak_lower", "w": 42, "h": 34, "ox": 10, "oy": 0},
        {"name": "arm_upper", "region": "arm_upper", "w": 26, "h": 26, "ox": 6.5, "oy": 0},
        {"name": "arm_lower", "region": "arm_lower", "w": 28, "h": 28, "ox": 6, "oy": 0},
        {"name": "leg_upper", "region": "leg_upper", "w": 30, "h": 30, "ox": 7, "oy": 0},
        {"name": "leg_lower", "region": "leg_lower", "w": 34, "h": 34, "ox": 8, "oy": -1},
        {"name": "torso", "region": "torso", "w": 46, "h": 50, "ox": 0, "oy": 1},
        {"name": "head", "region": "head", "w": 40, "h": 40, "ox": 0, "oy": -6},
        {"name": "eyes_open", "region": "eyes_open", "w": 40, "h": 40, "ox": 0, "oy": -6},
        {"name": "eyes_blink", "region": "eyes_blink", "w": 40, "h": 40, "ox": 0, "oy": -6},
        {"name": "lantern", "region": "lantern", "w": 32, "h": 32, "ox": 10, "oy": 0},
    ]

    # Slot draw order (back to front)
    slots = [
        {"name": "cloak_lower_slot", "bone": "cloak_lower", "attachment": "cloak_lower"},
        {"name": "cloak_upper_slot", "bone": "cloak_upper", "attachment": "cloak_upper"},
        {"name": "arm_back_upper_slot", "bone": "arm_back_upper", "attachment": "arm_upper", "color": "b4bed2ff"},
        {"name": "arm_back_lower_slot", "bone": "arm_back_lower", "attachment": "arm_lower", "color": "b4bed2ff"},
        {"name": "leg_back_upper_slot", "bone": "leg_back_upper", "attachment": "leg_upper", "color": "b4bed2ff"},
        {"name": "leg_back_lower_slot", "bone": "leg_back_lower", "attachment": "leg_lower", "color": "b4bed2ff"},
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
                "pelvis": {"translate": tr_keys([(0.0, 0.0, -31.9), (0.025, 0.0, -32.33), (0.05, 0.0, -33.12), (0.075, 0.0, -33.29), (0.0875, 0.0, -33.74), (0.1, 0.0, -33.87), (0.125, 0.0, -34.02), (0.15, 0.0, -34.34), (0.175, 0.0, -34.52), (0.2, 0.0, -34.55), (0.2125, 0.0, -34.6), (0.225, 0.0, -35.05), (0.2375, 0.0, -35.45), (0.25, 0.0, -35.27), (0.275, 0.0, -35.28), (0.3, 0.0, -35.24), (0.325, 0.0, -35.23), (0.3375, 0.0, -34.95), (0.35, 0.0, -34.17), (0.3625, 0.0, -32.95), (0.37, 0.0, -32.25), (0.375, 0.0, -32.15), (0.4, 0.0, -31.9), (0.425, 0.0, -32.33), (0.45, 0.0, -33.12), (0.475, 0.0, -33.29), (0.4875, 0.0, -33.74), (0.5, 0.0, -33.87), (0.525, 0.0, -34.02), (0.55, 0.0, -34.34), (0.575, 0.0, -34.52), (0.6, 0.0, -34.55), (0.6125, 0.0, -34.6), (0.625, 0.0, -35.05), (0.6375, 0.0, -35.45), (0.65, 0.0, -35.27), (0.675, 0.0, -35.28), (0.7, 0.0, -35.24), (0.725, 0.0, -35.23), (0.7375, 0.0, -34.95), (0.75, 0.0, -34.17), (0.7625, 0.0, -32.95), (0.77, 0.0, -32.25), (0.775, 0.0, -32.15), (0.8, 0.0, -31.9)])},
                "torso": {"rotate": rot_keys([(0, 5.0), (0.1, 6.0), (0.2, 5.0), (0.3, 4.0), (0.4, 5.0), (0.5, 6.0), (0.6, 5.0), (0.7, 4.0), (0.8, 5.0)])},
                "head": {"rotate": rot_keys([(0, -3.0), (0.1, -4.0), (0.2, -3.0), (0.3, -2.0), (0.4, -3.0), (0.5, -4.0), (0.6, -3.0), (0.7, -2.0), (0.8, -3.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 128.0), (0.1, 133.0), (0.2, 130.0), (0.3, 125.0), (0.4, 128.0), (0.5, 133.0), (0.6, 130.0), (0.7, 125.0), (0.8, 128.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 8.0), (0.1, 14.0), (0.2, 9.0), (0.3, 3.0), (0.4, 8.0), (0.5, 14.0), (0.6, 9.0), (0.7, 3.0), (0.8, 8.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 62.0), (0.1, 72.0), (0.2, 88.0), (0.3, 104.0), (0.4, 118.0), (0.5, 104.0), (0.6, 86.0), (0.7, 66.0), (0.8, 62.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 4.0), (0.1, 22.0), (0.2, 6.0), (0.3, 4.0), (0.4, 30.0), (0.5, 62.0), (0.6, 48.0), (0.7, 18.0), (0.8, 4.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 118.0), (0.1, 104.0), (0.2, 86.0), (0.3, 66.0), (0.4, 62.0), (0.5, 72.0), (0.6, 88.0), (0.7, 104.0), (0.8, 118.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 30.0), (0.1, 62.0), (0.2, 48.0), (0.3, 18.0), (0.4, 4.0), (0.5, 22.0), (0.6, 6.0), (0.7, 4.0), (0.8, 30.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 98.0), (0.1, 95.0), (0.2, 91.0), (0.3, 87.0), (0.4, 84.0), (0.5, 87.0), (0.6, 91.0), (0.7, 95.0), (0.8, 98.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -22.0), (0.1, -18.0), (0.2, -14.0), (0.3, -12.0), (0.4, -10.0), (0.5, -12.0), (0.6, -14.0), (0.7, -18.0), (0.8, -22.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 58.0), (0.1, 60.0), (0.2, 63.0), (0.3, 66.0), (0.4, 68.0), (0.5, 66.0), (0.6, 63.0), (0.7, 60.0), (0.8, 58.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -36.0), (0.1, -34.0), (0.2, -38.0), (0.3, -42.0), (0.4, -44.0), (0.5, -42.0), (0.6, -38.0), (0.7, -34.0), (0.8, -36.0)])},
                "lantern": {"rotate": rot_keys([(0, 60.0), (0.1, 66.0), (0.2, 62.0), (0.3, 56.0), (0.4, 60.0), (0.5, 66.0), (0.6, 62.0), (0.7, 56.0), (0.8, 60.0)])},
            },
        },
        "run": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0.0, 0.0, -33.0), (0.02, 0.0, -32.56), (0.04, 0.0, -32.33), (0.06, 0.0, -33.01), (0.08, 0.0, -33.33), (0.1, 0.0, -34.2), (0.12, 0.0, -34.65), (0.14, 0.0, -35.0), (0.16, 0.0, -35.27), (0.18, 0.0, -35.99), (0.2, 0.0, -36.53), (0.22, 0.0, -36.45), (0.24, 0.0, -35.24), (0.26, 0.0, -33.61), (0.28, 0.0, -33.0), (0.3, 0.0, -32.56), (0.32, 0.0, -32.33), (0.34, 0.0, -33.01), (0.36, 0.0, -33.33), (0.38, 0.0, -34.2), (0.4, 0.0, -34.65), (0.42, 0.0, -35.0), (0.44, 0.0, -35.27), (0.46, 0.0, -35.99), (0.48, 0.0, -36.53), (0.5, 0.0, -36.45), (0.52, 0.0, -35.24), (0.54, 0.0, -33.61), (0.56, 0.0, -33.0)])},
                "torso": {"rotate": rot_keys([(0, 16.0), (0.07, 18.0), (0.14, 16.0), (0.21, 14.0), (0.28, 16.0), (0.35, 18.0), (0.42, 16.0), (0.49, 14.0), (0.56, 16.0)])},
                "head": {"rotate": rot_keys([(0, -10.0), (0.07, -11.0), (0.14, -10.0), (0.21, -9.0), (0.28, -10.0), (0.35, -11.0), (0.42, -10.0), (0.49, -9.0), (0.56, -10.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 116.0), (0.07, 121.0), (0.14, 116.0), (0.21, 112.0), (0.28, 116.0), (0.35, 121.0), (0.42, 116.0), (0.49, 112.0), (0.56, 116.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 12.0), (0.07, 18.0), (0.14, 12.0), (0.21, 7.0), (0.28, 12.0), (0.35, 18.0), (0.42, 12.0), (0.49, 7.0), (0.56, 12.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 48.0), (0.07, 62.0), (0.14, 86.0), (0.21, 112.0), (0.28, 132.0), (0.35, 112.0), (0.42, 84.0), (0.49, 56.0), (0.56, 48.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 10.0), (0.07, 34.0), (0.14, 10.0), (0.21, 8.0), (0.28, 60.0), (0.35, 100.0), (0.42, 80.0), (0.49, 30.0), (0.56, 10.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 132.0), (0.07, 112.0), (0.14, 84.0), (0.21, 56.0), (0.28, 48.0), (0.35, 62.0), (0.42, 86.0), (0.49, 112.0), (0.56, 132.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 60.0), (0.07, 100.0), (0.14, 80.0), (0.21, 30.0), (0.28, 10.0), (0.35, 34.0), (0.42, 10.0), (0.49, 8.0), (0.56, 60.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 84.0), (0.07, 80.0), (0.14, 76.0), (0.21, 72.0), (0.28, 68.0), (0.35, 72.0), (0.42, 76.0), (0.49, 80.0), (0.56, 84.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -34.0), (0.07, -30.0), (0.14, -26.0), (0.21, -22.0), (0.28, -18.0), (0.35, -22.0), (0.42, -26.0), (0.49, -30.0), (0.56, -34.0)])},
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
                "cloak_upper": {"rotate": rot_keys([(0, 132.0), (0.18, 136.0), (0.45, 134.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 4.0), (0.18, 8.0), (0.45, 6.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 70.0), (0.18, 40.0), (0.45, 52.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 20.0), (0.18, 95.0), (0.45, 80.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 110.0), (0.18, 125.0), (0.45, 118.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 30.0), (0.18, 50.0), (0.45, 42.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 96.0), (0.18, 104.0), (0.45, 100.0)])},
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
                "cloak_upper": {"rotate": rot_keys([(0, 124.0), (0.3, 130.0), (0.6, 124.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 8.0), (0.3, 14.0), (0.6, 8.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 62.0), (0.3, 56.0), (0.6, 62.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 30.0), (0.3, 24.0), (0.6, 30.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 112.0), (0.3, 120.0), (0.6, 112.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 26.0), (0.3, 36.0), (0.6, 26.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 92.0), (0.3, 96.0), (0.6, 92.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, -16.0), (0.3, -10.0), (0.6, -16.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, 40.0), (0.3, 32.0), (0.6, 40.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -30.0), (0.3, -24.0), (0.6, -30.0)])},
                "lantern": {"rotate": rot_keys([(0, 55.0), (0.3, 48.0), (0.6, 55.0)])},
            },
        },
        "swing": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -35.0), (0.45, 0.0, -34.0), (0.9, 0.0, -35.0)])},
                "torso": {"rotate": rot_keys([(0, -7.0), (0.45, 5.0), (0.9, -7.0)])},
                "head": {"rotate": rot_keys([(0, -8.0), (0.45, 0.0), (0.9, -8.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 134.0), (0.45, 146.0), (0.9, 134.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 12.0), (0.45, 24.0), (0.9, 12.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, -108.0), (0.45, -100.0), (0.9, -108.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, 22.0), (0.45, 18.0), (0.9, 22.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, -96.0), (0.45, -88.0), (0.9, -96.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, 14.0), (0.45, 10.0), (0.9, 14.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 108.0), (0.45, 124.0), (0.9, 108.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 36.0), (0.45, 48.0), (0.9, 36.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 122.0), (0.45, 138.0), (0.9, 122.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 30.0), (0.45, 44.0), (0.9, 30.0)])},
                "lantern": {"rotate": rot_keys([(0, 172.0), (0.45, 180.0), (0.9, 172.0)])},
            },
        },
        "climb": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -34.0), (0.4, 0.0, -35.5), (0.8, 0.0, -34.0)])},
                "torso": {"rotate": rot_keys([(0, 4.0), (0.4, 2.0), (0.8, 4.0)])},
                "head": {"rotate": rot_keys([(0, -10.0), (0.4, -12.0), (0.8, -10.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 120.0), (0.4, 128.0), (0.8, 120.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, -4.0), (0.4, 6.0), (0.8, -4.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, -150.0), (0.4, -110.0), (0.8, -150.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, 10.0), (0.4, 26.0), (0.8, 10.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, -110.0), (0.4, -150.0), (0.8, -110.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, 26.0), (0.4, 10.0), (0.8, 26.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 50.0), (0.4, 96.0), (0.8, 50.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 60.0), (0.4, 10.0), (0.8, 60.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 96.0), (0.4, 50.0), (0.8, 96.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 10.0), (0.4, 60.0), (0.8, 10.0)])},
                "lantern": {"rotate": rot_keys([(0, 150.0), (0.4, 160.0), (0.8, 150.0)])},
            },
        },
        "swim": {
            "loop": True,
            "bones": {
                "pelvis": {"translate": tr_keys([(0, 0.0, -35.0), (0.24, 0.0, -37.0), (0.48, 0.0, -35.0), (0.72, 0.0, -37.0), (0.96, 0.0, -35.0)])},
                "torso": {"rotate": rot_keys([(0, 68.0), (0.24, 72.0), (0.48, 68.0), (0.72, 72.0), (0.96, 68.0)])},
                "head": {"rotate": rot_keys([(0, -48.0), (0.24, -52.0), (0.48, -48.0), (0.72, -52.0), (0.96, -48.0)])},
                "cloak_upper": {"rotate": rot_keys([(0, 98.0), (0.24, 106.0), (0.48, 98.0), (0.72, 104.0), (0.96, 98.0)])},
                "cloak_lower": {"rotate": rot_keys([(0, 6.0), (0.24, 16.0), (0.48, 8.0), (0.72, 18.0), (0.96, 6.0)])},
                "leg_front_upper": {"rotate": rot_keys([(0, 152.0), (0.24, 174.0), (0.48, 152.0), (0.72, 174.0), (0.96, 152.0)])},
                "leg_front_lower": {"rotate": rot_keys([(0, 20.0), (0.24, 6.0), (0.48, 20.0), (0.72, 6.0), (0.96, 20.0)])},
                "leg_back_upper": {"rotate": rot_keys([(0, 174.0), (0.24, 152.0), (0.48, 174.0), (0.72, 152.0), (0.96, 174.0)])},
                "leg_back_lower": {"rotate": rot_keys([(0, 6.0), (0.24, 20.0), (0.48, 6.0), (0.72, 20.0), (0.96, 6.0)])},
                "arm_front_upper": {"rotate": rot_keys([(0, -76.0), (0.24, 14.0), (0.48, 76.0), (0.72, -96.0), (0.96, -76.0)])},
                "arm_front_lower": {"rotate": rot_keys([(0, -10.0), (0.24, 38.0), (0.48, 14.0), (0.72, -32.0), (0.96, -10.0)])},
                "arm_back_upper": {"rotate": rot_keys([(0, 76.0), (0.24, -96.0), (0.48, -76.0), (0.72, 14.0), (0.96, 76.0)])},
                "arm_back_lower": {"rotate": rot_keys([(0, 14.0), (0.24, -32.0), (0.48, -10.0), (0.72, 38.0), (0.96, 14.0)])},
                "lantern": {"rotate": rot_keys([(0, 48.0), (0.24, 30.0), (0.48, 18.0), (0.72, 62.0), (0.96, 48.0)])},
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
    # Linear pelvis curves keep the stance-foot grounding keys from easing
    # past the ground between samples.
    for clip_name in ("walk", "run"):
        for key in rig["animations"][clip_name]["bones"]["pelvis"]["translate"]:
            if "curve" in key:
                key["curve"] = [0.0, 0.0, 1.0, 1.0]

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

    # Distant misty mountain ridges. Every harmonic is an integer multiple of
    # the tile width, so the ridge height and slope match exactly at x = 0 and
    # x = w and the backdrop tiles horizontally without a vertical seam.
    def periodic(x: float, harmonics) -> float:
        total = 0.0
        for k, amp, phase in harmonics:
            total += amp * math.sin(2.0 * math.pi * k * x / w + phase)
        return total

    ridge1 = [(0, h)]
    for x in range(0, w + 1, 4):
        y = h * 0.60 + periodic(x, [(3, h * 0.060, 0.7), (7, h * 0.030, 2.1), (13, h * 0.012, 4.0)])
        ridge1.append((x, int(round(y))))
    ridge1.append((w, h))
    d.polygon(ridge1, fill=(22, 33, 52, 215))

    # Midground forest treeline ridge
    ridge2 = [(0, h)]
    for x in range(0, w + 1, 4):
        xx = float(x)
        spire = abs(periodic(xx, [(21, 1.0, 0.0)])) * h * 0.045 + abs(periodic(xx, [(47, 1.0, 1.2)])) * h * 0.022
        y = h * 0.72 + periodic(xx, [(5, h * 0.035, 0.8), (11, h * 0.014, 3.3)]) - spire
        ridge2.append((x, int(round(y))))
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



# ---------------------------------------------------------------------------
# Parallax / scenery art for the layered side-scroller backdrop.
# ---------------------------------------------------------------------------
def _noise1d(x: float, seed: float) -> float:
    """Smooth deterministic pseudo-noise in [-1, 1]."""
    return (math.sin(x * 0.0131 + seed) * 0.55 + math.sin(x * 0.0377 + seed * 2.3) * 0.30
            + math.sin(x * 0.0911 + seed * 0.7) * 0.15)


def _periodic_noise(x: float, w: float, seed: float, ks=(2, 5, 9, 17)) -> float:
    total = 0.0
    amp = 1.0
    norm = 0.0
    for i, k in enumerate(ks):
        total += amp * math.sin(2.0 * math.pi * k * x / w + seed * (i + 1) * 1.37)
        norm += amp
        amp *= 0.55
    return total / norm


def _rock_texture(base, light, dark, size, seed: int, cracks: int = 26) -> Image.Image:
    """Opaque shaded rock with soft blotches and cracks."""
    import random
    rnd = random.Random(seed)
    w, h = size
    rock = Image.new("RGBA", (w, h), base)
    blot = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(blot, "RGBA")
    for _ in range(int(w * h / 9000)):
        bx = rnd.uniform(0, w)
        by = rnd.uniform(0, h)
        br = rnd.uniform(18, 90)
        col = light if rnd.random() < 0.5 else dark
        bd.ellipse((bx - br, by - br * 0.6, bx + br, by + br * 0.6), fill=col[:3] + (rnd.randint(28, 70),))
    blot = blot.filter(ImageFilter.GaussianBlur(radius=14))
    rock.alpha_composite(blot)
    cd = ImageDraw.Draw(rock, "RGBA")
    for _ in range(cracks):
        x = rnd.uniform(0, w)
        y = rnd.uniform(0, h)
        pts = [(x, y)]
        for _ in range(rnd.randint(3, 6)):
            x += rnd.uniform(-40, 40)
            y += rnd.uniform(12, 46)
            pts.append((x, y))
        cd.line(pts, fill=dark[:3] + (120,), width=rnd.randint(2, 3))
    return rock


def build_cave(path: Path) -> None:
    """Organic rocky cavern: mountain mass with sloped sides and an arched
    interior. World placement: image (0, 0) == world (600, -260), 1 px = 1 unit.
    The rope anchor (1085, 128) sits just under the arch crown."""
    from PIL import ImageChops
    SS = 2
    W, H = 1000, 1720  # world x 600..1600, y -1200..520
    ox, oy = 600.0, -1200.0

    def P(x, y):
        return ((x - ox) * SS, (y - oy) * SS)

    big = (W * SS, H * SS)
    top = -1200.0

    # Hand-placed rocky outline (no spline smoothing, which bowed the silhouette
    # into a vase). Left slope climbs from the glade, right slope descends to the terrace.
    outer_px = [
        (636.0, 520.0), (632.0, 484.0), (646.0, 462.0), (668.0, 440.0), (676.0, 404.0),
        (700.0, 372.0), (716.0, 330.0), (742.0, 300.0), (752.0, 262.0), (778.0, 226.0),
        (790.0, 184.0), (812.0, 150.0), (820.0, 108.0), (838.0, 70.0), (846.0, 24.0),
        (858.0, -20.0), (854.0, -80.0), (866.0, -150.0), (860.0, -240.0), (868.0, -330.0),
        (858.0, -430.0), (864.0, top),
        (1448.0, top), (1454.0, -430.0), (1446.0, -330.0), (1456.0, -240.0), (1450.0, -150.0),
        (1462.0, -80.0), (1458.0, -20.0), (1472.0, 24.0), (1480.0, 70.0), (1498.0, 108.0),
        (1506.0, 150.0), (1526.0, 184.0), (1536.0, 226.0), (1554.0, 262.0), (1562.0, 300.0),
        (1576.0, 330.0), (1582.0, 372.0), (1592.0, 404.0), (1596.0, 440.0), (1600.0, 462.0),
        (1596.0, 484.0), (1600.0, 520.0),
    ]
    rough = [P(x, y) for x, y in outer_px]
    outer_mask = Image.new("L", big, 0)
    ImageDraw.Draw(outer_mask).polygon(rough, fill=255)

    inner_world = [
        (782.0, 520.0), (784.0, 440.0), (790.0, 372.0), (800.0, 310.0), (816.0, 256.0),
        (840.0, 212.0), (872.0, 178.0), (912.0, 152.0), (960.0, 134.0), (1014.0, 124.0),
        (1085.0, 119.0), (1156.0, 123.0), (1214.0, 132.0), (1268.0, 148.0), (1314.0, 172.0),
        (1350.0, 206.0), (1376.0, 250.0), (1394.0, 304.0), (1404.0, 366.0), (1410.0, 432.0),
        (1412.0, 520.0),
    ]
    inner = smooth_poly([P(x, y) for x, y in inner_world], steps=10, closed=False)
    inner_poly = inner + [P(1412.0, 520.0), P(782.0, 520.0)]
    inner_mask = Image.new("L", big, 0)
    ImageDraw.Draw(inner_mask).polygon(inner_poly, fill=255)

    stal = Image.new("L", big, 0)
    sd = ImageDraw.Draw(stal)
    crown = {}
    for (x, y) in inner:
        crown[int(round(x))] = y
    for wx, ww, wh in [(846.0, 26.0, 40.0), (905.0, 18.0, 30.0), (962.0, 24.0, 52.0),
                       (1012.0, 14.0, 24.0), (1168.0, 20.0, 36.0), (1218.0, 28.0, 58.0),
                       (1276.0, 16.0, 28.0), (1330.0, 24.0, 44.0), (1372.0, 18.0, 30.0)]:
        cx, _ = P(wx, 0.0)
        cy = crown.get(int(round(cx)), P(0, 140.0)[1]) - 4 * SS
        hw = ww * 0.5 * SS
        hgt = wh * SS
        sd.polygon([(cx - hw, cy), (cx + hw, cy), (cx + hw * 0.45, cy + hgt * 0.55),
                    (cx + hw * 0.12, cy + hgt), (cx - hw * 0.18, cy + hgt * 0.62),
                    (cx - hw * 0.55, cy + hgt * 0.35)], fill=255)

    rock_mask = ImageChops.subtract(outer_mask, inner_mask)
    rock_mask = ImageChops.lighter(rock_mask, stal)

    rock = _rock_texture((24, 32, 50, 255), (52, 68, 98, 255), (10, 14, 24, 255), big, 7, cracks=40)
    rock.putalpha(rock_mask)

    interior = _rock_texture((12, 17, 29, 255), (30, 40, 62, 255), (5, 8, 14, 255), big, 11, cracks=30)
    shade = Image.new("RGBA", big, (0, 0, 0, 0))
    shd = ImageDraw.Draw(shade, "RGBA")
    for y in range(big[1]):
        wy = y / SS + oy
        t = min(1.0, max(0.0, (wy - 110.0) / 380.0))
        shd.line([(0, y), (big[0], y)], fill=(0, 0, 0, int(110 * (1.0 - t))))
    interior.alpha_composite(shade)
    # Soft ambient occlusion where the back wall meets the arch rim.
    ao = inner_mask.filter(ImageFilter.GaussianBlur(radius=10 * SS))
    ao_layer = Image.new("RGBA", big, (0, 0, 0, 120))
    ao_inv = ImageChops.invert(ao)
    interior.paste(Image.new("RGBA", big, (2, 3, 6, 255)), (0, 0), ImageChops.multiply(ao_inv, inner_mask).point(lambda v: int(v * 0.55)))
    interior.putalpha(inner_mask)

    out = Image.new("RGBA", big, (0, 0, 0, 0))
    out.alpha_composite(interior)
    out.alpha_composite(rock)

    rim = Image.new("RGBA", big, (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim, "RGBA")
    rd.line(rough + [rough[0]], fill=(118, 156, 196, 150), width=3)
    rd.line(inner, fill=(104, 140, 180, 190), width=4)
    rim_mask = ImageChops.lighter(rock_mask, inner_mask)
    rim.putalpha(ImageChops.multiply(rim.split()[3], rim_mask))
    out.alpha_composite(rim)

    ad = ImageDraw.Draw(out, "RGBA")
    ax, ay = P(1085.0, 128.0)
    ad.rounded_rectangle((ax - 15 * SS, ay - 22 * SS, ax + 15 * SS, ay - 4 * SS), radius=3 * SS,
                         fill=(40, 50, 70, 255), outline=(92, 120, 156, 200), width=SS)
    ad.ellipse((ax - 6 * SS, ay - 10 * SS, ax + 6 * SS, ay + 3 * SS), outline=(120, 146, 178, 255), width=2 * SS)

    out = out.resize((W, H), Image.Resampling.LANCZOS)
    path.parent.mkdir(parents=True, exist_ok=True)
    out.save(path)


def _pine(d: ImageDraw.ImageDraw, x: float, base: float, hgt: float, wid: float, fill) -> None:
    d.rectangle((x - wid * 0.05, base - hgt * 0.18, x + wid * 0.05, base + 2), fill=fill)
    for t in range(5):
        ty = base - hgt * (0.12 + t * 0.17)
        tw = wid * 0.5 * (1.0 - t * 0.15)
        d.polygon([(x, ty - hgt * 0.30), (x - tw, ty + hgt * 0.06), (x + tw, ty + hgt * 0.06)], fill=fill)


def build_hills(path: Path) -> None:
    """Tileable mid-far parallax band: misted hills with distant pine silhouettes."""
    w, h = 1024, 360
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    hill = []
    for x in range(0, w + 1, 4):
        y = 150.0 + _periodic_noise(x, w, 0.9, (2, 3, 7, 13)) * 46.0
        hill.append((x, y))
    crest = dict((int(x), y) for x, y in hill)

    pines = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    pd = ImageDraw.Draw(pines, "RGBA")
    spots = [40, 96, 150, 232, 300, 344, 420, 470, 560, 612, 690, 742, 812, 870, 950, 996]
    for i, sx in enumerate(spots):
        base = crest.get(int(sx // 4 * 4), 150.0) + 14.0
        hgt = 110.0 + (i * 37 % 70)
        wid = 44.0 + (i * 23 % 26)
        for dx in (-w, 0, w):
            _pine(pd, sx + dx, base, hgt, wid, (20, 30, 48, 255))
    im.alpha_composite(pines)

    hd = ImageDraw.Draw(im, "RGBA")
    hd.polygon(hill + [(w, h), (0, h)], fill=(17, 26, 42, 255))
    hill2 = []
    for x in range(0, w + 1, 4):
        y = 236.0 + _periodic_noise(x, w, 2.7, (3, 4, 8, 15)) * 34.0
        hill2.append((x, y))
    hd.polygon(hill2 + [(w, h), (0, h)], fill=(12, 18, 31, 255))

    mist = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    md = ImageDraw.Draw(mist, "RGBA")
    for y in range(h):
        t = min(1.0, max(0.0, (y - 150.0) / 210.0))
        md.line([(0, y), (w, y)], fill=(70, 98, 130, int(70 * t)))
    im.alpha_composite(mist)
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


def build_fg_bough(path: Path) -> None:
    """Foreground silhouette: a dark pine bough hanging in from a top corner."""
    w, h = 512, 320
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    col = (6, 9, 16, 255)
    d.polygon([(w, 10), (w, 44), (330, 96), (190, 150), (60, 214), (40, 196), (180, 128), (320, 72)], fill=col)
    for (bx, by, ln, ang) in [(430, 60, 120, 2.2), (360, 86, 140, 2.3), (290, 112, 130, 2.35),
                             (220, 140, 120, 2.4), (150, 170, 110, 2.45), (90, 196, 90, 2.5)]:
        ex = bx + math.cos(ang) * ln
        ey = by + math.sin(ang) * ln
        d.line([(bx, by), (ex, ey)], fill=col, width=7)
        for k in range(7):
            t = 0.15 + k * 0.12
            nx = bx + (ex - bx) * t
            ny = by + (ey - by) * t
            s = 26 - k * 2
            d.polygon([(nx, ny), (nx - s * 0.9, ny + s * 0.2), (nx - s * 0.3, ny + s * 0.9)], fill=col)
            d.polygon([(nx, ny), (nx + s * 0.2, ny + s * 1.0), (nx + s * 0.8, ny + s * 0.5)], fill=col)
    im = im.filter(ImageFilter.GaussianBlur(radius=1.2))
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


def build_fg_grass(path: Path) -> None:
    """Foreground silhouette: grass tufts / reeds along the bottom edge (tileable)."""
    import random
    w, h = 512, 160
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    col = (5, 8, 14, 255)
    d.rectangle((0, h - 14, w, h), fill=col)
    rnd = random.Random(5)
    x = 0.0
    while x < w:
        blades = rnd.randint(4, 8)
        bh = rnd.uniform(50, 130)
        for b in range(blades):
            lean = rnd.uniform(-26, 26)
            hh = bh * rnd.uniform(0.55, 1.0)
            bx = x + b * 3.0
            for dx in (-w, 0, w):
                d.polygon([(bx + dx - 2.2, h), (bx + dx + 2.2, h), (bx + dx + lean, h - hh)], fill=col)
        x += rnd.uniform(26, 58)
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


def build_fg_rock(path: Path) -> None:
    """Foreground silhouette: jagged cave rock framing a screen edge."""
    w, h = 220, 640
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    pts = [(0, 0)]
    for i in range(0, h + 1, 16):
        x = 120.0 + _noise1d(i, 4.2) * 46.0 - (30.0 if 200 < i < 420 else 0.0)
        pts.append((x, i))
    pts.append((0, h))
    d = ImageDraw.Draw(im, "RGBA")
    d.polygon(smooth_poly(pts, steps=4, closed=True), fill=(5, 8, 14, 255))
    im = im.filter(ImageFilter.GaussianBlur(radius=1.0))
    path.parent.mkdir(parents=True, exist_ok=True)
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
    build_cave(art / "duskward_cave.png")
    build_hills(art / "duskward_hills.png")
    build_fg_bough(art / "duskward_fg_bough.png")
    build_fg_grass(art / "duskward_fg_grass.png")
    build_fg_rock(art / "duskward_fg_rock.png")
    print("Generated all DUSKWARD assets successfully.")


if __name__ == "__main__":
    main()
