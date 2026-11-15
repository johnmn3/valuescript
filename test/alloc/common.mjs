// vs/test/alloc/common.mjs — shared harness for the allocator subsystem tests.
//
// Strategy: the allocator is exercised DIRECTLY through kernel.wasm's exports
// (alloc_block, alloc_page_for_thread, bitmap_alloc_in_page, free_block_off,
// read_page_owner, rq_*, release_page_ownership, try_adopt_page,
// alloc_coalesc_page, coalesc_alloc_in_page) hosted by Node.js on a shared
// WebAssembly.Memory. Threaded tests use node:worker_threads — one wasm
// instance per worker over the same shared memory, synchronized on a barrier.
//
// Why not .vs tests: a .vs program links the kernel IN (no kernel/* imports
// survive into the program module) and a top-level (wasm/import kernel/...) in
// program context does not bind (verified: "Unable to resolve symbol:
// alloc_block in this context"). The test plan's F2 "kernel-export test bridge"
// does not compile; driving kernel.wasm directly is precise, fast, and needs
// no compiler involvement and no source changes (tests-only).
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Worker } from 'node:worker_threads';
import { randomBytes } from 'node:crypto';

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const KERNEL_WASM = path.resolve(HERE, '../../src/vs/kernel/wasm/kernel.wasm');
const kernelBytes = readFileSync(KERNEL_WASM);
const kernelModule = new WebAssembly.Module(kernelBytes);

// ---- slab layout constants (vs/src/vs/kernel/wasm/alloc.vs) ----
export const HEADER_SIZE = 65536;
export const REGION_SIZE = 1048576;
export const REGION_CTR_OFF = 0;
export const PHV2_OWNER = 44;
export const PHV2_RQ_OFF = 56;
export const PHV2_BM_OFF = 36;
export const PHV2_DATA_OFF = 40;
export const PHV2_BLOCK_SIZE = 24;
export const PHV2_PAGE_SIZE = 28;
export const PHV2_TOTAL_BLOCKS = 32;
export const PAGE_MAGIC = 0x50414745; // 'PAGE'
export const RQ2_INITIAL_ENTRIES = 4096;
export const PAGE_CID_SALT_OFF = 592; // 32 B host-provisioned page-CID salt (PT-12)

export function openSlab(mem) {
  const m = mem ?? new WebAssembly.Memory({ initial: 512, maximum: 32768, shared: true });
  const inst = new WebAssembly.Instance(kernelModule, { env: { memory: m } });
  // PT-12: the page-CID salt is host-provisioned (VSv1 architecture).
  // kernel.wasm imports ONLY env/memory, so every boot gets a fresh
  // 32-byte salt here, exactly as the VSv1 JS host did.
  new Uint8Array(m.buffer).set(randomBytes(32), PAGE_CID_SALT_OFF);
  return { mem: m, ex: inst.exports, _u32: null, _i32: null };
}

function views(slab) {
  if (!slab._u32 || slab._u32.buffer !== slab.mem.buffer || slab._u32.buffer.byteLength === 0) {
    slab._u32 = new Uint32Array(slab.mem.buffer);
    slab._i32 = new Int32Array(slab.mem.buffer);
  }
  return slab;
}
export const u32 = (slab) => views(slab)._u32;

export const regionCtr = (slab) => u32(slab)[REGION_CTR_OFF / 4];
export const pageBase = (ri) => HEADER_SIZE + ri * REGION_SIZE;
export const pageOf = (off) =>
  HEADER_SIZE + Math.floor((off - HEADER_SIZE) / REGION_SIZE) * REGION_SIZE;

// The page actually backing a block offset. Pages are graduated sub-pages
// inside a claimed region (64 KB, then 256 KB, then 1 MB — alloc.vs U5),
// so the region base is not necessarily the block's page: walk the
// region's sub-pages by their PHV2_PAGE_SIZE fields. Falls back to the
// region base when the walk cannot start (bad magic / zero page size).
export function backingPage(slab, off) {
  const v = u32(slab);
  let base = pageOf(off);
  if (v[base / 4] !== PAGE_MAGIC) return base;
  for (;;) {
    const size = v[base / 4 + PHV2_PAGE_SIZE / 4];
    if (!size || off < base + size) return base;
    const next = base + size;
    if (v[next / 4] !== PAGE_MAGIC) return base;
    base = next;
  }
}

function hdr(slab, page, off) { return u32(slab)[page / 4 + off / 4]; }
export const readOwner = (slab, page) => hdr(slab, page, PHV2_OWNER);
export const rqOf = (slab, page) => page + hdr(slab, page, PHV2_RQ_OFF);

// Is the bitmap bit for block `blk` on `page` currently set?
export function bitmapBitSet(slab, page, blk) {
  const v = u32(slab);
  const w = page / 4;
  const bmOff = v[w + PHV2_BM_OFF / 4];
  const dataOff = v[w + PHV2_DATA_OFF / 4];
  const blockSize = v[w + PHV2_BLOCK_SIZE / 4];
  const idx = Math.floor((blk - (page + dataOff)) / blockSize);
  const word = v[(page + bmOff) / 4 + (idx >> 5)];
  return (word >>> (idx & 31)) & 1;
}

// class-15 alloc_sized protocol, mirroring program_runtime.vs's alloc_sized:
// hsc_lock, a CAS spinlock on slab-header cell 584, guarding the single
// current-coalescing-page cell 452.
export function allocSized(slab, size) {
  const ex = slab.ex;
  const LOCK = 584 / 4, CUR = 452 / 4;
  let v = u32(slab);
  while (Atomics.compareExchange(v, LOCK, 0, 1) !== 0) { /* spin */ }
  try {
    let cls = Atomics.load(v, CUR);
    if (cls !== 0) {
      const blk = ex.coalesc_alloc_in_page(cls, size);
      if (blk >= 0) return blk;
    }
    cls = ex.alloc_coalesc_page(0);
    if (cls < 0) throw new Error('alloc_coalesc_page failed');
    v = u32(slab); // alloc_coalesc_page may have grown memory; refresh view
    Atomics.store(v, CUR, cls);
    const blk = ex.coalesc_alloc_in_page(cls, size);
    if (blk < 0) throw new Error('coalesc_alloc_in_page failed');
    return blk;
  } finally {
    Atomics.store(u32(slab), LOCK, 0);
  }
}

// ---- assertions (TAP-ish) ----
let failures = 0;
export function check(name, cond, detail = '') {
  if (cond) { console.log(`ok - ${name}`); }
  else { console.log(`not ok - ${name}${detail ? ' — ' + detail : ''}`); failures++; }
}
export function finish(suite) {
  console.log(`# ${suite}: ${failures === 0 ? 'PASS' : 'FAIL'} (${failures} failing check(s))`);
  process.exitCode = failures ? 1 : 0;
}

// ---- threaded runner ----
// Spawns `nw` workers sharing one memory, barrier-syncs them, collects each
// worker's timed-loop nanoseconds. Pass `mem` to reuse one slab across calls.
export async function runWorkers({ nw, op, iters, cls = 4, mem = null, memPages = 2048 }) {
  const memory = mem ?? new WebAssembly.Memory({ initial: memPages, maximum: 32768, shared: true });
  const sab = new SharedArrayBuffer(16);
  const bar = new Int32Array(sab);
  const workers = [];
  const results = await new Promise((resolve, reject) => {
    const times = [];
    const timeout = setTimeout(() => reject(new Error('worker timeout (300s)')), 300000);
    for (let i = 0; i < nw; i++) {
      const w = new Worker(new URL('./worker.mjs', import.meta.url), {
        workerData: { mem: memory, sab, op, iters, cls, wid: i },
      });
      workers.push(w);
      w.on('message', (m) => {
        times.push(m);
        if (times.length === nw) { clearTimeout(timeout); resolve(times); }
      });
      w.on('error', (e) => { clearTimeout(timeout); reject(e); });
    }
    (async () => {
      while (Atomics.load(bar, 0) < nw) await new Promise((r) => setTimeout(r, 10));
      Atomics.store(bar, 1, 1);
      Atomics.notify(bar, 1, nw);
    })();
  });
  await Promise.all(workers.map((w) => w.terminate()));
  const ns = results.map((r) => r.ns).sort((a, b) => a - b);
  return { medNs: ns[Math.floor(ns.length / 2)], allNs: ns, mem: memory, slab: openSlab(memory) };
}

// Median of 3 runWorkers calls for one config — median-of-medians against
// shared-box noise. Returns { medNs, reps }.
export async function measureWorkers(opts) {
  const rs = [];
  for (let i = 0; i < 3; i++) rs.push((await runWorkers(opts)).medNs);
  rs.sort((a, b) => a - b);
  return { medNs: rs[1], reps: rs };
}
