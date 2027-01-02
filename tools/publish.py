#!/usr/bin/env python3
"""One-command publishing for the fake2d engine and for fake2d game projects.

Engine release (linux + web locally on Linux; windows/macos need their own OS or --ci):
    python3 tools/publish.py --targets linux,windows,macos,web --version 1.56.0 --out dist

Game project export (reads <project>/fake2d.json, CLI flags override it):
    python3 tools/publish.py --project mygame --targets linux,web --out dist
    python3 tools/publish.py --project mygame --name mygame --entry scripts/main.lua --assets assets

See docs/PUBLISHING.md.
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ALL_TARGETS = ["linux", "windows", "macos", "web"]
HOST = {"Linux": "linux", "Windows": "windows", "Darwin": "macos"}.get(platform.system(), platform.system().lower())
TRIPLET = {"linux": "linux-x64", "windows": "windows-x64", "macos": "macos-arm64", "web": "web"}


def log(msg: str) -> None:
    print(f"publish: {msg}", flush=True)


def die(msg: str, code: int = 2) -> "None":
    print(f"publish: error: {msg}", file=sys.stderr, flush=True)
    raise SystemExit(code)


def run(cmd, cwd=None, env=None, check=True) -> subprocess.CompletedProcess:
    log("$ " + " ".join(str(c) for c in cmd))
    cp = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env)
    if check and cp.returncode != 0:
        die(f"command failed ({cp.returncode}): {' '.join(str(c) for c in cmd)}", 1)
    return cp


def engine_version() -> str:
    m = re.search(r"project\(fake2d VERSION ([0-9.]+)", (ROOT / "CMakeLists.txt").read_text())
    return m.group(1) if m else "0.0.0"


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def make_zip(src_dir: Path, zip_path: Path) -> None:
    if zip_path.exists():
        zip_path.unlink()
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(src_dir.rglob("*")):
            if p.is_file() or p.is_symlink():
                z.write(p, p.relative_to(src_dir.parent))


def make_targz(src_dir: Path, tar_path: Path) -> None:
    if tar_path.exists():
        tar_path.unlink()
    with tarfile.open(tar_path, "w:gz") as t:
        t.add(src_dir, arcname=src_dir.name)


def copy_tree(src: Path, dst: Path) -> None:
    if src.is_dir():
        shutil.copytree(src, dst, dirs_exist_ok=True)


def find_native_hello(explicit: str | None) -> Path | None:
    cands = [explicit] if explicit else []
    cands += [os.environ.get("FAKE2D_NATIVE_HELLO")]
    cands += [str(ROOT / d / "bin" / ("fake2d_hello.exe" if HOST == "windows" else "fake2d_hello"))
              for d in ("build-linux", "build", "build-release", "build-coverage")]
    for c in cands:
        if c and Path(c).is_file():
            return Path(c).resolve()
    return None


def fakelua_lib_dir(explicit: str | None) -> Path | None:
    cands = [explicit, os.environ.get("FAKELUA_LIB_DIR")]
    prefix = os.environ.get("CMAKE_PREFIX_PATH", "")
    for p in prefix.split(os.pathsep):
        if p:
            cands.append(str(Path(p) / "lib"))
    cands += [str(ROOT / ".deps/fakelua-prefix/lib"), "/usr/local/lib", "/usr/lib"]
    for c in cands:
        if c and Path(c).is_dir() and (any(Path(c).glob("libfakelua*")) or any(Path(c).glob("fakelua*"))):
            return Path(c).resolve()
    return None


def find_emscripten() -> Path | None:
    """Return the emscripten tools dir when emcc is usable (on PATH or in emsdk)."""
    emcc = shutil.which("emcc")
    if emcc:
        return Path(emcc).resolve().parent
    for sdk in [os.environ.get("EMSDK"), "/home/box/emsdk", str(Path.home() / "emsdk")]:
        if sdk and (Path(sdk) / "upstream/emscripten/emcc").exists():
            return Path(sdk) / "upstream/emscripten"
    return None


def ensure_assets(native: Path | None) -> None:
    required = ["windmill.json", "platformer.json", "slope.json", "path.json", "music.wav", "white.png",
                "lang/en.tsv", "vn/bg/gate.png"]
    missing = [f for f in required if not (ROOT / "assets" / f).is_file()]
    if not missing:
        return
    if native is None:
        die("generated demo assets missing and no native fake2d_hello to run --generate-assets")
    run([native, "--generate-assets"], cwd=ROOT)


# ---------------------------------------------------------------- project config
def load_project(args) -> dict:
    proj = Path(args.project).resolve()
    if not proj.is_dir():
        die(f"project directory not found: {proj}")
    cfg: dict = {}
    cfg_path = proj / "fake2d.json"
    if cfg_path.is_file():
        try:
            cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as e:
            die(f"{cfg_path}: invalid JSON: {e}")
        if not isinstance(cfg, dict):
            die(f"{cfg_path}: top level must be an object")
    for key in ("name", "title", "entry", "assets", "scripts", "version"):
        v = getattr(args, key, None)
        if v is not None:
            cfg[key] = v
    if args.fonts:
        cfg["fonts"] = args.fonts
    name = str(cfg.get("name") or proj.name)
    if not re.fullmatch(r"[A-Za-z0-9._-]+", name):
        die(f"project name must match [A-Za-z0-9._-]+: {name!r}")
    scripts = str(cfg.get("scripts") or "scripts")
    entry = str(cfg.get("entry") or f"{scripts}/main.lua")
    assets = cfg.get("assets", "assets")
    fonts = cfg.get("fonts") or []
    if isinstance(fonts, (str, dict)):
        fonts = [fonts]
    norm_fonts = []
    for f in fonts:
        if isinstance(f, str):
            norm_fonts.append({"path": f})
        elif isinstance(f, dict) and f.get("path"):
            norm_fonts.append(dict(f))
        else:
            die(f"fonts entries must be a path or {{path, web_mount}}: {f!r}")
    out = {
        "root": proj,
        "name": name,
        "title": str(cfg.get("title") or name),
        "version": str(cfg.get("version") or "0.1.0"),
        "scripts": scripts,
        "entry": entry,
        "assets": assets,
        "fonts": norm_fonts,
        "args": [str(a) for a in (cfg.get("args") or [])],
    }
    if not (proj / scripts).is_dir():
        die(f"scripts directory not found: {proj / scripts}")
    if not (proj / entry).is_file():
        die(f"entry script not found: {proj / entry}")
    try:
        Path(entry).relative_to(scripts)
    except ValueError:
        die(f"entry {entry!r} must live inside the scripts directory {scripts!r}")
    if assets and not (proj / assets).is_dir():
        die(f"assets directory not found: {proj / assets}")
    for f in norm_fonts:
        if not (proj / f["path"]).is_file():
            die(f"font not found: {proj / f['path']}")
    return out


# ---------------------------------------------------------------- engine mode
def engine_linux(args, out: Path, version: str, native: Path | None) -> list[Path]:
    if HOST != "linux":
        raise Unavailable("linux packages are built on Linux")
    if native is None:
        die("no native fake2d_hello found; build it first or pass --native-hello")
    fl = fakelua_lib_dir(args.fakelua_lib_dir)
    if fl is None:
        die("libfakelua not found; pass --fakelua-lib-dir or set CMAKE_PREFIX_PATH")
    ensure_assets(native)
    stage_root = out / "_stage"
    name = f"fake2d-{version}-linux-x64"
    stage = stage_root / name
    shutil.rmtree(stage, ignore_errors=True)
    stage.mkdir(parents=True)
    run(["bash", ROOT / "tools/package-linux.sh", native, fl, stage], cwd=ROOT)
    archive = out / f"{name}.tar.gz"
    make_targz(stage, archive)
    final = out / name
    shutil.rmtree(final, ignore_errors=True)
    shutil.move(str(stage), str(final))
    return [final, archive]


def engine_desktop_native(args, out: Path, version: str, target: str, native: Path | None) -> list[Path]:
    if native is None:
        die("no native fake2d_hello found; build it first or pass --native-hello")
    ensure_assets(native)
    stage_root = out / "_stage"
    name = f"fake2d-{version}-{TRIPLET[target]}"
    stage = stage_root / name
    shutil.rmtree(stage, ignore_errors=True)
    stage.mkdir(parents=True)
    if target == "macos":
        run(["bash", ROOT / "tools/package-macos.sh", native, stage], cwd=ROOT)
        archive = out / f"{name}.tar.gz"
        make_targz(stage, archive)
    else:
        fl = fakelua_lib_dir(args.fakelua_lib_dir)
        run(["bash", ROOT / "tools/package-windows.sh", native, fl or "", stage], cwd=ROOT)
        archive = out / f"{name}.zip"
        make_zip(stage, archive)
    final = out / name
    shutil.rmtree(final, ignore_errors=True)
    shutil.move(str(stage), str(final))
    return [final, archive]


def build_web_runtime(args) -> Path:
    """Build (and force relink) the web demo host; returns build-web/web."""
    web_build = Path(args.web_build_dir) if args.web_build_dir else ROOT / "build-web"
    if not web_build.is_absolute():
        web_build = ROOT / web_build
    tools = find_emscripten()
    if tools is None:
        raise Unavailable("emcc not found (install emsdk or set EMSDK)")
    env = dict(os.environ)
    env["PATH"] = str(tools) + os.pathsep + env.get("PATH", "")
    if not (web_build / "build.ninja").exists() and not (web_build / "Makefile").exists():
        cmd = [tools / "emcmake", "cmake", "-S", ROOT, "-B", web_build, "-DFAKE2D_BUILD_WEB=ON",
               "-DCMAKE_BUILD_TYPE=Release"]
        src = ROOT / ".deps/fakelua-0a28-src"
        if src.is_dir():
            cmd.append(f"-DFAKE2D_FAKELUA_SOURCE_DIR={src}")
        run(cmd, cwd=ROOT, env=env)
    run(["cmake", "--build", web_build, "--target", "fake2d_hello_web", "--parallel", str(os.cpu_count() or 4)],
        cwd=ROOT, env=env)
    return web_build / "web"


def engine_web(args, out: Path, version: str, native: Path | None) -> list[Path]:
    if find_emscripten() is None:
        raise Unavailable("emcc not found (install emsdk or set EMSDK)")
    cmd = ["bash", ROOT / "tools/package-web.sh", "--version", version, "--out", out]
    if args.web_build_dir:
        cmd += ["--build-dir", args.web_build_dir]
    if native is not None:
        cmd += ["--native-hello", native]
    run(cmd, cwd=ROOT)
    name = f"fake2d-{version}-web"
    return [out / name, out / f"{name}.zip"]


# ---------------------------------------------------------------- project mode
def project_desktop(args, out: Path, proj: dict, native: Path | None, target: str) -> list[Path]:
    """Project package for a desktop OS; must run on that OS (runtime binaries differ)."""
    if HOST != target:
        raise Unavailable(f"{target} project packages are built on {target}")
    if native is None:
        die("no native fake2d_hello found; build it first or pass --native-hello")
    ensure_assets(native)
    name = f"{proj['name']}-{proj['version']}-{TRIPLET[target]}"
    stage = out / name
    shutil.rmtree(stage, ignore_errors=True)
    stage.mkdir(parents=True)
    # Reuse the engine packaging (bundled runtime libraries), then swap in the
    # project's own scripts/assets and a launcher that runs its entry script.
    if target == "linux":
        fl = fakelua_lib_dir(args.fakelua_lib_dir)
        if fl is None:
            die("libfakelua not found; pass --fakelua-lib-dir or set CMAKE_PREFIX_PATH")
        run(["bash", ROOT / "tools/package-linux.sh", native, fl, stage], cwd=ROOT)
    elif target == "macos":
        run(["bash", ROOT / "tools/package-macos.sh", native, stage], cwd=ROOT)
    else:
        fl = fakelua_lib_dir(args.fakelua_lib_dir)
        run(["bash", ROOT / "tools/package-windows.sh", native, fl or "", stage], cwd=ROOT)
    for sub in ("scripts", "assets"):
        shutil.rmtree(stage / sub, ignore_errors=True)
    copy_tree(proj["root"] / proj["scripts"], stage / "scripts")
    if proj["assets"]:
        copy_tree(proj["root"] / proj["assets"], stage / "assets")
    (stage / "assets").mkdir(exist_ok=True)
    # Engine shaders are engine resources, not demo content; keep them unless the
    # project ships its own copies.
    for shader in list((ROOT / "assets").glob("*.vert")) + list((ROOT / "assets").glob("*.frag")):
        if not (stage / "assets" / shader.name).exists():
            shutil.copy2(shader, stage / "assets" / shader.name)
    for f in proj["fonts"]:
        dst = stage / "assets" / "fonts" / Path(f["path"]).name
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(proj["root"] / f["path"], dst)
    entry = Path(proj["entry"]).as_posix()
    extra = " ".join(proj["args"])
    if target == "linux":
        (stage / "run.sh").write_text(
            "#!/bin/bash\n"
            'cd "$(dirname "$0")"\n'
            'export LD_LIBRARY_PATH="$(pwd)/lib:${LD_LIBRARY_PATH:-}"\n'
            f'exec ./bin/fake2d_hello --script {entry} {extra} "$@"\n')
        (stage / "run.sh").chmod(0o755)
    elif target == "macos":
        (stage / "run.command").write_text(
            "#!/bin/bash\n"
            'cd "$(dirname "$0")"\n'
            'export DYLD_LIBRARY_PATH="$(pwd)/lib:${DYLD_LIBRARY_PATH:-}"\n'
            f'exec ./bin/fake2d_hello --script {entry} {extra} "$@"\n')
        (stage / "run.command").chmod(0o755)
    else:
        (stage / "run.bat").write_text(
            '@echo off\r\ncd /d "%~dp0"\r\n'
            f"bin\\fake2d_hello.exe --script {entry} {extra} %*\r\n")
    (stage / "PROJECT.txt").write_text(
        f"{proj['title']}\nproject: {proj['name']} {proj['version']}\nentry: {entry}\n"
        f"engine: fake2d {engine_version()}\n")
    if target == "windows":
        archive = out / f"{name}.zip"
        make_zip(stage, archive)
    else:
        archive = out / f"{name}.tar.gz"
        make_targz(stage, archive)
    return [stage, archive]


def project_linux(args, out: Path, proj: dict, native: Path | None) -> list[Path]:
    return project_desktop(args, out, proj, native, "linux")


def strip_embedded_preload(js: str) -> str:
    marker = "})();var programArgs=[]"
    k = js.find(marker)
    needle = 'Module["expectedDataFileDownloads"]++;'
    end_env = js.find(needle)
    if k < 0 or "FS_createDataFile" not in js[:k] or end_env < 0 or end_env > k:
        die("unexpected fake2d_hello.js layout: embedded preload loader not found")
    # Keep the ENVIRONMENT_IS_* declarations that precede the loader.
    end_env += len(needle)
    return js[:end_env] + js[k + len("})();"):]


def project_web(args, out: Path, proj: dict) -> list[Path]:
    tools = find_emscripten()
    if tools is None:
        raise Unavailable("emcc not found (install emsdk or set EMSDK)")
    runtime = Path(args.web_runtime_dir).resolve() if args.web_runtime_dir else None
    if runtime is None:
        runtime = build_web_runtime(args)
    for f in ("fake2d_hello.js", "fake2d_hello.wasm"):
        if not (runtime / f).is_file():
            die(f"web runtime file missing: {runtime / f}")
    name = f"{proj['name']}-{proj['version']}-web"
    stage = out / name
    shutil.rmtree(stage, ignore_errors=True)
    stage.mkdir(parents=True)
    shutil.copy2(runtime / "fake2d_hello.wasm", stage / "fake2d_hello.wasm")
    js = (runtime / "fake2d_hello.js").read_text(encoding="utf-8")
    (stage / "fake2d_hello.js").write_text(strip_embedded_preload(js), encoding="utf-8")

    packager = tools / "tools/file_packager.py"
    if not packager.is_file():
        packager = tools / "file_packager.py"
    preload: list[str] = [f"{proj['root'] / proj['scripts']}@/scripts"]
    if proj["assets"]:
        preload.append(f"{proj['root'] / proj['assets']}@/assets")
    # Default faces at the system paths the engine probes (browser has none).
    preload.append(f"{ROOT / 'web/fonts/DejaVuSans.ttf'}@/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf")
    cjk = [f for f in proj["fonts"] if f.get("role") == "cjk"]
    if not cjk:
        preload.append(f"{ROOT / 'web/fonts/NotoSansCJKsc-demo-subset.otf'}@/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc")
    for f in proj["fonts"]:
        src = proj["root"] / f["path"]
        mount = f.get("web_mount")
        if not mount and f.get("role") == "cjk":
            mount = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
        if not mount and f.get("role") == "default":
            mount = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
        if mount:
            preload = [p for p in preload if not p.endswith("@" + mount)]
            preload.append(f"{src}@{mount}")
        preload.append(f"{src}@/assets/fonts/{src.name}")
    cmd = [sys.executable, packager, stage / "game.data", "--preload", *preload,
           "--js-output=" + str(stage / "game.data.js"), "--no-node"]
    run(cmd, cwd=stage)

    shell = (ROOT / "web/app_shell.html").read_text(encoding="utf-8")
    entry = Path(proj["entry"]).as_posix()
    app_args = ["--script", entry] + proj["args"]
    title = proj["title"].replace("&", "&amp;").replace("<", "&lt;")
    html = (shell.replace("@@APP_TITLE@@", title)
                 .replace("@@ENGINE_VERSION@@", engine_version())
                 .replace("@@APP_ARGS@@", json.dumps(app_args))
                 .replace("<!-- @@PRELOAD_LOADER@@ -->", '<script src="game.data.js"></script>')
                 .replace("{{{ SCRIPT }}}", '<script async type="text/javascript" src="fake2d_hello.js"></script>'))
    if "{{{ " in html:
        die("app shell still contains an unexpanded template token")
    (stage / "index.html").write_text(html, encoding="utf-8")
    (stage / ".nojekyll").write_text("")
    archive = out / f"{name}.zip"
    make_zip(stage, archive)
    return [stage, archive]


# ---------------------------------------------------------------- CI dispatch
def ci_release(args, targets: list[str], version: str, out: Path) -> list[Path]:
    if not shutil.which("gh"):
        die("--ci needs the GitHub CLI (gh)")
    repo = ["-R", args.repo] if args.repo else []
    ref = args.ci_ref or subprocess.run(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd=ROOT,
                                        capture_output=True, text=True).stdout.strip()
    before = set()
    if args.wait:
        ls = subprocess.run(["gh", "run", "list", "--workflow", "release.yml", "--event", "workflow_dispatch",
                             "--limit", "20", "--json", "databaseId", *repo], cwd=ROOT, capture_output=True, text=True)
        if ls.returncode == 0 and ls.stdout.strip():
            before = {r["databaseId"] for r in json.loads(ls.stdout)}
    cmd = ["gh", "workflow", "run", "release.yml", "--ref", ref, "-f", f"version={version}",
           "-f", f"targets={','.join(targets)}", "-f", f"publish_pages={'true' if args.publish_pages else 'false'}",
           "-f", f"create_release={'true' if args.create_release else 'false'}", *repo]
    if args.dry_run:
        log("dry run: " + " ".join(cmd))
        return []
    run(cmd, cwd=ROOT)
    if not args.wait:
        log("CI release dispatched; add --wait to download the artifacts into the output directory")
        return []
    run_id = None
    for _ in range(60):
        time.sleep(5)
        ls = subprocess.run(["gh", "run", "list", "--workflow", "release.yml", "--event", "workflow_dispatch",
                             "--limit", "20", "--json", "databaseId,headBranch", *repo], cwd=ROOT,
                            capture_output=True, text=True)
        if ls.returncode == 0 and ls.stdout.strip():
            new = [r["databaseId"] for r in json.loads(ls.stdout) if r["databaseId"] not in before]
            if new:
                run_id = max(new)
                break
    if run_id is None:
        die("could not find the dispatched workflow run", 1)
    log(f"waiting for release run {run_id}")
    run(["gh", "run", "watch", str(run_id), "--exit-status", *repo], cwd=ROOT)
    dl = out / "ci"
    dl.mkdir(parents=True, exist_ok=True)
    run(["gh", "run", "download", str(run_id), "--dir", str(dl), *repo], cwd=ROOT)
    got = []
    for p in sorted(dl.rglob("*")):
        if p.is_file() and p.suffix in (".zip", ".gz", ".txt", ".json"):
            dst = out / p.name
            shutil.copy2(p, dst)
            got.append(dst)
    return got


class Unavailable(Exception):
    pass


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--targets", default="linux,web",
                    help="comma list of linux,windows,macos,web or 'all' (default: linux,web)")
    ap.add_argument("--version", help="engine release version (default: CMake project version); project mode: project version")
    ap.add_argument("--out", default="dist", help="output directory (default: dist)")
    ap.add_argument("--project", help="game project directory (project export mode)")
    ap.add_argument("--name", help="project: application name")
    ap.add_argument("--title", help="project: window/page title")
    ap.add_argument("--entry", help="project: entry Lua script, relative to the project (default scripts/main.lua)")
    ap.add_argument("--assets", help="project: assets directory (default assets)")
    ap.add_argument("--scripts", help="project: scripts directory (default scripts)")
    ap.add_argument("--fonts", action="append", help="project: extra font file (repeatable)")
    ap.add_argument("--native-hello", help="path to a built native fake2d_hello")
    ap.add_argument("--fakelua-lib-dir", help="directory containing libfakelua")
    ap.add_argument("--web-build-dir", help="Emscripten build directory (default build-web)")
    ap.add_argument("--web-runtime-dir", help="project web export: directory with prebuilt fake2d_hello.js/.wasm")
    ap.add_argument("--ci", action="store_true", help="dispatch release.yml on GitHub Actions for the targets")
    ap.add_argument("--wait", action="store_true", help="with --ci: wait for the run and download artifacts")
    ap.add_argument("--ci-ref", help="with --ci: branch or tag to run the workflow on (default: current branch)")
    ap.add_argument("--repo", help="with --ci: GitHub repository (owner/name)")
    ap.add_argument("--publish-pages", action="store_true", help="with --ci: ask the workflow to deploy GitHub Pages")
    ap.add_argument("--create-release", action="store_true", help="with --ci: ask the workflow to create a GitHub Release")
    ap.add_argument("--dry-run", action="store_true", help="with --ci: print the dispatch command only")
    ap.add_argument("--strict", action="store_true", help="fail when a requested target cannot be built on this host")
    args = ap.parse_args()

    targets = ALL_TARGETS if args.targets.strip() == "all" else [t.strip().lower() for t in args.targets.split(",") if t.strip()]
    bad = [t for t in targets if t not in ALL_TARGETS]
    if bad or not targets:
        die(f"unknown targets {bad}; choose from {','.join(ALL_TARGETS)}")
    targets = [t for t in ALL_TARGETS if t in targets]

    proj = load_project(args) if args.project else None
    if proj is not None and args.version:
        proj["version"] = args.version
    version = args.version or (proj["version"] if proj else engine_version())
    out = Path(args.out)
    if not out.is_absolute():
        out = Path.cwd() / out
    out.mkdir(parents=True, exist_ok=True)

    if args.ci:
        if proj is not None:
            die("--ci builds engine releases; project export runs locally")
        ci_release(args, targets, version, out)
        return 0

    native = find_native_hello(args.native_hello)
    built: dict[str, list[Path]] = {}
    skipped: dict[str, str] = {}
    for t in targets:
        try:
            if proj is None:
                if t == "linux":
                    built[t] = engine_linux(args, out, version, native)
                elif t == "web":
                    built[t] = engine_web(args, out, version, native)
                elif t == HOST:
                    built[t] = engine_desktop_native(args, out, version, t, native)
                else:
                    raise Unavailable(f"{t} packages must be built on {t}")
            else:
                if t == "linux":
                    built[t] = project_linux(args, out, proj, native)
                elif t == "web":
                    built[t] = project_web(args, out, proj)
                else:
                    built[t] = project_desktop(args, out, proj, native, t)
        except Unavailable as e:
            skipped[t] = str(e)
    shutil.rmtree(out / "_stage", ignore_errors=True)

    archives = sorted(p for ps in built.values() for p in ps if p.is_file())
    if archives:
        sums = out / "SHA256SUMS.txt"
        lines = []
        if sums.exists():
            lines = [l for l in sums.read_text().splitlines() if l.strip() and l.split()[-1] not in {p.name for p in archives}]
        lines += [f"{sha256(p)}  {p.name}" for p in archives]
        sums.write_text("\n".join(sorted(lines, key=lambda l: l.split()[-1])) + "\n")
    manifest = {
        "mode": "project" if proj else "engine",
        "name": proj["name"] if proj else "fake2d",
        "version": version,
        "engine_version": engine_version(),
        "host": HOST,
        "requested_targets": targets,
        "built": {t: [str(p.relative_to(out)) for p in ps] for t, ps in built.items()},
        "skipped": skipped,
        "artifacts": {p.name: {"sha256": sha256(p), "bytes": p.stat().st_size} for p in archives},
        "created_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
    }
    if proj:
        manifest["entry"] = proj["entry"]
    (out / "publish-manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")

    print()
    log("built locally: " + (", ".join(built) or "none"))
    for t, ps in built.items():
        for p in ps:
            log(f"  {t}: {p}")
    if skipped:
        log("not built on this host:")
        for t, why in skipped.items():
            log(f"  {t}: {why}; build it on {t}, or rerun with --ci to build it on GitHub Actions")
    if archives:
        log(f"checksums: {out / 'SHA256SUMS.txt'}")
    log(f"manifest: {out / 'publish-manifest.json'}")
    if not built and skipped:
        return 1
    if skipped and args.strict:
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
