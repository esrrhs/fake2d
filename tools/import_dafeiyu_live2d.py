#!/usr/bin/env python3
"""Import the "Dafeiyu" whale-maid 25-part rig into fake2d's Live2D layer format.

Source: https://github.com/fanhhh1103/nano-banana-3-live2d-rig (MIT,
Copyright (c) 2026 Evan (@evanpunk2077)).  The upstream parts are tight
crops; `assets/parts/rig_manifest.json` stores each crop's normalized
`bbox` on the 1752x2336 master canvas.  This script pastes every crop back
onto the master canvas at its bbox (pixel-locked alignment), scales the
canvas to `--height` pixels, writes one full-canvas transparent PNG per
layer plus a `model.json` in the `fake2d-live2d-layers` schema, a
composited `preview.png` and the third-party notice.

Usage:
  python3 tools/import_dafeiyu_live2d.py <path-to-nano-banana-3-live2d-rig> \
      [out_dir] [--height 1024]

Needs Pillow.  The output is committed under assets/live2d/, so CI never has
to run this script.
"""
import argparse
import json
import os
import shutil
import sys

from PIL import Image

# Draw order (back to front) and runtime binding for every upstream part.
# group selects the behaviour in examples/hello/scripts/live2d_demo.lua.
LAYERS = [
    # id, group, depth, mesh, physics(stiffness, damping, swing) or None, anchor
    ("whale_tail", "tail", -0.60, (10, 12), (16.0, 4.2, 1.0), "tailRoot"),
    ("back_hair", "hair_back", -0.45, (12, 14), (26.0, 6.0, 0.8), "headCenter"),
    ("body", "body", -0.20, (10, 14), None, None),
    ("ear_left", "ear_l", -0.10, (6, 6), (34.0, 6.0, 0.7), "earL"),
    ("ear_right", "ear_r", -0.10, (6, 6), (34.0, 6.0, 0.7), "earR"),
    ("maid_headdress", "headdress", -0.05, (8, 6), None, None),
    ("face_base", "face", 0.00, (10, 10), None, None),
    ("eye_left_sclera", "eye_l", 0.06, (4, 4), None, None),
    ("eye_left_iris", "iris_l", 0.08, (4, 4), None, None),
    ("eye_left_lid", "lid_l", 0.10, (4, 4), None, None),
    ("eye_left_lash", "eye_l", 0.12, (4, 4), None, None),
    ("eye_left_closed", "closed_l", 0.13, (4, 4), None, None),
    ("eye_right_sclera", "eye_r", 0.06, (4, 4), None, None),
    ("eye_right_iris", "iris_r", 0.08, (4, 4), None, None),
    ("eye_right_lid", "lid_r", 0.10, (4, 4), None, None),
    ("eye_right_lash", "eye_r", 0.12, (4, 4), None, None),
    ("eye_right_closed", "closed_r", 0.13, (4, 4), None, None),
    ("mouth_closed", "mouth_line", 0.14, (4, 3), None, None),
    ("mouth_open", "mouth_open", 0.14, (4, 4), None, None),
    ("mouth_pout", "mouth_pout", 0.14, (4, 3), None, None),
    ("mouth_surprised", "mouth_surprised", 0.14, (4, 4), None, None),
    ("front_hair", "bangs", 0.36, (10, 10), (46.0, 7.0, 0.6), "headCenter"),
    ("brow_left", "brow_l", 0.40, (4, 3), None, None),
    ("brow_right", "brow_r", 0.40, (4, 3), None, None),
    ("ahoge", "ahoge", 0.50, (6, 6), (24.0, 4.0, 1.6), "ahoge"),
]

# The upstream viewer draws the brows softly over the bangs at 68% opacity.
BROW_ALPHA = 0.68

NOTICE = """# Third-party assets in assets/live2d

## Dafeiyu whale maid (25 layers)

The layered Live2D-style model shipped in this directory (25 transparent PNG
layers, model.json and preview.png) is derived from the **Nano Banana 3
Live2D Rig** project:

- Source: https://github.com/fanhhh1103/nano-banana-3-live2d-rig
- Author: Evan (@evanpunk2077)
- License: MIT (full text in LICENSE.dafeiyu.txt)

Changes made for fake2d by tools/import_dafeiyu_live2d.py: each tight-cropped
part was placed back on the 1752x2336 master canvas using the bounding boxes
in rig_manifest.json, the canvas was scaled to {w}x{h}, the eyebrows were
baked at 68% opacity (as the upstream viewer draws them), and model.json was
rewritten into fake2d's fake2d-live2d-layers schema with parallax depths and
spring settings.

The character is a fan design of DeepSeek's whale mascot; the upstream MIT
license covers the rig and the layer artwork as published in that repository.
"""


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("src", help="checkout of fanhhh1103/nano-banana-3-live2d-rig")
    ap.add_argument("out", nargs="?", default="assets/live2d")
    ap.add_argument("--height", type=int, default=1024)
    args = ap.parse_args()

    parts = os.path.join(args.src, "assets", "parts")
    manifest = json.load(open(os.path.join(parts, "rig_manifest.json")))
    src_w, src_h = manifest["canvasW"], manifest["canvasH"]
    by_id = {l["id"]: l for l in manifest["layers"]}
    missing = [l[0] for l in LAYERS if l[0] not in by_id]
    if missing:
        sys.exit("manifest is missing layers: %s" % missing)

    ch = args.height
    cw = int(round(src_w * ch / float(src_h)))
    sx, sy = cw / float(src_w), ch / float(src_h)
    os.makedirs(args.out, exist_ok=True)

    def px(u, v):
        return [int(round(u * src_w * sx)), int(round(v * src_h * sy))]

    anchors = manifest["anchors"]
    layers = []
    preview = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    preview_skip = {"eye_left_lid", "eye_right_lid", "eye_left_closed",
                    "eye_right_closed", "mouth_open", "mouth_pout",
                    "mouth_surprised"}
    for order, (lid, group, depth, mesh, phys, anchor) in enumerate(LAYERS):
        src = by_id[lid]
        b = src["bbox"]
        x0 = int(round(b[0] * src_w * sx))
        y0 = int(round(b[1] * src_h * sy))
        x1 = int(round(b[2] * src_w * sx))
        y1 = int(round(b[3] * src_h * sy))
        part = Image.open(os.path.join(parts, src["file"])).convert("RGBA")
        if part.size != (x1 - x0, y1 - y0):
            part = part.resize((x1 - x0, y1 - y0), Image.LANCZOS)
        if lid.startswith("brow_"):
            a = part.getchannel("A").point(lambda v: int(round(v * BROW_ALPHA)))
            part.putalpha(a)
        canvas = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
        canvas.paste(part, (x0, y0))
        canvas.save(os.path.join(args.out, lid + ".png"), optimize=True)
        if lid not in preview_skip:
            preview.alpha_composite(canvas)
        entry = {
            "name": lid,
            "file": lid + ".png",
            "order": order,
            "depth": depth,
            "group": group,
            "mesh": {"cols": mesh[0], "rows": mesh[1]},
            "bounds": [x0, y0, x1, y1],
        }
        if anchor:
            entry["anchor"] = px(*anchors[anchor])
        if phys:
            entry["physics"] = {"stiffness": phys[0], "damping": phys[1],
                                "swing": phys[2]}
        layers.append(entry)

    eyes = {}
    for side, key in (("left", "eyeL"), ("right", "eyeR")):
        eyes[side] = px(*anchors[key])
    lb = by_id["eye_left_sclera"]["bbox"]
    rb = by_id["eye_right_sclera"]["bbox"]
    eyes["clip"] = [
        int(round(max(lb[2] - lb[0], rb[2] - rb[0]) * src_w * sx * 0.5)) + 2,
        int(round(max(lb[3] - lb[1], rb[3] - rb[1]) * src_h * sy * 0.5)) + 2,
    ]
    eyes["travel"] = [max(2, int(round(9 * sx))), max(1, int(round(5 * sy)))]

    model = {
        "format": "fake2d-live2d-layers",
        "version": 1,
        "name": "Dafeiyu whale maid",
        "source": {
            "repository": "https://github.com/fanhhh1103/nano-banana-3-live2d-rig",
            "author": "Evan (@evanpunk2077)",
            "license": "MIT",
        },
        "canvas": {"width": cw, "height": ch},
        "pivot": {
            "head": px(*anchors["headCenter"]),
            "neck": px(*anchors["neck"]),
            "body": px(*anchors["waist"]),
        },
        "eyes": eyes,
        "mouth": px(*anchors["mouth"]),
        # Pixel offsets in the runtime were tuned for a bust portrait whose
        # face spans ~366 px; this full-body face spans ~117 px.
        "motion_scale": round(117.0 / 366.0, 3),
        "layers": layers,
    }
    with open(os.path.join(args.out, "model.json"), "w") as f:
        json.dump(model, f, indent=2)
        f.write("\n")
    bg = Image.new("RGBA", (cw, ch), (246, 247, 248, 255))
    bg.alpha_composite(preview)
    bg.convert("RGB").save(os.path.join(args.out, "preview.png"), optimize=True)
    lic = os.path.join(args.src, "LICENSE")
    if os.path.exists(lic):
        shutil.copyfile(lic, os.path.join(args.out, "LICENSE.dafeiyu.txt"))
    with open(os.path.join(args.out, "THIRD_PARTY_NOTICE.md"), "w") as f:
        f.write(NOTICE.format(w=cw, h=ch))
    total = sum(os.path.getsize(os.path.join(args.out, l["file"])) for l in layers)
    print("dafeiyu: wrote %d layers (%dx%d, %.2f MB) + model.json to %s"
          % (len(layers), cw, ch, total / 1e6, args.out))


if __name__ == "__main__":
    main()

