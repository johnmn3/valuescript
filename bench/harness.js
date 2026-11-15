/**
 * bench/harness.js — Lightweight benchmark harness for ValueScript.
 *
 * Measures wall-clock time via process.hrtime.bigint() (nanosecond precision).
 * Reports min, median, mean, p95, max, and ops/sec.
 *
 * Usage:
 *   import { bench, suite, report } from './harness.js';
 *   const s = suite('collections');
 *   await s.add('hashMap create', () => hashMap('a', 1));
 *   s.report();
 */

const NS_PER_MS = 1_000_000n;
const NS_PER_S  = 1_000_000_000n;

function hrtimeNs() { return process.hrtime.bigint(); }

/**
 * Run `fn` for `warmup` iterations (discarded), then `iters` measured iterations.
 * Returns sorted array of nanosecond durations.
 */
function measure(fn, { iters = 1000, warmup = 100 } = {}) {
  // Warmup
  for (let i = 0; i < warmup; i++) fn();

  const times = new Array(iters);
  for (let i = 0; i < iters; i++) {
    const t0 = hrtimeNs();
    fn();
    times[i] = hrtimeNs() - t0;
  }
  times.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  return times;
}

/**
 * Like measure() but fn is async.
 */
async function measureAsync(fn, { iters = 100, warmup = 10 } = {}) {
  for (let i = 0; i < warmup; i++) await fn();

  const times = new Array(iters);
  for (let i = 0; i < iters; i++) {
    const t0 = hrtimeNs();
    await fn();
    times[i] = hrtimeNs() - t0;
  }
  times.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  return times;
}

function stats(times) {
  const n = times.length;
  const min = times[0];
  const max = times[n - 1];
  const med = times[Math.floor(n / 2)];
  const p95 = times[Math.floor(n * 0.95)];
  const sum = times.reduce((a, b) => a + b, 0n);
  const mean = sum / BigInt(n);
  const opsPerSec = n > 0 && mean > 0n ? Number(NS_PER_S) / Number(mean) : Infinity;
  return { n, min, max, med, p95, mean, opsPerSec };
}

function fmtNs(ns) {
  if (ns < 1_000n) return `${ns}ns`;
  if (ns < NS_PER_MS) return `${(Number(ns) / 1000).toFixed(1)}us`;
  if (ns < NS_PER_S) return `${(Number(ns) / 1e6).toFixed(2)}ms`;
  return `${(Number(ns) / 1e9).toFixed(3)}s`;
}

function fmtOps(ops) {
  if (ops >= 1e6) return `${(ops / 1e6).toFixed(2)}M ops/s`;
  if (ops >= 1e3) return `${(ops / 1e3).toFixed(1)}K ops/s`;
  return `${ops.toFixed(0)} ops/s`;
}

/**
 * Single benchmark entry.
 */
export async function bench(name, fn, opts = {}) {
  const isAsync = fn.constructor.name === 'AsyncFunction' || opts.async;
  const times = isAsync
    ? await measureAsync(fn, opts)
    : measure(fn, opts);
  const s = stats(times);
  return { name, ...s, times };
}

/**
 * Named group of benchmarks.
 */
export function suite(name) {
  const results = [];

  return {
    name,
    results,

    async add(benchName, fn, opts = {}) {
      const r = await bench(benchName, fn, opts);
      results.push(r);
      return r;
    },

    report({ compare = null } = {}) {
      const PAD = 40;
      console.log(`\n  ${name}`);
      console.log('  ' + '─'.repeat(78));
      console.log(
        '  ' +
        'benchmark'.padEnd(PAD) +
        'min'.padStart(10) +
        'median'.padStart(10) +
        'mean'.padStart(10) +
        'p95'.padStart(10) +
        'ops/s'.padStart(14)
      );
      console.log('  ' + '─'.repeat(78));

      for (const r of results) {
        let line =
          `  ${r.name.padEnd(PAD)}` +
          `${fmtNs(r.min).padStart(10)}` +
          `${fmtNs(r.med).padStart(10)}` +
          `${fmtNs(r.mean).padStart(10)}` +
          `${fmtNs(r.p95).padStart(10)}` +
          `${fmtOps(r.opsPerSec).padStart(14)}`;

        if (compare && compare[r.name]) {
          const ratio = Number(r.mean) / compare[r.name];
          line += `  ${ratio < 1 ? '↑' : '↓'} ${ratio.toFixed(2)}x`;
        }
        console.log(line);
      }
      console.log('  ' + '─'.repeat(78));
    },

    /** Return { name: meanNs } map for cross-suite comparison. */
    means() {
      const m = {};
      for (const r of results) m[r.name] = Number(r.mean);
      return m;
    },
  };
}

/**
 * Time a single operation once (for startup-style benchmarks).
 * Returns { ms, ns }.
 */
export async function timeOnce(fn) {
  const t0 = hrtimeNs();
  await fn();
  const ns = hrtimeNs() - t0;
  return { ns, ms: Number(ns) / 1e6 };
}

/**
 * Run a shell command and return wall-clock time in ms.
 */
export async function timeShell(cmd, { runs = 5 } = {}) {
  const { execSync } = await import('child_process');
  const times = [];
  for (let i = 0; i < runs; i++) {
    const t0 = hrtimeNs();
    execSync(cmd, { stdio: 'pipe', timeout: 30_000 });
    const elapsed = hrtimeNs() - t0;
    times.push(elapsed);
  }
  times.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  return stats(times);
}

export { fmtNs, fmtOps, stats, hrtimeNs };
