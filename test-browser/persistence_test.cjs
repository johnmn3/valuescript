// persistence_test.cjs — L14 C16 (G4) in headless Chromium: the page persists the program's pages in OPFS, with IndexedDB
// where OPFS is absent. persistence_page.vs is compiled by the committed builder (PROGRAM= overrides) and run by the
// vs.dom page host (dom.html: the vs.host opfs / idb families). A page writes a 10,000-entry map's pages; the page
// reloads and reads the map back equal; the same with ?no-opfs=1 (the host announces idb only) in a fresh context. The
// bound checks (L14 unit 7) read the page's own receipts: adopted pages resident and regions claimed (vs.tier/kstat-tier,
// the plan's rt-kstat-tier) — a browser's wasm memory never shrinks, so claimed regions, not RSS, is what bounds.
// First, the op family alone (storage_ops_page.vs: one text written through vs.host opfs / idb, read back after a
// reload) — the page host's half of C16, independent of the tier (OPS_PROGRAM= overrides its build).
//
//   NODE_PATH=/opt/node-tools/node_modules [CHROMIUM=<chrome>] node vs/test-browser/persistence_test.cjs
//
// Summary: PERSISTENCE-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn, spawnSync } = require('node:child_process');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');

const VS = path.resolve(__dirname, '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs-persist-'));
const prog = process.env.PROGRAM || path.join(tmp, 'persistence_page.wasm');
if (!process.env.PROGRAM) {
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(__dirname, 'persistence_page.vs'), '-o', prog],
                      { encoding: 'utf8', maxBuffer: 1 << 28 });
  if (c.status !== 0) { console.error((c.stdout + c.stderr).slice(-4000)); console.log('PERSISTENCE-TEST: the page did not compile'); process.exit(1); }
}
const opsProg = process.env.OPS_PROGRAM || path.join(tmp, 'storage_ops_page.wasm');
if (!process.env.OPS_PROGRAM) {
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(__dirname, 'storage_ops_page.vs'), '-o', opsProg],
                      { encoding: 'utf8', maxBuffer: 1 << 28 });
  if (c.status !== 0) { console.error((c.stdout + c.stderr).slice(-4000)); console.log('PERSISTENCE-TEST: the ops page did not compile'); process.exit(1); }
}
const port = 20000 + Math.floor(Math.random() * 20000), opsPort = port + 1;
const server = spawn('python3', [path.join(VS, 'term', 'hosts', 'browser', 'serve.py'), prog, String(port)], { stdio: ['ignore', 'pipe', 'inherit'] });
const opsServer = spawn('python3', [path.join(VS, 'term', 'hosts', 'browser', 'serve.py'), opsProg, String(opsPort)], { stdio: ['ignore', 'pipe', 'inherit'] });

async function run(page, query, want, ms = 240000, at = port) {   // load (or reload) the page; the first console line matching `want`
  const logs = [];
  const on = (m) => logs.push(m.text().trimEnd());   // a program's println arrives with its newline
  page.on('console', on);
  await page.goto(`http://127.0.0.1:${at}/dom.html${query}`);
  const end = Date.now() + ms;
  while (!logs.some((l) => want.test(l) || /\[exit|\[trap/.test(l))) { if (Date.now() > end) break; await page.waitForTimeout(100); }
  page.off('console', on);
  return logs;
}

(async () => {
  await new Promise((ok) => server.stdout.once('data', ok));
  await new Promise((ok) => opsServer.stdout.once('data', ok));
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const results = [];
  const check = (name, ok, detail) => results.push((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : ': ' + JSON.stringify(detail).slice(0, 600)));
  for (const [store, query, text, names] of [['opfs', '', 'hello-opfs', '["ops.txt"]'], ['idb', '?no-opfs=1', 'hello-idb', '["k"]']]) {
    const ctx = await b.newContext(), page = await ctx.newPage();
    const w = await run(page, query, /^OPS:/, 120000, opsPort);
    check(`ops ${store}: the first load writes through vs.host ${store}`, w.includes('OPS:wrote ' + store), w.slice(-6));
    const r = await run(page, query, /^OPS:read/, 120000, opsPort);
    check(`ops ${store}: after a reload the text reads back and the store lists it`, r.includes(`OPS:read ${text} ${names}`), r.slice(-6));
    await ctx.close();
  }
  for (const [store, query] of [['opfs', ''], ['idb', '?no-opfs=1']]) {
    const ctx = await b.newContext(), page = await ctx.newPage();
    const w = await run(page, query, /^WROTE \d+ /);
    const wrote = w.find((l) => /^WROTE \d+ /.test(l));
    check(`${store}: the first load saves the slab's pages (WROTE n ${store})`, !!wrote && wrote.endsWith(' ' + store) && +wrote.split(' ')[1] > 1, w.slice(-6));
    const r = await run(page, query, /^READ:/);
    const read = r.find((l) => /^READ:/.test(l));
    check(`${store}: after a reload the map reads back equal through the ${store} tier, pages adopted`,
          !!read && new RegExp(`^READ:equal ${store} adoptions:[1-9]`).test(read), r.slice(-6));
    const bound = r.find((l) => /^BOUND:/.test(l));
    check(`${store}: the 64-page working-set bound holds in the page (adopted pages resident <= 64, regions claimed <= 64 + 4)`,
          !!bound && bound.startsWith('BOUND:bounded '), bound || r.slice(-4));
    const ev = r.find((l) => /^EVICT:/.test(l));
    const evm = ev && ev.match(/^EVICT:(\d+) reloads:(\d+) reuses:(\d+) claimed:\+(-?\d+) resident:(\d+) equal:(\w+)/);
    check(`${store}: under a 4-page bound the policy evicts, reloads and reuses regions, and the map reads equal (L14 unit 7)`,
          !!evm && +evm[1] > 0 && +evm[2] > 0 && +evm[3] > 0 && +evm[5] <= 4 && evm[6] === 'true', ev || r.slice(-4));
    // M4 (the unit-7 audit): the map's page count stated — the 64-page leg evicts only past 64 pages — and a read a hundred
    // keys at a time under the 4-page bound, unpinned, so regions are reused during the read
    const bm = bound && bound.match(/ pages:(\d+) evictions:(\d+)/);
    console.log(`  receipt ${store}: the map spans ${bm ? bm[1] : '?'} pages; the 64-page leg evicted ${bm ? bm[2] : '?'}`);
    // N-E (the round-2 audit): not vacuous — a map of 64 pages or fewer never meets the 64-page bound, so the leg FAILS
    // saying so (the bound is exercised only by a map that spans more than 64 pages and then evicts)
    check(`${store}: the 64-page bound is exercised — the map spans more than 64 pages (it spans ${bm ? bm[1] : '?'}) and the 64-page leg evicts`,
          !!bm && +bm[1] > 64 && +bm[2] > 0, bound || r.slice(-4));
    const ac = r.find((l) => /^ACROSS:/.test(l));
    const acm = ac && ac.match(/^ACROSS:(\w+) reuses:(\d+) evictions:(\d+) resident:(\d+)/);
    check(`${store}: read a hundred keys at a time under the 4-page bound, no program pin (the root re-read per hundred), regions are reused during the read and every key reads equal`,
          !!acm && acm[1] === 'true' && +acm[2] > 0 && +acm[3] > 0 && +acm[4] <= 4, ac || r.slice(-4));
    await ctx.close();
  }
  console.log(results.join('\n'));
  const pass = results.filter((x) => x.startsWith('PASS')).length;
  console.log(`PERSISTENCE-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); server.kill(); opsServer.kill(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length ? 0 : 1);
})().catch((e) => { console.error(e); server.kill(); opsServer.kill(); process.exit(2); });
