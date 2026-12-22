# Third-party assets in assets/live2d

## Dafeiyu whale maid (25 layers)

The layered Live2D-style model shipped in this directory (25 transparent PNG
layers, model.json and preview.png) is derived from the **Nano Banana 3
Live2D Rig** project:

- Source: https://github.com/fanhhh1103/nano-banana-3-live2d-rig
- Author: Evan (@evanpunk2077)
- License: MIT (full text in LICENSE.dafeiyu.txt)

Changes made for fake2d by tools/import_dafeiyu_live2d.py: each tight-cropped
part was placed back on the 1752x2336 master canvas using the bounding boxes
in rig_manifest.json, the canvas was scaled to 768x1024, the eyebrows were
baked at 68% opacity (as the upstream viewer draws them), and model.json was
rewritten into fake2d's fake2d-live2d-layers schema with parallax depths and
spring settings.

The character is a fan design of DeepSeek's whale mascot; the upstream MIT
license covers the rig and the layer artwork as published in that repository.
