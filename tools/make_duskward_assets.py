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
    """Painterly atmospheric river water: translucent twilight-teal surface
    blending smoothly into deep slate-navy with soft angled moonlight shafts
    and gentle subsurface reflection ripples (no hard stripes)."""
    SS = 2
    W, H = 512, 192
    bw, bh = W * SS, H * SS
    im = Image.new("RGBA", (bw, bh), (0, 0, 0, 0))
    px = im.load()

    # Smooth vertical depth gradient + subtle horizontal subsurface wave shading
    for y in range(bh):
        t = y / max(1, bh - 1)
        # Non-linear curve: brighter translucent top, deeper slate bottom
        t_col = math.pow(t, 0.72)
        r_base = lerp(52.0, 7.0, t_col)
        g_base = lerp(96.0, 16.0, t_col)
        b_base = lerp(128.0, 29.0, t_col)
        # Soft fade-in over top 5px so the animated meniscus carries the surface edge,
        # and rich murky opacity toward the riverbed.
        if y < 6 * SS:
            a_base = lerp(95.0, 158.0, y / (6.0 * SS))
        else:
            a_base = lerp(158.0, 236.0, math.pow((y - 6.0 * SS) / max(1.0, bh - 6.0 * SS), 0.75))

        # Subtle subsurface ripple bands only in upper 30% of water
        ripple_env = math.exp(-t * 6.5)
        for x in range(bw):
            u = x / bw
            # Gentle multi-frequency subsurface ripple
            rip = (math.sin(u * math.tau * 3.0 + y * 0.14) * 0.55
                   + math.sin(u * math.tau * 7.0 - y * 0.22 + 1.4) * 0.45)
            delta = rip * 7.5 * ripple_env
            r = int(max(0, min(255, r_base + delta * 0.7)))
            g = int(max(0, min(255, g_base + delta * 0.95)))
            b = int(max(0, min(255, b_base + delta * 1.1)))
            a = int(max(0, min(255, a_base)))
            px[x, y] = (r, g, b, a)

    # Soft angled underwater moonlight caustic shafts
    shafts = Image.new("RGBA", (bw, bh), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shafts, "RGBA")
    for cx, sw, skew, alpha in [
        (0.14, 0.08, 0.12, 34),
        (0.33, 0.11, 0.14, 42),
        (0.54, 0.09, 0.13, 36),
        (0.74, 0.12, 0.14, 40),
        (0.90, 0.07, 0.12, 28),
    ]:
        x0 = cx * bw
        w0 = sw * bw
        dx = skew * bw
        poly = [
            (x0 - w0 * 0.45, 0),
            (x0 + w0 * 0.45, 0),
            (x0 + dx + w0 * 0.75, bh * 0.88),
            (x0 + dx - w0 * 0.75, bh * 0.88),
        ]
        sd.polygon(poly, fill=(130, 182, 215, alpha))
    shafts = shafts.filter(ImageFilter.GaussianBlur(radius=16 * SS))
    # Fade shafts smoothly toward the bottom so they vanish before the riverbed
    spx = shafts.load()
    for y in range(bh):
        fade = max(0.0, 1.0 - math.pow(y / max(1, bh - 1), 1.3))
        if fade < 0.999:
            for x in range(bw):
                sr, sg, sb, sa = spx[x, y]
                if sa:
                    spx[x, y] = (sr, sg, sb, int(sa * fade))
    im.alpha_composite(shafts)

    # Soft dark subsurface reflection troughs near top
    refl = Image.new("RGBA", (bw, bh), (0, 0, 0, 0))
    rd = ImageDraw.Draw(refl, "RGBA")
    for ry, rh, ra in [(12, 6, 36), (26, 8, 26), (44, 10, 18)]:
        rd.rectangle((0, ry * SS, bw, (ry + rh) * SS), fill=(6, 14, 24, ra))
    refl = refl.filter(ImageFilter.GaussianBlur(radius=5 * SS))
    im.alpha_composite(refl)

    im = im.resize((W, H), Image.Resampling.LANCZOS)
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


def build_river_basin(path_bg: Path, path_fg: Path) -> None:
    """Organic carved river valley & sloped rocky/earthen banks.
    World placement: image (0, 0) == world (3020, 445), size 860x260
    (world x 3020..3880, y 445..705).
    - path_bg: full carved earthen/rocky basin, submerged riverbed & boulders
      (drawn at layer 2 BEFORE hero and water).
    - path_fg: wet shoreline boulders, overhanging grass/roots & bank reeds
      framing left/right edges (drawn at layer 4 AFTER water so water tucks
      organically behind the sloped banks)."""
    import random
    from PIL import ImageChops

    SS = 2
    W, H = 860, 260
    ox, oy = 3020.0, 445.0
    big = (W * SS, H * SS)

    def P(x: float, y: float):
        return ((x - ox) * SS, (y - oy) * SS)

    def smoothstep(e0: float, e1: float, x: float) -> float:
        t = max(0.0, min(1.0, (x - e0) / max(1e-6, e1 - e0)))
        return t * t * (3.0 - 2.0 * t)

    def bed_y(wx: float) -> float:
        """Organic valley contour matching west ground (490), sloped west bank,
        uneven riverbed (~586..600), sloped east bank, and east shore (465)."""
        if wx <= 3102.0:
            base = 490.0
        elif wx < 3238.0:
            t = smoothstep(3102.0, 3238.0, wx)
            base = lerp(490.0, 588.0, t)
        elif wx <= 3652.0:
            base = 588.0 + math.sin((wx - 3238.0) * 0.015) * 6.0 + math.sin((wx - 3238.0) * 0.043 + 1.1) * 3.5
        elif wx < 3786.0:
            t = smoothstep(3652.0, 3786.0, wx)
            base = lerp(588.0, 465.0, t)
        else:
            base = 465.0
        # Add subtle rocky micro-undulation on slopes & bed, damped on flat ends
        edge_damp = smoothstep(3070.0, 3115.0, wx) * (1.0 - smoothstep(3775.0, 3815.0, wx))
        rough = (_noise1d(wx * 2.2, 3.1) * 4.5 + _noise1d(wx * 5.7, 9.4) * 2.2) * edge_damp
        return base + rough

    # --- 1. Background carved valley & riverbed ---
    poly = [P(3020.0, 705.0)]
    for i in range(0, W + 1, 4):
        wx = ox + i
        poly.append(P(wx, bed_y(wx)))
    poly.append(P(3880.0, 705.0))

    basin_mask = Image.new("L", big, 0)
    ImageDraw.Draw(basin_mask).polygon(poly, fill=255)

    # Rich layered earthen/rocky cross-section texture
    earth = _rock_texture((13, 18, 29, 255), (28, 39, 58, 255), (6, 9, 16, 255), big, 41, cracks=22)
    # Soft sedimentary strata bands
    strata = Image.new("RGBA", big, (0, 0, 0, 0))
    std = ImageDraw.Draw(strata, "RGBA")
    for sy_off, sh, col in [
        (16, 18, (22, 31, 47, 130)),
        (52, 24, (8, 12, 21, 150)),
        (96, 28, (18, 26, 40, 110)),
        (148, 36, (5, 8, 14, 175)),
    ]:
        pts = []
        for i in range(0, W + 1, 16):
            wx = ox + i
            pts.append(P(wx, bed_y(wx) + sy_off + math.sin(wx * 0.025) * 4.0))
        pts_bot = [(x, y + sh * SS) for (x, y) in reversed(pts)]
        std.polygon(pts + pts_bot, fill=col)
    strata = strata.filter(ImageFilter.GaussianBlur(radius=6 * SS))
    earth.alpha_composite(strata)

    # Wet-rock darkening near and below waterline (y >= 480)
    wet = Image.new("RGBA", big, (0, 0, 0, 0))
    wd = ImageDraw.Draw(wet, "RGBA")
    wd.rectangle((0, int((482.0 - oy) * SS), big[0], big[1]), fill=(4, 8, 16, 95))
    wet = wet.filter(ImageFilter.GaussianBlur(radius=10 * SS))
    earth.alpha_composite(wet)

    # Helper to draw a natural shaded river boulder (no 1px outline)
    def draw_boulder(img: Image.Image, cx: float, cy: float, rx: float, ry: float,
                     base_col, hi_col, seed_val: float, rot: float = 0.0) -> None:
        pts = []
        n = 16
        for k in range(n):
            ang = k * math.tau / n
            rad = 1.0 + 0.16 * math.sin(ang * 3.0 + seed_val) + 0.10 * math.cos(ang * 5.0 - seed_val * 1.7)
            lx = math.cos(ang) * rx * rad
            ly = math.sin(ang) * ry * rad
            # Flatten bottom slightly so boulders sit naturally in mud/earth
            if ly > ry * 0.45:
                ly = ry * 0.45 + (ly - ry * 0.45) * 0.4
            cr, sr = math.cos(rot), math.sin(rot)
            px_w = cx + lx * cr - ly * sr
            py_w = cy + lx * sr + ly * cr
            pts.append(P(px_w, py_w))
        bmask = Image.new("L", big, 0)
        ImageDraw.Draw(bmask).polygon(pts, fill=255)
        bimg = Image.new("RGBA", big, base_col)
        # Soft directional top-left moonlight highlight via shifted mask subtraction
        shifted = ImageChops.offset(bmask, int(3 * SS), int(5 * SS))
        rim_m = ImageChops.subtract(bmask, shifted).filter(ImageFilter.GaussianBlur(radius=2.5 * SS))
        rim_m = ImageChops.multiply(rim_m, bmask)
        hi_layer = Image.new("RGBA", big, hi_col)
        bimg.paste(hi_layer, (0, 0), rim_m)
        # Bottom shadow
        sh_shifted = ImageChops.offset(bmask, 0, int(-6 * SS))
        bot_m = ImageChops.subtract(bmask, sh_shifted).filter(ImageFilter.GaussianBlur(radius=3 * SS))
        bot_m = ImageChops.multiply(bot_m, bmask)
        bimg.paste(Image.new("RGBA", big, (4, 6, 12, 180)), (0, 0), bot_m)
        bimg.putalpha(bmask)
        img.alpha_composite(bimg)

    # Soft directional moonlight on upper slope rim (shifted mask, zero 1px stroke)
    shifted_basin = ImageChops.offset(basin_mask, 0, int(6 * SS))
    top_rim = ImageChops.subtract(basin_mask, shifted_basin).filter(ImageFilter.GaussianBlur(radius=4 * SS))
    top_rim = ImageChops.multiply(top_rim, basin_mask)
    # Stronger moonlit sheen on dry shore above waterline, dimmer underwater
    rim_tint = Image.new("RGBA", big, (0, 0, 0, 0))
    rtd = ImageDraw.Draw(rim_tint, "RGBA")
    rtd.rectangle((0, 0, big[0], int((496.0 - oy) * SS)), fill=(96, 134, 170, 145))
    rtd.rectangle((0, int((496.0 - oy) * SS), big[0], big[1]), fill=(52, 82, 112, 65))
    rim_tint = rim_tint.filter(ImageFilter.GaussianBlur(radius=8 * SS))
    earth.paste(rim_tint, (0, 0), top_rim)

    earth.putalpha(basin_mask)

    # Embedded stones & boulders along sloped banks and submerged riverbed
    rnd = random.Random(73)
    # West slope boulders
    for bx, rx, ry, rot in [
        (3095, 22, 13, 0.10), (3126, 26, 15, 0.38), (3156, 28, 16, 0.45),
        (3188, 30, 17, 0.40), (3218, 25, 14, 0.28),
    ]:
        by = bed_y(bx) + 4.0
        draw_boulder(earth, bx, by, rx, ry, (18, 26, 40, 255), (72, 102, 134, 120), bx * 0.13, rot)

    # Submerged riverbed stones & silt mounds
    for k in range(18):
        bx = 3240.0 + k * 23.0 + rnd.uniform(-6.0, 6.0)
        by = bed_y(bx) + rnd.uniform(1.0, 12.0)
        rx = rnd.uniform(12.0, 28.0)
        ry = rnd.uniform(7.0, 14.0)
        draw_boulder(earth, bx, by, rx, ry, (14, 22, 34, 255), (54, 84, 114, 95), k * 1.9, rnd.uniform(-0.2, 0.2))

    # East slope boulders
    for bx, rx, ry, rot in [
        (3665, 26, 15, -0.32), (3696, 28, 16, -0.44), (3726, 27, 15, -0.42),
        (3758, 25, 14, -0.34), (3788, 22, 12, -0.10),
    ]:
        by = bed_y(bx) + 4.0
        draw_boulder(earth, bx, by, rx, ry, (18, 26, 40, 255), (78, 112, 148, 130), bx * 0.17, rot)

    # Feather outer left (3020..3082) & outer right (3808..3876) alpha so the
    # basin blends seamlessly into the adjacent flagstone turf with zero seam.
    epx = earth.load()
    for x in range(big[0]):
        wx = x / SS + ox
        fade = 1.0
        if wx < 3082.0:
            fade = smoothstep(3022.0, 3082.0, wx)
        elif wx > 3808.0:
            fade = 1.0 - smoothstep(3808.0, 3876.0, wx)
        if fade < 0.999:
            for y in range(big[1]):
                r0, g0, b0, a0 = epx[x, y]
                if a0:
                    epx[x, y] = (r0, g0, b0, int(a0 * fade))

    out_bg = earth.resize((W, H), Image.Resampling.LANCZOS)
    path_bg.parent.mkdir(parents=True, exist_ok=True)
    out_bg.save(path_bg)

    # --- 2. Foreground bank edges, wet boulders, overhanging grass & reeds ---
    # Drawn AFTER water so the water surface tucks naturally behind both banks!
    fg = Image.new("RGBA", big, (0, 0, 0, 0))

    # Left foreground bank wedge (tucks water's left edge behind sloped earth/rock;
    # feathers cleanly to 0 at x = 3074..3106 so it never creates a hard vertical wall on dry land)
    left_fg_poly = [P(3074.0, 705.0)]
    for i in range(0, 108, 4):
        wx = 3074.0 + i
        lip = -1.0 if wx < 3126.0 else lerp(-1.0, 16.0, smoothstep(3126.0, 3180.0, wx))
        left_fg_poly.append(P(wx, bed_y(wx) + lip))
    left_fg_poly.append(P(3180.0, 705.0))

    # Right foreground bank wedge (tucks water's right edge behind sloped earth/rock;
    # feathers cleanly to 0 at x = 3784..3818 so it never creates a hard vertical wall on dry land)
    right_fg_poly = [P(3708.0, 705.0)]
    for i in range(0, 112, 4):
        wx = 3708.0 + i
        lip = lerp(16.0, -1.0, smoothstep(3708.0, 3762.0, wx)) if wx < 3762.0 else -1.0
        right_fg_poly.append(P(wx, bed_y(wx) + lip))
    right_fg_poly.append(P(3818.0, 705.0))

    fg_mask = Image.new("L", big, 0)
    fmd = ImageDraw.Draw(fg_mask)
    fmd.polygon(left_fg_poly, fill=255)
    fmd.polygon(right_fg_poly, fill=255)
    fg_rock = _rock_texture((11, 16, 26, 255), (24, 34, 50, 255), (5, 8, 14, 255), big, 53, cracks=10)
    fg_rock.putalpha(fg_mask)
    # Feather outer dry-land edges smoothly into the flagstone shore
    fpx = fg_rock.load()
    for x in range(big[0]):
        wx = x / SS + ox
        fade = 1.0
        if 3070.0 <= wx < 3106.0:
            fade = smoothstep(3074.0, 3106.0, wx)
        elif 3784.0 < wx <= 3822.0:
            fade = 1.0 - smoothstep(3784.0, 3818.0, wx)
        if fade < 0.999:
            for y in range(big[1]):
                r0, g0, b0, a0 = fpx[x, y]
                if a0:
                    fpx[x, y] = (r0, g0, b0, int(a0 * fade))
    fg.alpha_composite(fg_rock)

    # Wet dark shoreline boulders hugging both water edges
    for bx, rx, ry, rot in [
        (3082, 18, 10, 0.08), (3112, 22, 13, 0.28), (3138, 20, 12, 0.36), (3162, 18, 11, 0.42),
        (3726, 18, 11, -0.40), (3748, 21, 13, -0.35), (3774, 23, 13, -0.22), (3806, 18, 10, -0.05),
    ]:
        by = bed_y(bx) + 3.0
        draw_boulder(fg, bx, by, rx, ry, (11, 16, 26, 255), (62, 92, 124, 115), bx * 0.21, rot)

    # Graceful curved shore reeds & overhanging bank grass framing both banks
    fd = ImageDraw.Draw(fg, "RGBA")
    def draw_reed(rx_w: float, hgt: float, bend: float, width_px: float = 2.0) -> None:
        ry_w = bed_y(rx_w) + 3.0
        pts = []
        for s in range(7):
            t = s / 6.0
            cx = rx_w + bend * (t * t)
            cy = ry_w - hgt * t + abs(bend) * 0.14 * (t * t * t)
            pts.append(P(cx, cy))
        fd.line(pts, fill=(7, 11, 20, 235), width=max(1, int(width_px * SS)))
        # Subtle moonlit edge on upper half of stalk
        fd.line(pts[2:], fill=(36, 54, 76, 110), width=max(1, int(0.8 * SS)))

    # West bank reed cluster & arching grass (leaning gently over the water)
    for rx_w, hgt, bend, wpx in [
        (3078, 30, 10, 1.5), (3084, 42, 16, 1.8), (3090, 26, 8, 1.3),
        (3098, 52, 22, 2.0), (3103, 44, 20, 1.6), (3109, 36, 22, 1.5),
        (3115, 28, 18, 1.3), (3122, 20, 14, 1.2),
    ]:
        draw_reed(rx_w, hgt, bend, wpx)

    # East bank reed cluster & arching grass
    for rx_w, hgt, bend, wpx in [
        (3760, 22, -16, 1.3), (3766, 34, -20, 1.6), (3772, 48, -22, 2.0),
        (3778, 56, -18, 2.0), (3785, 40, -14, 1.6), (3792, 30, -10, 1.4),
        (3804, 38, -12, 1.6), (3812, 26, -8, 1.3),
    ]:
        draw_reed(rx_w, hgt, bend, wpx)

    # Drooping thin roots hanging down the upper wet banks
    for rx_w, drop, sway in [(3118, 24, 6), (3132, 18, 5), (3762, 22, -5), (3775, 28, -7)]:
        ry_w = bed_y(rx_w)
        pts = [P(rx_w, ry_w), P(rx_w + sway * 0.5, ry_w + drop * 0.5), P(rx_w + sway, ry_w + drop)]
        fd.line(pts, fill=(8, 12, 20, 200), width=max(1, SS))

    out_fg = fg.resize((W, H), Image.Resampling.LANCZOS)
    out_fg.save(path_fg)


# ---------------------------------------------------------------------------
# Parallax / scenery art for the layered side-scroller backdrop.
# ---------------------------------------------------------------------------
def _noise1d(x: float, seed: float) -> float:
    """Smooth deterministic pseudo-noise in [-1, 1]."""
    return (math.sin(x * 0.0131 + seed) * 0.55 + math.sin(x * 0.0377 + seed * 2.3) * 0.30
            + math.sin(x * 0.0911 + seed * 0.7) * 0.15)


def _fbm_rock(x: float, seed: float) -> float:
    """Multi-frequency fractured rock noise in roughly [-1, 1]."""
    return (math.sin(x * 0.0085 + seed) * 0.44
            + math.sin(x * 0.023 + seed * 1.9) * 0.28
            + math.sin(x * 0.057 + seed * 3.1) * 0.17
            + math.sin(x * 0.129 + seed * 0.7) * 0.11)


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
    """Opaque shaded rock with organic soft mineral blotches, angled strata
    facets, and subtle recessed crevice lines (never harsh cartoon outlines)."""
    import random
    rnd = random.Random(seed)
    w, h = size
    rock = Image.new("RGBA", (w, h), base)
    blot = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(blot, "RGBA")
    for _ in range(int(w * h / 8500)):
        bx = rnd.uniform(0, w)
        by = rnd.uniform(0, h)
        br = rnd.uniform(20, 96)
        col = light if rnd.random() < 0.46 else dark
        bd.ellipse((bx - br, by - br * 0.52, bx + br, by + br * 0.52),
                   fill=col[:3] + (rnd.randint(24, 62),))
    # Subtle tilted strata slabs
    for _ in range(int(h / 70)):
        sy = rnd.uniform(0, h)
        sh = rnd.uniform(14, 42)
        tilt = rnd.uniform(-24, 24)
        col = light if rnd.random() < 0.45 else dark
        bd.polygon([(0, sy), (w, sy + tilt), (w, sy + tilt + sh), (0, sy + sh)],
                   fill=col[:3] + (rnd.randint(14, 34),))
    blot = blot.filter(ImageFilter.GaussianBlur(radius=16))
    rock.alpha_composite(blot)

    crev = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    cd = ImageDraw.Draw(crev, "RGBA")
    for _ in range(cracks):
        x = rnd.uniform(0, w)
        y = rnd.uniform(0, h)
        pts = [(x, y)]
        for _ in range(rnd.randint(3, 6)):
            x += rnd.uniform(-44, 44)
            y += rnd.uniform(12, 48)
            pts.append((x, y))
        cd.line(pts, fill=dark[:3] + (90,), width=rnd.randint(2, 4))
    crev = crev.filter(ImageFilter.GaussianBlur(radius=1.5))
    rock.alpha_composite(crev)
    return rock


def build_cave(path: Path) -> None:
    """Limbo / Ori-inspired organic rocky cavern:
    - Craggy multi-frequency outer mountain slopes with boulders & ledges
    - Irregular fractured cavern ceiling & rocky mouth overhangs (NO semicircle!)
    - 3 distinct depth layers: deep stratified back cavern wall with soft mouth
      moonlight spill -> recessed mid-depth rock ribs -> dark basalt foreground
    - Organic clustered stalactites & drooping cave roots/tendrils
    - Soft mask-shifted directional moonlight rim (ZERO 1px cartoon outlines!)
    World placement: image (0, 0) == world (600, -1200), 1 px = 1 unit.
    Rope anchor at world (1700, -30)."""
    import random
    from PIL import ImageChops

    SS = 2
    W, H = 2140, 1720  # world x 600..2740, y -1200..520
    ox, oy = 600.0, -1200.0

    def P(x: float, y: float):
        return ((x - ox) * SS, (y - oy) * SS)

    big = (W * SS, H * SS)
    top = -1200.0

    # --- 1. Mountain cross-section (大山剖面): the rock mass is SOLID from the
    # left cliff face to the right cliff face, all the way from the ground up
    # past the top of the image, so no sky can ever show above the cavern.
    # Only the carved tunnel mouths at ground level open into the mountain. ---
    def left_face_x(wy: float) -> float:
        # Steep, rugged cliff: nearly vertical, slight batter toward the base.
        batter = 16.0 * max(0.0, min(1.0, (wy - 250.0) / 270.0)) if wy > 250.0 else 0.0
        crag = _fbm_rock(wy * 1.25, 2.3) * 13.0 + math.sin(wy * 0.052) * 5.0
        ledge = -9.0 if (120.0 < wy < 165.0 or 300.0 < wy < 338.0) else 0.0
        return max(601.0, 640.0 - batter + crag + ledge)

    def right_face_x(wy: float) -> float:
        batter = 16.0 * max(0.0, min(1.0, (wy - 250.0) / 270.0)) if wy > 250.0 else 0.0
        crag = _fbm_rock(wy * 1.25, 8.7) * 13.0 + math.sin(wy * 0.049 + 1.2) * 5.0
        ledge = 9.0 if (150.0 < wy < 196.0 or 318.0 < wy < 352.0) else 0.0
        return min(2738.0, 2700.0 + batter + crag + ledge)

    outer_pts = []
    for step in range(150):
        wy = lerp(520.0, top, step / 149.0)
        outer_pts.append(P(left_face_x(wy), wy))
    for step in range(150):
        wy = lerp(top, 520.0, step / 149.0)
        outer_pts.append(P(right_face_x(wy), wy))

    outer_mask = Image.new("L", big, 0)
    ImageDraw.Draw(outer_mask).polygon(outer_pts, fill=255)

    # --- 2. Organic fractured cavern vault (NO semicircle!) ---
    def vault_y(wx: float) -> float:
        """Long mountain cross-section ceiling:
        low jagged entry tunnel -> grand high chamber over the chasm -> low exit passage."""
        def ss(a, b, x):
            t = max(0.0, min(1.0, (x - a) / (b - a)))
            return t * t * (3.0 - 2.0 * t)

        rise = ss(1120.0, 1460.0, wx)
        fall = ss(2060.0, 2400.0, wx)
        high = rise * (1.0 - fall)
        base = 318.0 + (-100.0 - 318.0) * high
        frac = _fbm_rock(wx * 1.35, 4.7) * (16.0 + 14.0 * high) + math.sin(wx * 0.052 + 0.8) * 7.0
        shelf = 0.0
        if 900.0 < wx < 980.0 or 2260.0 < wx < 2340.0:
            shelf += 12.0
        elif 1580.0 < wx < 1660.0 or 1840.0 < wx < 1940.0:
            shelf -= 16.0
        piton_boss = 16.0 * math.exp(-((wx - 1700.0) / 32.0) ** 2)
        return base + frac + shelf + piton_boss

    # Build inner cavern polygon with jagged side-wall outcrops
    inner_pts = []
    for step in range(18):
        t = step / 17.0
        wy = lerp(520.0, 318.0, t)
        wx = 790.0 + t * 22.0 + _fbm_rock(wy * 2.1, 1.7) * 12.0
        inner_pts.append(P(wx, wy))
    for step in range(220):
        t = step / 219.0
        wx = lerp(816.0, 2560.0, t)
        wy = vault_y(wx)
        inner_pts.append(P(wx, wy))
    for step in range(18):
        t = step / 17.0
        wy = lerp(318.0, 520.0, t)
        wx = 2564.0 + t * 24.0 + _fbm_rock(wy * 2.1, 6.9) * 12.0
        inner_pts.append(P(wx, wy))

    inner_poly = inner_pts + [P(2592.0, 520.0), P(786.0, 520.0)]
    inner_mask = Image.new("L", big, 0)
    ImageDraw.Draw(inner_mask).polygon(inner_poly, fill=255)

    # --- 3. Organic clustered stalactites merged directly into rock_mask ---
    def add_stalactite_cluster(mask_img: Image.Image, formations) -> None:
        sd = ImageDraw.Draw(mask_img)
        for wx, ww, wh, seed_s in formations:
            cy_w = vault_y(wx) - 6.0
            # Multi-segment tapered organic dripstone / fractured rock tooth
            pts = [
                P(wx - ww * 0.62, cy_w - 4.0),
                P(wx - ww * 0.44, cy_w + wh * 0.24),
                P(wx - ww * 0.26 + math.sin(seed_s) * 2.5, cy_w + wh * 0.54),
                P(wx - ww * 0.11, cy_w + wh * 0.80),
                P(wx + math.sin(seed_s * 1.7) * 2.0, cy_w + wh),
                P(wx + ww * 0.14, cy_w + wh * 0.74),
                P(wx + ww * 0.30 + math.cos(seed_s) * 2.5, cy_w + wh * 0.46),
                P(wx + ww * 0.46, cy_w + wh * 0.20),
                P(wx + ww * 0.64, cy_w - 4.0),
            ]
            sd.polygon(pts, fill=255)

    stal_fg = Image.new("L", big, 0)
    fg_formations = [
        (850.0, 26.0, 36.0, 1.1), (890.0, 18.0, 26.0, 2.3), (940.0, 22.0, 32.0, 3.7),
        (1000.0, 20.0, 28.0, 4.2), (1060.0, 24.0, 34.0, 5.1),
        (1280.0, 34.0, 70.0, 6.4), (1340.0, 26.0, 52.0, 7.3), (1410.0, 40.0, 96.0, 8.1),
        (1470.0, 24.0, 48.0, 9.2), (1530.0, 36.0, 88.0, 10.4), (1590.0, 22.0, 44.0, 11.1),
        (1640.0, 18.0, 36.0, 12.3),
        (1760.0, 20.0, 40.0, 13.7), (1820.0, 38.0, 92.0, 14.5), (1880.0, 24.0, 50.0, 15.2),
        (1940.0, 34.0, 80.0, 16.1), (2010.0, 28.0, 64.0, 17.4), (2080.0, 22.0, 46.0, 18.2),
        (2280.0, 24.0, 34.0, 19.1), (2340.0, 20.0, 28.0, 20.2), (2410.0, 26.0, 36.0, 21.3),
        (2480.0, 22.0, 30.0, 22.4), (2530.0, 18.0, 26.0, 23.5),
    ]
    add_stalactite_cluster(stal_fg, fg_formations)

    rock_mask = ImageChops.subtract(outer_mask, inner_mask)
    rock_mask = ImageChops.lighter(rock_mask, stal_fg)

    # --- 4. Layer 1: Deep Background Cavern Wall ---
    interior = _rock_texture((9, 13, 23, 255), (22, 31, 49, 255), (4, 6, 12, 255), big, 11, cracks=26)

    # Distant recessed stone pillars / buttresses inside the cavern for depth
    pillars = Image.new("RGBA", big, (0, 0, 0, 0))
    pd = ImageDraw.Draw(pillars, "RGBA")
    for px0, pw in [(980, 58), (1320, 70), (1560, 54), (1860, 76), (2140, 60), (2420, 52)]:
        pts = [P(px0, -70), P(px0 + pw, -70),
               P(px0 + pw + 12, 320), P(px0 + pw + 22, 520),
               P(px0 - 18, 520), P(px0 - 10, 310)]
        pd.polygon(pts, fill=(6, 9, 17, 150))
    pillars = pillars.filter(ImageFilter.GaussianBlur(radius=9 * SS))
    interior.alpha_composite(pillars)

    # Deep vertical cavern shadow gradient (darkest at ceiling, softly misty lower down)
    shade = Image.new("RGBA", big, (0, 0, 0, 0))
    shd = ImageDraw.Draw(shade, "RGBA")
    for y in range(int((90.0 - oy) * SS), big[1]):
        wy = y / SS + oy
        t = min(1.0, max(0.0, (wy - 100.0) / 400.0))
        shd.line([(0, y), (big[0], y)], fill=(2, 4, 9, int(145 * (1.0 - t * 0.72))))
    interior.alpha_composite(shade)

    # Soft atmospheric moonlight spilling in from BOTH cave mouths (no hard cutoff!)
    spill = Image.new("RGBA", big, (0, 0, 0, 0))
    spd = ImageDraw.Draw(spill, "RGBA")
    # Left entrance moonlit mist
    lx0, ly0 = P(830.0, 415.0)
    spd.ellipse((lx0 - 135 * SS, ly0 - 155 * SS, lx0 + 165 * SS, ly0 + 120 * SS),
                fill=(66, 98, 136, 68))
    # Right exit moonlit mist
    rx0, ry0 = P(2560.0, 410.0)
    spd.ellipse((rx0 - 165 * SS, ry0 - 155 * SS, rx0 + 135 * SS, ry0 + 120 * SS),
                fill=(66, 98, 136, 68))
    spill = spill.filter(ImageFilter.GaussianBlur(radius=42 * SS))
    interior.alpha_composite(spill)

    # --- 5. Layer 2: Recessed Mid-Depth Rock Ribs & Secondary Stalactites ---
    mid_rib_pts = []
    for step in range(88):
        t = step / 87.0
        wx = lerp(810.0, 2560.0, t)
        inset = 22.0 + 18.0 * (0.5 + 0.5 * math.sin(wx * 0.027 + 2.1))
        wy = vault_y(wx) + inset
        mid_rib_pts.append(P(wx, wy))
    mid_rib_poly = [P(780.0, -420.0), P(2600.0, -420.0), P(2600.0, 520.0), P(2550.0, 520.0)]         + list(reversed(mid_rib_pts)) + [P(810.0, 520.0), P(760.0, 520.0)]
    mid_rib_mask = Image.new("L", big, 0)
    ImageDraw.Draw(mid_rib_mask).polygon(mid_rib_poly, fill=255)
    # Secondary recessed stalactites in the mid-layer
    mid_stals = [
        (910.0, 22.0, 30.0, 21.1), (1040.0, 20.0, 28.0, 22.4),
        (1380.0, 30.0, 70.0, 23.8), (1500.0, 26.0, 58.0, 24.5),
        (1790.0, 32.0, 76.0, 25.2), (1970.0, 28.0, 64.0, 26.1),
        (2120.0, 24.0, 50.0, 27.2), (2440.0, 20.0, 28.0, 28.3),
    ]
    add_stalactite_cluster(mid_rib_mask, mid_stals)
    mid_rib_mask = ImageChops.multiply(mid_rib_mask, inner_mask)

    mid_rock = _rock_texture((12, 17, 29, 255), (26, 36, 56, 255), (5, 8, 15, 255), big, 19, cracks=18)
    mid_rock.putalpha(mid_rib_mask)
    # Soft drop shadow cast by mid-rib onto deep wall
    mid_shadow = mid_rib_mask.filter(ImageFilter.GaussianBlur(radius=14 * SS))
    interior.paste(Image.new("RGBA", big, (2, 4, 8, 145)), (0, 0),
                   ImageChops.multiply(mid_shadow, inner_mask))
    interior.alpha_composite(mid_rock)

    # Soft ambient occlusion where the foreground arch meets the cavern interior
    ao = rock_mask.filter(ImageFilter.GaussianBlur(radius=16 * SS))
    interior.paste(Image.new("RGBA", big, (2, 3, 7, 165)), (0, 0),
                   ImageChops.multiply(ao, inner_mask))
    interior.putalpha(inner_mask)

    # --- 6. Layer 3: Foreground Main Rock Mass (ZERO 1px outlines!) ---
    rock = _rock_texture((18, 25, 40, 255), (40, 54, 80, 255), (8, 12, 21, 255), big, 7, cracks=34)

    # Subtle dark inner-depth shadow along the lower rock underside
    rock_up = ImageChops.offset(rock_mask, 0, int(-10 * SS))
    underside = ImageChops.subtract(rock_mask, rock_up).filter(ImageFilter.GaussianBlur(radius=7 * SS))
    underside = ImageChops.multiply(underside, rock_mask)
    rock.paste(Image.new("RGBA", big, (5, 8, 15, 160)), (0, 0), underside)

    # Crisp, restrained directional moonlit rock bevel on upper outer crags ONLY
    # (computed via small shifted mask subtraction + gentle blur — ZERO 1px stroke, no airbrushed halo!)
    left_shift = ImageChops.offset(outer_mask, int(4 * SS), int(5 * SS))
    left_rim = ImageChops.subtract(outer_mask, left_shift).filter(ImageFilter.GaussianBlur(radius=2.0 * SS))
    left_rim = ImageChops.multiply(left_rim, rock_mask)

    right_shift = ImageChops.offset(outer_mask, int(-4 * SS), int(5 * SS))
    right_rim = ImageChops.subtract(outer_mask, right_shift).filter(ImageFilter.GaussianBlur(radius=2.0 * SS))
    right_rim = ImageChops.multiply(right_rim, rock_mask)

    outer_rim = ImageChops.lighter(left_rim, right_rim)
    rock.paste(Image.new("RGBA", big, (84, 118, 154, 88)), (0, 0), outer_rim)

    # Very subtle cool atmospheric bounce light along the inner mouth edges
    # fading completely into dark rock near the ceiling
    inner_edge = ImageChops.subtract(
        inner_mask.filter(ImageFilter.MaxFilter(5)), inner_mask
    ).filter(ImageFilter.GaussianBlur(radius=5 * SS))
    inner_edge = ImageChops.multiply(inner_edge, rock_mask)
    mouth_grad = Image.new("RGBA", big, (0, 0, 0, 0))
    mgd = ImageDraw.Draw(mouth_grad, "RGBA")
    for y in range(int((140.0 - oy) * SS), big[1]):
        wy = y / SS + oy
        t = min(1.0, max(0.0, (wy - 170.0) / 310.0))
        mgd.line([(0, y), (big[0], y)], fill=(86, 122, 160, int(115 * t * t)))
    rock.paste(mouth_grad, (0, 0), inner_edge)

    # Subtle sedimentary strata across the cut mountain mass (cross-section
    # read), fading out toward the cavern so the ceiling stays readable.
    strata = Image.new("RGBA", big, (0, 0, 0, 0))
    srd = ImageDraw.Draw(strata, "RGBA")
    srnd = random.Random(77)
    sy = top + 40.0
    band_i = 0
    while sy < 520.0:
        thick = srnd.uniform(10.0, 30.0)
        tilt = srnd.uniform(-10.0, 10.0)
        light = band_i % 3 == 0
        col = (46, 62, 90, 46) if light else (6, 9, 16, 70)
        pts_top = []
        for i in range(0, W + 1, 20):
            wx = ox + i
            pts_top.append(P(wx, sy + tilt * (wx - 1100.0) / 1000.0 + _fbm_rock(wx * 1.3, band_i * 0.7) * 4.0))
        pts_bot = [(x, y + thick * SS) for (x, y) in reversed(pts_top)]
        srd.polygon(pts_top + pts_bot, fill=col)
        # thin darker seam under each stratum
        srd.line([(x, y + thick * SS) for (x, y) in pts_top], fill=(4, 6, 11, 80), width=SS)
        sy += thick + srnd.uniform(14.0, 40.0)
        band_i += 1
    strata = strata.filter(ImageFilter.GaussianBlur(radius=1.6 * SS))
    strata_fade = Image.new("L", big, 255)
    sfd = ImageDraw.Draw(strata_fade)
    for y in range(big[1]):
        wy = y / SS + oy
        # full strength high above the cavern, fading near the ceiling
        f = 1.0 - max(0.0, min(1.0, (wy + 40.0) / 200.0))
        sfd.line([(0, y), (big[0], y)], fill=int(255 * (0.25 + 0.75 * f)))
    strata.putalpha(ImageChops.multiply(strata.split()[3], strata_fade))
    rock.alpha_composite(strata)

    # Directional moonlight on the two outer cliff faces (soft, no outline).
    face_rim = ImageChops.lighter(left_rim, right_rim)
    rock.paste(Image.new("RGBA", big, (96, 132, 170, 120)), (0, 0), face_rim)

    rock.putalpha(rock_mask)

    # --- 7. Composite all 3 depth layers + delicate hanging cave roots ---
    out = Image.new("RGBA", big, (0, 0, 0, 0))
    out.alpha_composite(interior)
    out.alpha_composite(rock)

    # Delicate drooping moss/root tendrils hanging from ceiling crevices
    roots = Image.new("RGBA", big, (0, 0, 0, 0))
    rtd = ImageDraw.Draw(roots, "RGBA")
    rnd = random.Random(31)
    for rx_w in [860, 920, 990, 1080, 1300, 1400, 1490, 1570, 1780, 1870, 1960, 2050, 2140, 2320, 2410, 2500]:
        ry0 = vault_y(rx_w) - 2.0
        n_strands = rnd.randint(1, 3)
        for _ in range(n_strands):
            sx = rx_w + rnd.uniform(-9.0, 9.0)
            drop = rnd.uniform(22.0, 68.0)
            sway = rnd.uniform(-8.0, 8.0)
            pts = [
                P(sx, ry0),
                P(sx + sway * 0.35, ry0 + drop * 0.35),
                P(sx + sway * 0.80, ry0 + drop * 0.72),
                P(sx + sway, ry0 + drop),
            ]
            rtd.line(pts, fill=(10, 15, 25, rnd.randint(135, 195)), width=max(1, int(SS * 0.8)))
    roots = roots.filter(ImageFilter.GaussianBlur(radius=0.6))
    out.alpha_composite(roots)

    # Weathered dark iron piton ring embedded in the ceiling rock boss at (1700, -30)
    ad = ImageDraw.Draw(out, "RGBA")
    ax, ay = P(1700.0, -30.0)
    ad.polygon([
        (ax - 11 * SS, ay - 18 * SS), (ax + 11 * SS, ay - 18 * SS),
        (ax + 8 * SS, ay - 5 * SS), (ax - 8 * SS, ay - 5 * SS),
    ], fill=(24, 30, 44, 255))
    ad.ellipse((ax - 6 * SS, ay - 9 * SS, ax + 6 * SS, ay + 3 * SS),
               outline=(74, 92, 118, 230), width=2 * SS)
    ad.arc((ax - 6 * SS, ay - 9 * SS, ax + 6 * SS, ay + 3 * SS),
           start=200, end=330, fill=(128, 156, 188, 190), width=SS)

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
    """Delicate atmospheric silhouette of an overhanging pine bough for upper
    screen corners (softly tapered branch with fine wispy pine needles)."""
    import random
    SS = 2
    W, H = 360, 220
    bw, bh = W * SS, H * SS
    im = Image.new("RGBA", (bw, bh), (0, 0, 0, 0))
    d = ImageDraw.Draw(im, "RGBA")
    col = (5, 8, 14, 245)
    rnd = random.Random(19)
    # Main gently curving bough entering from top-right corner
    spine = [(bw + 10, -10), (bw * 0.72, bh * 0.14), (bw * 0.44, bh * 0.30), (bw * 0.18, bh * 0.48)]
    for i in range(len(spine) - 1):
        w_seg = int((11 - i * 3) * SS)
        d.line([spine[i], spine[i + 1]], fill=col, width=w_seg)
    # Fine natural needle clusters along the branch & drooping sub-twigs
    for t_step in range(36):
        t = t_step / 35.0
        bx = lerp(bw * 0.98, bw * 0.16, t)
        by = lerp(bh * 0.02, bh * 0.48, t) + math.sin(t * math.pi) * 14 * SS
        twig_len = lerp(74, 28, t) * SS
        for side in (-1, 1):
            for _ in range(3):
                ang = (0.72 if side > 0 else -0.45) + rnd.uniform(-0.35, 0.35)
                nl = twig_len * rnd.uniform(0.45, 1.0)
                nx = bx - math.cos(ang) * nl * 0.55 + rnd.uniform(-8, 8) * SS
                ny = by + math.sin(ang) * nl * 0.75 + (14 * SS if side > 0 else 4 * SS)
                d.line([(bx, by), (nx, ny)], fill=col, width=max(1, int(rnd.uniform(1.1, 2.2) * SS)))
    im = im.filter(ImageFilter.GaussianBlur(radius=1.0))
    im = im.resize((W, H), Image.Resampling.LANCZOS)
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
    """Subtle foreground cave rock silhouette framing the top-left corner and
    outer edge without blocking gameplay or leaving any straight cutoff."""
    w, h = 160, 640
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    pts = [(0, 0), (w - 10, 0)]
    for i in range(0, h + 1, 14):
        t = i / h
        top_brow = 92.0 * math.exp(-t * 5.5)
        bot_base = 34.0 * math.exp(-(1.0 - t) * 5.0)
        x = 24.0 + top_brow + bot_base + _fbm_rock(i * 1.5, 4.2) * 18.0
        pts.append((max(8.0, min(w - 6.0, x)), i))
    pts.append((0, h))
    d = ImageDraw.Draw(im, "RGBA")
    d.polygon(pts, fill=(4, 7, 13, 255))
    im = im.filter(ImageFilter.GaussianBlur(radius=1.2))
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)



def build_cave_portal(path: Path) -> None:
    """Foreground tunnel-mouth lip (left entrance; flip for the right exit).
    Dark rock jamb on the outer side plus a jagged overhang, with the opening
    itself transparent so the cavern interior and the hero stay visible until
    the hero walks behind the lip: a train entering a mountain tunnel."""
    SS = 2
    W, H = 300, 560
    big = (W * SS, H * SS)
    mask = Image.new("L", big, 0)
    d = ImageDraw.Draw(mask)

    # Outer jamb: solid rock column on the left, jagged inner edge.
    jamb = []
    for i in range(70):
        y = i / 69.0 * H
        edge = 92.0 + _fbm_rock(y * 1.9, 3.3) * 18.0 + math.sin(y * 0.055) * 8.0
        if 250 < y < 300:
            edge += 14.0
        jamb.append((edge * SS, y * SS))
    d.polygon([(0, 0), (W * SS, 0)] + [(x, y) for x, y in jamb] + [(0, H * SS)], fill=0)
    d.polygon([(0, 0)] + jamb + [(0, H * SS)], fill=255)

    # Overhang brow across the top of the mouth, tapering to the right.
    brow = [(0, 0)]
    for i in range(40):
        t = i / 39.0
        x = 90.0 + t * 200.0
        under = 78.0 * (1.0 - t) ** 1.5 + 16.0 + _fbm_rock(x * 1.8, 6.1) * 10.0
        brow.append((x * SS, under * SS))
    brow.append((W * SS, 0))
    d.polygon(brow, fill=255)

    from PIL import ImageChops
    rock = _rock_texture((12, 17, 28, 255), (30, 42, 64, 255), (5, 8, 14, 255), big, 23, cracks=22)
    # Soft moonlit rim on the inner lip so the portal edge reads against the dark mouth.
    inner = ImageChops.subtract(mask.filter(ImageFilter.MaxFilter(7)), mask)
    inner = inner.filter(ImageFilter.GaussianBlur(radius=2.2 * SS))
    rock.paste(Image.new("RGBA", big, (78, 110, 146, 110)), (0, 0), inner)
    rock.putalpha(mask)
    rock = rock.resize((W, H), Image.Resampling.LANCZOS)
    path.parent.mkdir(parents=True, exist_ok=True)
    rock.save(path)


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
    build_river_basin(art / "duskward_river_basin.png", art / "duskward_river_banks_fg.png")
    build_cave(art / "duskward_cave.png")
    build_cave_portal(art / "duskward_cave_portal.png")
    build_hills(art / "duskward_hills.png")
    build_fg_bough(art / "duskward_fg_bough.png")
    build_fg_grass(art / "duskward_fg_grass.png")
    build_fg_rock(art / "duskward_fg_rock.png")
    print("Generated all DUSKWARD assets successfully.")


if __name__ == "__main__":
    main()
