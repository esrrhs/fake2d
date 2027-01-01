#!/usr/bin/env node
// Browser smoke + interaction test for the fake2d web build (headless Chrome via CDP).
//
//   node tools/web_smoke.mjs [--base http://127.0.0.1:8123] [--page /index.html]
//        [--demos launcher,mario,vn,text | all] [--interactive]
//        [--out DIR] [--chrome google-chrome] [--min-colors 32]
//
// Startup sweep: loads each demo, fails on exceptions, runtime errors, HTTP
// 4xx/5xx other than favicon.ico, a missing "session started" log, a page error
// box, or a canvas screenshot with fewer than --min-colors distinct colours.
// "--demos all" reads the catalog from the page's #demo-select, so every demo
// the site offers (plus the launcher) is checked.
//
// --interactive additionally drives the page like a player: desktop click and
// phone touch (with finger jitter) on the launcher catalog, the Duskward
// 360-degree joystick, multi-touch JUMP and RESET on a phone in portrait and
// landscape, and desktop keyboard/mouse play in Duskward, Slingshot and
// Breakout. Each step asserts that the scene really changed (PNG pixel diff)
// and that no console/runtime/GL/HTTP error appeared.
//
// No npm dependencies (Node >= 22 has a global WebSocket).
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import zlib from 'node:zlib';

const t0 = Date.now();
const argv = process.argv.slice(2);
const opt = (name, def) => { const i = argv.indexOf('--' + name); return i >= 0 && i + 1 < argv.length ? argv[i + 1] : def; };
const flag = name => argv.includes('--' + name);
const base = opt('base', 'http://127.0.0.1:8123').replace(/\/$/, '');
const page = opt('page', '/fake2d_hello.html');
const requestedDemos = opt('demos', 'launcher,mario,vn,text,skeleton').split(',').map(s => s.trim()).filter(Boolean);
const wantAll = requestedDemos.includes('all');
const interactive = flag('interactive');
const outDir = opt('out', '');
const chromeBin = opt('chrome', process.env.CHROME || 'google-chrome');
const minColors = parseInt(opt('min-colors', '32'), 10);
if (outDir) fs.mkdirSync(outDir, { recursive: true });

// Minimal PNG decoder (8-bit RGB/RGBA, no interlace). Returns { w, h, bpp, img } or null.
function decodePng(buf) {
  let pos = 8, w = 0, h = 0, depth = 0, ctype = 0, interlace = 0; const idat = [];
  while (pos < buf.length) {
    const len = buf.readUInt32BE(pos); const type = buf.toString('ascii', pos + 4, pos + 8);
    const data = buf.subarray(pos + 8, pos + 8 + len);
    if (type === 'IHDR') { w = data.readUInt32BE(0); h = data.readUInt32BE(4); depth = data[8]; ctype = data[9]; interlace = data[12]; }
    else if (type === 'IDAT') idat.push(data);
    else if (type === 'IEND') break;
    pos += 12 + len;
  }
  if (depth !== 8 || (ctype !== 2 && ctype !== 6) || interlace !== 0) return null;
  const bpp = ctype === 6 ? 4 : 3;
  const raw = zlib.inflateSync(Buffer.concat(idat));
  const stride = w * bpp; const img = Buffer.alloc(stride * h);
  for (let y = 0; y < h; y++) {
    const f = raw[y * (stride + 1)];
    for (let x = 0; x < stride; x++) {
      const v = raw[y * (stride + 1) + 1 + x];
      const a = x >= bpp ? img[y * stride + x - bpp] : 0;
      const b = y > 0 ? img[(y - 1) * stride + x] : 0;
      const c = x >= bpp && y > 0 ? img[(y - 1) * stride + x - bpp] : 0;
      let p;
      if (f === 0) p = 0; else if (f === 1) p = a; else if (f === 2) p = b; else if (f === 3) p = (a + b) >> 1;
      else { const pp = a + b - c, pa = Math.abs(pp - a), pb = Math.abs(pp - b), pc = Math.abs(pp - c); p = pa <= pb && pa <= pc ? a : pb <= pc ? b : c; }
      img[y * stride + x] = (v + p) & 255;
    }
  }
  return { w, h, bpp, img };
}

function pngColors(buf) {
  const d = decodePng(buf);
  if (!d) return -1;
  const set = new Set();
  for (let i = 0; i < d.img.length; i += d.bpp) set.add((d.img[i] << 16) | (d.img[i + 1] << 8) | d.img[i + 2]);
  return set.size;
}

// Fraction of pixels (0..1) whose colour changed by more than 24 (sum of RGB
// deltas) between two screenshots. region, if given, is in fractions of the
// image: { x0, y0, x1, y1 } in 0..1. Returns -1 if the images cannot be compared.
function pngDiffRatio(a, b, region) {
  const da = decodePng(a), db = decodePng(b);
  if (!da || !db || da.w !== db.w || da.h !== db.h) return -1;
  const r = region || { x0: 0, y0: 0, x1: 1, y1: 1 };
  const xa = Math.max(0, Math.floor(r.x0 * da.w)), xb = Math.min(da.w, Math.ceil(r.x1 * da.w));
  const ya = Math.max(0, Math.floor(r.y0 * da.h)), yb = Math.min(da.h, Math.ceil(r.y1 * da.h));
  let changed = 0, total = 0;
  for (let y = ya; y < yb; y++) {
    for (let x = xa; x < xb; x++) {
      const ia = (y * da.w + x) * da.bpp, ib = (y * db.w + x) * db.bpp;
      const delta = Math.abs(da.img[ia] - db.img[ib]) + Math.abs(da.img[ia + 1] - db.img[ib + 1]) + Math.abs(da.img[ia + 2] - db.img[ib + 2]);
      if (delta > 24) changed++;
      total++;
    }
  }
  return total ? changed / total : -1;
}

const port = 9400 + Math.floor(Math.random() * 500);
const profile = fs.mkdtempSync('/tmp/fake2d-web-smoke-');
const chrome = spawn(chromeBin, ['--headless=new', '--no-sandbox', '--use-gl=angle', '--use-angle=swiftshader',
  '--enable-unsafe-swiftshader', '--window-size=1280,900', '--autoplay-policy=no-user-gesture-required',
  '--remote-debugging-port=' + port, '--user-data-dir=' + profile, 'about:blank'], { stdio: 'ignore' });
const sleep = ms => new Promise(r => setTimeout(r, ms));
// Connect to the browser endpoint so each interactive scenario can run in its
// own fresh tab (see freshPage below).
let wsUrl;
for (let i = 0; i < 100; i++) {
  try { const v = await (await fetch('http://127.0.0.1:' + port + '/json/version')).json(); if (v.webSocketDebuggerUrl) { wsUrl = v.webSocketDebuggerUrl; break; } } catch (e) {}
  await sleep(200);
}
if (!wsUrl) { console.error('web_smoke: cannot connect to headless Chrome'); chrome.kill(); process.exit(1); }
const ws = new WebSocket(wsUrl);
await new Promise(r => ws.onopen = r);
let id = 0; const pending = new Map(); let logs = [];
let sessionId = null, targetId = null;
ws.onmessage = ev => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); return; }
  if (m.sessionId !== sessionId) return; // ignore events from tabs that were closed
  if (m.method === 'Network.responseReceived' && m.params.response.status >= 400) logs.push({ kind: 'http' + m.params.response.status, text: m.params.response.url });
  if (m.method === 'Network.loadingFailed' && !m.params.canceled) logs.push({ kind: 'netfail', text: m.params.errorText });
  if (m.method === 'Runtime.consoleAPICalled') logs.push({ kind: m.params.type, text: m.params.args.map(a => a.value ?? a.description ?? '').join(' ') });
  else if (m.method === 'Runtime.exceptionThrown') { const d = m.params.exceptionDetails; logs.push({ kind: 'exception', text: (d.exception && (d.exception.description || d.exception.value)) || d.text }); }
  else if (m.method === 'Log.entryAdded') logs.push({ kind: 'log:' + m.params.entry.level, text: m.params.entry.text + ' ' + (m.params.entry.url || '') });
};
const rawSend = (method, params = {}, sid) => new Promise(r => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify(sid ? { id: i, method, params, sessionId: sid } : { id: i, method, params })); });
const send = (method, params = {}) => rawSend(method, params, sessionId);

async function attachTarget(tid) {
  const a = await rawSend('Target.attachToTarget', { targetId: tid, flatten: true });
  if (!a.result || !a.result.sessionId) throw new Error('attachToTarget failed: ' + JSON.stringify(a.error));
  targetId = tid; sessionId = a.result.sessionId; logs = [];
  await send('Runtime.enable'); await send('Page.enable'); await send('Log.enable'); await send('Network.enable');
}
// Close the current tab and open a new one, so device/touch emulation state left
// by an earlier scenario (e.g. portrait multi-touch) cannot affect the next one.
async function freshPage() {
  const old = targetId;
  const c = await rawSend('Target.createTarget', { url: 'about:blank' });
  if (!c.result || !c.result.targetId) throw new Error('createTarget failed: ' + JSON.stringify(c.error));
  await attachTarget(c.result.targetId);
  if (old) await rawSend('Target.closeTarget', { targetId: old });
}
{
  const t = await rawSend('Target.getTargets');
  const p = (t.result?.targetInfos || []).find(t => t.type === 'page');
  if (!p) { console.error('web_smoke: no page target in headless Chrome'); chrome.kill(); process.exit(1); }
  await attachTarget(p.targetId);
}
const evaluate = async expr => (await send('Runtime.evaluate', { expression: expr, returnByValue: true })).result?.result?.value;

const demoUrl = demo => base + page + (demo === 'launcher' || demo === 'app' ? '' : '?demo=' + encodeURIComponent(demo));
const startedAs = demo => logs.some(l => l.text.includes('session started: ' + demo));
async function waitStarted(demo, timeoutMs = 30000) {
  const end = Date.now() + timeoutMs;
  while (Date.now() < end) { if (startedAs(demo)) return true; await sleep(250); }
  return startedAs(demo);
}
// "session started" is logged before the JIT_WASM compile finishes, while the
// loading card still covers the canvas. Wait until the page reports 运行中 and
// the loading overlay is gone, then the caller adds a short settle window.
async function waitRunning(demo, timeoutMs = 60000) {
  if (!(await waitStarted(demo, timeoutMs))) return false;
  const end = Date.now() + timeoutMs;
  while (Date.now() < end) {
    const st = await pageState();
    const hidden = await evaluate("(()=>{const l=document.getElementById('loading');if(!l)return true;const cs=getComputedStyle(l);return cs.display==='none'||cs.visibility==='hidden'||parseFloat(cs.opacity)===0;})()");
    if (st.status.startsWith('运行中') && hidden && !st.err) return true;
    if (st.err) return false;
    await sleep(250);
  }
  return false;
}
async function pageState() {
  const status = await evaluate("(()=>{const s=document.getElementById('status');const e=document.getElementById('error-box');return JSON.stringify({status:s?s.textContent:'',err:e?e.textContent:''});})()");
  return status ? JSON.parse(status) : { status: '', err: '' };
}
function problemsSince(from) {
  const slice = logs.slice(from);
  return slice.filter(l => {
    if (/favicon\.ico/.test(l.text)) return false;
    if (/Failed to load resource/.test(l.text) && slice.some(x => /^http4/.test(x.kind) && /favicon/.test(x.text)) &&
        !slice.some(x => /^http[45]/.test(x.kind) && !/favicon/.test(x.text))) return false;
    return l.kind === 'exception' || l.kind === 'netfail' || /^http[45]/.test(l.kind) || l.kind === 'error' || l.kind === 'log:error' ||
      /abort|RuntimeError|undefined symbol|compile failed|update\(\) failed|GL_INVALID/i.test(l.text);
  });
}
async function screenshot() {
  const shot = await send('Page.captureScreenshot', { format: 'png' });
  return Buffer.from(shot.result.data, 'base64');
}
function saveShot(name, png) { if (outDir) fs.writeFileSync(outDir + '/web-smoke-' + name + '.png', png); }

let failures = 0;
let swept = 0;

// ---------------------------------------------------------------- startup sweep
async function sweepDemo(demo) {
  logs = [];
  await send('Page.navigate', { url: demoUrl(demo) });
  const started = await waitRunning(demo);
  // Short settle window instead of a fixed 3 s sleep; retry while the frame is
  // still nearly blank (slow SwiftShader start-up) for up to ~2 s.
  await sleep(600);
  let png = await screenshot();
  let colors = pngColors(png);
  for (let waited = 600; colors < minColors && waited < 2000; waited += 350) {
    await sleep(350);
    png = await screenshot();
    colors = pngColors(png);
  }
  saveShot(demo, png);
  const st = await pageState();
  const problems = problemsSince(0);
  // Default web mode is the FakeLua interpreter.
  const interp = /JIT_INTERP/.test(st.status) && !/JIT_WASM/.test(st.status);
  const ok = started && !st.err && problems.length === 0 && colors >= minColors && interp;
  if (!ok) failures++;
  swept++;
  console.log((ok ? 'PASS' : 'FAIL') + ' ' + demo + ': started=' + started + ' interp=' + interp + ' colors=' + colors + ' status=' + JSON.stringify(st.status) +
    (st.err ? ' error-box=' + JSON.stringify(st.err.slice(0, 300)) : '') +
    (problems.length ? '\n  ' + problems.map(p => p.kind + ': ' + p.text.slice(0, 300)).join('\n  ') : ''));
}

let demos = requestedDemos;
if (wantAll) {
  logs = [];
  await send('Page.navigate', { url: demoUrl('launcher') });
  await waitStarted('launcher');
  let catalog = [];
  for (let i = 0; i < 40 && catalog.length < 2; i++) {
    const raw = await evaluate("JSON.stringify(Array.from(document.querySelectorAll('#demo-select option')).map(o => o.value))");
    try { catalog = JSON.parse(raw || '[]'); } catch (e) { catalog = []; }
    if (catalog.length < 2) await sleep(250);
  }
  if (catalog.length < 2) {
    console.log('FAIL catalog: could not read demo list from #demo-select');
    failures++;
    demos = ['launcher'];
  } else {
    demos = ['launcher', ...catalog.filter(d => d && d !== 'launcher')];
  }
  console.log('catalog: ' + (demos.length - 1) + ' demos from #demo-select + launcher = ' + demos.length + ' pages');
}
for (const demo of demos) await sweepDemo(demo);

// ---------------------------------------------------------------- interaction suite
const MOBILE_UA = 'Mozilla/5.0 (Linux; Android 14; Pixel 6) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
const DESKTOP_UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

async function setViewport(kind) {
  if (kind === 'desktop') {
    await send('Emulation.clearDeviceMetricsOverride');
    await send('Emulation.setTouchEmulationEnabled', { enabled: false });
    await send('Emulation.setUserAgentOverride', { userAgent: DESKTOP_UA });
    await send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  } else {
    const portrait = kind === 'portrait';
    await send('Emulation.setDeviceMetricsOverride', { width: portrait ? 390 : 844, height: portrait ? 844 : 390, deviceScaleFactor: 2.625, mobile: true });
    await send('Emulation.setUserAgentOverride', { userAgent: MOBILE_UA });
    // Toggling touch emulation off and on clears touch points left over from the
    // previous orientation; otherwise later dispatchTouchEvent calls are dropped.
    await send('Emulation.setTouchEmulationEnabled', { enabled: false });
    await send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  }
  await sleep(200);
}

async function canvasRect() {
  return JSON.parse(await evaluate("JSON.stringify(document.getElementById('canvas').getBoundingClientRect())"));
}

// Expand viewport: logical size = framebuffer / min(fb/design_w, fb/design_h).
function expandLogical(rect, dw, dh) {
  const aspect = rect.width / rect.height;
  if (rect.width / dw <= rect.height / dh) return { lw: dw, lh: dw / aspect };
  return { lw: dh * aspect, lh: dh };
}
function mapper(rect, logical) {
  return (lx, ly) => ({ x: rect.left + lx / logical.lw * rect.width, y: rect.top + ly / logical.lh * rect.height });
}

async function openDemo(demo) {
  logs = [];
  // Force a fresh document even when only the query string would change.
  await send('Page.navigate', { url: 'about:blank' });
  await sleep(100);
  logs = [];
  await send('Page.navigate', { url: demoUrl(demo) });
  const started = await waitRunning(demo);
  await sleep(700);
  return started;
}

const touch = (type, pts) => send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(p => ({ x: p.x, y: p.y, id: p.id })) });
async function tapTouch(p, jitter) {
  await touch('touchStart', [{ ...p, id: 1 }]);
  await sleep(60);
  if (jitter) {
    await touch('touchMove', [{ x: p.x + jitter.x * 0.5, y: p.y + jitter.y * 0.5, id: 1 }]);
    await sleep(40);
    await touch('touchMove', [{ x: p.x + jitter.x, y: p.y + jitter.y, id: 1 }]);
    await sleep(40);
  }
  await touch('touchEnd', []);
}
async function swipeTouch(p, dx, dy, steps = 8) {
  await touch('touchStart', [{ ...p, id: 1 }]);
  for (let i = 1; i <= steps; i++) {
    await sleep(25);
    await touch('touchMove', [{ x: p.x + dx * i / steps, y: p.y + dy * i / steps, id: 1 }]);
  }
  await sleep(40);
  await touch('touchEnd', []);
}
async function mouseClick(p) {
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: p.x, y: p.y });
  await send('Input.dispatchMouseEvent', { type: 'mousePressed', x: p.x, y: p.y, button: 'left', clickCount: 1 });
  await sleep(60);
  await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: p.x, y: p.y, button: 'left', clickCount: 1 });
}
const KEYS = {
  KeyD: { key: 'd', code: 'KeyD', windowsVirtualKeyCode: 68 },
  Space: { key: ' ', code: 'Space', windowsVirtualKeyCode: 32 },
  ArrowRight: { key: 'ArrowRight', code: 'ArrowRight', windowsVirtualKeyCode: 39 },
};
async function keyDown(code) { await send('Input.dispatchKeyEvent', { type: 'keyDown', ...KEYS[code] }); }
async function keyUp(code) { await send('Input.dispatchKeyEvent', { type: 'keyUp', ...KEYS[code] }); }
async function keyTap(code, holdMs = 80) { await keyDown(code); await sleep(holdMs); await keyUp(code); }

let interactiveRun = 0, interactiveFailed = 0;
class Scenario {
  constructor(name) { this.name = name; this.fails = []; this.notes = []; this.logStart = logs.length; }
  check(cond, msg) { if (!cond) this.fails.push(msg); else this.notes.push(msg); }
  async finish() {
    await sleep(200);
    const st = await pageState();
    if (st.err) this.fails.push('error-box=' + JSON.stringify(st.err.slice(0, 200)));
    const problems = problemsSince(this.logStart);
    if (problems.length) this.fails.push(...problems.map(p => p.kind + ': ' + p.text.slice(0, 200)));
    interactiveRun++;
    const ok = this.fails.length === 0;
    if (!ok) { interactiveFailed++; failures++; }
    console.log((ok ? 'PASS' : 'FAIL') + ' interactive ' + this.name + ': ' + this.notes.join('; ') +
      (this.fails.length ? '\n  ' + this.fails.join('\n  ') : ''));
  }
}
const pct = r => (r * 100).toFixed(2) + '%';

// Launcher geometry (examples/hello/scripts/launcher.lua).
function launcherDesktopRow(rect, row) {
  const logical = expandLogical(rect, 540, 540);
  const toCss = mapper(rect, logical);
  return toCss(24 + 288 / 2, 112 - 3 + row * 24 + 12);
}
function launcherPortraitGeom(rect) {
  const logical = expandLogical(rect, 540, 540);
  const toCss = mapper(rect, logical);
  const vw = logical.lw;
  const chip_y = 62, cover_y = chip_y + 44, cover_h = Math.min(210, vw * 0.42);
  const name_y = cover_y + cover_h + 14, blurb_y = name_y + 40, btn_y = blurb_y + 52, btn_h = 52;
  const list_top = btn_y + btn_h + 18, row_h = 46;
  return {
    logical, toCss,
    row: i => toCss(vw / 2, list_top + i * row_h + (row_h - 4) / 2),
    launch: toCss(vw / 2, btn_y + btn_h / 2),
  };
}

// Duskward touch layout (examples/hello/scripts/duskward_demo.lua touch_pad_layout / hud_button_rects).
function duskwardLayout(rect) {
  const logical = expandLogical(rect, 960, 540);
  const toCss = mapper(rect, logical);
  const portrait = logical.lh > logical.lw * 1.05;
  const u = portrait ? 2.3 : 1.0;
  const base_r = (portrait ? 50 : 60) * u;
  const stick_cx = base_r + (portrait ? 30 : 40) * u;
  const stick_cy = logical.lh - base_r - (portrait ? 40 : 30) * u;
  const jump_r = (portrait ? 35 : 40) * u;
  const jump_cx = logical.lw - jump_r - (portrait ? 22 : 32) * u;
  const jump_cy = logical.lh - jump_r - (portrait ? 30 : 24) * u;
  const top_y = 10 * u, bh = 28 * u, bw_r = 66 * u;
  const rx = logical.lw - bw_r - 12 * u;
  const stick = toCss(stick_cx, stick_cy);
  const travelCss = base_r * 0.72 / logical.lw * rect.width;
  return {
    logical, portrait, stick, travelCss,
    jump: toCss(jump_cx, jump_cy),
    reset: toCss(rx + bw_r / 2, top_y + bh / 2),
    // Scene area above the touch pads and below the HUD.
    scene: portrait ? { x0: 0, y0: 0.42, x1: 1, y1: 0.78 } : { x0: 0.16, y0: 0.28, x1: 0.86, y1: 0.82 },
  };
}

async function scenarioLauncherDesktop() {
  const s = new Scenario('A launcher desktop click');
  await setViewport('desktop');
  const started = await openDemo('launcher');
  s.check(started, 'launcher started=' + started);
  const rect = await canvasRect();
  const p = launcherDesktopRow(rect, 0); // first row: breakout
  s.logStart = logs.length;
  await mouseClick(p);
  const launched = await waitRunning('breakout', 60000);
  await sleep(800);
  const st = await pageState();
  s.check(launched, 'click row 0 launched breakout=' + launched);
  s.check(/breakout/.test(st.status) || launched, 'status=' + JSON.stringify(st.status));
  saveShot('interactive-A-launcher-desktop', await screenshot());
  await s.finish();
}

async function scenarioLauncherMobile() {
  const s = new Scenario('B launcher mobile portrait swipe + jitter tap');
  await setViewport('portrait');
  const started = await openDemo('launcher');
  s.check(started, 'launcher started=' + started);
  const rect = await canvasRect();
  const g = launcherPortraitGeom(rect);
  const touchDev = await evaluate("('ontouchstart' in window) || navigator.maxTouchPoints > 0");
  s.check(!!touchDev, 'touch device=' + touchDev);
  saveShot('interactive-B-launcher-mobile', await screenshot());

  // Swipe up ~110 CSS px over the list: scrolls, must not launch anything.
  const from = g.row(2);
  s.logStart = logs.length;
  await swipeTouch(from, 0, -110);
  await sleep(1200);
  const launchedBySwipe = logs.some(l => /session started: /.test(l.text) && !/session started: launcher/.test(l.text));
  const stillLauncher = await evaluate("location.search.indexOf('demo=') < 0");
  s.check(!launchedBySwipe && stillLauncher, 'swipe kept launcher=' + (!launchedBySwipe && stillLauncher));

  // After scrolling, row positions changed; reload to get a known list.
  await openDemo('launcher');
  const rect2 = await canvasRect();
  const g2 = launcherPortraitGeom(rect2);
  // Portrait: tapping an unselected row selects it; the first row (breakout) is
  // selected on load, so tapping it launches. ~16 px finger jitter must not
  // turn the tap into a drag (regression guard for the catalog tap fix).
  s.logStart = logs.length;
  await tapTouch(g2.row(0), { x: 12, y: 10 });
  let launched = await waitRunning('breakout', 60000);
  if (!launched) {
    // Some layouts select on the first tap; then LAUNCH starts the selection.
    await tapTouch(g2.launch, { x: 12, y: 10 });
    launched = await waitRunning('breakout', 60000);
    s.notes.push('needed LAUNCH button');
  }
  await sleep(800);
  s.check(launched, 'jitter tap launched breakout=' + launched);
  saveShot('interactive-B-launcher-mobile-launched', await screenshot());
  await s.finish();
}

async function duskwardTouchScenario(kind) {
  const label = kind === 'portrait' ? 'C duskward mobile portrait joystick + multi-touch + RESET' : 'D duskward mobile landscape joystick';
  const s = new Scenario(label);
  await setViewport(kind);
  const started = await openDemo('duskward');
  s.check(started, 'duskward started=' + started);
  await sleep(1000);
  const rect = await canvasRect();
  const L = duskwardLayout(rect);
  const controls = JSON.parse(await evaluate("JSON.stringify((()=>{const box=q=>{const e=document.querySelector(q);if(!e)return null;const r=e.getBoundingClientRect();return {x:r.left+r.width/2,y:r.top+r.height/2,w:r.width,h:r.height};};return {visible:document.getElementById('touch-pad').classList.contains('visible'),stick:box('#touch-pad .tp-stick'),jump:box('#touch-pad .tp-action[data-key=space]'),reset:box('#touch-pad .tp-utility[data-key=r]')};})())"));
  s.check(controls.visible && controls.stick && controls.jump && controls.reset, 'shared Duskward touch controls visible');
  if (!controls.visible || !controls.stick || !controls.jump || !controls.reset) { await s.finish(); return; }
  L.stick = { x: controls.stick.x, y: controls.stick.y };
  L.jump = { x: controls.jump.x, y: controls.jump.y };
  L.reset = { x: controls.reset.x, y: controls.reset.y };
  L.travelCss = controls.stick.w * 0.35;
  const viewport = JSON.parse(await evaluate('JSON.stringify({w: innerWidth, h: innerHeight})'));
  L.scene = {
    x0: (rect.left + 0.08 * rect.width) / viewport.w,
    y0: (rect.top + 0.12 * rect.height) / viewport.h,
    x1: (rect.left + 0.92 * rect.width) / viewport.w,
    y1: (rect.top + 0.72 * rect.height) / viewport.h,
  };
  if (kind === 'portrait') {
    const pad = JSON.parse(await evaluate("JSON.stringify(document.getElementById('touch-pad').getBoundingClientRect())"));
    s.check(pad.top >= rect.bottom - 0.5, 'portrait touch deck does not overlap canvas');
  }
  s.notes.push('logical=' + Math.round(L.logical.lw) + 'x' + Math.round(L.logical.lh));
  const baseShot = await screenshot();
  const colors = pngColors(baseShot);
  s.check(colors >= minColors, 'colors=' + colors);
  saveShot('interactive-' + (kind === 'portrait' ? 'C' : 'D') + '-idle', baseShot);
  // Idle animation over a similar time span, to separate it from input response.
  await sleep(1500);
  const idleShot = await screenshot();
  const idleDiff = pngDiffRatio(baseShot, idleShot, L.scene);

  // Joystick: ~40% right, then full right.
  const stick = L.stick;
  // Headless touch dispatch occasionally drops the first gesture after an
  // orientation change. Count canvas touch events and retry the drag if none arrived.
  await send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  await touch('touchCancel', []);
  await evaluate("(()=>{window.__tc=0;const c=document.querySelector('#touch-pad .tp-stick');if(!c.__hook){c.__hook=1;for(const t of ['touchstart','touchmove','touchend','touchcancel'])c.addEventListener(t,()=>{window.__tc=(window.__tc||0)+1;},true);}return 1;})()");
  let walkShot, runShot, touchEvents = 0;
  for (let attempt = 1; attempt <= 3; attempt++) {
    await evaluate('window.__tc = 0');
    await touch('touchStart', [{ ...stick, id: 1 }]);
    await sleep(80);
    await touch('touchMove', [{ x: stick.x + L.travelCss * 0.4, y: stick.y, id: 1 }]);
    await sleep(700);
    walkShot = await screenshot();
    await touch('touchMove', [{ x: stick.x + L.travelCss * 1.3, y: stick.y, id: 1 }]);
    await sleep(800);
    runShot = await screenshot();
    touchEvents = await evaluate('window.__tc || 0');
    if (touchEvents > 0) { if (attempt > 1) s.notes.push('joystick touch delivered on attempt ' + attempt); break; }
    await touch('touchEnd', []);
    await sleep(400);
    s.notes.push('joystick touch dropped (attempt ' + attempt + ')');
  }
  s.check(touchEvents > 0, 'touch control events=' + touchEvents);
  const walkDiff = pngDiffRatio(idleShot, walkShot, L.scene);
  const runDiff = pngDiffRatio(idleShot, runShot, L.scene);
  const vp = JSON.parse(await evaluate('JSON.stringify({w: innerWidth, h: innerHeight})'));
  const pad = L.travelCss * 2.2;
  const knob = {
    x0: Math.max(0, (stick.x - pad) / vp.w), y0: Math.max(0, (stick.y - pad) / vp.h),
    x1: Math.min(1, (stick.x + pad) / vp.w), y1: Math.min(1, (stick.y + pad) / vp.h),
  };
  const knobDiff = pngDiffRatio(idleShot, runShot, knob);
  const threshold = Math.max(0.004, idleDiff * 2.5 + 0.002);
  s.check(knobDiff > 0.02, 'joystick knob diff=' + pct(knobDiff));
  s.check(runDiff > threshold, 'joystick scene diff run=' + pct(runDiff) + ' walk=' + pct(walkDiff) + ' idle=' + pct(idleDiff));
  saveShot('interactive-' + (kind === 'portrait' ? 'C' : 'D') + '-stick-run', runShot);

  if (kind === 'portrait') {
    // Multi-touch: finger 1 keeps the stick pushed right, finger 2 presses JUMP.
    const held = { x: stick.x + L.travelCss * 1.3, y: stick.y, id: 1 };
    const beforeJump = await screenshot();
    await touch('touchStart', [held, { ...L.jump, id: 2 }]);
    await sleep(250);
    const jumpShot = await screenshot();
    await touch('touchEnd', [held]);
    await sleep(900);
    const afterJump = await screenshot();
    const jumpDiff = Math.max(pngDiffRatio(beforeJump, jumpShot, L.scene), pngDiffRatio(beforeJump, afterJump, L.scene));
    s.check(jumpDiff > threshold, 'multi-touch jump scene diff=' + pct(jumpDiff));
    saveShot('interactive-C-multitouch-jump', jumpShot);
    await touch('touchEnd', []);
    await sleep(700);
    const moved = await screenshot();
    saveShot('interactive-C-moved', moved);

    // RESET in the top-right HUD.
    await tapTouch(L.reset);
    await sleep(1200);
    const resetShot = await screenshot();
    const resetDiff = pngDiffRatio(moved, resetShot, L.scene);
    const backDiff = pngDiffRatio(baseShot, resetShot, L.scene);
    s.check(resetDiff > threshold, 'reset scene diff vs moved=' + pct(resetDiff) + ' vs start=' + pct(backDiff));
    saveShot('interactive-C-reset', resetShot);
  } else {
    await touch('touchEnd', []);
  }
  await s.finish();
}

async function scenarioDesktopDuskward() {
  const s = new Scenario('E1 duskward desktop keyboard');
  await setViewport('desktop');
  const started = await openDemo('duskward');
  s.check(started, 'duskward started=' + started);
  await sleep(800);
  const rect = await canvasRect();
  await mouseClick({ x: rect.left + rect.width / 2, y: rect.top + rect.height * 0.4 });
  await sleep(300);
  const scene = { x0: 0, y0: 0.1, x1: 1, y1: 0.95 };
  const a = await screenshot();
  await sleep(1000);
  const b = await screenshot();
  const idleDiff = pngDiffRatio(a, b, scene);
  await keyDown('KeyD');
  await sleep(800);
  await keyUp('KeyD');
  await keyTap('Space');
  await sleep(300);
  const c = await screenshot();
  const diff = pngDiffRatio(b, c, scene);
  s.check(diff > Math.max(0.01, idleDiff * 2), 'scene diff=' + pct(diff) + ' idle=' + pct(idleDiff));
  saveShot('interactive-E1-duskward-desktop', c);
  await s.finish();
}

async function scenarioDesktopSlingshot() {
  const s = new Scenario('E2 slingshot desktop drag');
  await setViewport('desktop');
  const started = await openDemo('slingshot');
  s.check(started, 'slingshot started=' + started);
  await sleep(2500); // let the intro camera pan settle
  const rect = await canvasRect();
  const logical = expandLogical(rect, 540, 540);
  const toCss = mapper(rect, logical);
  // Slingshot at world (196, 382); desktop camera starts near the origin.
  // Camera rests at cx ~= 600 (landscape), ground at 88% of the view height.
  const camLeft = 600 - logical.lw / 2;
  const camTop = (472 - (0.88 - 0.5) * logical.lh) - logical.lh / 2;
  const sling = toCss(196 - camLeft, 382 - camTop);
  s.notes.push('sling css=' + Math.round(sling.x) + ',' + Math.round(sling.y));
  const scene = { x0: 0, y0: 0.1, x1: 1, y1: 0.95 };
  const a = await screenshot();
  await sleep(800);
  const b = await screenshot();
  const idleDiff = pngDiffRatio(a, b, scene);
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: sling.x, y: sling.y });
  await send('Input.dispatchMouseEvent', { type: 'mousePressed', x: sling.x, y: sling.y, button: 'left', clickCount: 1 });
  for (let i = 1; i <= 6; i++) {
    await sleep(40);
    await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: sling.x - 14 * i, y: sling.y + 6 * i, button: 'left', buttons: 1 });
  }
  await sleep(200);
  const pulled = await screenshot();
  await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: sling.x - 84, y: sling.y + 36, button: 'left', clickCount: 1 });
  await sleep(1200);
  const c = await screenshot();
  const pullDiff = pngDiffRatio(b, pulled, scene);
  const diff = Math.max(pullDiff, pngDiffRatio(b, c, scene));
  s.check(diff > Math.max(0.005, idleDiff * 2), 'scene diff=' + pct(diff) + ' pull=' + pct(pullDiff) + ' idle=' + pct(idleDiff));
  saveShot('interactive-E2-slingshot-pulled', pulled);
  saveShot('interactive-E2-slingshot-fired', c);
  await s.finish();
}

async function scenarioDesktopBreakout() {
  const s = new Scenario('E3 breakout desktop mouse/keyboard');
  await setViewport('desktop');
  const started = await openDemo('breakout');
  s.check(started, 'breakout started=' + started);
  await sleep(800);
  const rect = await canvasRect();
  const scene = { x0: 0, y0: 0.1, x1: 1, y1: 0.98 };
  const a = await screenshot();
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: rect.left + rect.width * 0.3, y: rect.top + rect.height * 0.8 });
  await sleep(200);
  await mouseClick({ x: rect.left + rect.width * 0.3, y: rect.top + rect.height * 0.8 });
  await keyTap('Space');
  await keyDown('ArrowRight');
  await sleep(700);
  await keyUp('ArrowRight');
  await sleep(500);
  const b = await screenshot();
  const diff = pngDiffRatio(a, b, scene);
  s.check(diff > 0.005, 'scene diff=' + pct(diff));
  saveShot('interactive-E3-breakout', b);
  await s.finish();
}

// JIT_WASM check: ?jit=wasm must still compile with clang.wasm and run.
async function jitWasmCheck(demo) {
  logs = [];
  const url = base + page + '?demo=' + encodeURIComponent(demo) + '&jit=wasm';
  await send('Page.navigate', { url });
  const started = await waitRunning(demo, 180000);
  await sleep(600);
  const png = await screenshot();
  const colors = pngColors(png);
  saveShot('jit-wasm-' + demo, png);
  const st = await pageState();
  const problems = problemsSince(0);
  const wasm = /JIT_WASM/.test(st.status);
  const ok = started && wasm && !st.err && problems.length === 0 && colors >= minColors;
  if (!ok) failures++;
  swept++;
  console.log((ok ? 'PASS' : 'FAIL') + ' jit=wasm ' + demo + ': started=' + started + ' wasm=' + wasm + ' colors=' + colors + ' status=' + JSON.stringify(st.status) +
    (problems.length ? '\n  ' + problems.map(p => p.kind + ': ' + p.text.slice(0, 300)).join('\n  ') : ''));
}
await jitWasmCheck('breakout');
// The homepage selector reflects the default interpreter mode.
{
  logs = [];
  await send('Page.navigate', { url: demoUrl('launcher') });
  await waitRunning('launcher');
  const sel = await evaluate("(()=>{const s=document.getElementById('jit-select');return s?s.value:'missing';})()");
  const ok = sel === 'interp' || sel === 'missing';
  if (!ok) failures++;
  console.log((ok ? 'PASS' : 'FAIL') + ' homepage mode selector: ' + sel);
  saveShot('homepage-selector', await screenshot());
}

if (interactive) {
  // Each scenario gets a fresh tab (fresh renderer emulation state).
  await freshPage();
  await scenarioLauncherDesktop();
  await freshPage();
  await scenarioLauncherMobile();
  await freshPage();
  await duskwardTouchScenario('portrait');
  await freshPage();
  await duskwardTouchScenario('landscape');
  await freshPage();
  await scenarioDesktopDuskward();
  await freshPage();
  await scenarioDesktopSlingshot();
  await freshPage();
  await scenarioDesktopBreakout();
}

ws.close();
const exited = new Promise(r => chrome.once('exit', r));
chrome.kill();
await Promise.race([exited, sleep(3000)]);
try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); } catch (e) {}
const secs = ((Date.now() - t0) / 1000).toFixed(1);
const summary = 'sweep ' + (swept - 0) + ' pages' + (interactive ? ', interactive ' + (interactiveRun - interactiveFailed) + '/' + interactiveRun + ' scenarios' : '');
console.log(failures ? 'web_smoke: FAIL (' + failures + ' failed; ' + summary + '; ' + secs + 's)' : 'web_smoke: PASS (' + summary + '; ' + secs + 's)');
process.exit(failures ? 1 : 0);
