// proxy_test.cjs — P1 (the generic DOM proxy executor) in headless Chromium: a VS guest program
// (proxy_page.vs, compiled by the committed builder; PROGRAM=<file> runs a given build instead) runs on the
// vs.dom page host (dom.html + dom.js) and drives the page through the NEW proxy ops alone — vs.dom's px-*
// over dom.js's fixed executor: it creates a real node, sets a property, calls methods (one with a node
// argument), constructs a page-side Map, reads values back through blocking queries, reads a computed style,
// catches a page-side error, and receives an rAF timestamp and a mutation batch. The checks read the guest's
// PX- lines AND the page's own DOM, so the effects must really have happened page-side.
//
//   NODE_PATH=<a node_modules with playwright> [PROGRAM=<file>] [CHROMIUM=<chrome>] \
//     node vs/test-browser/proxy_test.cjs
//
// Summary: PROXY-TEST: checks=N pass=P fail=F.
const { chromium } = require('playwright');
const { spawn, spawnSync } = require('node:child_process');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');

const VS = path.resolve(__dirname, '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs-proxy-'));
const prog = process.env.PROGRAM || path.join(tmp, 'proxy_page.wasm');
if (!process.env.PROGRAM) {
  const c = spawnSync(path.join(VS, 'bin', 'vs'), ['compile', path.join(__dirname, 'proxy_page.vs'), '-o', prog],
                      { encoding: 'utf8', maxBuffer: 1 << 28 });
  if (c.status !== 0) { console.error((c.stdout + c.stderr).slice(-4000)); console.log('PROXY-TEST: the page did not compile'); process.exit(1); }
}
const port = 20000 + Math.floor(Math.random() * 20000);
const server = spawn('python3', [path.join(VS, 'term', 'hosts', 'browser', 'serve.py'), prog, String(port)],
                     { stdio: ['ignore', 'pipe', 'inherit'] });

(async () => {
  await new Promise((ok) => server.stdout.once('data', ok));
  const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
  const page = await b.newPage();
  const errs = [], logs = [];
  page.on('pageerror', (e) => errs.push(String(e)));
  page.on('console', (m) => logs.push(m.text().trimEnd()));
  await page.goto(`http://127.0.0.1:${port}/dom.html`);
  const line = async (re, ms = 120000) => {
    const end = Date.now() + ms;
    while (Date.now() < end) { const l = logs.find((x) => re.test(x)); if (l) return l; await page.waitForTimeout(100); }
    return null;
  };
  const results = [];
  const check = (name, ok, detail) => results.push((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : ': ' + JSON.stringify(detail).slice(0, 400)));
  const nodeLine = await line(/^PX-NODE /);
  check('creates a real node through the executor (a page-made id: negative)', !!nodeLine && /^PX-NODE id=-\d+$/.test(nodeLine), nodeLine || logs.slice(-6));
  const read = await line(/^PX-READ /);
  check('sets a property and a method-set attribute, reads both back through blocking queries',
        read === 'PX-READ id=px-node attr=yes text=hello px', read || logs.slice(-6));
  const map = await line(/^PX-MAP /);
  check('constructs a page-side object (px-new on the Map global) and calls its methods',
        map === 'PX-MAP get=2 size=1', map || logs.slice(-6));
  const style = await line(/^PX-STYLE /);
  check('reads a computed style through raw ops (getComputedStyle -> getPropertyValue)',
        style === 'PX-STYLE color=rgb(1, 2, 3)', style || logs.slice(-6));
  const data = await line(/^PX-DATA /);
  check('plain data crosses: an options map with keyword keys constructs URLSearchParams',
        data === 'PX-DATA seed=px', data || logs.slice(-6));
  const err = await line(/^PX-ERR /);
  check('a page-side failure answers as an error the guest catches (it never hangs)',
        err === 'PX-ERR caught', err || logs.slice(-6));
  const obs = await line(/^PX-OBS /, 30000);
  check('the observer channel forwards a mutation batch', obs === 'PX-OBS n=1 type=childList', obs || logs.slice(-6));
  const raf = await line(/^PX-RAF /, 30000);
  check('the rAF channel forwards a real frame timestamp', !!raf && /^PX-RAF ts=[0-9]+(\.[0-9]+)?$/.test(raf) && parseFloat(raf.slice(10)) > 0, raf || logs.slice(-6));
  const truth = await page.evaluate(() => {
    const el = document.querySelector('#px-node');
    if (!el) return null;
    return { tag: el.tagName, attr: el.getAttribute('data-proof'), text: el.textContent,
             parentIsBody: el.parentNode === document.body,
             color: getComputedStyle(el).getPropertyValue('color'),
             italics: document.body.querySelectorAll('i').length };
  });
  check('the page itself holds the node (tag, attribute, text, parent, computed color, the observed <i>)',
        !!truth && truth.tag === 'SECTION' && truth.attr === 'yes' && truth.text === 'hello px' &&
        truth.parentIsBody && truth.color === 'rgb(1, 2, 3)' && truth.italics >= 1, truth);
  check('no page errors', errs.length === 0, errs);
  console.log(results.join('\n'));
  const pass = results.filter((x) => x.startsWith('PASS')).length;
  console.log(`PROXY-TEST: checks=${results.length} pass=${pass} fail=${results.length - pass}`);
  await b.close(); server.kill(); fs.rmSync(tmp, { recursive: true, force: true });
  process.exit(pass === results.length ? 0 : 1);
})().catch((e) => { console.error(e); server.kill(); process.exit(2); });
