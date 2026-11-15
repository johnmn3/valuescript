// veil_test.cjs — CLJSJ Phase 5 in headless Chromium: veil/src/veil/app.vs, compiled as written in the CLJS dialect with its
// page boot (veil/src/veil/app/page.vs), running in the vs.dom page host (vs/term/hosts/browser/dom.html) over a scratch
// project served by serve.py --project.
//
//   NODE_PATH=<a node_modules with playwright> [VALUESCRIPT_PATH=<builder>] [CHROMIUM=<chrome>] [SHOT=<png>] \
//     node vs/test-browser/cljs/veil_test.cjs
//
// It compiles the page fresh (vs/bin/vs compile with VS_CLJS_ROOTS=<repo>/src; PROGRAM=<file> runs a given build
// instead), then checks the page: the app's own DOM (titlebar, file tree, the file's lines in the editor), typing in
// the editor (beforeinput -> the app's action/insert-text -> its state's :doc, re-rendered, the dirty marker), and
// Ctrl+S (the app's action/save -> POST /api/save -> the file on disk). Summary: VEIL-BROWSER-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn, spawnSync } = require('node:child_process');
const crypto = require('node:crypto'), fs = require('node:fs'), os = require('node:os'), path = require('node:path');

const VS = path.resolve(__dirname, '..', '..');
const REPO = path.resolve(VS, '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'veil-browser-'));
const proj = path.join(tmp, 'demo');
fs.mkdirSync(path.join(proj, 'src'), { recursive: true });
const file = path.join(proj, 'hello.vs');
fs.writeFileSync(file, '(ns hello)\n\n(defn greet [name]\n  (str "Hello, " name))\n');
fs.writeFileSync(path.join(proj, 'src', 'notes.md'), '# notes\n');
const prog = process.env.PROGRAM || path.join(tmp, 'veil_page.wasm');
if (!process.env.PROGRAM) {
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(VS, 'veil', 'src', 'veil', 'app', 'page.vs'), '-o', prog],
                      { encoding: 'utf8', maxBuffer: 1 << 28, env: { ...process.env, VS_CLJS_ROOTS: path.join(VS, 'veil', 'src') } });
  if (c.status !== 0) { console.error((c.stdout + c.stderr).slice(-4000)); console.log('VEIL-BROWSER-TEST: the page did not compile'); process.exit(1); }
}
console.log('program', prog, 'sha256', crypto.createHash('sha256').update(fs.readFileSync(prog)).digest('hex'));

const port = 20000 + Math.floor(Math.random() * 20000);
const server = spawn('python3', [path.join(VS, 'term', 'hosts', 'browser', 'serve.py'), prog, String(port),
                                 '--project', file, '--css', path.join(VS, 'veil', 'src', 'veil', 'app', 'veil.css')],
                     { stdio: ['ignore', 'pipe', 'inherit'] });
const sel = (page, s) => page.evaluate((q) => { const e = document.querySelector(q); return e ? e.textContent : null; }, s);
async function waitFor(what, fn, ms = 20000) {
  const end = Date.now() + ms; let last;
  while (Date.now() < end) { last = await fn(); if (last) return last; await new Promise((r) => setTimeout(r, 50)); }
  throw new Error('timeout: ' + what + ' (last ' + JSON.stringify(last) + ')');
}

(async () => {
  await new Promise((ok) => server.stdout.once('data', ok));
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const page = await b.newPage({ viewport: { width: 1280, height: 800 } });
  const errs = [], logs = [];
  page.on('pageerror', (e) => errs.push(String(e)));
  page.on('console', (m) => logs.push(m.text()));
  await page.goto(`http://127.0.0.1:${port}/dom.html`);
  const results = [];
  const check = async (name, fn) => { try { await fn(); results.push('PASS ' + name); } catch (e) { results.push('FAIL ' + name + ': ' + e.message); } };
  await check('app loaded', () => waitFor('VEIL-READY', async () => logs.some((l) => l.includes('VEIL-READY')), 90000));
  await check('titlebar names the file', () => waitFor('filename', async () => (await sel(page, '[data-testid=filename]')) === 'hello.vs'));
  await check('file tree', () => waitFor('tree entries', async () => {
    const t = await sel(page, '.veil-app'); return t && t.includes('hello.vs') && t.includes('src'); }));
  await check('editor shows the file', () => waitFor('content', async () => {
    const t = await sel(page, '[data-testid=content]'); return t && t.includes('(defn greet [name]'); }));
  await check('typing edits the document', async () => {
    await page.click('[data-testid=content]');
    await page.keyboard.type('(def x 1)');
    await page.keyboard.press('Enter');
    await waitFor('typed text', async () => { const t = await sel(page, '[data-testid=content]'); return t && t.startsWith('(def x 1)'); });
    await waitFor('the line break', async () => (await sel(page, '[data-testid=line-1]')) === '(def x 1)'
      && ((await sel(page, '[data-testid=line-2]')) || '').startsWith('(ns hello)'));
    await waitFor('dirty marker', async () => (await sel(page, '[data-testid=dirty-indicator]')) !== null); });
  if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT });
  await check('save writes the file', async () => {
    await page.keyboard.press('Control+s');
    await waitFor('file on disk', async () => fs.readFileSync(file, 'utf8').startsWith('(def x 1)\n(ns hello)'));
    await waitFor('dirty marker cleared', async () => (await sel(page, '[data-testid=dirty-indicator]')) === null); });
  if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT.replace(/\.png$/, '-saved.png') });
  console.log(results.join('\n'));
  console.log('page errors:', errs.length ? errs.join(' | ') : 'none');
  console.log('console (last 40 of ' + logs.length + '):', logs.slice(-40).join(' | '));
  console.log('file now:', JSON.stringify(fs.readFileSync(file, 'utf8')));
  const pass = results.filter((r) => r.startsWith('PASS')).length;
  console.log(`VEIL-BROWSER-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); server.kill(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length && errs.length === 0 ? 0 : 1);
})().catch((e) => { console.error(e); server.kill(); process.exit(1); });
