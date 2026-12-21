#!/usr/bin/env node
// Lightweight browser smoke test for the fake2d web build (headless Chrome via CDP).
//
//   node tools/web_smoke.mjs [--base http://127.0.0.1:8123] [--page /index.html]
//        [--demos launcher,mario,vn,text] [--out DIR] [--chrome google-chrome] [--min-colors 32]
//
// Loads each demo, fails on exceptions, runtime errors, HTTP 4xx/5xx other than
// favicon.ico, a missing "session started" log, a page error box, or a canvas
// screenshot with fewer than --min-colors distinct colours. No npm dependencies
// (Node >= 22 has a global WebSocket).
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import zlib from 'node:zlib';

const argv = process.argv.slice(2);
const opt = (name, def) => { const i = argv.indexOf('--' + name); return i >= 0 && i + 1 < argv.length ? argv[i + 1] : def; };
const base = opt('base', 'http://127.0.0.1:8123').replace(/\/$/, '');
const page = opt('page', '/fake2d_hello.html');
const demos = opt('demos', 'launcher,mario,vn,text,skeleton').split(',').map(s => s.trim()).filter(Boolean);
const outDir = opt('out', '');
const chromeBin = opt('chrome', process.env.CHROME || 'google-chrome');
const minColors = parseInt(opt('min-colors', '32'), 10);
if (outDir) fs.mkdirSync(outDir, { recursive: true });

// Minimal PNG decoder (8-bit RGB/RGBA, no interlace) to count distinct colours.
function pngColors(buf) {
  let pos = 8, w = 0, h = 0, depth = 0, ctype = 0; const idat = [];
  while (pos < buf.length) {
    const len = buf.readUInt32BE(pos); const type = buf.toString('ascii', pos + 4, pos + 8);
    const data = buf.subarray(pos + 8, pos + 8 + len);
    if (type === 'IHDR') { w = data.readUInt32BE(0); h = data.readUInt32BE(4); depth = data[8]; ctype = data[9]; }
    else if (type === 'IDAT') idat.push(data);
    else if (type === 'IEND') break;
    pos += 12 + len;
  }
  if (depth !== 8 || (ctype !== 2 && ctype !== 6)) return -1;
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
  const set = new Set();
  for (let i = 0; i < img.length; i += bpp) set.add((img[i] << 16) | (img[i + 1] << 8) | img[i + 2]);
  return set.size;
}

const port = 9400 + Math.floor(Math.random() * 500);
const profile = fs.mkdtempSync('/tmp/fake2d-web-smoke-');
const chrome = spawn(chromeBin, ['--headless=new', '--no-sandbox', '--use-gl=angle', '--use-angle=swiftshader',
  '--enable-unsafe-swiftshader', '--window-size=1280,900', '--autoplay-policy=no-user-gesture-required',
  '--remote-debugging-port=' + port, '--user-data-dir=' + profile, 'about:blank'], { stdio: 'ignore' });
const sleep = ms => new Promise(r => setTimeout(r, ms));
let wsUrl;
for (let i = 0; i < 100; i++) {
  try { const l = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); const p = l.find(t => t.type === 'page'); if (p) { wsUrl = p.webSocketDebuggerUrl; break; } } catch (e) {}
  await sleep(200);
}
if (!wsUrl) { console.error('web_smoke: cannot connect to headless Chrome'); chrome.kill(); process.exit(1); }
const ws = new WebSocket(wsUrl);
await new Promise(r => ws.onopen = r);
let id = 0; const pending = new Map(); let logs = [];
ws.onmessage = ev => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); return; }
  if (m.method === 'Network.responseReceived' && m.params.response.status >= 400) logs.push({ kind: 'http' + m.params.response.status, text: m.params.response.url });
  if (m.method === 'Network.loadingFailed' && !m.params.canceled) logs.push({ kind: 'netfail', text: m.params.errorText });
  if (m.method === 'Runtime.consoleAPICalled') logs.push({ kind: m.params.type, text: m.params.args.map(a => a.value ?? a.description ?? '').join(' ') });
  else if (m.method === 'Runtime.exceptionThrown') { const d = m.params.exceptionDetails; logs.push({ kind: 'exception', text: (d.exception && (d.exception.description || d.exception.value)) || d.text }); }
  else if (m.method === 'Log.entryAdded') logs.push({ kind: 'log:' + m.params.entry.level, text: m.params.entry.text + ' ' + (m.params.entry.url || '') });
};
const send = (method, params = {}) => new Promise(r => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
await send('Runtime.enable'); await send('Page.enable'); await send('Log.enable'); await send('Network.enable');
const evaluate = async expr => (await send('Runtime.evaluate', { expression: expr, returnByValue: true })).result?.result?.value;

let failures = 0;
for (const demo of demos) {
  logs = [];
  const url = base + page + (demo === 'launcher' || demo === 'app' ? '' : '?demo=' + encodeURIComponent(demo));
  await send('Page.navigate', { url });
  let started = false;
  for (let t = 0; t < 60 && !started; t++) { await sleep(500); started = logs.some(l => l.text.includes('session started: ' + demo)); }
  await sleep(3000);
  const shot = await send('Page.captureScreenshot', { format: 'png' });
  const png = Buffer.from(shot.result.data, 'base64');
  if (outDir) fs.writeFileSync(`${outDir}/web-smoke-${demo}.png`, png);
  const colors = pngColors(png);
  const status = await evaluate("(()=>{const s=document.getElementById('status');const e=document.getElementById('error-box');return JSON.stringify({status:s?s.textContent:'',err:e?e.textContent:''});})()");
  const st = status ? JSON.parse(status) : { status: '', err: '' };
  const problems = logs.filter(l => {
    if (/favicon\.ico/.test(l.text)) return false;
    if (/Failed to load resource/.test(l.text) && logs.some(x => /^http4/.test(x.kind) && /favicon/.test(x.text)) &&
        !logs.some(x => /^http[45]/.test(x.kind) && !/favicon/.test(x.text))) return false;
    return l.kind === 'exception' || l.kind === 'netfail' || /^http[45]/.test(l.kind) || l.kind === 'error' || l.kind === 'log:error' ||
      /abort|RuntimeError|undefined symbol|compile failed|update\(\) failed|GL_INVALID/i.test(l.text);
  });
  const ok = started && !st.err && problems.length === 0 && colors >= minColors;
  if (!ok) failures++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${demo}: started=${started} colors=${colors} status=${JSON.stringify(st.status)}` +
    (st.err ? ` error-box=${JSON.stringify(st.err.slice(0, 300))}` : '') +
    (problems.length ? '\n  ' + problems.map(p => p.kind + ': ' + p.text.slice(0, 300)).join('\n  ') : ''));
}
ws.close();
const exited = new Promise(r => chrome.once('exit', r));
chrome.kill();
await Promise.race([exited, sleep(3000)]);
try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); } catch (e) {}
console.log(failures ? `web_smoke: FAIL (${failures}/${demos.length})` : `web_smoke: PASS (${demos.length} pages)`);
process.exit(failures ? 1 : 0);
