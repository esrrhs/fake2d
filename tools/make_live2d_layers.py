#!/usr/bin/env python3
"""Paint the layered Live2D-style portrait used by --live2d-demo.

The portrait is an original procedural illustration: every part is drawn from
smooth cubic Bezier outlines at 3x supersampling and downsampled with Lanczos,
so edges stay clean and the layer boundaries line up exactly. Each layer is a
full-canvas transparent PNG (same size, same origin), which is also the layout
AI "see-through" style layer-separation tools export, so a model.json plus a
directory of transparent PNGs from such a tool can be dropped in unchanged.

  python3 tools/make_live2d_layers.py [out_dir]      (default build/live2d_procedural)

The bundled --live2d-demo model in assets/live2d/ is the imported 25-layer
"Dafeiyu" rig (see tools/import_dafeiyu_live2d.py); this procedural painter
therefore writes to build/live2d_procedural by default and refuses to write
into a directory that holds the imported model unless --force is given.
"""

import json
import math
import os
import sys

from PIL import Image, ImageDraw, ImageChops

SS = 3
W, H = 800, 1000


def P(pts):
    return [(x * SS, y * SS) for x, y in pts]


def bez(p0, p1, p2, p3, n=32):
    out = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        out.append((u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
                    u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1]))
    return out


def path(segs):
    pts = []
    for s in segs:
        pts += bez(*s)[:-1]
    pts.append(segs[-1][3])
    return pts


def canvas():
    return Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))


def fill(img, pts, col):
    ImageDraw.Draw(img).polygon(P(pts), fill=col)


def stroke(img, pts, col, w, closed=False):
    d = ImageDraw.Draw(img)
    pp = P(pts) + (P(pts)[:1] if closed else [])
    d.line(pp, fill=col, width=int(w * SS), joint="curve")
    r = w * SS / 2
    for (x, y) in (pp[0], pp[-1]):
        d.ellipse([x - r, y - r, x + r, y + r], fill=col)


def clip_to(layer, base):
    layer.putalpha(ImageChops.multiply(layer.split()[3], base.split()[3]))
    return layer


def finish(img):
    return img.resize((W, H), Image.LANCZOS)


def mirror(pts, cx=400):
    return [(2 * cx - x, y) for x, y in pts]


def ell(img, cx, cy, rx, ry, col):
    ImageDraw.Draw(img).ellipse([(cx - rx) * SS, (cy - ry) * SS, (cx + rx) * SS, (cy + ry) * SS], fill=col)


def outlined(img, pts, col, lw=3.0, line=None):
    stroke(img, pts, line or LINE, lw * 2, closed=True)
    fill(img, pts, col)


LINE = (58, 42, 64, 255)
HAIR = (206, 214, 236, 255)
HAIR_SH = (168, 176, 210, 255)
HAIR_SH2 = (140, 148, 190, 255)
HAIR_HI = (238, 242, 252, 255)
SKIN = (255, 232, 220, 255)
NAVY = (70, 78, 120, 255)
NAVY_DK = (54, 60, 98, 255)
LASH = (52, 34, 56, 255)


# ---------------------------------------------------------------- hair -----
def hair_back_shape():
    r = path([
        ((400, 112), (470, 110), (540, 140), (576, 200)),
        ((576, 200), (612, 262), (628, 350), (630, 450)),
        ((630, 450), (634, 560), (652, 680), (660, 790)),
        ((660, 790), (668, 880), (640, 940), (612, 976)),
        ((612, 976), (590, 950), (560, 962), (540, 984)),
        ((540, 984), (516, 956), (470, 968), (440, 944)),
        ((440, 944), (426, 960), (412, 950), (400, 968)),
    ])
    return r + mirror(r)[::-1][1:]


def hair_back():
    img = canvas()
    outlined(img, hair_back_shape(), HAIR, 3.0)
    sh = canvas()
    band = path([((236, 520), (300, 560), (500, 560), (564, 520)),
                 ((564, 520), (600, 640), (620, 800), (612, 976)),
                 ((612, 976), (500, 990), (300, 990), (188, 976)),
                 ((188, 976), (180, 800), (200, 640), (236, 520))])
    fill(sh, band, HAIR_SH)
    img.alpha_composite(clip_to(sh, img))
    hs = canvas()
    ell(hs, 400, 400, 215, 230, HAIR_SH2)
    img.alpha_composite(clip_to(hs, img))
    st = canvas()
    for sgn in (-1, 1):
        for (x0, x1, y1) in ((560, 600, 950), (600, 626, 930), (520, 530, 960)):
            stroke(st, path([((400 + sgn * (x0 - 400), 560), (400 + sgn * (x0 - 400) + sgn * 6, 700),
                              (400 + sgn * (x1 - 400), 840), (400 + sgn * (x1 - 400) - sgn * 4, y1))]),
                   HAIR_SH2, 2.6)
    img.alpha_composite(clip_to(st, img))
    return img


def side_lock(sgn):
    img = canvas()
    pts = path([
        ((400 + sgn * 160, 236), (400 + sgn * 214, 290), (400 + sgn * 226, 400), (400 + sgn * 218, 520)),
        ((400 + sgn * 218, 520), (400 + sgn * 212, 640), (400 + sgn * 226, 740), (400 + sgn * 206, 830)),
        ((400 + sgn * 206, 830), (400 + sgn * 196, 790), (400 + sgn * 184, 760), (400 + sgn * 176, 720)),
        ((400 + sgn * 176, 720), (400 + sgn * 166, 620), (400 + sgn * 170, 500), (400 + sgn * 160, 400)),
        ((400 + sgn * 160, 400), (400 + sgn * 150, 320), (400 + sgn * 150, 270), (400 + sgn * 160, 236)),
    ])
    outlined(img, pts, HAIR, 2.6)
    sh = canvas()
    fill(sh, [(400 + sgn * 200, 380), (400 + sgn * 240, 380), (400 + sgn * 240, 840), (400 + sgn * 200, 840)], HAIR_SH)
    img.alpha_composite(clip_to(sh, img))
    return img


def ribbon():
    img = canvas()
    for sgn in (-1, 1):
        loop = path([
            ((400 + sgn * 10, 250), (400 + sgn * 70, 200), (400 + sgn * 150, 190), (400 + sgn * 170, 230)),
            ((400 + sgn * 170, 230), (400 + sgn * 180, 270), (400 + sgn * 120, 300), (400 + sgn * 20, 290)),
        ])
        outlined(img, loop, (92, 110, 170, 255), 2.6)
        tail = path([
            ((400 + sgn * 16, 280), (400 + sgn * 40, 330), (400 + sgn * 60, 380), (400 + sgn * 50, 440)),
            ((400 + sgn * 50, 440), (400 + sgn * 36, 420), (400 + sgn * 30, 430), (400 + sgn * 16, 446)),
            ((400 + sgn * 16, 446), (400 + sgn * 6, 390), (400 + sgn * 4, 330), (400 + sgn * 10, 286)),
        ])
        outlined(img, tail, (80, 96, 156, 255), 2.6)
    ell(img, 400, 272, 24, 22, LINE)
    ell(img, 400, 272, 19, 17, (104, 122, 184, 255))
    return img


def bangs_center():
    img = canvas()
    top = path([
        ((226, 262), (232, 170), (310, 112), (400, 110)),
        ((400, 110), (490, 112), (568, 170), (574, 262)),
    ])
    pts = list(top)
    edge = [(574, 262), (570, 300), (560, 322)]
    scallops = [(524, 334), (482, 340), (440, 344), (398, 346), (356, 344), (314, 340), (272, 334)]
    prev = (560, 322)
    for i, (vx, vy) in enumerate(scallops):
        edge += bez(prev, (prev[0] - 6, prev[1] + 12), (vx + 14, vy), (vx, vy))[1:]
        if i < len(scallops) - 1:
            nx, ny = vx - 20, vy - 16
            edge += bez((vx, vy), (vx - 12, vy - 2), (nx + 8, ny + 6), (nx, ny))[1:]
            prev = (nx, ny)
    edge += bez(scallops[-1], (262, 330), (240, 300), (226, 262))[1:]
    pts += edge
    stroke(img, pts, LINE, 5.6, closed=True)
    fill(img, pts, HAIR)
    sb = canvas()
    fill(sb, [(200, 312), (600, 312), (600, 380), (200, 380)], (180, 186, 216, 110))
    img.alpha_composite(clip_to(sb, img))
    hi = canvas()
    band = path([((276, 206), (330, 180), (470, 180), (524, 206)), ((524, 206), (470, 194), (330, 194), (276, 206))])
    fill(hi, band, HAIR_HI)
    img.alpha_composite(clip_to(hi, img))
    st = canvas()
    for (x0, x1) in ((330, 312), (366, 362), (434, 440), (470, 490)):
        stroke(st, path([((400 + (x0 - 400) * 0.45, 140), (x0, 220), (x0, 280), (x1, 326))]), HAIR_SH2, 2.0)
    img.alpha_composite(clip_to(st, img))
    return img


def bangs_side(sgn):
    img = canvas()
    pts = path([
        ((400 + sgn * 118, 176), (400 + sgn * 170, 230), (400 + sgn * 186, 320), (400 + sgn * 180, 420)),
        ((400 + sgn * 180, 420), (400 + sgn * 176, 500), (400 + sgn * 184, 560), (400 + sgn * 170, 612)),
        ((400 + sgn * 170, 612), (400 + sgn * 150, 560), (400 + sgn * 138, 500), (400 + sgn * 132, 440)),
        ((400 + sgn * 132, 440), (400 + sgn * 124, 360), (400 + sgn * 100, 300), (400 + sgn * 70, 262)),
        ((400 + sgn * 70, 262), (400 + sgn * 90, 230), (400 + sgn * 104, 200), (400 + sgn * 118, 176)),
    ])
    outlined(img, pts, HAIR, 2.6)
    sh = canvas()
    fill(sh, [(400 + sgn * 160, 300), (400 + sgn * 200, 300), (400 + sgn * 200, 620), (400 + sgn * 160, 620)], HAIR_SH)
    img.alpha_composite(clip_to(sh, img))
    hi = canvas()
    stroke(hi, path([((400 + sgn * 146, 260), (400 + sgn * 154, 340), (400 + sgn * 152, 420), (400 + sgn * 150, 480))]),
           HAIR_HI, 5)
    img.alpha_composite(clip_to(hi, img))
    return img


def ahoge():
    img = canvas()
    c = path([((398, 132), (392, 96), (404, 64), (440, 52)), ((440, 52), (462, 46), (480, 56), (476, 70))])
    left, right = [], []
    n = len(c)
    for i, (x, y) in enumerate(c):
        t = i / (n - 1)
        w = 9 * (1 - t) + 1.5
        j, k = min(i + 1, n - 1), max(i - 1, 0)
        dx, dy = c[j][0] - c[k][0], c[j][1] - c[k][1]
        L = math.hypot(dx, dy) or 1
        nx, ny = -dy / L, dx / L
        left.append((x + nx * w, y + ny * w))
        right.append((x - nx * w, y - ny * w))
    outlined(img, left + right[::-1], HAIR, 2.0)
    return img


def hairpin():
    img = canvas()
    cx, cy = 524, 262
    petals = canvas()
    for k in range(5):
        a = k * 2 * math.pi / 5 - math.pi / 2
        ell(petals, cx + math.cos(a) * 13, cy + math.sin(a) * 13, 10, 10, (246, 170, 190, 255))
    # outline: dilated silhouette in line colour
    mask = petals.split()[3].filter(__import__("PIL.ImageFilter", fromlist=["MaxFilter"]).MaxFilter(SS * 4 + 1))
    line = Image.new("RGBA", petals.size, LINE)
    line.putalpha(mask)
    img.alpha_composite(line)
    img.alpha_composite(petals)
    ell(img, cx, cy, 7, 7, (255, 226, 140, 255))
    ell(img, cx - 2, cy - 2, 2.5, 2.5, (255, 248, 220, 255))
    return img


# ---------------------------------------------------------- body / neck ----
def neck():
    img = canvas()
    pts = path([((356, 500), (352, 560), (346, 600), (336, 640)),
                ((336, 640), (370, 652), (430, 652), (464, 640)),
                ((464, 640), (454, 600), (448, 560), (444, 500)),
                ((444, 500), (430, 506), (370, 506), (356, 500))])
    outlined(img, pts, SKIN, 2.4)
    return img


def neck_shadow():
    img = canvas()
    pts = path([((350, 520), (370, 590), (430, 590), (450, 520)),
                ((450, 520), (444, 566), (424, 580), (400, 582)),
                ((400, 582), (376, 580), (356, 566), (350, 520))])
    fill(img, pts, (214, 160, 154, 200))
    return img


def torso():
    img = canvas()
    pts = path([
        ((400, 640), (470, 650), (560, 680), (620, 740)),
        ((620, 740), (680, 800), (710, 900), (720, 1000)),
        ((720, 1000), (600, 1000), (500, 1000), (400, 1000)),
    ])
    pts = pts + mirror(pts)[::-1][1:]
    outlined(img, pts, (250, 250, 252, 255), 2.8)
    s2 = canvas()
    fill(s2, path([((330, 720), (370, 800), (380, 900), (370, 1000)), ((370, 1000), (350, 900), (340, 800), (330, 720))]),
         (222, 224, 236, 255))
    img.alpha_composite(clip_to(s2, img))
    stroke(img, [(400, 760), (400, 1000)], (214, 216, 228, 255), 1.6)
    for y in (800, 870, 940):
        ell(img, 400, y, 7, 7, LINE)
        ell(img, 400, y, 5, 5, (150, 140, 180, 255))
    return img


def shoulder(sgn):
    img = canvas()
    pts = path([
        ((400 + sgn * 118, 690), (400 + sgn * 200, 740), (400 + sgn * 250, 860), (400 + sgn * 262, 1000)),
        ((400 + sgn * 262, 1000), (400 + sgn * 300, 1000), (400 + sgn * 330, 1000), (400 + sgn * 336, 1000)),
        ((400 + sgn * 336, 1000), (400 + sgn * 340, 880), (400 + sgn * 310, 770), (400 + sgn * 250, 712)),
        ((400 + sgn * 250, 712), (400 + sgn * 200, 686), (400 + sgn * 150, 676), (400 + sgn * 118, 690)),
    ])
    outlined(img, pts, NAVY, 2.6)
    sh = canvas()
    fill(sh, [(400 + sgn * 280, 760), (400 + sgn * 350, 760), (400 + sgn * 350, 1000), (400 + sgn * 280, 1000)], NAVY_DK)
    img.alpha_composite(clip_to(sh, img))
    seam = canvas()
    stroke(seam, path([((400 + sgn * 150, 700), (400 + sgn * 190, 790), (400 + sgn * 206, 890), (400 + sgn * 210, 1000))]),
           (150, 160, 200, 160), 2.4)
    img.alpha_composite(clip_to(seam, img))
    return img


def collar():
    img = canvas()
    for sgn in (-1, 1):
        pts = path([
            ((400 + sgn * 4, 640), (400 + sgn * 50, 650), (400 + sgn * 100, 680), (400 + sgn * 118, 730)),
            ((400 + sgn * 118, 730), (400 + sgn * 80, 740), (400 + sgn * 40, 760), (400 + sgn * 6, 790)),
            ((400 + sgn * 6, 790), (400 + sgn * 0, 740), (400 + sgn * 0, 690), (400 + sgn * 4, 640)),
        ])
        outlined(img, pts, (255, 255, 255, 255), 2.4)
        st = canvas()
        stroke(st, path([((400 + sgn * 100, 700), (400 + sgn * 80, 712), (400 + sgn * 60, 726), (400 + sgn * 30, 752))]),
               (84, 100, 160, 255), 4)
        img.alpha_composite(clip_to(st, img))
    for sgn in (-1, 1):
        loop = path([((400, 792), (400 + sgn * 20, 776), (400 + sgn * 50, 778), (400 + sgn * 54, 796)),
                     ((400 + sgn * 54, 796), (400 + sgn * 46, 814), (400 + sgn * 20, 812), (400, 800))])
        outlined(img, loop, (196, 70, 96, 255), 2.2)
    ell(img, 400, 796, 9, 9, (160, 52, 78, 255))
    return img


# ----------------------------------------------------------------- head ----
def ear(sgn):
    img = canvas()
    cx = 400 + sgn * 172
    pts = path([((cx - sgn * 6, 372), (cx + sgn * 22, 366), (cx + sgn * 30, 400), (cx + sgn * 18, 436)),
                ((cx + sgn * 18, 436), (cx + sgn * 10, 452), (cx - sgn * 4, 450), (cx - sgn * 8, 436)),
                ((cx - sgn * 8, 436), (cx - sgn * 12, 410), (cx - sgn * 10, 390), (cx - sgn * 6, 372))])
    outlined(img, pts, SKIN, 2.2)
    inner = path([((cx + sgn * 4, 390), (cx + sgn * 16, 392), (cx + sgn * 16, 412), (cx + sgn * 6, 428)),
                  ((cx + sgn * 6, 428), (cx + sgn * 2, 416), (cx + sgn * 2, 400), (cx + sgn * 4, 390))])
    fill(img, inner, (236, 180, 172, 255))
    return img


def face_outline():
    right = path([
        ((400, 196), (470, 196), (528, 214), (556, 262)),
        ((556, 262), (578, 300), (580, 350), (572, 392)),
        ((572, 392), (566, 420), (560, 440), (548, 462)),
        ((548, 462), (530, 492), (500, 520), (466, 540)),
        ((466, 540), (440, 556), (418, 566), (400, 568)),
    ])
    return right + mirror(right)[::-1][1:]


def face_base():
    img = canvas()
    outlined(img, face_outline(), SKIN, 2.6)
    # bangs shadow on the forehead
    sh = canvas()
    fill(sh, path([((230, 200), (320, 200), (480, 200), (570, 200)),
                   ((570, 200), (572, 330), (560, 360), (540, 372)),
                   ((540, 372), (480, 350), (320, 350), (260, 372)),
                   ((260, 372), (236, 350), (228, 320), (230, 200))]), (236, 200, 190, 120))
    img.alpha_composite(clip_to(sh, img))
    jaw = canvas()
    fill(jaw, path([((470, 520), (500, 540), (470, 560), (400, 572)), ((400, 572), (330, 560), (300, 540), (330, 520)),
                    ((330, 520), (360, 540), (440, 540), (470, 520))]), (244, 206, 196, 110))
    img.alpha_composite(clip_to(jaw, img))
    return img


def blush(cx):
    img = canvas()
    for i in range(3):
        ell(img, cx, 452, 34 - i * 6, 15 - i * 3, (250, 150, 150, 60 + i * 20))
    for k in range(3):
        stroke(img, [(cx - 16 + k * 14, 446), (cx - 10 + k * 14, 458)], (236, 110, 120, 120), 2)
    return img


def nose():
    img = canvas()
    stroke(img, path([((404, 446), (402, 452), (400, 456), (398, 457))]), (206, 140, 132, 255), 2.6)
    return img


# ----------------------------------------------------------------- eyes ----
def eye_white_shape(cx):
    top = path([((cx - 50, 392), (cx - 40, 352), (cx + 30, 344), (cx + 52, 372))])
    bot = path([((cx + 52, 372), (cx + 44, 414), (cx - 20, 424), (cx - 50, 392))])
    return top + bot[1:]


def eye_white(cx):
    img = canvas()
    pts = eye_white_shape(cx)
    fill(img, pts, (252, 250, 252, 255))
    sh = canvas()
    fill(sh, [(cx - 70, 330), (cx + 70, 330), (cx + 70, 372), (cx - 70, 372)], (206, 196, 214, 255))
    img.alpha_composite(clip_to(sh, img))
    stroke(img, pts, (120, 90, 110, 255), 1.6, closed=True)
    return img


def iris(cx):
    img = canvas()
    cy = 386
    ell(img, cx, cy, 31, 37, (78, 58, 140, 255))
    ell(img, cx, cy + 2, 27, 33, (124, 98, 196, 255))
    g = canvas()
    ell(g, cx, cy + 12, 24, 20, (176, 150, 236, 255))
    img.alpha_composite(clip_to(g, img))
    g = canvas()
    ell(g, cx, cy - 14, 26, 18, (62, 44, 116, 255))
    img.alpha_composite(clip_to(g, img))
    ell(img, cx, cy + 3, 13, 17, (52, 36, 100, 255))
    return img


def highlight(cx):
    img = canvas()
    ell(img, cx - 12, 372, 11, 12, (255, 255, 255, 255))
    ell(img, cx + 13, 400, 5, 5, (255, 255, 255, 210))
    return img


def lash(cx):
    img = canvas()
    top = path([((cx - 56, 394), (cx - 44, 346), (cx + 30, 338), (cx + 58, 366))])
    inner = [(x, y + (9 if i < len(top) * 0.6 else 7)) for i, (x, y) in enumerate(top)]
    fill(img, top + inner[::-1], LASH)
    wing = path([((cx + 50, 370), (cx + 62, 366), (cx + 70, 356), (cx + 74, 350))])
    stroke(img, wing, LASH, 5)
    low = path([((cx + 30, 418), (cx + 42, 414), (cx + 50, 404), (cx + 53, 392))])
    stroke(img, low, (110, 76, 96, 200), 2.2)
    return img


def eyelid(cx):
    img = canvas()
    fill(img, eye_white_shape(cx), SKIN)
    stroke(img, path([((cx - 54, 390), (cx - 36, 404), (cx + 30, 408), (cx + 54, 384))]), LASH, 5)
    stroke(img, path([((cx + 50, 388), (cx + 62, 382), (cx + 68, 374), (cx + 72, 368))]), LASH, 4)
    return img


def brow(cx):
    img = canvas()
    stroke(img, path([((cx - 44, 330), (cx - 20, 316), (cx + 20, 314), (cx + 42, 326))]), (120, 104, 150, 255), 5.5)
    return img


def mouth_line():
    img = canvas()
    stroke(img, path([((382, 506), (390, 512), (410, 512), (418, 506))]), (150, 80, 90, 255), 3)
    return img


def mouth_open():
    img = canvas()
    pts = path([((376, 500), (386, 498), (414, 498), (424, 500)),
                ((424, 500), (424, 522), (410, 532), (400, 532)),
                ((400, 532), (390, 532), (376, 522), (376, 500))])
    fill(img, pts, (150, 60, 76, 255))
    t = canvas()
    ell(t, 400, 528, 16, 8, (232, 120, 130, 255))
    img.alpha_composite(clip_to(t, img))
    stroke(img, pts[:33], (120, 50, 64, 255), 2.5)
    return img


# --------------------------------------------------------------- model -----
# (name, painter, depth, group, physics)  depth: 1 = closest to viewer.
# group tags drive the runtime: "eye_l"/"eye_r" parts follow gaze and blink.
LAYERS = [
    ("ribbon_back", ribbon, -0.55, "ribbon", {"stiffness": 40, "damping": 6.0, "swing": 1.0}),
    ("hair_back", hair_back, -0.45, "hair_back", {"stiffness": 30, "damping": 6.5, "swing": 0.8}),
    ("hair_back_side_l", lambda: side_lock(-1), -0.30, "hair_back", {"stiffness": 34, "damping": 6.0, "swing": 1.0}),
    ("hair_back_side_r", lambda: side_lock(1), -0.30, "hair_back", {"stiffness": 34, "damping": 6.0, "swing": 1.0}),
    ("body_torso", torso, -0.20, "body", None),
    ("shoulder_l", lambda: shoulder(-1), -0.18, "body", None),
    ("shoulder_r", lambda: shoulder(1), -0.18, "body", None),
    ("neck", neck, -0.08, "neck", None),
    ("neck_shadow", neck_shadow, -0.07, "neck", None),
    ("collar", collar, -0.05, "body", None),
    ("ear_l", lambda: ear(-1), -0.12, "ear", None),
    ("ear_r", lambda: ear(1), -0.12, "ear", None),
    ("face_base", face_base, 0.00, "face", None),
    ("blush_l", lambda: blush(326), 0.05, "face", None),
    ("blush_r", lambda: blush(474), 0.05, "face", None),
    ("eye_white_l", lambda: eye_white(328), 0.06, "eye_l", None),
    ("eye_white_r", lambda: eye_white(472), 0.06, "eye_r", None),
    ("iris_l", lambda: iris(328), 0.08, "iris_l", None),
    ("iris_r", lambda: iris(472), 0.08, "iris_r", None),
    ("eye_highlight_l", lambda: highlight(328), 0.10, "iris_l", None),
    ("eye_highlight_r", lambda: highlight(472), 0.10, "iris_r", None),
    ("eyelash_upper_l", lambda: lash(328), 0.12, "eye_l", None),
    ("eyelash_upper_r", lambda: lash(472), 0.12, "eye_r", None),
    ("eyelid_l", lambda: eyelid(328), 0.13, "eyelid_l", None),
    ("eyelid_r", lambda: eyelid(472), 0.13, "eyelid_r", None),
    ("brow_l", lambda: brow(326), 0.16, "brow_l", None),
    ("brow_r", lambda: brow(474), 0.16, "brow_r", None),
    ("nose", nose, 0.22, "face", None),
    ("mouth_open", mouth_open, 0.14, "mouth_open", None),
    ("mouth_line", mouth_line, 0.14, "mouth_line", None),
    ("bangs_side_l", lambda: bangs_side(-1), 0.36, "bangs", {"stiffness": 46, "damping": 7.0, "swing": 1.0}),
    ("bangs_side_r", lambda: bangs_side(1), 0.36, "bangs", {"stiffness": 46, "damping": 7.0, "swing": 1.0}),
    ("bangs_center", bangs_center, 0.40, "bangs", {"stiffness": 50, "damping": 7.5, "swing": 0.7}),
    ("ahoge", ahoge, 0.50, "ahoge", {"stiffness": 26, "damping": 4.2, "swing": 1.6}),
    ("hairpin", hairpin, 0.44, "bangs", None),
]

# Anchor (pivot) in canvas pixels; spring layers swing around their root.
ANCHORS = {
    "ribbon_back": (400, 272),
    "hair_back": (400, 420),
    "hair_back_side_l": (236, 300),
    "hair_back_side_r": (564, 300),
    "bangs_side_l": (282, 200),
    "bangs_side_r": (518, 200),
    "bangs_center": (400, 130),
    "ahoge": (400, 132),
}


def main():
    args = [a for a in sys.argv[1:] if a != "--force"]
    force = "--force" in sys.argv[1:]
    out = args[0] if args else "build/live2d_procedural"
    model = os.path.join(out, "model.json")
    if not force and os.path.exists(model):
        with open(model) as f:
            if "nano-banana-3-live2d-rig" in f.read():
                sys.exit("live2d: %s holds the imported Dafeiyu model; "
                         "pass another out_dir or --force" % out)
    os.makedirs(out, exist_ok=True)
    layers = []
    preview = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    for order, (name, painter, depth, group, phys) in enumerate(LAYERS):
        img = finish(painter())
        img.save(os.path.join(out, name + ".png"), optimize=True)
        if group not in ("mouth_open", "eyelid_l", "eyelid_r"):
            preview.alpha_composite(img)
        entry = {
            "name": name,
            "file": name + ".png",
            "order": order,
            "depth": depth,
            "group": group,
            "mesh": {"cols": 10, "rows": 12},
            "anchor": list(ANCHORS.get(name, (400, 400))),
        }
        if phys:
            entry["physics"] = phys
        bbox = img.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
        if bbox:
            pad = 4
            entry["bounds"] = [max(0, bbox[0] - pad), max(0, bbox[1] - pad),
                               min(W, bbox[2] + pad), min(H, bbox[3] + pad)]
        layers.append(entry)
    model = {
        "format": "fake2d-live2d-layers",
        "version": 1,
        "canvas": {"width": W, "height": H},
        "pivot": {"head": [400, 420], "neck": [400, 620], "body": [400, 860]},
        "eyes": {"left": [328, 386], "right": [472, 386], "travel": [12, 7]},
        "layers": layers,
    }
    with open(os.path.join(out, "model.json"), "w", encoding="utf-8") as f:
        json.dump(model, f, indent=2)
        f.write("\n")
    bg = Image.new("RGBA", (W, H), (246, 247, 248, 255))
    bg.alpha_composite(preview)
    bg.convert("RGB").save(os.path.join(out, "preview.png"), optimize=True)
    print("live2d: wrote %d layers + model.json to %s" % (len(layers), out))


if __name__ == "__main__":
    main()
