#!/usr/bin/env node
// The Node mesh host: a thread-transformed VS program on N+1 worker_threads over one shared memory.
//
//   node mesh.mjs <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]
//   node mesh.mjs <module.wasm> --serial [-- program args...]
//
// --serial runs an UNTRANSFORMED program (no sidecar, its own memory) on one worker_thread under node:wasi with the
// stack the mesh's threads get: the Node serial reference a mesh run is measured against (run.py l05-c17-brc-scaling;
// under wasmtime the reference is plain `wasmtime run`).
//
// The module is the output of transform.py; its sidecar <module>.tcb.json is read, never guessed (the TCB sits above
// the module's last ACTIVE data segment, which every instantiation re-executes into the shared memory). The protocol
// is the one vs/term/hosts/wasmtime/vs-mesh runs, step for step; this file decides nothing a program means — it
// supplies imports, moves messages and makes the platform calls:
//   * the supervisor (this file's main thread) creates ONE shared memory and compiles the module once;
//   * thread 0 (a worker_thread, so the supervisor's event loop stays live) runs `vs_thread_init(N)` once every
//     instance exists, then `_start`; threads 1..N stamp their thread ids (the sidecar's `setters`, the transform's
//     own `vs_mesh_set_worker_id`) and call `vs_worker_loop`, blocking on their own queue. A worker does not replay
//     `_start`: it adopts the globals image main publishes at its first spawn (transform.py, WORKER INIT);
//   * when main returns (or exits through proc_exit) its thread calls `vs_mesh_shutdown`; the supervisor waits for
//     the workers up to a short grace and exits with main's code. A worker's trap, or its status 1 (the globals image
//     does not match this module), fails the run at once, named, rc != 0 — never silent, never a hang: the
//     supervisor is not inside wasm, so it hears every thread.
// Diagnostics go through fs.writeSync(2): a worker's process.stderr is relayed through the main thread's loop.
import { Worker, isMainThread, parentPort, workerData } from 'node:worker_threads';
import { WASI } from 'node:wasi';
import { readFile } from 'node:fs/promises';
import { writeSync } from 'node:fs';
import v8 from 'node:v8';

// VS_MESH_V8_FLAGS: V8 flags applied before any module compiles (process-wide: the supervisor and every worker it
// spawns). MEASURED (perf-1brc-revive, 2026-10-24, 5M rows): the workers ran V8's baseline tier (Liftoff) for the whole
// run — a quarter-chunk scan 885–989 ms on each of 4 workers against 821 ms for the WHOLE input on the main thread;
// with "--no-liftoff" 135–259 ms a worker and 447 ms for the whole input on 1 worker. Env-gated, default none.
if (process.env.VS_MESH_V8_FLAGS) v8.setFlagsFromString(process.env.VS_MESH_V8_FLAGS);

const GRACE_MS = 2000;
const THREAD_STACK_MB = 64;     // the CLI's -W max-wasm-stack is 64 MiB

const say = (msg) => { try { writeSync(2, `vs-mesh: ${msg}\n`); } catch { /* the pipe closed */ } };
// a run that fails for a host-level reason (a trap, a worker that failed, a module that cannot load): the line starts
// `vs-mesh: crash:` so a harness tells it from the program's own exit (vs/wasm-threads/tests/run.py, C2)
const die = (code, msg) => { say(`crash: ${msg}`); process.exit(code); };

async function loadSidecar(wasmPath) {
  try {
    return JSON.parse(await readFile(wasmPath + '.tcb.json', 'utf8'));
  } catch {
    die(1, `missing TCB sidecar ${wasmPath}.tcb.json: run transform.py first (refusing to guess the TCB address)`);
  }
}

function parseArgs(argv) {
  const out = { wasmPath: argv[0], workers: 3, noAllocId: false, serial: false, progArgs: [] };
  if (!out.wasmPath || out.wasmPath === '-h' || out.wasmPath === '--help') {
    say('usage: mesh.mjs <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...] | <module.wasm> --serial [-- args...]');
    process.exit(2);
  }
  for (let i = 1; i < argv.length; i++) {
    if (argv[i] === '--workers') {
      out.workers = parseInt(argv[++i], 10);
    } else if (argv[i] === '--no-alloc-id') {
      // the unset condition of L03 C3: the allocator's setter is not called, every allocation takes the shared atomic
      // path; the other setters still are (Act 5 BUILD 3b, X3b / U10 (2): it used to skip all four)
      out.noAllocId = true;
    } else if (argv[i] === '--serial') {
      out.serial = true;
    } else if (argv[i] === '--') {
      out.progArgs = argv.slice(i + 1);
      break;
    } else {
      say(`unknown argument: ${argv[i]}`);
      process.exit(2);
    }
  }
  if (!(out.workers >= 1)) { say('--workers must be at least 1'); process.exit(2); }
  return out;
}

function newWasi(progArgs) {
  return new WASI({
    version: 'preview1',
    args: ['program', ...progArgs],
    env: process.env,
    preopens: { '/': '/' },
    returnOnExit: true,
  });
}

async function supervisor() {
  const { wasmPath, workers: nWorkers, noAllocId, serial, progArgs } = parseArgs(process.argv.slice(2));
  if (serial) {
    const t0s = Date.now();
    const w = new Worker(new URL(import.meta.url), {
      workerData: { serial: true, progArgs, module: await WebAssembly.compile(await readFile(wasmPath)) },
      resourceLimits: { stackSizeMb: THREAD_STACK_MB },
    });
    w.on('message', (m) => {
      if (process.env.VS_MESH_STATS === '1') {
        say(`stats host=node serial wall_ms=${Date.now() - t0s} workers=0 cpu_ms[0]=${Math.round(m.cpu / 1000)}`);
      }
      process.exit(m.code);
    });
    w.on('error', (e) => die(1, `the serial thread failed: ${e && e.stack ? e.stack : e}`));
    return;
  }
  const side = await loadSidecar(wasmPath);
  const bytes = await readFile(wasmPath);
  const module = await WebAssembly.compile(bytes);
  const memory = new WebAssembly.Memory({ shared: true, initial: side.mem_initial, maximum: side.mem_maximum });
  const need = side.tcb_base + side.tcb_size;
  if (memory.buffer.byteLength < need) memory.grow(Math.ceil((need - memory.buffer.byteLength) / 65536));

  const threads = [];                 // index = thread id (0 = main)
  let exiting = false;
  let mainCode = null;
  const done = new Set();
  // VS_MESH_STATS=1: one line at exit -- wall, each thread's CPU (process.threadCpuUsage, user + system) and the
  // write window's clock (slab header 53320, i64: a store a program makes into a place bumps it by 65536 while
  // a write window is open; VS_U1_OFF=wingate counts every store) as a count of bumps; vs-mesh prints the same line (L05 C17's measurement)
  const t0 = Date.now();
  const cpu = {};
  const stats = () => {
    if (process.env.VS_MESH_STATS !== '1') return;
    const clock = new BigInt64Array(memory.buffer, 53320, 1)[0] / 65536n;
    const ids = Object.keys(cpu).map(Number).sort((a, b) => a - b);
    say(`stats host=node wall_ms=${Date.now() - t0} workers=${nWorkers} clock_bumps=${clock} `
      + ids.map((i) => `cpu_ms[${i}]=${Math.round(cpu[i] / 1000)}`).join(' '));
  };
  const finish = () => {
    // main returned: the workers' loops end on the shutdown flag main's thread set; exit when all have said so
    if (nWorkers - done.size <= 0) { stats(); process.exit(mainCode); }
  };
  let readyCount = 0;
  const onMessage = (id, m) => {
    switch (m.t) {
      case 'ready':
        if (++readyCount === nWorkers + 1) threads[0].postMessage({ t: 'init', workers: nWorkers });
        break;
      case 'inited':
        for (let i = 1; i <= nWorkers; i++) threads[i].postMessage({ t: 'go' });
        threads[0].postMessage({ t: 'go' });
        break;
      case 'exit':
        mainCode = m.code;
        exiting = true;
        if (m.cpu !== undefined) cpu[id] = m.cpu;
        setTimeout(() => { stats(); process.exit(mainCode); }, GRACE_MS).unref();
        finish();
        break;
      case 'done':
        if (m.cpu !== undefined) cpu[id] = m.cpu;
        done.add(id);
        if (exiting) finish();
        break;
      case 'error':
        die(m.code, m.msg);
        break;
    }
  };
  for (let id = 0; id <= nWorkers; id++) {
    const w = new Worker(new URL(import.meta.url), {
      workerData: { wasmPath, progArgs, id, module, memory, side, noAllocId },
      resourceLimits: { stackSizeMb: THREAD_STACK_MB },
    });
    w.on('message', (m) => onMessage(id, m));
    w.on('error', (e) => die(1, `thread ${id} failed: ${e && e.stack ? e.stack : e}`));
    w.on('exit', (code) => { if (!exiting && !done.has(id)) die(code || 1, `thread ${id} ended before main finished`); });
    threads.push(w);
  }
}

function serialMain() {
  const wasi = newWasi(workerData.progArgs);
  let code;
  try {
    code = wasi.start(new WebAssembly.Instance(workerData.module, { wasi_snapshot_preview1: wasi.wasiImport }));
  } catch (e) {
    say(`crash: the serial program failed: ${e && e.message ? e.message : e}`);
    code = e instanceof WebAssembly.RuntimeError ? 134 : 1;
  }
  const u = process.threadCpuUsage();
  parentPort.postMessage({ code, cpu: u.user + u.system });
}

function threadMain() {
  if (workerData.serial) { serialMain(); return; }
  const { progArgs, id, module, memory, side, noAllocId } = workerData;
  const wasi = newWasi(progArgs);
  let instance;
  try {
    instance = new WebAssembly.Instance(module, { wasi_snapshot_preview1: wasi.wasiImport, env: { memory } });
  } catch (e) {
    say(`thread ${id}: cannot instantiate: ${e}`);
    parentPort.postMessage({ t: 'error', code: 1, msg: `thread ${id}: cannot instantiate: ${e}` });
    return;
  }
  const ex = instance.exports;
  if (id > 0) {
    // bind WASI's memory and argv without running _start (a worker's tasks may print or read files)
    const wexp = { ...ex };
    delete wexp._start;
    wasi.initialize({ exports: wexp });
    ex.vs_mesh_set_worker_id(id);
    for (const name of side.setters || []) {
      if (noAllocId && name === 'alloc_set_current_thread_id') continue;
      const f = ex[name];
      if (typeof f === 'function') f(name === 'alloc_set_current_thread_id' ? id + 1 : id);
    }
  }
  const fail = (code, what, e) => {
    const text = `${what}: ${e && e.message ? e.message : e}`;
    parentPort.postMessage({ t: 'error', code, msg: text });
  };
  parentPort.on('message', (m) => {
    if (m.t === 'init') {
      ex.vs_thread_init(m.workers);
      parentPort.postMessage({ t: 'inited' });
    } else if (m.t === 'go') {
      if (id === 0) {
        let code = 0;
        try {
          code = wasi.start(instance);
        } catch (e) {
          if (e instanceof WebAssembly.RuntimeError) { say(`crash: main trapped: ${e.message}`); code = 134; }
          else { say(`crash: main failed: ${e && e.message ? e.message : e}`); code = 1; }
        }
        try { ex.vs_mesh_shutdown(); } catch { /* a trapped instance: the supervisor's grace ends the run */ }
        const u = process.threadCpuUsage ? process.threadCpuUsage() : null;
        parentPort.postMessage({ t: 'exit', code, cpu: u ? u.user + u.system : undefined });
      } else {
        let st;
        try {
          st = ex.vs_worker_loop(side.tcb_base, id - 1);
        } catch (e) {
          fail(e instanceof WebAssembly.RuntimeError ? 134 : 1, `worker ${id} trapped`, e);
          return;
        }
        if (st) {
          fail(1, `worker ${id}`, 'the globals image main published does not match this module '
            + `(vs_worker_loop status ${st}); the module and its sidecar are out of step`);
          return;
        }
        const u = process.threadCpuUsage ? process.threadCpuUsage() : null;
        parentPort.postMessage({ t: 'done', cpu: u ? u.user + u.system : undefined });
      }
    }
  });
  parentPort.postMessage({ t: 'ready' });
}

if (isMainThread) supervisor().catch((e) => die(1, String(e && e.stack ? e.stack : e)));
else threadMain();
