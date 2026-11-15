// browser_test.cjs — CLJSJ Phase 3 in headless Chromium: ClojureScript compiled to wasm and run by the vs.dom page
// host (vs/term/hosts/browser/dom.html + dom.js), the program's document the page's own.
//
//   NODE_PATH=<a node_modules with playwright> [VALUESCRIPT_PATH=<builder>] [CHROMIUM=<chrome>] [SHOT=<png>] \
//     node vs/test-browser/cljs/browser_test.cjs
//
// It compiles bridge_page.cljs fresh (vs/bin/vs compile; PROGRAM=<file> runs a given build instead), serves it with the
// host's serve.py and opens dom.html. The checks read the page: the DOM the program rendered, listeners firing on the
// page's own clicks and typing, reitit's history (pushState from the program, popstate from the browser's back
// button), and a cljs-ajax GET of dom.html from serve.py. Summary: CLJS-BROWSER-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn, spawnSync } = require('node:child_process');
const crypto = require('node:crypto'), fs = require('node:fs'), os = require('node:os'), path = require('node:path');

const VS = path.resolve(__dirname, '..', '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cljs-browser-'));
const prog = process.env.PROGRAM || path.join(tmp, 'bridge_page.wasm');
if (!process.env.PROGRAM) {
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(__dirname, 'bridge_page.cljs'), '-o', prog],
                      { encoding: 'utf8', maxBuffer: 1 << 28 });
  if (c.status !== 0) { console.error((c.stdout + c.stderr).slice(-4000)); console.log('CLJS-BROWSER-TEST: the page did not compile'); process.exit(1); }
}
console.log('program', prog, 'sha256', crypto.createHash('sha256').update(fs.readFileSync(prog)).digest('hex'));

const port = 20000 + Math.floor(Math.random() * 20000);
const server = spawn('python3', [path.join(VS, 'term', 'hosts', 'browser', 'serve.py'), prog, String(port)],
                     { stdio: ['ignore', 'pipe', 'inherit'] });
const text = (page, id) => page.evaluate((i) => { const e = document.getElementById(i); return e ? e.textContent : null; }, id);
async function waitText(page, id, want, ms = 15000) {
  const end = Date.now() + ms; let got;
  while (Date.now() < end) { got = await text(page, id); if (got === want) return got; await page.waitForTimeout(50); }
  throw new Error(`#${id}: wanted ${JSON.stringify(want)}, got ${JSON.stringify(got)}`);
}

(async () => {
  await new Promise((ok) => server.stdout.once('data', ok));
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const page = await b.newPage();
  const errs = [], logs = [];
  page.on('pageerror', (e) => errs.push(String(e)));
  page.on('console', (m) => logs.push(m.text()));
  await page.goto(`http://127.0.0.1:${port}/dom.html`);
  console.log('crossOriginIsolated', await page.evaluate(() => crossOriginIsolated));
  const results = [];
  const check = async (name, fn) => { try { await fn(); results.push('PASS ' + name); } catch (e) { results.push('FAIL ' + name + ': ' + e.message); } };
  await check('ready', async () => { const end = Date.now() + 60000;
    while (!logs.some((l) => l.includes('READY'))) { if (Date.now() > end) throw new Error('no READY: ' + logs.join(' | ')); await page.waitForTimeout(50); } });
  await check('hiccup rendered', async () => {
    // the program prints READY at once; its first render's ops reach the page in the next frame of ops, so wait for them
    const want = ['<button id="inc">+</button>', '<span id="count">0</span>', '<input id="in">', '<pre id="ajax">', '<span id="away-count">0</span>'];
    const end = Date.now() + 15000; let html = '';
    while (Date.now() < end) {
      html = await page.evaluate(() => document.getElementById('app').innerHTML);
      if (want.every((s) => html.includes(s))) return;
      await page.waitForTimeout(50);
    }
    throw new Error('missing ' + want.filter((s) => !html.includes(s)).join(', ') + ' in ' + html); });
  await check('click listener', async () => { await page.click('#inc'); await waitText(page, 'count', '1');
    await page.click('#inc'); await waitText(page, 'count', '2'); });
  await check('input listener', async () => { await page.fill('#in', 'hello'); await waitText(page, 'echo', 'hello'); });
  // L18 C6 (HOST-06): the guest's (.preventDefault e) takes effect with no declaration ahead of time. The program runs on the
  // page's own thread, suspended by JSPI in its fd 0 read (jspi.js): it resumes inside the click's dispatch, so the `pd`
  // op it writes reaches the live event before the browser navigates. The listener ran once and the page did not move.
  await check('prevent-undeclared', async () => {
    const before = await page.evaluate(() => location.pathname);
    await page.click('#away'); await waitText(page, 'away-count', '1');
    await page.waitForTimeout(300);                       // a navigation, if one were coming, has started by now
    const after = await page.evaluate(() => location.pathname);
    if (after !== before || after === '/elsewhere') throw new Error(`the click navigated: ${before} -> ${after}`);
  });
  await check('history start', () => waitText(page, 'route', 'page {}'));
  await check('pushState', async () => { await page.click('#push'); await waitText(page, 'route', 'user {:id "5"}');
    const p = await page.evaluate(() => location.pathname); if (p !== '/users/5') throw new Error('location ' + p); });
  await check('popstate (back)', async () => { await page.goBack(); await waitText(page, 'route', 'page {}');
    const p = await page.evaluate(() => location.pathname); if (p !== '/dom.html') throw new Error('location ' + p); });
  await check('cljs-ajax GET', () => waitText(page, 'ajax', 'true true'));
  if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT, fullPage: true });
  console.log(results.join('\n'));
  console.log('page errors:', errs.length ? errs.join(' | ') : 'none');
  console.log('console:', logs.slice(0, 20).join(' | '));
  const pass = results.filter((r) => r.startsWith('PASS')).length;
  console.log(`CLJS-BROWSER-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); server.kill(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length && errs.length === 0 ? 0 : 1);
})().catch((e) => { console.error(e); server.kill(); process.exit(1); });
