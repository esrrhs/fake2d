#!/usr/bin/env bash
#
# Assemble a static-hostable Web (WebAssembly) distribution of the fake2d
# demo host: launcher + all catalogue demos.
#
#   tools/package-web.sh [--version VER] [--out DIR] [--build-dir DIR]
#                        [--native-hello PATH] [--skip-build]
#
# Produces DIR/fake2d-VER-web/ (index.html + fake2d_hello.html/.js/.wasm/.data)
# and DIR/fake2d-VER-web.zip (packed with Python zipfile, no `zip` needed).
#
# The .data bundle embeds assets/, which ninja does not track as a link
# dependency, so the link is always forced. Generated demo assets are checked
# first and produced by a native fake2d_hello --generate-assets when missing.
# Environment: EMSDK (default /home/box/emsdk when present), FAKE2D_WEB_BUILD_DIR,
# FAKE2D_NATIVE_HELLO.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD

VER=""
OUT="dist"
BUILD_DIR=${FAKE2D_WEB_BUILD_DIR:-build-web}
NATIVE=${FAKE2D_NATIVE_HELLO:-}
SKIP_BUILD=0
while [ $# -gt 0 ]; do
    case "$1" in
        --version) VER=$2; shift 2 ;;
        --out) OUT=$2; shift 2 ;;
        --build-dir) BUILD_DIR=$2; shift 2 ;;
        --native-hello) NATIVE=$2; shift 2 ;;
        --skip-build) SKIP_BUILD=1; shift ;;
        -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
        *) echo "package-web: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -z "$VER" ]; then
    VER=$(sed -n 's/^project(fake2d VERSION \([0-9.]*\).*/\1/p' CMakeLists.txt)
fi

# --- toolchain -------------------------------------------------------------
if ! command -v emcc >/dev/null 2>&1; then
    EMSDK=${EMSDK:-}
    if [ -z "$EMSDK" ] && [ -f /home/box/emsdk/emsdk_env.sh ]; then EMSDK=/home/box/emsdk; fi
    if [ -n "$EMSDK" ] && [ -f "$EMSDK/emsdk_env.sh" ]; then
        # shellcheck disable=SC1091
        source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1
    fi
fi

# --- generated demo assets ---------------------------------------------------
assets_complete() {
    local f
    for f in windmill.json platformer.json slope.json path.json music.wav white.png lang/en.tsv vn/bg/gate.png; do
        [ -s "assets/$f" ] || return 1
    done
}
if ! assets_complete; then
    if [ -z "$NATIVE" ]; then
        for c in build-linux/bin/fake2d_hello build/bin/fake2d_hello build-coverage/bin/fake2d_hello; do
            [ -x "$c" ] && NATIVE=$c && break
        done
    fi
    if [ -z "$NATIVE" ] || [ ! -x "$NATIVE" ]; then
        echo "package-web: generated demo assets are missing and no native fake2d_hello was found to run --generate-assets (pass --native-hello)" >&2
        exit 1
    fi
    echo "package-web: generating demo assets with $NATIVE"
    "$NATIVE" --generate-assets
    assets_complete || { echo "package-web: assets still incomplete after --generate-assets" >&2; exit 1; }
fi

# --- build -------------------------------------------------------------------
if [ "$SKIP_BUILD" -eq 0 ]; then
    command -v emcc >/dev/null 2>&1 || { echo "package-web: emcc not found; install emsdk or set EMSDK" >&2; exit 1; }
    if [ ! -f "$BUILD_DIR/build.ninja" ] && [ ! -f "$BUILD_DIR/Makefile" ]; then
        FL_SRC=""
        [ -d .deps/fakelua-0a28-src ] && FL_SRC="-DFAKE2D_FAKELUA_SOURCE_DIR=$ROOT/.deps/fakelua-0a28-src"
        # shellcheck disable=SC2086
        emcmake cmake -S . -B "$BUILD_DIR" -DFAKE2D_BUILD_WEB=ON -DCMAKE_BUILD_TYPE=Release $FL_SRC
    fi
    cmake --build "$BUILD_DIR" --target fake2d_hello_web --parallel "${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
    # Force the link step so a changed asset tree always reaches the .data
    # (preloaded directories are not tracked as link dependencies).
    rm -f "$BUILD_DIR/web/fake2d_hello.html" "$BUILD_DIR/web/fake2d_hello.js"           "$BUILD_DIR/web/fake2d_hello.wasm" "$BUILD_DIR/web/fake2d_hello.data"
    cmake --build "$BUILD_DIR" --target fake2d_hello_web --parallel "${JOBS:-4}"
fi
WEB="$BUILD_DIR/web"
for f in fake2d_hello.html fake2d_hello.js fake2d_hello.wasm fake2d_hello.data; do
    [ -s "$WEB/$f" ] || { echo "package-web: missing $WEB/$f" >&2; exit 1; }
done

# --- stage -------------------------------------------------------------------
NAME="fake2d-${VER}-web"
STAGE="$OUT/$NAME"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -f "$WEB/fake2d_hello.html" "$WEB/fake2d_hello.js" "$WEB/fake2d_hello.wasm" "$WEB/fake2d_hello.data" "$STAGE/"
cp -f "$WEB/fake2d_hello.html" "$STAGE/index.html"
# GitHub Pages must serve files as-is (no Jekyll processing).
touch "$STAGE/.nojekyll"
cat > "$STAGE/serve.sh" <<'SERVE'
#!/bin/sh
# Serve this folder locally: browsers refuse to load .wasm over file://.
cd "$(dirname "$0")"
PORT=${1:-8080}
echo "Open http://127.0.0.1:$PORT/"
exec python3 -m http.server "$PORT" --bind 127.0.0.1
SERVE
chmod +x "$STAGE/serve.sh"
cp -f README.md LICENSE "$STAGE/" 2>/dev/null || true

python3 - "$OUT" "$NAME" <<'PY'
import os, sys, zipfile
out, name = sys.argv[1], sys.argv[2]
zpath = os.path.join(out, name + ".zip")
if os.path.exists(zpath):
    os.remove(zpath)
with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(os.path.join(out, name)):
        dirs.sort()
        for f in sorted(files):
            p = os.path.join(root, f)
            z.write(p, os.path.relpath(p, out))
print("package-web: wrote", zpath)
PY
echo "package-web: staged $STAGE"
ls -la "$STAGE"
