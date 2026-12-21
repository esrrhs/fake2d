#!/usr/bin/env python3
"""End-to-end check for tools/publish.py (engine + game project export).

    python3 tests/test_publish.py [--native-hello build-linux/bin/fake2d_hello] [--skip-web]

Creates a temporary minimal Lua project, exports it for linux and web, runs the
Linux package from another directory, checks the web export layout, and checks
that engine publishing writes checksums and a manifest. Temporary files are
removed afterwards.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

MAIN_LUA = '''-- Minimal fake2d game used by tests/test_publish.py.
local S = new_global_obj("publish_test", "state")

function update(dt)
  if S.started == nil then
    S.started = true
    S.frames = 0
  end
  S.frames = S.frames + 1
  draw_quad(0, 0, 960, 540, 0.08, 0.10, 0.18, 1.0)
  draw_quad(0, 440, 960, 100, 0.2, 0.5, 0.25, 1.0)
  draw_quad(100 + S.frames, 380, 60, 60, 0.95, 0.6, 0.2, 1.0)
  draw_text("publish test", 40, 40, 1.0, 1, 1, 1, 1)
  return 0
end
'''


def png_colors(path: Path) -> int:
    data = path.read_bytes()
    pos, idat, w, h, ctype = 8, b"", 0, 0, 0
    while pos < len(data):
        ln = struct.unpack(">I", data[pos:pos + 4])[0]
        typ = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + ln]
        if typ == b"IHDR":
            w, h, _depth, ctype = struct.unpack(">IIBB", chunk[:10])
        elif typ == b"IDAT":
            idat += chunk
        pos += 12 + ln
    bpp = {2: 3, 6: 4}[ctype]
    raw = zlib.decompress(idat)
    stride = w * bpp
    prev = bytearray(stride)
    colors = set()
    for y in range(h):
        f = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        for x in range(0, stride, bpp):
            colors.add(bytes(line[x:x + 3]))
        prev = line
    return len(colors)


def run(cmd, **kw):
    print("test_publish: $", " ".join(map(str, cmd)), flush=True)
    return subprocess.run([str(c) for c in cmd], **kw)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--native-hello")
    ap.add_argument("--skip-web", action="store_true")
    args = ap.parse_args()
    failures = []

    def check(cond, msg):
        print(("  ok   " if cond else "  FAIL ") + msg, flush=True)
        if not cond:
            failures.append(msg)

    tmp = Path(tempfile.mkdtemp(prefix="fake2d-publish-test-"))
    try:
        targets = "linux" if args.skip_web else "linux,web"
        extra = ["--native-hello", args.native_hello] if args.native_hello else []

        # --- project export -------------------------------------------------
        proj = tmp / "mygame"
        (proj / "scripts").mkdir(parents=True)
        (proj / "assets").mkdir()
        (proj / "scripts" / "main.lua").write_text(MAIN_LUA)
        (proj / "assets" / "readme.txt").write_text("asset\n")
        (proj / "fake2d.json").write_text(json.dumps({
            "name": "mygame", "title": "My Game", "version": "0.2.0",
            "entry": "scripts/main.lua", "scripts": "scripts", "assets": "assets"}))
        out = tmp / "project-dist"
        cp = run([sys.executable, ROOT / "tools/publish.py", "--project", proj, "--targets", targets, "--out", out, *extra],
                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(cp.stdout[-2000:])
        check(cp.returncode == 0, "project export exits 0")
        manifest = json.loads((out / "publish-manifest.json").read_text()) if (out / "publish-manifest.json").exists() else {}
        check(manifest.get("mode") == "project" and manifest.get("name") == "mygame", "project manifest")

        tgz = out / "mygame-0.2.0-linux-x64.tar.gz"
        check(tgz.is_file(), "linux project archive exists")
        if tgz.is_file():
            run_dir = tmp / "run"
            run_dir.mkdir()
            with tarfile.open(tgz) as t:
                t.extractall(run_dir)
            pkg = run_dir / "mygame-0.2.0-linux-x64"
            check((pkg / "scripts" / "main.lua").is_file() and not (pkg / "scripts" / "launcher.lua").exists(),
                  "linux package ships project scripts only")
            launcher = (pkg / "run.sh").read_text()
            check("--script scripts/main.lua" in launcher, "run.sh starts the project entry")
            shot = tmp / "linux.png"
            cmd = [pkg / "run.sh", "--frames", "60", "--screenshot", shot]
            if shutil.which("xvfb-run") and not os.environ.get("DISPLAY"):
                cmd = ["xvfb-run", "-a", *cmd]
            env = {k: v for k, v in os.environ.items() if k != "LD_LIBRARY_PATH"}
            rc = run(cmd, cwd=tmp, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
            colors = png_colors(shot) if shot.is_file() else 0
            check(rc == 0 and colors >= 3, f"exported linux package runs from another directory (rc={rc}, colors={colors})")

        if not args.skip_web:
            web = out / "mygame-0.2.0-web"
            need = ["index.html", "fake2d_hello.js", "fake2d_hello.wasm", "game.data", "game.data.js"]
            check(all((web / f).is_file() for f in need), "web project export has " + ", ".join(need))
            check((out / "mygame-0.2.0-web.zip").is_file(), "web project zip exists")
            if (web / "index.html").is_file():
                html = (web / "index.html").read_text()
                check('game.data.js' in html and 'demo-select' not in html and '"--script"' in html,
                      "web index uses app shell, loads project data, passes --script")
                js = (web / "fake2d_hello.js").read_text()
                check("fake2d_hello.data" not in js and "ENVIRONMENT_IS_WORKER=" in js,
                      "engine demo preload removed from runtime js, env declarations kept")
            if (out / "mygame-0.2.0-web.zip").is_file():
                with zipfile.ZipFile(out / "mygame-0.2.0-web.zip") as z:
                    check("mygame-0.2.0-web/index.html" in z.namelist(), "web zip contains index.html")

        # --- engine publish ---------------------------------------------------
        eout = tmp / "engine-dist"
        cp = run([sys.executable, ROOT / "tools/publish.py", "--targets", targets, "--out", eout, *extra],
                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(cp.stdout[-1500:])
        check(cp.returncode == 0, "engine publish exits 0")
        sums = eout / "SHA256SUMS.txt"
        ok = sums.is_file()
        if ok:
            for line in sums.read_text().splitlines():
                digest, name = line.split()
                ok = ok and hashlib.sha256((eout / name).read_bytes()).hexdigest() == digest
        check(ok, "engine SHA256SUMS.txt matches archives")
        if not args.skip_web:
            webs = list(eout.glob("fake2d-*-web"))
            check(bool(webs) and (webs[0] / "index.html").is_file() and (webs[0] / "fake2d_hello.data").is_file(),
                  "engine web package has index.html and .data")

        # --- unavailable targets ---------------------------------------------
        if sys.platform.startswith("linux"):
            sout = tmp / "strict-dist"
            cp = run([sys.executable, ROOT / "tools/publish.py", "--targets", "windows", "--strict", "--out", sout],
                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            check(cp.returncode != 0 and "--ci" in cp.stdout, "--strict fails for windows on linux and mentions --ci")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    print("test_publish: " + ("FAIL" if failures else "PASS"))
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
