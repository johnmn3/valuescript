'use strict';
/*
 * Node allocation adapter — HEAP-DELTA ESTIMATE.
 *
 * adapter_quality: "estimate" — always, in code, in the emitted record, and
 * in every table this feeds. Node 24 exposes no running allocation total
 * (getHeapStatistics() has no total_allocated_bytes key on this V8; the
 * counter is expected in Node 25, unverified), so this adapter measures the
 * only thing Node lets us see: how much the retained heap grew across a
 * measured region, with collection forced before and after.
 *
 * What it measures: RETAINED bytes (heapUsed + external) that survive a
 * double forced GC. What it cannot see: anything allocated and dropped
 * inside the region (churn) — the conformance run demonstrates that
 * blindness on purpose (pattern 2) so the limitation is in the record,
 * not just in this comment.
 *
 * Requires --expose-gc.
 */

function heapNow() {
  const m = process.memoryUsage();
  return { heapUsed: m.heapUsed, external: m.external, rss: m.rss };
}

function forceGC() {
  if (typeof global.gc !== 'function') {
    throw new Error('node adapter requires --expose-gc (global.gc missing)');
  }
  global.gc();
  global.gc();
}

// Run fn() (which must RETAIN what it allocates via the returned handle),
// forcing GC before and after. Returns the interim §4.4 record fields.
function measureRetained(fn) {
  forceGC();
  const before = heapNow();
  const retained = fn();
  const afterRaw = heapNow();
  forceGC();
  const after = heapNow();
  const delta = (h) => (h.heapUsed + h.external) - (before.heapUsed + before.external);
  return {
    retained_handle: retained,
    alloc_bytes: delta(after),          // retained-after-GC bytes (ESTIMATE)
    alloc_bytes_pre_gc: delta(afterRaw),
    alloc_count: null,                  // Node exposes no allocation count
    live_bytes: after.heapUsed + after.external,
    before,
    after,
  };
}

function baseRecord(extra) {
  return Object.assign({
    adapter: 'node-heap-delta',
    language: 'node',
    adapter_quality: 'estimate',
    runtime: process.version,
    notes: [
      'ESTIMATE: heap-delta across forced GC; measures retained bytes, not total allocated bytes',
      'alloc_count unavailable on Node 24 (no allocation counter exposed)',
      'churn allocated and dropped inside the region is invisible to this adapter',
    ],
  }, extra);
}

module.exports = { measureRetained, baseRecord, heapNow, forceGC };
