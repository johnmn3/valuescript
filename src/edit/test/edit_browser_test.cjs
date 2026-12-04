// edit_browser_test.cjs — `vs edit --browser` end to end in headless Chromium: the verb compiles the editor (cached),
// serves it with the browser host (vs/term/hosts/browser/serve.py --file), and the page runs the same .wasm the
// terminal hosts run, on xterm.js. Keys are typed into the page; every claim about saving is checked on the FILE ON
// DISK while the session runs (B1: the worker's one-file preopen, saved by PUT /file). Checks on xterm.js's own
// screen buffer, as vs/term/test/browser_test.cjs does.
//
//   NODE_PATH=<a node_modules with playwright> [CHROMIUM=<chrome>] [XTERM_DIR=<@xterm/xterm package>] \
//     [SHOT=<file.png>] [DUMP=<file.txt>] node vs/veil/test/edit_browser_test.cjs
//
// SHOT saves a screenshot and DUMP the screen's text after the edits, for the record. Summary:
// EDIT-BROWSER-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn } = require('node:child_process');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path'), http = require('node:http');

const VS = path.resolve(__dirname, '..', '..', '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs-edit-browser-'));
const file = path.join(tmp, 'demo.clj');
const SAMPLE = '(ns demo)\n(defn greet [n]\n  (str "hi " n))\n';
fs.writeFileSync(file, SAMPLE);
const disk = () => fs.readFileSync(file, 'utf8');

const server = spawn(path.join(VS, 'bin', 'vs'), ['edit', '--browser', '--no-open', file],
  { stdio: ['ignore', 'pipe', 'inherit'], detached: true,   // its own process group: vs -> bash -> python serve.py, stopped together
    env: { ...process.env, XDG_CACHE_HOME: process.env.XDG_CACHE_HOME || path.join(tmp, 'cache') } });
const stop = () => { try { process.kill(-server.pid, 'SIGTERM'); } catch (_) {} };
const screen = (page) => page.evaluate(() => { const b = term.buffer.active, out = [];
  for (let i = 0; i < b.length; i++) out.push(b.getLine(i).translateToString(true)); return out.join('\n').replace(/\n+$/, ''); });
async function waitFor(page, pred, what, ms = 15000) { const end = Date.now() + ms;
  while (Date.now() < end) { const t = await screen(page); if (pred(t)) return t; await page.waitForTimeout(50); }
  throw new Error('timeout waiting for ' + what + '\n' + await screen(page)); }
async function onDisk(page, want, ms = 10000) { const end = Date.now() + ms;
  while (Date.now() < end) { if (disk() === want) return; await page.waitForTimeout(50); }
  throw new Error('the file holds ' + JSON.stringify(disk()) + ', not ' + JSON.stringify(want)); }
function request(port, method, host) { return new Promise((ok, no) => {
  const r = http.request({ host: '127.0.0.1', port, path: '/file', method, headers: { Host: host } }, (res) => { res.resume(); res.on('end', () => ok(res)); });
  r.on('error', no); r.end(method === 'PUT' ? 'pwned' : undefined); }); }

(async () => {
  const url = await new Promise((ok, no) => { let buf = '';
    server.stdout.on('data', (d) => { buf += d; const m = buf.match(/http:\/\/127\.0\.0\.1:\d+\//); if (m) ok(m[0]); });
    server.on('exit', (c) => no(new Error('vs edit --browser exited ' + c))); });
  const port = Number(new URL(url).port);
  const cache = path.join(process.env.XDG_CACHE_HOME || path.join(tmp, 'cache'), 'vs-edit');
  for (const n of fs.readdirSync(cache).filter((n) => n.endsWith('.wasm')))
    console.log('editor', n, 'sha256', require('node:crypto').createHash('sha256').update(fs.readFileSync(path.join(cache, n))).digest('hex'));
  console.log('served', url, 'file', file);
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const page = await b.newPage();
  const errs = []; page.on('pageerror', (e) => errs.push(String(e)));
  if (process.env.XTERM_DIR) await page.route('https://cdn.jsdelivr.net/npm/@xterm/xterm@5.5.0/**', (route) => {
    const f = path.join(process.env.XTERM_DIR, new URL(route.request().url()).pathname.split('@5.5.0/')[1]);
    route.fulfill({ path: f, headers: { 'access-control-allow-origin': '*', 'cross-origin-resource-policy': 'cross-origin',
      'content-type': f.endsWith('.css') ? 'text/css' : 'application/javascript' } });
  });
  await page.goto(url);
  console.log('crossOriginIsolated', await page.evaluate(() => crossOriginIsolated));
  const results = [];
  const check = async (name, fn) => { try { await fn(); results.push('PASS ' + name); } catch (e) { results.push('FAIL ' + name + ': ' + e.message); } };
  const row = (t, r) => (t.split('\n')[r] || '').trimEnd();   // the renderer pads every row with spaces
  await check('the file opens, numbered, with the status line', async () => {
    const t = await waitFor(page, (t) => row(t, 23).includes('Ln 1, Col 1'), 'the status line');
    if (row(t, 0) !== '  1 (ns demo)' || !row(t, 23).includes('demo.clj')) throw new Error('screen:\n' + t); });
  await check('typing saves each edit to the disk while the session runs', async () => {
    await page.keyboard.type('XY'); await onDisk(page, 'XY' + SAMPLE);
    await page.keyboard.press('ArrowDown'); await page.keyboard.press('End'); await page.keyboard.type('!');
    await onDisk(page, 'XY(ns demo)\n(defn greet [n]!\n  (str "hi " n))\n');
    await page.keyboard.press('Enter'); await page.keyboard.type('z'); await page.keyboard.press('Backspace'); await page.keyboard.type('w');
    await onDisk(page, 'XY(ns demo)\n(defn greet [n]!\nw\n  (str "hi " n))\n');
    await waitFor(page, (t) => row(t, 2) === '  3 w' && row(t, 23).includes('Ln 3, Col 2') && row(t, 23).includes('saved'), 'line 3 is w'); });
  if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT });
  if (process.env.DUMP) fs.writeFileSync(process.env.DUMP, (await screen(page)) + '\n');
  await check('C-z undoes on the disk too', async () => {
    await page.keyboard.press('Control+z'); await onDisk(page, 'XY(ns demo)\n(defn greet [n]!\n\n  (str "hi " n))\n'); });
  await check('/file refuses another Host (403) and serves its own (200, X-Veil-File)', async () => {
    const bad = await request(port, 'PUT', 'evil.example:' + port), good = await request(port, 'GET', '127.0.0.1:' + port);
    if (bad.statusCode !== 403 || good.statusCode !== 200 || good.headers['x-veil-file'] !== 'demo.clj' || disk().includes('pwned'))
      throw new Error(`PUT foreign ${bad.statusCode}, GET own ${good.statusCode} ${good.headers['x-veil-file']}`); });
  await check('C-q quits: [exit 0], the file as saved', async () => {
    await page.keyboard.press('Control+q');
    await waitFor(page, (t) => t.includes('[exit 0]'), '[exit 0]');
    if (disk() !== 'XY(ns demo)\n(defn greet [n]!\n\n  (str "hi " n))\n') throw new Error(JSON.stringify(disk())); });
  console.log(results.join('\n'));
  console.log('page errors:', errs.length ? errs.join(' | ') : 'none');
  const pass = results.filter((r) => r.startsWith('PASS')).length;
  console.log(`EDIT-BROWSER-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); stop(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length && errs.length === 0 ? 0 : 1);
})().catch((e) => { console.error(e); stop(); process.exit(1); });
