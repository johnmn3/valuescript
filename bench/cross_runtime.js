#!/usr/bin/env node
/**
 * bench/cross_runtime.js — Cross-runtime Clojure benchmark comparison.
 *
 * Compares ValueScript against other Clojure-like runtimes:
 *   - Babashka (bb)    — GraalVM native-image Clojure interpreter
 *   - nbb              — Node.js Babashka (SCI on Node.js)
 *   - Squint           — ClojureScript-to-JS compiler (no persistent data structures)
 *
 * Measures full process startup + eval time (what the user actually experiences).
 *
 * Usage:
 *   node bench/cross_runtime.js                    # all categories
 *   node bench/cross_runtime.js startup             # single category
 *   node bench/cross_runtime.js fibonacci compute   # multiple categories
 *   node bench/cross_runtime.js --runs 10           # more samples
 *   node bench/cross_runtime.js --warm              # valuescript warm start (with .vscache)
 *
 * Published comparisons (for context):
 *   bb startup:      ~10-20ms  (GraalVM native-image, SCI interpreter)
 *   nbb startup:     ~200-500ms (Node.js + SCI bootstrap)
 *   squint startup:  ~50-100ms (Node.js, compiles to plain JS, no CLJS stdlib)
 *   planck startup:  ~150-300ms (JSC + ClojureScript bootstrap, macOS-only)
 *   clj startup:     ~1-3s    (JVM cold start + Clojure bootstrap)
 *   clj (warm JVM):  ~800ms   (Clojure on warm JVM)
 *   GraalVM native:  ~5-20ms  (AOT compiled Clojure, no REPL)
 *   jank:            ~<10ms   (LLVM/C++ native, early development)
 */

import { execSync, spawnSync } from 'child_process';
import { mkdtempSync, rmSync, existsSync, writeFileSync, readFileSync } from 'fs';
import { join } from 'path';
import { tmpdir } from 'os';
import { fileURLToPath } from 'url';

const __dirname = fileURLToPath(new URL('.', import.meta.url));
const ROOT = join(__dirname, '..');

// ── Config ──────────────────────────────────────────────────────────────────

const DEFAULT_RUNS = 5;
const SHELL_TIMEOUT = 60_000;

// ── Runtime detection ───────────────────────────────────────────────────────

function which(cmd) {
  try {
    return execSync(`which ${cmd} 2>/dev/null`, { encoding: 'utf8' }).trim();
  } catch { return null; }
}

function detectRuntimes() {
  const runtimes = {};

  // ValueScript on Node.js (always available — it's us)
  runtimes.valuescript = { cmd: `node ${join(ROOT, 'bin/valuescript.js')}`, available: true };

  // ValueScript on Bun (if available — faster JS runtime)
  const bunPath = which('bun') || (existsSync('/root/.bun/bin/bun') ? '/root/.bun/bin/bun' : null);
  if (bunPath) {
    try {
      execSync(`${bunPath} -e "1+1" 2>/dev/null`, { encoding: 'utf8', timeout: 10_000 });
      const ver = execSync(`${bunPath} --version 2>&1`, { encoding: 'utf8' }).trim();
      runtimes['valuescript+bun'] = {
        cmd: `${bunPath} ${join(ROOT, 'bin/valuescript.js')}`,
        available: true,
        version: `bun ${ver}`,
      };
    } catch { /* skip */ }
  }

  // Babashka
  const bbPath = which('bb');
  if (bbPath) {
    try {
      const ver = execSync('bb --version 2>&1', { encoding: 'utf8' }).trim();
      runtimes.bb = { cmd: 'bb', available: true, version: ver };
    } catch { /* skip */ }
  }

  // nbb
  try {
    execSync('npx nbb -e "(+ 1 2)" 2>/dev/null', { encoding: 'utf8', timeout: 30_000 });
    runtimes.nbb = { cmd: 'npx nbb', available: true };
  } catch { /* skip */ }

  // Squint
  try {
    execSync('npx squint-cljs -e "(+ 1 2)" 2>/dev/null', { encoding: 'utf8', timeout: 15_000 });
    runtimes.squint = { cmd: 'npx squint-cljs', available: true };
  } catch { /* skip */ }

  return runtimes;
}

// ── Programs ────────────────────────────────────────────────────────────────

import { CATEGORIES } from './programs.js';

// Programs that need runtime-specific adjustments
const RUNTIME_OVERRIDES = {
  squint: {
    // Squint doesn't have: atoms, loop/recur (uses JS loops), transducers,
    // some core fns. We skip unsupported benchmarks.
    _unsupported: new Set([
      'atom swap! 1K',
      'transduce pipeline',
      'fib(70) loop/recur',  // squint loop/recur may differ
      'sieve 1000',          // set operations differ
      'sort 10K',            // no randomly
      'mapcat pipeline',     // mapcat may not exist
    ]),
  },
};

function isSupported(runtime, benchName) {
  const overrides = RUNTIME_OVERRIDES[runtime];
  if (!overrides) return true;
  return !overrides._unsupported?.has(benchName);
}

// ── Measurement ─────────────────────────────────────────────────────────────

function hrtimeNs() { return process.hrtime.bigint(); }

function timeCmd(cmd, runs) {
  const times = [];
  for (let i = 0; i < runs; i++) {
    const t0 = hrtimeNs();
    try {
      spawnSync('sh', ['-c', cmd], {
        stdio: 'pipe',
        timeout: SHELL_TIMEOUT,
        cwd: ROOT,
      });
    } catch {
      return null; // command failed
    }
    times.push(hrtimeNs() - t0);
  }
  times.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  return times;
}

function buildCmd(runtime, runtimeInfo, program, warm) {
  const escaped = program.replace(/'/g, "'\\''");

  switch (runtime) {
    case 'valuescript':
    case 'valuescript+bun':
      if (warm) {
        return `${runtimeInfo.cmd} -e '${escaped}'`;
      }
      return `${runtimeInfo.cmd} --no-cache -e '${escaped}'`;

    case 'bb':
      return `${runtimeInfo.cmd} -e '${escaped}'`;

    case 'nbb':
      return `${runtimeInfo.cmd} -e '${escaped}'`;

    case 'squint':
      return `${runtimeInfo.cmd} -e '${escaped}'`;

    default:
      return `${runtimeInfo.cmd} -e '${escaped}'`;
  }
}

// ── Stats ───────────────────────────────────────────────────────────────────

function calcStats(times) {
  if (!times || times.length === 0) return null;
  const n = times.length;
  const min = times[0];
  const max = times[n - 1];
  const med = times[Math.floor(n / 2)];
  const p95 = times[Math.floor(n * 0.95)];
  const sum = times.reduce((a, b) => a + b, 0n);
  const mean = sum / BigInt(n);
  return { n, min, max, med, mean, p95 };
}

function fmtMs(ns) {
  const ms = Number(ns) / 1e6;
  if (ms < 1) return `${(ms * 1000).toFixed(0)}us`;
  if (ms < 1000) return `${ms.toFixed(1)}ms`;
  return `${(ms / 1000).toFixed(2)}s`;
}

// ── Report ──────────────────────────────────────────────────────────────────

function printHeader(runtimeNames) {
  const NAME_W = 28;
  const COL_W = 14;
  let header = '  ' + 'benchmark'.padEnd(NAME_W);
  for (const rt of runtimeNames) header += rt.padStart(COL_W);
  console.log(header);
  console.log('  ' + '─'.repeat(NAME_W + runtimeNames.length * COL_W));
}

function printRow(benchName, runtimeNames, resultMap) {
  const NAME_W = 28;
  const COL_W = 14;
  let row = '  ' + benchName.padEnd(NAME_W);

  // Find the fastest median for highlighting
  let fastest = Infinity;
  for (const rt of runtimeNames) {
    const s = resultMap[rt];
    if (s) fastest = Math.min(fastest, Number(s.med));
  }

  for (const rt of runtimeNames) {
    const s = resultMap[rt];
    if (!s) {
      row += '—'.padStart(COL_W);
    } else {
      const medMs = Number(s.med);
      const ratio = medMs / fastest;
      const cell = fmtMs(s.med) + (ratio > 1.05 ? ` (${ratio.toFixed(1)}x)` : '');
      row += cell.padStart(COL_W);
    }
  }
  console.log(row);
}

// ── Main ────────────────────────────────────────────────────────────────────

function parseArgs() {
  const args = process.argv.slice(2);
  let runs = DEFAULT_RUNS;
  let warm = false;
  const categories = [];

  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--runs' && args[i + 1]) {
      runs = parseInt(args[i + 1], 10);
      i++;
    } else if (args[i] === '--warm') {
      warm = true;
    } else if (args[i] === '--help' || args[i] === '-h') {
      console.log(`Usage: node bench/cross_runtime.js [options] [categories...]

Options:
  --runs N    Number of runs per benchmark (default: ${DEFAULT_RUNS})
  --warm      Use warm start for ValueScript (with .vscache)

Categories: ${Object.keys(CATEGORIES).join(', ')}
`);
      process.exit(0);
    } else {
      categories.push(args[i]);
    }
  }

  return { runs, warm, categories };
}

async function main() {
  const { runs, warm, categories: selectedCats } = parseArgs();

  console.log('Detecting runtimes...');
  const runtimes = detectRuntimes();
  const available = Object.entries(runtimes).filter(([, v]) => v.available);

  console.log(`\nAvailable runtimes:`);
  for (const [name, info] of available) {
    const ver = info.version ? ` (${info.version})` : '';
    console.log(`  ${name}${ver}`);
  }
  console.log(`\nRuns per benchmark: ${runs}`);
  if (warm) console.log('ValueScript mode: warm start (with .vscache)');
  else console.log('ValueScript mode: cold start (--no-cache)');

  // Ensure .vscache exists for warm mode
  if (warm) {
    console.log('Priming .vscache...');
    try {
      execSync(`node ${join(ROOT, 'bin/valuescript.js')} -e '(+ 1 2)'`, {
        stdio: 'pipe', cwd: ROOT, timeout: 30_000
      });
    } catch (e) {
      console.error('Failed to prime cache:', e.message);
    }
  }

  const runtimeNames = available.map(([n]) => n);
  const catsToRun = selectedCats.length > 0
    ? selectedCats.filter(c => CATEGORIES[c])
    : Object.keys(CATEGORIES);

  if (selectedCats.length > 0) {
    const invalid = selectedCats.filter(c => !CATEGORIES[c]);
    if (invalid.length) console.warn(`Unknown categories: ${invalid.join(', ')}`);
  }

  // ── Startup benchmark (special: measures process launch overhead) ──

  if (catsToRun.includes('startup')) {
    console.log('\n  STARTUP TIME (full process: fork + load + eval + exit)');
    console.log('  ' + '═'.repeat(78));
    printHeader(runtimeNames);

    // Bare startup: just eval (+ 1 2)
    const startupResults = {};
    for (const [rt, info] of available) {
      process.stdout.write(`  timing ${rt}...`);
      const cmd = buildCmd(rt, info, '(+ 1 2)', warm);
      const times = timeCmd(cmd, runs);
      startupResults[rt] = calcStats(times);
      process.stdout.write(` ${fmtMs(startupResults[rt]?.med || 0n)}\n`);
    }
    printRow('eval (+ 1 2)', runtimeNames, startupResults);
    console.log('');

    // Also show valuescript cold vs warm if not in warm mode
    if (!warm) {
      console.log('  ValueScript cold vs warm start:');
      const coldCmd = buildCmd('valuescript', runtimes.valuescript, '(+ 1 2)', false);
      const warmCmd = `node ${join(ROOT, 'bin/valuescript.js')} -e '(+ 1 2)'`;

      // Prime cache
      try {
        execSync(warmCmd, { stdio: 'pipe', cwd: ROOT, timeout: 15_000 });
      } catch {}

      const coldTimes = timeCmd(coldCmd, runs);
      const warmTimes = timeCmd(warmCmd, runs);
      const coldStats = calcStats(coldTimes);
      const warmStats = calcStats(warmTimes);

      if (coldStats && warmStats) {
        console.log(`    cold: ${fmtMs(coldStats.med)} (median), ${fmtMs(coldStats.min)} (min)`);
        console.log(`    warm: ${fmtMs(warmStats.med)} (median), ${fmtMs(warmStats.min)} (min)`);
        const speedup = Number(coldStats.med) / Number(warmStats.med);
        console.log(`    speedup: ${speedup.toFixed(1)}x`);
      }
    }
  }

  // ── Category benchmarks ──

  for (const cat of catsToRun) {
    if (cat === 'startup') continue; // handled above

    const programs = CATEGORIES[cat];
    console.log(`\n  ${cat.toUpperCase()}`);
    console.log('  ' + '═'.repeat(78));
    printHeader(runtimeNames);

    for (const [benchName, program] of Object.entries(programs)) {
      const resultMap = {};

      for (const [rt, info] of available) {
        if (!isSupported(rt, benchName)) {
          resultMap[rt] = null;
          continue;
        }

        process.stdout.write(`  ${benchName} / ${rt}...`);
        const cmd = buildCmd(rt, info, program, warm);
        const times = timeCmd(cmd, runs);
        resultMap[rt] = calcStats(times);
        const med = resultMap[rt]?.med;
        process.stdout.write(` ${med ? fmtMs(med) : 'FAIL'}\r`);
        // Clear progress line
        process.stdout.write(' '.repeat(60) + '\r');
      }

      printRow(benchName, runtimeNames, resultMap);
    }
    console.log('');
  }

  // ── Summary ──

  console.log('\n  NOTES');
  console.log('  ' + '─'.repeat(78));
  console.log('  Times are FULL PROCESS (fork+load+eval+exit), not just eval.');
  console.log('  This measures what users experience: startup cost + computation.');
  console.log('  Lower is better. Ratio shows how much slower vs the fastest runtime.');
  console.log('  "—" means the benchmark is unsupported on that runtime.');
  if (!warm) {
    console.log('  ValueScript runs in cold-start mode (no .vscache). Use --warm for cached.');
  }
  console.log('');
}

main().catch(e => {
  console.error(e);
  process.exit(1);
});
