// browser_test.cjs — the browser host (vs/term/hosts/browser) in headless Chromium: the eight checks its prototype
// passed, asserted on xterm.js's own screen buffer.
//
//   NODE_PATH=<a node_modules with playwright> [CHROMIUM=<chrome>] [XTERM_DIR=<@xterm/xterm package>] \
//     node vs/term/test/browser_test.cjs
//
// It compiles vs/term/demo/repl.vs fresh (vs/bin/vs compile; PROGRAM=<file> runs a given build instead) and serves
// it with the host's own server (serve.vs), and answers the page's xterm.js requests from XTERM_DIR when given (the same
// bytes the page's SRI pins; otherwise the CDN is fetched). Summary: BROWSER-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn, spawnSync } = require('node:child_process');
const crypto = require('node:crypto'), fs = require('node:fs'), os = require('node:os'), path = require('node:path');

const VS = path.resolve(__dirname, '..', '..', '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs-term-browser-'));
const prog = process.env.PROGRAM || path.join(tmp, 'repl.wasm');      // PROGRAM=<repl.wasm>: the same file other hosts ran
if (!process.env.PROGRAM) {
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(VS, 'src', 'term', 'demo', 'repl.vs'), '-o', prog], { encoding: 'utf8' });
  if (c.status !== 0) { console.error(c.stdout + c.stderr); console.log('BROWSER-TEST: the demo did not compile'); process.exit(1); }
}
console.log('program', prog, 'sha256', crypto.createHash('sha256').update(fs.readFileSync(prog)).digest('hex'));

// the page host's server is the VS one (src/term/hosts/browser/serve.vs on the native launcher's host); serve.py is deleted
const serveWasm = path.join(tmp, 'serve.wasm');
{
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(VS, 'src', 'term', 'hosts', 'browser', 'serve.vs'), '-o', serveWasm], { encoding: 'utf8' });
  if (c.status !== 0) { console.error(c.stdout + c.stderr); console.log('BROWSER-TEST: the page host did not compile'); process.exit(1); }
}
const port = 20000 + Math.floor(Math.random() * 20000);
const aot = process.env.VS_AOT || path.join(VS, 'src', 'engine', 'aot', 'out', 'vs-aot');
const server = spawn(aot, ['--host', '--inherit-env', '--dir', '/::/', serveWasm, path.join(VS, 'src', 'term', 'hosts', 'browser'), prog, String(port)], { stdio: ['ignore', 'pipe', 'inherit'] });
const screen = (page) => page.evaluate(() => { const b = term.buffer.active, out = [];
  for (let i = 0; i < b.length; i++) out.push(b.getLine(i).translateToString(true)); return out.join('\n').replace(/\n+$/, ''); });
async function waitFor(page, s, ms = 10000) { const end = Date.now() + ms;
  while (Date.now() < end) { const t = await screen(page); if (t.includes(s)) return t; await page.waitForTimeout(50); }
  throw new Error('timeout waiting for ' + JSON.stringify(s) + '\n' + await screen(page)); }

(async () => {
  await new Promise((ok) => server.stdout.once('data', ok));
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const page = await b.newPage();
  const errs = []; page.on('pageerror', (e) => errs.push(String(e)));
  if (process.env.XTERM_DIR) await page.route('https://cdn.jsdelivr.net/npm/@xterm/xterm@5.5.0/**', (route) => {
    const f = path.join(process.env.XTERM_DIR, new URL(route.request().url()).pathname.split('@5.5.0/')[1]);
    route.fulfill({ path: f, headers: { 'access-control-allow-origin': '*', 'cross-origin-resource-policy': 'cross-origin',
      'content-type': f.endsWith('.css') ? 'text/css' : 'application/javascript' } });
  });
  await page.goto(`http://127.0.0.1:${port}/`);
  console.log('crossOriginIsolated', await page.evaluate(() => crossOriginIsolated));
  const results = [];
  const check = async (name, fn) => { try { await fn(); results.push('PASS ' + name); } catch (e) { results.push('FAIL ' + name + ': ' + e.message); } };
  await check('prompt', () => waitFor(page, 'vs=>'));
  await check('edit+accept', async () => { await page.keyboard.type('abc'); await page.keyboard.press('ArrowLeft'); await page.keyboard.press('ArrowLeft');
    await page.keyboard.type('X'); await page.keyboard.press('Enter'); await waitFor(page, 'echo: "aXbc"'); });
  await check('completion', async () => { await page.keyboard.type('(pri'); await page.keyboard.press('Tab'); await waitFor(page, 'vs=> (println');
    await page.keyboard.press('Control+u'); });
  await check('ctrl-c', async () => { await page.keyboard.type('oops'); await page.keyboard.press('Control+c'); await waitFor(page, 'oops^C'); });
  await check('history', async () => { await page.keyboard.press('ArrowUp'); await waitFor(page, 'vs=> aXbc'); await page.keyboard.press('Control+u'); });
  await check('multi-line', async () => { await page.keyboard.type('(a'); await page.keyboard.press('Enter'); await page.keyboard.type('b)'); await page.keyboard.press('Enter');
    await waitFor(page, 'echo: "(a\\nb)"'); });
  await check('resize', async () => { await page.keyboard.type(':size'); await page.keyboard.press('Enter'); await waitFor(page, '24 rows x 80 columns');
    await page.evaluate(() => term.resize(100, 30)); await page.waitForTimeout(200);
    await page.keyboard.type(':size'); await page.keyboard.press('Enter'); await waitFor(page, '30 rows x 100 columns'); });
  await check('eof', async () => { await page.keyboard.press('Control+d'); await waitFor(page, '[exit 0]'); });
  console.log(results.join('\n'));
  console.log('page errors:', errs.length ? errs.join(' | ') : 'none');
  const pass = results.filter((r) => r.startsWith('PASS')).length;
  console.log(`BROWSER-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); server.kill(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length && errs.length === 0 ? 0 : 1);
})().catch((e) => { console.error(e); server.kill(); process.exit(1); });
