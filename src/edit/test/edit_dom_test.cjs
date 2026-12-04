// edit_dom_test.cjs — `vs edit --dom` end to end in headless Chromium: the verb compiles Veil's page (src/edit/src/veil/app.vs as
// written, booted by src/edit/src/veil/app/page.vs over the CLJS shims; once, into the cache), serves it with the browser host
// (vs/term/hosts/browser/serve.py --project), and the page renders the app into its own DOM (the vs.dom host, dom.html,
// at /). Every claim about the document is checked on the page's DOM, which the program renders from its state — the
// slab document; every claim about opening and saving, on the FILES ON DISK.
//
//   NODE_PATH=<a node_modules with playwright> [CHROMIUM=<chrome>] [RECEIPTS=<dir>] node vs/veil/test/edit_dom_test.cjs
//
// The page runs out of memory after a few dozen keystrokes (a compiled program has no collector, and the page renders
// the whole app on every change of its state: vs/term/SCOPE-DECISIONS.md, decision 9), so every session below stays
// inside that budget, and the last one measures the wall itself — an observation, printed and written, not a check.
// XDG_CACHE_HOME is the run's own unless given, so the page compiles fresh and the first launch's time to its URL is
// that compile. RECEIPTS writes the evidence to <dir>: screenshots, the editor's DOM at each step, each file before and
// after (and their diff), the requests serve.py does not serve, the console, the wall, the timings. Summary:
// EDIT-DOM-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn, spawnSync, execSync } = require('node:child_process');
const crypto = require('node:crypto'), fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const http = require('node:http');

const VS = path.resolve(__dirname, '..', '..', '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs-edit-dom-'));
const proj = path.join(tmp, 'demo');
fs.mkdirSync(path.join(proj, 'src'), { recursive: true });
const HELLO = '(ns hello)\n\n(defn greet [name]\n  (str "Hello, " name))\n';
const files = { 'hello.vs': path.join(proj, 'hello.vs'), 'src/notes.md': path.join(proj, 'src', 'notes.md'),
                'dos.txt': path.join(proj, 'dos.txt'), 'fresh.vs': path.join(proj, 'fresh.vs') };
fs.writeFileSync(files['hello.vs'], HELLO);
fs.writeFileSync(files['src/notes.md'], '# notes\n');
fs.writeFileSync(files['dos.txt'], 'one\r\ntwo\r\n');
const disk = (k) => (fs.existsSync(files[k]) ? fs.readFileSync(files[k], 'utf8') : null);
const before = Object.fromEntries(Object.keys(files).map((k) => [k, disk(k)]));
const cache = process.env.XDG_CACHE_HOME || path.join(tmp, 'cache');
const receipts = process.env.RECEIPTS ? path.resolve(process.env.RECEIPTS) : null;
if (receipts) fs.mkdirSync(receipts, { recursive: true });
const note = (name, text) => { if (receipts) fs.writeFileSync(path.join(receipts, name), text); };
const timings = [], servers = [];
const compiled = () => { const d = path.join(cache, 'vs-edit');
  return fs.existsSync(d) ? fs.readdirSync(d).filter((n) => /^veil-page-[0-9a-f]{16}\.wasm$/.test(n)) : []; };

// `vs edit --dom --no-open <file>` in a process group of its own (vs -> bash -> python3 serve.py, stopped together)
function edit(file) {
  const p = spawn(path.join(VS, 'bin', 'vs'), ['edit', '--dom', '--no-open', file],
                  { stdio: ['ignore', 'pipe', 'pipe'], detached: true, env: { ...process.env, XDG_CACHE_HOME: cache } });
  servers.push(p);
  const t0 = Date.now();
  p.err = ''; p.stderr.on('data', (d) => { p.err += d; process.stderr.write(d); });
  p.url = new Promise((ok, no) => { let buf = '';
    p.stdout.on('data', (d) => { buf += d; const m = buf.match(/http:\/\/127\.0\.0\.1:\d+\//);
      if (m && !p.line) { p.line = buf.trim(); p.ms = Date.now() - t0; ok(m[0]); } });
    p.on('exit', (c) => no(new Error('vs edit --dom exited ' + c))); });
  p.url.catch(() => {});
  p.stop = () => { try { process.kill(-p.pid, 'SIGTERM'); } catch (_) {} };
  return p;
}
const stopAll = () => servers.forEach((p) => p.stop());
const sel = (page, s) => page.evaluate((q) => { const e = document.querySelector(q); return e ? e.textContent : null; }, s);
const line = (page, n) => sel(page, `[data-testid=line-${n}]`);
// a click at the start of line n: the caret goes where the text is clicked, as in any editor
const clickLine = (page, n) => page.click(`[data-testid=line-${n}]`, { position: { x: 1, y: 5 } });
async function waitFor(what, fn, ms = 20000) {
  const end = Date.now() + ms; let last;
  while (Date.now() < end) { last = await fn(); if (last) return last; await new Promise((r) => setTimeout(r, 25)); }
  throw new Error('timeout: ' + what + ' (last ' + JSON.stringify(last) + ')');
}
// the editor as the page shows it: the titlebar's file, the dirty marker, the cursor, the tabs, every rendered line
const dom = (page) => page.evaluate(() => {
  const q = (s) => { const e = document.querySelector(s); return e ? e.textContent : null; };
  const lines = [...document.querySelectorAll('[data-testid]')].filter((e) => /^line-\d+$/.test(e.dataset.testid))
    .map((e) => e.dataset.testid + ' ' + JSON.stringify(e.textContent));
  return ['filename ' + JSON.stringify(q('[data-testid=filename]')), 'dirty ' + (q('[data-testid=dirty-indicator]') !== null),
          'cursor ' + JSON.stringify(q('[data-testid=cursor-info]')), 'tabs ' + JSON.stringify(q('[data-testid=tabbar]')),
          ...lines].join('\n') + '\n';
});
// a POST /api/save that the page could not have sent: another type, another Origin, another Host, a path outside
function post(port, headers, body) { return new Promise((ok, no) => {
  const r = http.request({ host: '127.0.0.1', port, path: '/api/save', method: 'POST',
                           headers: { Host: '127.0.0.1:' + port, ...headers } },
    (res) => { let b = ''; res.on('data', (d) => { b += d; }); res.on('end', () => ok({ status: res.statusCode, body: b })); });
  r.on('error', no); r.end(JSON.stringify(body)); }); }
// the renderers' resident memory (the worker's shared wasm memory lives in the page's renderer process), where `ps` can
// say: a CDP evaluate inside the worker cannot run while the guest blocks in Atomics.wait
const rss = () => { try { return execSync("ps -eo rss=,args= | grep -e '--type=renderer' | grep -v grep || true").toString()
  .split('\n').filter(Boolean).reduce((n, l) => n + Number(l.trim().split(/\s+/)[0]) / 1024, 0); } catch (_) { return NaN; } };

(async () => {
  const results = [], errs = [], logs = [], unserved = [];
  const check = async (name, fn) => { try { await fn(); results.push('PASS ' + name); } catch (e) { results.push('FAIL ' + name + ': ' + e.message); } };
  const snap = async (pg, name) => { try {         // a receipt: the editor's DOM and a screenshot
    note(name + '.dom.txt', await dom(pg)); if (receipts) await pg.screenshot({ path: path.join(receipts, name + '.png') });
  } catch (e) { note(name + '.dom.txt', 'no receipt: ' + e.message + '\n'); } };
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const open = async (server, shot) => {
    const url = await Promise.race([server.url, new Promise((_, no) =>   // the cold compile included: 10 minutes
      setTimeout(() => no(new Error('vs edit --dom printed no URL in 600 s')), 600000).unref())]);
    const page = await b.newPage({ viewport: { width: 1280, height: 800 } }), own = [];
    page.on('pageerror', (e) => errs.push(String(e)));
    page.on('console', (m) => { own.push(m.text()); logs.push(shot + ': ' + m.text()); });
    page.on('response', (r) => { if (r.status() >= 400) unserved.push(r.status() + ' ' + r.request().method() + ' ' + new URL(r.url()).pathname); });
    page.own = own;
    const t0 = Date.now(); await page.goto(url);
    await waitFor('VEIL-READY', async () => own.some((l) => l.startsWith('VEIL-READY')), 90000);
    timings.push(`${shot}: the URL ${server.ms} ms after the launch; VEIL-READY ${Date.now() - t0} ms after the page was opened`);
    return page;
  };
  const SAVED1 = '(def x 1)\n' + HELLO;
  const SAVED2 = '(def x 1)\n(ns hello)\n\n;\n(defn greet [name]\n  (str "Hello, " name))\n';

  // ── session 1: vs edit --dom demo/hello.vs — open, type, save, the outline, the refusals ─────────────────────────────
  const s1 = edit(files['hello.vs']);
  let page;
  await check('the verb serves Veil at / (cross-origin isolated) and names the memory wall; the file named on the command line open', async () => {
    page = await open(s1, 'session 1 (cold: the page compiles)');
    if (!/^vs-term browser host: http:\/\/127\.0\.0\.1:\d+\/ .*project .*hello\.vs\)$/.test(s1.line)) throw new Error('line: ' + s1.line);
    if (!/vs edit --dom: .*runs out of memory.*decision 9/.test(s1.err)) throw new Error('stderr: ' + s1.err);
    const at = await page.evaluate(() => [location.pathname, crossOriginIsolated, !!document.querySelector('.veil-app')]);
    if (at.join() !== '/,true,true') throw new Error('page: ' + at);
    await waitFor('the titlebar', async () => (await sel(page, '[data-testid=filename]')) === 'hello.vs');
    await waitFor('the file in the editor', async () => (await line(page, 1)) === '(ns hello)' && (await line(page, 3)) === '(defn greet [name]');
  });
  const pages = compiled();
  const sha = pages.length === 1 ? crypto.createHash('sha256').update(fs.readFileSync(path.join(cache, 'vs-edit', pages[0]))).digest('hex') : '?';
  console.log('page', pages.join(' '), 'sha256', sha);
  await check('the project tree lists the file\'s directory', () => waitFor('the tree', async () =>
    (await page.evaluate(() => ['file-hello.vs', 'file-dos.txt', 'dir-src'].every((t) => document.querySelector(`[data-testid="${t}"]`))))));
  await snap(page, '01-opened');

  await check('typing and Enter edit the document; the cursor follows; nothing is saved yet', async () => {
    await clickLine(page, 1);
    const t0 = Date.now();
    await page.keyboard.type('(def x 1)');
    await waitFor('typed text', async () => (await line(page, 1)) === '(def x 1)(ns hello)');
    timings.push(`typing: 9 characters on the page in ${Date.now() - t0} ms (key -> event -> the program's state -> the page's DOM)`);
    await page.keyboard.press('Enter');
    await waitFor('the lines', async () => (await line(page, 1)) === '(def x 1)' && (await line(page, 2)) === '(ns hello)');
    await waitFor('the cursor on line 2', async () => (await sel(page, '[data-testid=cursor-info]')) === 'Ln 2, Col 1');
    await waitFor('the dirty marker', async () => (await sel(page, '[data-testid=dirty-indicator]')) !== null);
    if (disk('hello.vs') !== HELLO) throw new Error('saved before Ctrl+S: ' + JSON.stringify(disk('hello.vs')));
  });
  await snap(page, '02-typed');

  await check('Ctrl+S writes the document to the file; the dirty marker clears', async () => {
    await page.keyboard.press('Control+s');
    await waitFor('the file on disk', async () => disk('hello.vs') === SAVED1, 10000);
    await waitFor('the dirty marker cleared', async () => (await sel(page, '[data-testid=dirty-indicator]')) === null);
  });
  await snap(page, '03-saved');

  await check('a click on an outline entry moves the cursor to its line; an edit there is saved', async () => {
    await page.click('[data-testid=outline-item-greet]');
    await waitFor('the cursor on line 4', async () => (await sel(page, '[data-testid=cursor-info]')) === 'Ln 4, Col 1');
    await clickLine(page, 4);
    await page.keyboard.type(';');
    await page.keyboard.press('Enter');
    await waitFor('the comment', async () => (await line(page, 4)) === ';' && (await line(page, 5)) === '(defn greet [name]');
    await page.keyboard.press('Control+s');
    await waitFor('the file on disk', async () => disk('hello.vs') === SAVED2, 10000);
  });

  await check('serve.py writes nothing the page could not have sent (415 type, 403 Origin, 403 Host, outside the project)', async () => {
    const port = Number(new URL(await s1.url).port), body = { path: 'hello.vs', text: 'pwned' };
    const r = [await post(port, { 'Content-Type': 'text/plain' }, body),
               await post(port, { 'Content-Type': 'application/json', Origin: 'http://evil.example' }, body),
               await post(port, { 'Content-Type': 'application/json', Host: 'evil.example:' + port }, body),
               await post(port, { 'Content-Type': 'application/json' }, { path: '../outside.txt', text: 'pwned' })];
    const got = r.map((x) => x.status + (x.status === 200 ? ' ' + x.body : '')).join(' | ');
    if (got !== '415 | 403 | 403 | 200 {"ok": false, "error": "outside the project"}' || /pwned/.test(disk('hello.vs'))
        || fs.existsSync(path.join(tmp, 'outside.txt'))) throw new Error(got);
    timings.push('refusals: ' + got);
  });
  if (page) await page.close();
  s1.stop();

  // ── session 2: vs edit --dom demo/hello.vs again (a fresh program) — the tree, tabs, Backspace and Delete, CR LF ────
  const s2 = edit(files['hello.vs']);
  let p2;
  await check('a file opened from the project tree (POST /api/open) is edited and saved; the first file stays as saved', async () => {
    p2 = await open(s2, 'session 2 (warm: the cached page)');
    await waitFor('hello.vs', async () => (await line(p2, 4)) === ';');
    await p2.click('[data-testid="dir-src"]');
    await p2.click('[data-testid="file-src/notes.md"]');
    await waitFor('notes.md open', async () => (await sel(p2, '[data-testid=filename]')) === 'src/notes.md' && (await line(p2, 1)) === '# notes');
    await clickLine(p2, 1);
    await p2.keyboard.type('TODO');
    await p2.keyboard.press('Enter');
    await waitFor('typed', async () => (await line(p2, 1)) === 'TODO' && (await line(p2, 2)) === '# notes');
    await p2.keyboard.press('Control+s');
    await waitFor('notes.md on disk', async () => disk('src/notes.md') === 'TODO\n# notes\n', 10000);
    await waitFor('the dirty marker cleared', async () => (await sel(p2, '[data-testid=dirty-indicator]')) === null);
    if (disk('hello.vs') !== SAVED2) throw new Error('hello.vs: ' + JSON.stringify(disk('hello.vs')));
  });
  await snap(p2, '04-notes');

  await check('a click on the first tab shows hello.vs again, as saved', async () => {
    await p2.click('[data-testid=tab-0]');
    await waitFor('hello.vs', async () => (await sel(p2, '[data-testid=filename]')) === 'hello.vs'
      && (await line(p2, 4)) === ';' && (await sel(p2, '[data-testid=dirty-indicator]')) === null);
  });

  await check('Backspace and Delete edit; a file with CR LF line ends is shown by line and saved with CR LF', async () => {
    await p2.click('[data-testid="file-dos.txt"]');
    await waitFor('dos.txt open', async () => (await sel(p2, '[data-testid=filename]')) === 'dos.txt'
      && (await line(p2, 1)) === 'one' && (await line(p2, 2)) === 'two');
    await clickLine(p2, 1);
    await p2.keyboard.type('zeroq');
    await p2.keyboard.press('Backspace');
    await p2.keyboard.press('Enter');
    await p2.keyboard.press('Delete');
    await waitFor('edited', async () => (await line(p2, 1)) === 'zero' && (await line(p2, 2)) === 'ne' && (await line(p2, 3)) === 'two');
    await p2.keyboard.press('Control+s');
    await waitFor('dos.txt on disk', async () => disk('dos.txt') === 'zero\r\nne\r\ntwo\r\n', 10000);
    await waitFor('the dirty marker cleared', async () => (await sel(p2, '[data-testid=dirty-indicator]')) === null);
  });
  await snap(p2, '05-dos');
  if (p2) await p2.close();
  s2.stop();

  // ── session 3: vs edit --dom demo/fresh.vs, a file that does not exist yet ────────────────────────────────────────────
  const s3 = edit(files['fresh.vs']);
  await check('a new file: the page opens it empty and its first save creates it; the page is not compiled again', async () => {
    const p3 = await open(s3, 'session 3 (warm)');
    await waitFor('fresh.vs', async () => (await sel(p3, '[data-testid=filename]')) === 'fresh.vs');
    if (disk('fresh.vs') !== null) throw new Error('created before a save');
    await clickLine(p3, 1);
    await p3.keyboard.type('(ns fresh)');
    await waitFor('typed', async () => (await line(p3, 1)) === '(ns fresh)');
    await p3.keyboard.press('Control+s');
    await waitFor('fresh.vs on disk', async () => disk('fresh.vs') === '(ns fresh)', 10000);
    await waitFor('the dirty marker cleared', async () => (await sel(p3, '[data-testid=dirty-indicator]')) === null);
    const n = compiled().length;
    if (n !== 1) throw new Error(n + ' compiled pages in the cache');
    await snap(p3, '06-fresh');
    await p3.close();
  });
  s3.stop();

  // ── session 4: the walls, observed (not checked) — vs edit --dom demo/hello.vs, a fresh program ───────────────────────
  // (1) navigation: arrows, End and a click move the browser's caret, and page.vs reads it back as the program's cursor
  // (selectionchange) — the two printed side by side, and where the typed "!" lands. (2) memory: one key at a time
  // until the program stops (or 80 keys): the keys it took, the renderers' resident memory after each, how it ended, and
  // what the file on disk kept.
  const s4 = edit(files['hello.vs']);
  const probe = [], wall = [];
  try {
    const p4 = await open(s4, 'session 4 (the walls)');
    wall.push(`opened: renderers ${rss().toFixed(0)} MB`);
    await p4.click('[data-testid=content]');
    const at = async (what) => probe.push(what.padEnd(26) + ' the program: ' + await sel(p4, '[data-testid=cursor-info]')
      + ' · the browser caret: ' + await p4.evaluate(() => { const s = getSelection();
        return s && s.anchorNode ? JSON.stringify((s.anchorNode.textContent || '').slice(0, 12)) + ' @' + s.anchorOffset : 'none'; }));
    await at('opened');
    await p4.keyboard.press('ArrowDown'); await p4.keyboard.press('End'); await p4.waitForTimeout(500);
    await at('ArrowDown, End');
    await p4.click('[data-testid=line-5]'); await p4.waitForTimeout(500);
    await at('a click on line 5');
    await p4.keyboard.type('!');
    await waitFor('the typed !', async () => ((await sel(p4, '[data-testid=content]')) || '').includes('!'));
    probe.push('typed "!" -> line 1 ' + JSON.stringify(await line(p4, 1)) + ' · line 5 ' + JSON.stringify(await line(p4, 5)));
    const saved = disk('hello.vs'), dead = () => p4.own.some((l) => l.includes('[exit') || l.includes('out of memory'));
    let prev = rss(), k = 0;
    wall.push(`after the probe: renderers ${prev.toFixed(0)} MB`);
    for (k = 1; k <= 80 && !dead(); k++) {
      const was = await sel(p4, '[data-testid=content]');
      await p4.keyboard.type('a');
      try { await waitFor('key ' + k, async () => dead() || (await sel(p4, '[data-testid=content]')) !== was, 10000); } catch (_) { break; }
      if (dead()) break;
      const now = rss(); wall.push(`key ${k}: renderers ${now.toFixed(0)} MB (+${(now - prev).toFixed(0)})`); prev = now;
    }
    const end = p4.own.filter((l) => /out of memory|trap|exit/.test(l)).map((l) => l.trim()).join(' · ');
    wall.push(dead() ? `stopped at key ${k}: ${end}` : `no stop within ${k - 1} keys`);
    wall.push(`the file on disk: ${disk('hello.vs') === saved ? 'as last saved — the unsaved keys are gone' : JSON.stringify(disk('hello.vs'))}`);
    await p4.close();
  } catch (e) { probe.push('stopped: ' + e.message); }
  s4.stop();

  // ── session 5: the memory wall on a real source file — vs edit --dom on a copy of src/edit/src/veil/app/page.vs ───────────────
  const real = path.join(tmp, 'real', 'page.vs');   // a project of its own: the demo's files and diff stay the demo's
  fs.mkdirSync(path.dirname(real), { recursive: true });
  fs.copyFileSync(path.resolve(VS, 'src', 'edit', 'src', 'veil', 'app', 'page.vs'), real);
  const s5 = edit(real);
  try {
    const p5 = await open(s5, 'session 5 (a real file)');
    const lines = fs.readFileSync(real, 'utf8').split('\n').length - 1, ready = rss();
    await p5.click('[data-testid=content]');
    const was = await sel(p5, '[data-testid=content]');
    await p5.keyboard.type('a');
    const dead = () => p5.own.some((l) => l.includes('[exit') || l.includes('out of memory'));
    await waitFor('the first key', async () => dead() || (await sel(p5, '[data-testid=content]')) !== was, 20000).catch(() => {});
    wall.push(`a real file (src/edit/src/veil/app/page.vs, ${lines} lines, ${fs.statSync(real).size} bytes): renderers ${ready.toFixed(0)} MB once`
      + ` open; the first keystroke: ${dead() ? 'out of memory — ' + p5.own.filter((l) => /out of memory|exit/.test(l)).map((l) => l.trim()).join(' · ') : 'edited'}`);
    await p5.close();
  } catch (e) { wall.push('session 5 stopped: ' + e.message); }
  s5.stop();
  // ── session 6: the long session (L18 C5, HOST-05) — 1,000 keystrokes on a copy of the 118-line src/edit/src/veil/app/page.vs ───
  // The contract (VSv1 ran Veil in the page's JS engine, whose collector freed render garbage): the page stays up. A
  // check, not an observation: no trap in 1,000 keystrokes, and the renderers' resident memory after keystroke 1,000
  // is at most twice its value after keystroke 10. It needs L04's RE-14 (memory no atom holds is reclaimed while a
  // program runs); without it the page traps at keystroke 1 on this file (decision 9).
  const real6 = path.join(tmp, 'real6', 'page.vs');
  fs.mkdirSync(path.dirname(real6), { recursive: true });
  fs.copyFileSync(path.resolve(VS, 'src', 'edit', 'src', 'veil', 'app', 'page.vs'), real6);
  const s6 = edit(real6);
  await check('long-session: 1,000 keystrokes on the 118-line file, no trap; renderer memory after #1000 at most twice its value after #10', async () => {
    const p6 = await open(s6, 'session 6 (the long session)');
    await p6.click('[data-testid=content]');
    const dead = () => p6.own.some((l) => l.includes('[exit') || l.includes('out of memory'));
    let r10 = NaN, k;
    for (k = 1; k <= 1000; k++) {
      const was = await sel(p6, '[data-testid=content]');
      await p6.keyboard.type('a');
      await waitFor('keystroke ' + k, async () => dead() || (await sel(p6, '[data-testid=content]')) !== was, 20000);
      if (dead()) throw new Error('the page trapped at keystroke ' + k + ': ' + p6.own.filter((l) => /out of memory|exit/.test(l)).map((l) => l.trim()).join(' · '));
      if (k === 10) r10 = rss();
    }
    const r1000 = rss();
    timings.push(`long session: renderers ${r10.toFixed(0)} MB after keystroke 10, ${r1000.toFixed(0)} MB after keystroke 1000`);
    if (!(r1000 <= 2 * r10)) throw new Error(`renderers ${r10.toFixed(0)} MB after keystroke 10, ${r1000.toFixed(0)} MB after keystroke 1000`);
    await p6.close();
  });
  s6.stop();
  note('observation-navigation.txt', probe.join('\n') + '\n');
  note('wall.txt', wall.join('\n') + '\n');
  console.log('navigation (observed, not checked):\n  ' + probe.join('\n  '));
  console.log('the memory wall (observed, not checked):\n  ' + wall.slice(0, 3).join('\n  ') + '\n  …\n  ' + wall.slice(-3).join('\n  '));

  // ── the receipts ───────────────────────────────────────────────────────────────────────────────────────────────────
  const after = Object.fromEntries(Object.keys(files).map((k) => [k, disk(k)]));
  const fileRows = Object.keys(files).map((k) => `${k}\n  before ${JSON.stringify(before[k])}\n  after  ${JSON.stringify(after[k])}`);
  const before2 = path.join(tmp, 'before'); fs.mkdirSync(before2, { recursive: true });
  for (const k of Object.keys(files)) if (before[k] !== null) { fs.mkdirSync(path.dirname(path.join(before2, k)), { recursive: true }); fs.writeFileSync(path.join(before2, k), before[k]); }
  const diff = spawnSync('diff', ['-ruN', 'before', 'demo'], { cwd: tmp, encoding: 'utf8' }).stdout;
  note('files.txt', fileRows.join('\n') + '\n');
  note('files.diff', diff);
  note('unserved.txt', [...new Set(unserved)].sort().join('\n') + '\n');
  note('console.txt', logs.join('\n') + '\n');
  note('timings.txt', [`page ${pages.join(' ')} sha256 ${sha}`, ...timings].join('\n') + '\n');
  console.log(results.join('\n'));
  console.log('timings:\n  ' + timings.join('\n  '));
  console.log('requests serve.py does not serve:', [...new Set(unserved)].sort().join(' | ') || 'none');
  console.log('page errors:', errs.length ? errs.join(' | ') : 'none');
  console.log('files:\n' + fileRows.join('\n'));
  const pass = results.filter((r) => r.startsWith('PASS')).length;
  console.log(`EDIT-DOM-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); stopAll(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length && errs.length === 0 ? 0 : 1);
})().catch((e) => { console.error(e); stopAll(); process.exit(1); });
