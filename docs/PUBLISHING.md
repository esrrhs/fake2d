# Publishing fake2d and fake2d games

`tools/publish.py` builds release packages for the engine and exports any
fake2d Lua game project. It writes package folders, archives,
`SHA256SUMS.txt` and `publish-manifest.json` into the output directory
(`dist/` by default, which is git-ignored).

## Engine release

```bash
# Build the native engine first (Release), e.g. build-linux/bin/fake2d_hello
python3 tools/publish.py --targets linux,web --version 1.56.0 --out dist
python3 tools/publish.py --targets linux,windows,macos,web --out dist   # skips what this host cannot build
python3 tools/publish.py --targets all --strict                        # non-zero exit if a target was skipped
```

| Target | Built locally when | Output |
| --- | --- | --- |
| linux | host is Linux (`tools/package-linux.sh`) | `fake2d-<ver>-linux-x64/` + `.tar.gz` |
| windows | host is Windows (`tools/package-windows.sh`) | `fake2d-<ver>-windows-x64/` + `.zip` |
| macos | host is macOS (`tools/package-macos.sh`) | `fake2d-<ver>-macos-arm64/` + `.tar.gz` |
| web | `emcc` on PATH or emsdk (`EMSDK`, `/home/box/emsdk`) | `fake2d-<ver>-web/` + `fake2d-<ver>-web.zip` |

Useful options: `--native-hello PATH`, `--fakelua-lib-dir DIR`,
`--web-build-dir DIR` (default `build-web`).

The web package is produced by `tools/package-web.sh`. It checks the
generated demo assets (running a native `fake2d_hello --generate-assets` if
they are missing), rebuilds `fake2d_hello_web`, forces the link step because
ninja does not track changes inside the preloaded `assets/` directory, and
stages `index.html` (a copy of `fake2d_hello.html`), `fake2d_hello.js`,
`fake2d_hello.wasm`, `fake2d_hello.data` and `.nojekyll`. Serve the folder
over HTTP (`./serve.sh`), because browsers do not load `.wasm` from `file://`.

### Building other platforms with GitHub Actions

```bash
python3 tools/publish.py --ci --targets all --version 1.56.0            # dispatch release.yml on the current branch
python3 tools/publish.py --ci --targets all --wait --out dist           # wait and download the artifacts
python3 tools/publish.py --ci --publish-pages                         # also deploy the web demo to GitHub Pages
python3 tools/publish.py --ci --dry-run                               # print the gh command only
```

`--ci` needs the GitHub CLI (`gh`) logged in, and the branch must already
contain the `workflow_dispatch` trigger of `release.yml`.

## Exporting a game project

A project directory contains Lua scripts and assets, optionally described by
`fake2d.json`:

```json
{
  "name": "mygame",
  "title": "My Game",
  "version": "0.2.0",
  "entry": "scripts/main.lua",
  "scripts": "scripts",
  "assets": "assets",
  "fonts": [{"path": "assets/fonts/MyCJK.otf", "role": "cjk"}],
  "args": []
}
```

```bash
python3 tools/publish.py --project mygame --targets linux,web --out dist
python3 tools/publish.py --project mygame --name mygame --entry scripts/main.lua --assets assets
```

Command-line options override `fake2d.json`. `fonts` entries are copied to
`assets/fonts/`; on the web, `"role": "cjk"` mounts the font at the CJK
fallback path the engine probes, and `"role": "default"` replaces the default
face. Without a CJK font the bundled demo subset is used, which may miss
characters your game needs. `args` adds extra runtime flags.

- **linux**: the engine runtime (`fake2d_hello` plus bundled libfakelua and
  OpenSSL) with the project's `scripts/` and `assets/`; `run.sh` starts
  `fake2d_hello --script <entry>`. Output: `<name>-<ver>-linux-x64/` + `.tar.gz`.
  windows/macos project packages are produced the same way on those systems.
- **web**: reuses the prebuilt `fake2d_hello.js/.wasm` runtime, so no C++
  recompile is needed. The engine's embedded demo data loader is removed from
  the copied `.js`, and `file_packager` packs the project's scripts, assets and
  fonts into `game.data` + `game.data.js`. `index.html` uses the standalone
  `web/app_shell.html` (title, loading bar, fullscreen, audio hint, error box;
  no demo picker) and starts the game with `--script <entry>`. Output:
  `<name>-<ver>-web/` + `.zip`.

`--script PATH` is an alias of `--entry PATH` in `fake2d_hello`. In the browser
a `--script`/`--entry` run is a single app session: the demo launcher and demo
switching are disabled.

## CI and release workflow

- `.github/workflows/build.yml` has a `web (emscripten)` job: emsdk 7.0.5,
  pinned FakeLua source, assets from the `linux assets` job, then
  `tools/web_smoke.mjs --demos all --interactive` in headless Chrome: a
  startup check of the launcher and every demo in the catalog, plus desktop
  and phone touch interaction tests. `pages.yml` and `release.yml` run the
  same check.
- `.github/workflows/release.yml` runs on `v*.*.*` tags and on
  `workflow_dispatch` with inputs `version`, `targets`, `publish_pages` and
  `create_release`. It packages the selected platforms including
  `fake2d-<ver>-web.zip`, writes `SHA256SUMS.txt`, creates the GitHub Release
  for tags (or when `create_release` is true), and deploys Pages on tags (or
  when `publish_pages` is true). Pages must be enabled for the repository with
  source "GitHub Actions".
- `.github/workflows/pages.yml` deploys the web demo to GitHub Pages
  automatically on every push to `master` (and on `workflow_dispatch`). It
  builds the native host only to generate the demo assets, packages the
  Emscripten build with `tools/package-web.sh` (same `index.html` layout as
  the release web package), smoke-tests it in headless Chrome and deploys it.
  Its concurrency group `pages` cancels a superseded run when commits land in
  quick succession; it shares the `github-pages` environment with
  `release.yml`, so deployments never overlap. It does not create releases or
  desktop packages.
