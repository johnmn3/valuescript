// prevent_test.cjs — L18 C6 (HOST-06) in headless Chromium: the guest's (.preventDefault e) and (.stopPropagation e) take
// effect with no declaration ahead of time. prevent_page.cljs (vs.dom only, no cljs-ajax / reitit) is compiled by the
// committed builder and run by the vs.dom page host (dom.html + jspi.js): the program runs on the page's own thread,
// suspended by JSPI in its fd 0 read, and resumes inside the click's dispatch.
//
//   NODE_PATH=<a node_modules with playwright> [CHROMIUM=<chrome>] node vs/test-browser/cljs/prevent_test.cjs
//
// Checks: JSPI host in use · prevent-undeclared (the click on <a href=/elsewhere> runs the listener once and the page stays
// on its path) · stop-undeclared (a click the inner listener stopped never reaches the outer one) · worker-mode contrast
// (?worker=1: the old host cannot prevent in time — the page navigates; printed, not checked). Summary:
// PREVENT-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn, spawnSync } = require('node:child_process');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');

const VS = path.resolve(__dirname, '..', '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs-prevent-'));
const prog = process.env.PROGRAM || path.join(tmp, 'prevent_page.wasm');
if (!process.env.PROGRAM) {
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(__dirname, 'prevent_page.cljs'), '-o', prog],
                      { encoding: 'utf8', maxBuffer: 1 << 28 });
  if (c.status !== 0) { console.error((c.stdout + c.stderr).slice(-4000)); console.log('PREVENT-TEST: the page did not compile'); process.exit(1); }
}
const port = 20000 + Math.floor(Math.random() * 20000);
const server = spawn('python3', [path.join(VS, 'term', 'hosts', 'browser', 'serve.py'), prog, String(port)], { stdio: ['ignore', 'pipe', 'inherit'] });
const text = (page, id) => page.evaluate((i) => { const e = document.getElementById(i); return e ? e.textContent : null; }, id);
async function waitText(page, id, want, ms = 15000) {
  const end = Date.now() + ms; let got;
  while (Date.now() < end) { got = await text(page, id); if (got === want) return got; await page.waitForTimeout(50); }
  throw new Error(`#${id}: wanted ${JSON.stringify(want)}, got ${JSON.stringify(got)}`);
}
async function open(b, query) {
  const page = await b.newPage(), logs = [], errs = [];
  page.on('pageerror', (e) => errs.push(String(e)));
  page.on('console', (m) => logs.push(m.text()));
  await page.goto(`http://127.0.0.1:${port}/dom.html${query}`);
  const end = Date.now() + 60000;
  while (!logs.some((l) => l.includes('READY'))) { if (Date.now() > end) throw new Error('no READY: ' + logs.join(' | ')); await page.waitForTimeout(50); }
  await waitText(page, 'away-count', '0');
  page.logs = logs; page.errs = errs; return page;
}

(async () => {
  await new Promise((ok) => server.stdout.once('data', ok));
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const results = [];
  const check = async (name, fn) => { try { await fn(); results.push('PASS ' + name); } catch (e) { results.push('FAIL ' + name + ': ' + e.message); } };
  let page;
  await check('the page host runs the program on its own thread (JSPI)', async () => {
    page = await open(b, '');
    const j = await page.evaluate(() => [window.vsJspiSupported, typeof WebAssembly.Suspending, typeof WebAssembly.promising]);
    if (j.join() !== 'true,function,function') throw new Error('JSPI: ' + j);
  });
  await check('prevent-undeclared: (.preventDefault e) with no declaration stops the navigation; the listener ran once', async () => {
    const before = await page.evaluate(() => location.pathname);
    await page.click('#away'); await waitText(page, 'away-count', '1');
    await page.waitForTimeout(400);                          // a navigation, if one were coming, has started by now
    const after = await page.evaluate(() => location.pathname);
    if (after !== before) throw new Error(`the click navigated: ${before} -> ${after}`);
    await page.click('#away'); await waitText(page, 'away-count', '2');
    if ((await page.evaluate(() => location.pathname)) !== before) throw new Error('the second click navigated');
  });
  await check('stop-undeclared: a click the inner listener stopped never reaches the outer one', async () => {
    await page.click('#inner'); await page.waitForTimeout(400);
    const n = await text(page, 'stop-count');
    if (n !== '0') throw new Error('the outer listener ran ' + n + ' time(s)');
    await page.click('#outer', { position: { x: 3, y: 3 }, force: true }).catch(() => {});
  });
  if (page) await page.close();
  // contrast, observed not checked: the Worker host (?worker=1) sees the event after dispatch returns
  try {
    const w = await open(b, '?worker=1');
    await w.click('#away'); await w.waitForTimeout(800);
    console.log('worker-mode contrast (observed, not checked): after a click on <a href=/elsewhere> the page is at ' + (await w.evaluate(() => location.pathname)));
    await w.close();
  } catch (e) { console.log('worker-mode contrast: ' + e.message); }
  console.log(results.join('\n'));
  const pass = results.filter((r) => r.startsWith('PASS')).length;
  console.log(`PREVENT-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); server.kill(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length ? 0 : 1);
})().catch((e) => { console.error(e); server.kill(); process.exit(1); });
