'use strict';
/*
 * Node adapter conformance.
 *
 * Pattern 1 (the analytic anchor): retain one Uint8Array of exactly
 * 64 MiB. The backing store is 67,108,864 bytes by construction — no
 * layout guesswork. Predicted reported bytes = 67,108,864.
 * Tolerance: ±10%. Justification: a single huge allocation amortizes
 * per-object overhead to nothing; the residual error is GC timing,
 * external-accounting page rounding, and unrelated retained churn in
 * the fresh process. 10% is the honest band for an ESTIMATE adapter;
 * the pattern is designed so a healthy adapter lands far inside it.
 *
 * Pattern 2 (the blindness demonstration, informational): churn
 * 200,000 small objects and drop them. True allocation is tens of MB;
 * a heap-delta adapter must report ~0 after GC. This is recorded so
 * the adapter's known blindness is evidence, not folklore.
 */
const { measureRetained, baseRecord } = require('./adapter');

const MIB = 1024 * 1024;
const PATTERN_BYTES = 64 * MIB;
const TOLERANCE_PCT = 10;

function main() {
  const r1 = measureRetained(() => new Uint8Array(PATTERN_BYTES));
  const err1 = Math.abs(r1.alloc_bytes - PATTERN_BYTES) / PATTERN_BYTES * 100;
  const verdict1 = err1 <= TOLERANCE_PCT ? 'pass' : 'fail';

  const r2 = measureRetained(() => {
    let sink = 0;
    for (let i = 0; i < 200000; i++) {
      const o = { a: i, b: 'x' + i, c: [i, i + 1] };
      sink += o.a;
    }
    return sink; // only the number is retained; the objects are churn
  });

  const record = baseRecord({
    alloc_bytes: r1.alloc_bytes,
    alloc_count: null,
    live_bytes: r1.live_bytes,
    conformance: {
      pattern: 'retain one Uint8Array(64 MiB)',
      predicted_bytes: PATTERN_BYTES,
      reported_bytes: r1.alloc_bytes,
      error_pct: Number(err1.toFixed(3)),
      tolerance_pct: TOLERANCE_PCT,
      verdict: verdict1,
    },
    blindness_demo: {
      pattern: 'churn 200,000 small objects, retain none',
      reported_retained_bytes: r2.alloc_bytes,
      note: 'expected ~0: heap-delta cannot see dropped churn — the documented blindness of this ESTIMATE adapter',
    },
  });
  console.log(JSON.stringify(record));
  process.exit(verdict1 === 'pass' ? 0 : 1);
}

main();
