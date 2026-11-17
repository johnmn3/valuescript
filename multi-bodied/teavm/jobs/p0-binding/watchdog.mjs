// P0 watchdog: an OBSERVER on its own thread (not a body, not a
// loop in the binding). Samples the pump heartbeat + phase slots
// in a SharedArrayBuffer every 250 ms and appends them to a log
// file, so a main-thread block is measured from outside the
// blocked thread.
import { workerData } from 'node:worker_threads';
import fs from 'node:fs';

const i32 = new Int32Array(workerData.sab);
const t0 = Date.now();
const timer = setInterval(() => {
  const line = `${Date.now() - t0} hb=${Atomics.load(i32, 0)} phase=${Atomics.load(i32, 1)}\n`;
  try { fs.appendFileSync(workerData.log, line); } catch (e) { /* log or die */ }
  if (Date.now() - t0 > workerData.maxMs) { clearInterval(timer); }
}, 250);
