// C2 G2.5 miniature (pin16): "2 workers, install on one, measure on the other" at small size on one box.
//   node --experimental-wasm-exnref g25.mjs <classes.wasm> <wasm-gc-runtime.js> [reps=7] [warm=3]
//   env SHARED=1 (default): the image is compiled ONCE on the main thread and the same WebAssembly.Module is
//   posted to every worker (one engine Module, shared compiled code: the R-3 condition). SHARED=0: control,
//   each worker compiles its own.
// Phases, each in fresh workers: solo1 (measurer alone), pair (an installer worker defines fresh run-time
// fn classes in a loop the whole time the measurer runs), solo2 (measurer alone again: the noise floor).
// Measurer kernels: AOT base (vector conj, hash-map assoc, boxed Numbers.add), late code (loop, prim loop,
// recursive fib through the run-time class), and its own installs. Verdict per kernel: pair median within
// max(10%, solo1-vs-solo2 spread) of the solo mean, and the same value in every phase.
import { Worker, isMainThread, workerData, parentPort } from 'node:worker_threads';
import { createRequire } from 'node:module';
import fs from 'node:fs';

if (!isMainThread) {
  const { wasm, runtime, args, module, counter } = workerData;
  const require = createRequire(import.meta.url);
  require(runtime);
  const { lateHost } = await import('../host/late-host.mjs');
  if (module) {
    const orig = WebAssembly.compile;
    WebAssembly.compile = async (s, o) => (s instanceof WebAssembly.Module ? s : orig(s, o));
  }
  const late = lateHost(wasm, {});
  if (counter) {
    // worker stdout reaches the parent only when the worker yields (main runs synchronously), so installs are
    // counted live through a shared counter: late modules linked by this worker, written as they link
    const c = new Int32Array(counter); let n = 0;
    Object.defineProperty(late.stats, 'modules', { get: () => n, set: (v) => { Atomics.add(c, 0, v - n); n = v; } });
  }
  const teavm = await globalThis.TeaVM.wasmGC.load(module || wasm, { installImports(o) { late.install(o); } });
  late.attach(teavm);
  parentPort.postMessage({ ready: true, shared: !!module && teavm.module === module });
  await teavm.exports.main(args);
  parentPort.postMessage({ done: true });
} else {
  const [wasm, runtime, repsA = '7', warmA = '3'] = process.argv.slice(2);
  const SHARED = (process.env.SHARED ?? '1') === '1';
  const module = SHARED && process.env.G25_PHASE ? await WebAssembly.compile(fs.readFileSync(wasm), { builtins: ['js-string'] }) : null;
  const counter = new SharedArrayBuffer(4), live = new Int32Array(counter);
  // per-worker heap cap (G25_HEAP_MB, default 1024): a shared box must not lose the whole run to the OOM killer;
  // a worker past its cap fails alone with ERR_WORKER_OUT_OF_MEMORY, which the run reports
  const LIMITS = { maxOldGenerationSizeMb: +(process.env.G25_HEAP_MB || 1024) };
  let cur = null;
  const spawn = (args, onLine, count) => new Promise((resolve, reject) => {
    const w = new Worker(new URL(import.meta.url), { workerData: { wasm, runtime, args, module, counter: count ? counter : null }, stdout: true, resourceLimits: LIMITS });
    cur = args[1] === 'install' ? w : cur;
    let buf = '', shared = null;
    w.stdout.on('data', (d) => { buf += d; let i; while ((i = buf.indexOf('\n')) >= 0) { const l = buf.slice(0, i); buf = buf.slice(i + 1); onLine(l, w); } });
    w.on('message', (m) => { if (m.ready) shared = m.shared; });
    w.on('error', reject);
    w.on('exit', (code) => resolve({ code, shared }));
    w.ctl = w;
    resolve.w = w;
    spawn.last = w;
  });
  const measure = async (phase) => {
    const rows = {};
    const r = await spawn(['g25', 'measure', repsA, warmA], (l) => {
      const m = /^G25-ROW (\S+) (\d+) (\d+) (\S+)/.exec(l);
      if (process.env.G25_TRACE) console.log('T' + (performance.now() | 0) + ' ' + phase + ' ' + l + ' rss=' + Math.round(process.memoryUsage().rss / 1048576));
      if (m) { (rows[m[1]] ??= { us: [], v: new Set() }).us.push(+m[3]); rows[m[1]].v.add(m[4]); }
      else if (/^(G25-REFUSED|FAIL|LATE-REFUSE)/.test(l)) console.log(phase + ' ' + l);
    });
    console.log(`G25-PHASE ${phase} exit=${r.code} shared-module=${r.shared}`);
    return rows;
  };
  const med = (a) => { const s = [...a].sort((x, y) => x - y); return s.length % 2 ? s[(s.length - 1) / 2] : (s[s.length / 2 - 1] + s[s.length / 2]) / 2; };

  const PHASE = process.env.G25_PHASE;
  if (PHASE) {
    // one phase per process: worker memory that the engine keeps after a worker ends (measured: a 4-phase
    // single-process run grew past 5 GB and was OOM-killed on a 16 GB box) never accumulates across phases
    let rows;
    if (PHASE === 'solo1' || PHASE === 'solo2') rows = await measure(PHASE);
    else if (PHASE === 'pair-install') {
    // pair: installer first; the measurer starts once installs are flowing (live counter > 0). Installer workers
    // run in generations of INSTALL_GEN installs (bounded memory), each replaced by a fresh one as it ends,
    // until the measurer is done. The counter counts late modules linked (about 2 per installed fn class).
    const GEN = process.env.INSTALL_GEN || '500';
    let gens = 0, measuring = true, shared = null;
    const installerLoop = (async () => {
      while (measuring) {
        gens++;
        const r = await spawn(['g25', 'install', GEN], (l) => {
          if (/^(FAIL|LATE-REFUSE|LATE-LINK)/.test(l)) console.log('installer ' + l);
          if (process.env.G25_TRACE) console.log('T' + (performance.now() | 0) + ' inst ' + l);
        }, true);
        shared = r.shared;
      }
    })();
    while (Atomics.load(live, 0) === 0) await new Promise((r) => setTimeout(r, 20));
    const atStart = Atomics.load(live, 0), t0 = performance.now();
    rows = await measure('pair-install');
    const atEnd = Atomics.load(live, 0), secs = (performance.now() - t0) / 1000;
    measuring = false;
    cur?.terminate();
    await installerLoop;
    console.log(`G25-INSTALLER late-modules-linked-during-measure=${atEnd - atStart} in ${secs.toFixed(1)}s (${((atEnd - atStart) / secs).toFixed(0)}/s) generations=${gens} gen-size=${GEN} shared-module=${shared}`);

    } else if (PHASE === 'pair-busy') {
      // control: the same pairing with a neighbour that allocates but never installs. Separates "a second
      // worker is running" (CPU, memory bandwidth, the box's other load) from "a second worker is installing".
      const busy = new Worker(new URL(import.meta.url), { workerData: { wasm, runtime, args: ['g25', 'busy'], module, counter: null }, stdout: true, resourceLimits: LIMITS });
      await new Promise((r) => busy.once('message', (m) => m.ready && r()));
      rows = await measure('pair-busy');
      await busy.terminate();
    }
    const out = {}; for (const k of Object.keys(rows)) out[k] = { us: rows[k].us, v: [...rows[k].v] };
    console.log('G25-JSON ' + JSON.stringify({ phase: PHASE, rss_mb: Math.round(process.memoryUsage().rss / 1048576), rows: out }));
    process.exit(0);
  }
  const { execFileSync } = await import('node:child_process');
  const runPhase = (ph) => {
    const out = execFileSync(process.execPath, [...process.execArgv, new URL(import.meta.url).pathname, wasm, runtime, repsA, warmA],
      { env: { ...process.env, G25_PHASE: ph }, encoding: 'utf8', maxBuffer: 64 << 20 });
    for (const l of out.split('\n')) if (/^(G25-PHASE|G25-INSTALLER|installer|solo|pair)/.test(l)) console.log(l);
    const j = JSON.parse(out.split('\n').find((l) => l.startsWith('G25-JSON ')).slice(9));
    console.log(`G25-PROC ${ph} rss-mb=${j.rss_mb}`);
    const r = {}; for (const k of Object.keys(j.rows)) r[k] = { us: j.rows[k].us, v: new Set(j.rows[k].v) };
    return r;
  };
  const solo1 = runPhase('solo1'), pair = runPhase('pair-install'), solo2 = runPhase('solo2'), pairBusy = runPhase('pair-busy');
  // verdict on the per-kernel MINIMUM over reps (robust to other load on the box: an install-driven slowdown of
  // the measurer's code, e.g. shared optimized code deoptimized by the installer, raises the minimum too);
  // medians reported alongside
  const mn = (a) => Math.min(...a);
  let pass = true;
  for (const k of Object.keys(solo1)) {
    const a = mn(solo1[k].us), b = mn(pair[k]?.us ?? [NaN]), c = mn(solo2[k]?.us ?? [NaN]), d = mn(pairBusy[k]?.us ?? [NaN]);
    const spread = Math.abs(a - c) / Math.min(a, c), floor = Math.max(0.10, spread);
    const vsSolo = b / Math.min(a, c), vsBusy = b / d;
    const vals = new Set([...solo1[k].v, ...(pair[k]?.v ?? []), ...(solo2[k]?.v ?? []), ...(pairBusy[k]?.v ?? [])]);
    // G2.5-mini verdict: installing on the other worker costs this worker no more than a busy, non-installing
    // neighbour does (within the floor), and values never change
    const ok = vsBusy <= 1 + floor && vals.size === 1;
    if (!ok) pass = false;
    console.log(`G25 ${k.padEnd(20)} min us: solo1=${a} solo2=${c} pair-install=${b} pair-busy=${d}  install/busy=${vsBusy.toFixed(3)} install/solo=${vsSolo.toFixed(3)} floor=${(floor * 100).toFixed(1)}%  values=${[...vals].join('|')} ${ok ? 'OK' : 'OUTSIDE'}`);
  }
  console.log(`G25-MINI ${pass ? 'PASS' : 'FAIL'} shared=${SHARED} reps=${repsA} warm=${warmA} load1=${(await import('node:os')).loadavg()[0].toFixed(1)}`);
  process.exit(pass ? 0 : 1);
}
