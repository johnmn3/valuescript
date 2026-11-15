#!/usr/bin/env node
/**
 * bench/run.mjs — Plan #21.12 Phase C
 *
 * High-water-mark + regression detector for the bench/ suite.
 *
 * Subcommands:
 *
 *   run [--bench <name>] [--out <json>]
 *       Run the (live) bench suite. Phase C ships an honest stub:
 *       reads either BENCH_DRY_RUN_RESULTS (path to a JSON file)
 *       or, with --bench, fabricates a single placeholder result
 *       with NaN ms (which `check` will refuse). Live wiring is a
 *       follow-up; Phase B is doing the real number-collection.
 *
 *   check --results <json> [--strict] [--junit <path>]
 *       Compare a results file against bench/HIGH_WATER.json.
 *       Default mode is **warn-only**: any regressions are logged
 *       to stderr but the command exits 0 so CI doesn't fail
 *       while threshold tuning is still being trusted (per Plan
 *       #21.12 Phase D guidance). Pass `--strict` to flip to
 *       fail-on-regression (exit 1) — for use when a release
 *       ships. `--junit <path>` writes a JUnit-style XML
 *       summary that standard CI runners can ingest.
 *       Always updates HIGH_WATER.json in place when a new run
 *       beats `best_ms`, and always appends to `trend`.
 *
 *   seed --results <json>
 *       First-time seeding. Take a results file and write its
 *       numbers into HIGH_WATER.json as initial best values.
 *       Used to flip `best_ms: null` placeholders to real numbers
 *       without triggering false-positive regressions.
 *
 *   threshold-set --bench <name> --pct <N>
 *       Set per-bench threshold override.
 *
 *   list [--fast]
 *       Print the watched bench keys (one per line). Diagnostic.
 *       With `--fast`, prints only the CI-fast-path subset (benches
 *       known or expected to run in ≤ 30 s on a standard CI runner;
 *       see FAST_BENCHES below).
 *
 * Results-file shape:
 *
 *   {
 *     "$commit":  "<sha>",         // optional
 *     "$date":    "YYYY-MM-DD",    // optional; defaults to today
 *     "<bench-key>": { "ms": <number> },
 *     ...
 *   }
 *
 * (Top-level `$`-prefixed keys are reserved metadata; everything
 * else is treated as a bench key. Unknown bench keys are reported
 * but don't fail `check` — they're just untracked.)
 *
 * NOTE: Threshold default is 15%, overridable per-bench via the
 * `threshold_pct` field. See bench/HIGH_WATER.json for current
 * values + per-entry `_rationale` annotations.
 */

import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join, resolve } from 'node:path';
import process from 'node:process';

const __dirname = dirname(fileURLToPath(import.meta.url));
const DEFAULT_HIGH_WATER = join(__dirname, 'HIGH_WATER.json');

// ─── CI fast-path allowlist (Plan #21.12 Phase D) ───────────────
//
// Benches whose median measured wall-clock is ≤ 30 s on a 4-core
// developer-class runner per `bench/RESULTS_2026-04-27.md`, plus
// benches that are *expected* to land in that band once their
// current breakage (MODULE_MISSING / RUNTIME_ERROR) is fixed.
// These are the keys the CI fast-path runs (Phase D wires this
// once `run` grows live invocation; Phase D today exposes the
// list so tooling can consume it).
//
// Excluded explicitly:
//   - `*.100M` and `*.1B` 1brc entries — too slow for every-PR CI.
//   - `1brc.solution.vs.10M` — measured at 28.5 s, too close to
//     the 30 s ceiling to be safe under load.
//   - `plb2.bedcov.vs` — measured `TIMED_OUT_30S` on this image.
//   - `router.large` — measured `TIMED_OUT_120S` on this image.
//   - Anything in INVENTORY's "probe-only" / "calibration" buckets.
//
// Border calls are biased toward exclusion: a CI run that
// surprises with a 60 s bench because of a bad day is worse than
// missing a regression that the nightly full run will catch.
export const FAST_BENCHES = Object.freeze([
  // 1brc — only the small inputs; large-input watch is nightly.
  '1brc.baseline.js.1M',
  '1brc.baseline.js.10M',
  '1brc.parallel_fast.js.1M',
  '1brc.parallel_fast.js.10M',
  '1brc.auto_1brc.vs.1M',
  '1brc.bench_parallel.vs.1M',
  '1brc.solution.vs.1M',
  '1brc.solution_slab.vs.1M',
  '1brc.solution_slab.vs.10M',
  '1brc.bench_xduce.vs.1M',
  '1brc.bench_xduce.vs.10M',
  // plb2 — three of four fit; bedcov is excluded.
  'plb2.matmul.vs',
  'plb2.nqueen.vs',
  'plb2.sudoku.vs',
  // slab — sub-second hot paths; tightest threshold.
  'slab.bench_alloc_single',
  'slab.bench_alloc_mixed',
  'slab.bench_sio_read',
  // languages — three short benches; large compare suite is nightly.
  'languages.fibonacci',
  'languages.loops',
  'languages.levenshtein',
  'languages.hello_world',
  // micro — fast smoke + per-op breakdown.
  'micro.collections',
  'micro.atom',
  'micro.reduce',
  'micro.transducer',
  // bench_vs_surface — cross-backend smoke.
  'bench_vs_surface.vs_js',
  'bench_vs_surface.vs_wasm',
  // router — only the small set; medium/large nightly.
  'router.small',
  // kostya — fast subset; json/primes nightly.
  'kostya.brainfuck',
  'kostya.matmul',
  'kostya.base64',
]);

export function isFastBench(key) {
  return FAST_BENCHES.includes(key);
}

// ─── arg parsing ────────────────────────────────────────────────

function parseArgs(argv) {
  const out = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith('--')) {
      const key = a.slice(2);
      const next = argv[i + 1];
      if (next === undefined || next.startsWith('--')) {
        out[key] = true;
      } else {
        out[key] = next;
        i++;
      }
    } else {
      out._.push(a);
    }
  }
  return out;
}

// ─── HIGH_WATER io ──────────────────────────────────────────────

function loadHighWater(path = DEFAULT_HIGH_WATER) {
  if (!existsSync(path)) {
    throw new Error(`HIGH_WATER.json not found at ${path}`);
  }
  const raw = readFileSync(path, 'utf8');
  const obj = JSON.parse(raw);
  if (obj.$schema_version !== 1) {
    throw new Error(
      `HIGH_WATER.json schema_version=${obj.$schema_version} not supported (expected 1)`,
    );
  }
  return obj;
}

function saveHighWater(obj, path = DEFAULT_HIGH_WATER) {
  // Stable, human-readable, 2-space indent + trailing newline.
  writeFileSync(path, JSON.stringify(obj, null, 2) + '\n');
}

function entryKeys(hw) {
  return Object.keys(hw).filter((k) => !k.startsWith('$'));
}

function defaultThreshold(hw) {
  return typeof hw.$default_threshold_pct === 'number'
    ? hw.$default_threshold_pct
    : 15;
}

function thresholdFor(hw, bench) {
  const e = hw[bench];
  if (e && typeof e.threshold_pct === 'number') return e.threshold_pct;
  return defaultThreshold(hw);
}

// ─── results io ─────────────────────────────────────────────────

function loadResults(path) {
  if (!path) throw new Error(`--results <json> required`);
  const full = resolve(path);
  if (!existsSync(full)) throw new Error(`results file not found: ${full}`);
  return JSON.parse(readFileSync(full, 'utf8'));
}

function resultEntries(results) {
  return Object.entries(results).filter(([k]) => !k.startsWith('$'));
}

function todayIso() {
  return new Date().toISOString().slice(0, 10);
}

// ─── check ──────────────────────────────────────────────────────

/**
 * Compare results vs HIGH_WATER. Returns:
 *   { regressions: [...], improvements: [...], untracked: [...],
 *     missing: [...], updatedHw: <hw obj> }
 *
 * Pure(ish): mutates a deep-cloned HW and returns the updated
 * copy; the caller decides whether to persist.
 */
export function checkResults(hw, results) {
  const updatedHw = JSON.parse(JSON.stringify(hw));
  const commit = results.$commit ?? null;
  const date = results.$date ?? todayIso();

  const regressions = [];
  const improvements = [];
  const untracked = [];
  const missing = [];

  const seen = new Set();

  for (const [bench, entry] of resultEntries(results)) {
    seen.add(bench);
    const hwEntry = updatedHw[bench];
    if (!hwEntry) {
      untracked.push(bench);
      continue;
    }
    const ms = entry?.ms;
    if (typeof ms !== 'number' || !Number.isFinite(ms) || ms <= 0) {
      regressions.push({
        bench,
        reason: `non-numeric ms: ${JSON.stringify(ms)}`,
      });
      continue;
    }

    // Always append to trend.
    hwEntry.trend.push({ ms, commit, date });

    if (hwEntry.best_ms == null) {
      // First real number — seed it but don't call it an improvement
      // and don't fail. (seed via `seed` for bulk init; here we accept
      // the case where one bench was added later.)
      hwEntry.best_ms = ms;
      hwEntry.best_commit = commit;
      hwEntry.best_date = date;
      continue;
    }

    const best = hwEntry.best_ms;
    const pct = thresholdFor(updatedHw, bench);
    const limit = best * (1 + pct / 100);
    if (ms > limit) {
      regressions.push({
        bench,
        best_ms: best,
        run_ms: ms,
        threshold_pct: pct,
        slowdown_pct: ((ms - best) / best) * 100,
      });
    } else if (ms < best) {
      improvements.push({
        bench,
        old_best_ms: best,
        new_best_ms: ms,
      });
      hwEntry.best_ms = ms;
      hwEntry.best_commit = commit;
      hwEntry.best_date = date;
    }
    // else: within band, no change.
  }

  for (const k of entryKeys(updatedHw)) {
    if (!seen.has(k)) missing.push(k);
  }

  return { regressions, improvements, untracked, missing, updatedHw };
}

/**
 * Render the check result as JUnit-style XML. CI runners (Jenkins,
 * GitLab, BuildKite, GitHub Actions with junit annotators) all
 * accept this shape. One <testcase> per HIGH_WATER entry that
 * appeared in `results`; regressions become <failure> children;
 * untracked + missing entries are reported as <skipped>.
 */
export function renderJUnitXml(out, results) {
  const date = results.$date ?? todayIso();
  const commit = results.$commit ?? '';
  const seenKeys = new Set([
    ...out.regressions.map((r) => r.bench),
    ...out.improvements.map((i) => i.bench),
  ]);
  for (const k of Object.keys(results)) {
    if (!k.startsWith('$')) seenKeys.add(k);
  }
  const cases = [...seenKeys].sort();
  const failures = out.regressions.length;
  const skipped = out.untracked.length;
  const testsuiteAttrs =
    `name="bench.run.check" tests="${cases.length}" ` +
    `failures="${failures}" skipped="${skipped}" ` +
    `timestamp="${date}T00:00:00" ` +
    (commit ? `hostname="${commit}" ` : '');
  const xmlEsc = (s) =>
    String(s)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  const lines = ['<?xml version="1.0" encoding="UTF-8"?>'];
  lines.push(`<testsuite ${testsuiteAttrs.trim()}>`);
  for (const bench of cases) {
    const reg = out.regressions.find((r) => r.bench === bench);
    const improv = out.improvements.find((i) => i.bench === bench);
    const untracked = out.untracked.includes(bench);
    if (reg) {
      const msg =
        reg.run_ms != null
          ? `${reg.run_ms.toFixed(2)}ms vs best ${reg.best_ms.toFixed(2)}ms ` +
            `(+${reg.slowdown_pct.toFixed(1)}%, threshold ${reg.threshold_pct}%)`
          : reg.reason;
      lines.push(`  <testcase classname="bench" name="${xmlEsc(bench)}">`);
      lines.push(
        `    <failure type="regression" message="${xmlEsc(msg)}">${xmlEsc(msg)}</failure>`,
      );
      lines.push(`  </testcase>`);
    } else if (untracked) {
      lines.push(`  <testcase classname="bench" name="${xmlEsc(bench)}">`);
      lines.push(`    <skipped message="untracked in HIGH_WATER"/>`);
      lines.push(`  </testcase>`);
    } else if (improv) {
      const msg =
        `improvement ${improv.old_best_ms.toFixed(2)}ms -> ` +
        `${improv.new_best_ms.toFixed(2)}ms`;
      lines.push(`  <testcase classname="bench" name="${xmlEsc(bench)}">`);
      lines.push(`    <system-out>${xmlEsc(msg)}</system-out>`);
      lines.push(`  </testcase>`);
    } else {
      lines.push(`  <testcase classname="bench" name="${xmlEsc(bench)}"/>`);
    }
  }
  lines.push('</testsuite>');
  return lines.join('\n') + '\n';
}

function cmdCheck(argv) {
  const args = parseArgs(argv);
  const hwPath = args.high_water || args['high-water'] || DEFAULT_HIGH_WATER;
  const strict = args.strict === true;
  const junitPath = typeof args.junit === 'string' ? args.junit : null;
  const hw = loadHighWater(hwPath);
  const results = loadResults(args.results);
  const out = checkResults(hw, results);

  const regressionTag = strict ? 'REGRESSION' : 'WARN';
  for (const r of out.regressions) {
    if (r.run_ms != null) {
      console.error(
        `${regressionTag} ${r.bench}: ${r.run_ms.toFixed(2)}ms vs best ${r.best_ms.toFixed(2)}ms ` +
          `(+${r.slowdown_pct.toFixed(1)}%, threshold ${r.threshold_pct}%)`,
      );
    } else {
      console.error(`${regressionTag} ${r.bench}: ${r.reason}`);
    }
  }
  for (const i of out.improvements) {
    console.log(
      `improvement ${i.bench}: ${i.old_best_ms.toFixed(2)}ms -> ${i.new_best_ms.toFixed(2)}ms`,
    );
  }
  for (const u of out.untracked) {
    console.log(`untracked (not in HIGH_WATER): ${u}`);
  }

  // Persist updated HW (best_* + trend) regardless of pass/fail.
  saveHighWater(out.updatedHw, hwPath);

  if (junitPath) {
    writeFileSync(resolve(junitPath), renderJUnitXml(out, results));
    console.log(`wrote junit ${junitPath}`);
  }

  if (out.regressions.length > 0) {
    if (strict) {
      console.error(`FAIL (strict): ${out.regressions.length} regression(s)`);
      process.exit(1);
    } else {
      console.error(
        `WARN-ONLY: ${out.regressions.length} regression(s) — pass --strict to fail`,
      );
      // exit 0 — warn-only default
    }
    return;
  }
  console.log(`OK: ${out.improvements.length} improvement(s), ${out.untracked.length} untracked`);
}

// ─── seed ───────────────────────────────────────────────────────

export function seedResults(hw, results) {
  const updatedHw = JSON.parse(JSON.stringify(hw));
  const commit = results.$commit ?? null;
  const date = results.$date ?? todayIso();
  const flipped = [];
  const skipped = [];
  for (const [bench, entry] of resultEntries(results)) {
    const hwEntry = updatedHw[bench];
    if (!hwEntry) {
      skipped.push({ bench, reason: 'untracked' });
      continue;
    }
    const ms = entry?.ms;
    if (typeof ms !== 'number' || !Number.isFinite(ms) || ms <= 0) {
      skipped.push({ bench, reason: `bad ms: ${ms}` });
      continue;
    }
    hwEntry.best_ms = ms;
    hwEntry.best_commit = commit;
    hwEntry.best_date = date;
    // seed also pushes a single trend entry so the history starts
    // somewhere real.
    hwEntry.trend.push({ ms, commit, date });
    flipped.push(bench);
  }
  return { updatedHw, flipped, skipped };
}

function cmdSeed(argv) {
  const args = parseArgs(argv);
  const hwPath = args.high_water || args['high-water'] || DEFAULT_HIGH_WATER;
  const hw = loadHighWater(hwPath);
  const results = loadResults(args.results);
  const out = seedResults(hw, results);
  saveHighWater(out.updatedHw, hwPath);
  console.log(`seeded ${out.flipped.length} bench(es); skipped ${out.skipped.length}`);
  for (const s of out.skipped) {
    console.log(`  skip ${s.bench}: ${s.reason}`);
  }
}

// ─── threshold-set ──────────────────────────────────────────────

function cmdThresholdSet(argv) {
  const args = parseArgs(argv);
  const hwPath = args.high_water || args['high-water'] || DEFAULT_HIGH_WATER;
  const hw = loadHighWater(hwPath);
  const bench = args.bench;
  const pct = Number(args.pct);
  if (!bench) throw new Error('--bench <name> required');
  if (!Number.isFinite(pct) || pct <= 0) throw new Error('--pct <N> must be positive number');
  if (!hw[bench]) throw new Error(`unknown bench: ${bench}`);
  hw[bench].threshold_pct = pct;
  saveHighWater(hw, hwPath);
  console.log(`set ${bench}.threshold_pct = ${pct}`);
}

// ─── run (stub) ─────────────────────────────────────────────────

function cmdRun(argv) {
  const args = parseArgs(argv);
  const out = args.out || null;

  const fixturePath = process.env.BENCH_DRY_RUN_RESULTS;
  let results;
  if (fixturePath) {
    results = JSON.parse(readFileSync(resolve(fixturePath), 'utf8'));
  } else if (args.bench) {
    // Honest stub: emit a placeholder shape so tooling that wants
    // to see the file format can. Emitting NaN here is intentional
    // — `check` will refuse it as a regression rather than silently
    // recording a fake number as a high-water mark.
    results = {
      $commit: null,
      $date: todayIso(),
      $note: 'bench/run.mjs stub: live wiring is a follow-up',
      [args.bench]: { ms: NaN },
    };
  } else {
    console.error(
      'bench/run.mjs run: live wiring is a follow-up to Phase C.\n' +
        'Set BENCH_DRY_RUN_RESULTS=<path/to/fixture.json> or pass --bench <name>.',
    );
    process.exit(2);
  }

  const text = JSON.stringify(results, null, 2) + '\n';
  if (out) {
    writeFileSync(resolve(out), text);
    console.log(`wrote ${out}`);
  } else {
    process.stdout.write(text);
  }
}

// ─── list ───────────────────────────────────────────────────────

function cmdList(argv) {
  const args = parseArgs(argv);
  const hw = loadHighWater();
  const all = entryKeys(hw);
  const filtered = args.fast === true ? all.filter(isFastBench) : all;
  for (const k of filtered) console.log(k);
}

// ─── dispatch ───────────────────────────────────────────────────

function main(argv) {
  const [sub, ...rest] = argv;
  switch (sub) {
    case 'run':
      return cmdRun(rest);
    case 'check':
      return cmdCheck(rest);
    case 'seed':
      return cmdSeed(rest);
    case 'threshold-set':
      return cmdThresholdSet(rest);
    case 'list':
      return cmdList(rest);
    case undefined:
    case 'help':
    case '--help':
    case '-h':
      console.log(
        [
          'usage: node bench/run.mjs <subcommand> [...args]',
          '',
          '  run [--bench <name>] [--out <json>]',
          '  check --results <json> [--high-water <json>] [--strict] [--junit <path>]',
          '         default = warn-only (regressions logged, exit 0).',
          '         --strict flips to fail-on-regression (exit 1).',
          '         --junit writes JUnit-style XML for CI ingestion.',
          '  seed  --results <json> [--high-water <json>]',
          '  threshold-set --bench <name> --pct <N>',
          '  list  [--fast]   --fast prints only the CI fast-path subset',
          '',
          'See bench/HIGH_WATER.json for watched benches and thresholds.',
        ].join('\n'),
      );
      return;
    default:
      console.error(`unknown subcommand: ${sub}`);
      process.exit(2);
  }
}

const isMain =
  import.meta.url === `file://${process.argv[1]}` ||
  process.argv[1] === fileURLToPath(import.meta.url);
if (isMain) {
  try {
    main(process.argv.slice(2));
  } catch (err) {
    console.error(`bench/run.mjs: ${err.message}`);
    process.exit(2);
  }
}
