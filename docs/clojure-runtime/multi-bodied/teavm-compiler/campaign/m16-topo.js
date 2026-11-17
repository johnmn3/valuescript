// M16 worker-topology runner: N worker_threads in ONE process, each loads the
// real Stage-1 bench image and runs bench main; hot row = reduce-map-range.
// Usage: node [--flags] topo.js <imageDir> <nWorkers> <label>
// Each worker collects its console output and reports parsed BENCH/ROW lines.
const { Worker, isMainThread, workerData, parentPort } = require('worker_threads');
const path = require('path');

if (isMainThread) {
  const [dir, n, label] = [process.argv[2], parseInt(process.argv[3]), process.argv[4] || ''];
  const t0 = performance.now();
  let done = 0;
  for (let i = 0; i < n; i++) {
    const w = new Worker(__filename, { workerData: { dir, idx: i } });
    w.on('message', (m) => {
      console.log(`WORKER ${m.idx} wall=${m.wallMs.toFixed(1)}ms rows=${JSON.stringify(m.rows)}`);
      if (++done === n) console.log(`TOPO DONE label=${label} workers=${n} total-wall=${(performance.now() - t0).toFixed(1)}ms`);
    });
    w.on('error', (e) => { console.log(`WORKER ${i} ERROR ${e.message}`); if (++done === n) console.log('TOPO DONE-WITH-ERRORS'); });
  }
} else {
  const lines = [];
  const origLog = console.log, origErr = console.error;
  console.log = (...a) => { lines.push(a.join(' ')); };
  console.error = (...a) => { lines.push(a.join(' ')); };
  (async () => {
    const t0 = performance.now();
    require(path.join(workerData.dir, 'wasm-gc-runtime.js'));
    const teavm = await TeaVM.wasmGC.load(path.join(workerData.dir, 'classes.wasm'));
    try { await teavm.exports.main(['reduce-map-range', '2']); }
    catch (e) { if (!/System\.exit/.test(String(e && e.message || e))) throw e; /* bench main ends via System.exit */ }
    const rows = {};
    for (const ln of lines) {
      const b = ln.match(/BENCH (\S+) ([\d.]+) ms/);
      if (b) rows[b[1]] = parseFloat(b[2]);
      const r = ln.match(/ROW (\S+) ([\d.]+)/);
      if (r) rows[r[1]] = parseFloat(r[2]);
    }
    console.log = origLog; console.error = origErr;
    parentPort.postMessage({ idx: workerData.idx, wallMs: performance.now() - t0, rows });
  })().catch((e) => { process.stderr.write('worker fail ' + e + '\n'); process.exit(1); });
}
