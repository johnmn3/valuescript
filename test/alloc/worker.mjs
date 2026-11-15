// vs/test/alloc/worker.mjs — worker entry for the threaded allocator tests.
// Instantiates kernel.wasm over the shared memory, warms up / pre-allocates,
// waits on the start barrier, then runs the timed op and reports nanoseconds.
import { workerData, parentPort } from 'node:worker_threads';
import { openSlab, allocSized } from './common.mjs';

const { mem, sab, op, iters, cls, wid } = workerData;
const slab = openSlab(mem);
const ex = slab.ex;
// Host simulation (design 4.3 step 1): the threading host sets each worker
// instance's allocator id once at init. Allocator id = host id + 1.
ex.alloc_set_current_thread_id(wid + 1);
const bar = new Int32Array(sab);
const myCls = Array.isArray(cls) ? cls[wid % cls.length] : cls;

let pre = null;
if (op === 'freepre') {
  // P5: pre-allocate the blocks this worker will free (not timed)
  pre = new Array(iters);
  for (let i = 0; i < iters; i++) pre[i] = ex.alloc_block(myCls);
} else {
  for (let i = 0; i < 2000; i++) ex.alloc_block(myCls); // warmup (not timed)
}

Atomics.add(bar, 0, 1);
while (Atomics.load(bar, 1) === 0) Atomics.wait(bar, 1, 0);

const t0 = process.hrtime.bigint();
if (op === 'alloc' || op === 'allocfree') {
  for (let i = 0; i < iters; i++) {
    const b = ex.alloc_block(myCls);
    if (op === 'allocfree') ex.free_block_off(b);
  }
} else if (op === 'freepre') {
  for (let i = 0; i < iters; i++) ex.free_block_off(pre[i]);
  pre = null;
} else if (op === 'pageclaim') {
  for (let i = 0; i < iters; i++) ex.alloc_page_for_thread(myCls, 1048576, 100 + wid);
} else if (op === 'class15') {
  for (let i = 0; i < iters; i++) allocSized(slab, 20480);
} else {
  throw new Error(`unknown op ${op}`);
}
const t1 = process.hrtime.bigint();
parentPort.postMessage({ ns: Number(t1 - t0), wid });
