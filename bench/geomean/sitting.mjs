#!/usr/bin/env node
/**
 * sitting.mjs — run one bench sitting and write a runs file.
 *
 *   node bench/geomean/sitting.mjs [--box NAME] [--suite plb2] [--only id,id]
 *                                  [--timeout-ms 600000] [--out FILE]
 *
 * Output: bench/geomean/runs/<box>-<YYYY-MM-DD>.json
 *   { box, date, vsCommit, node, entries: [ {id, suite, size, status,
 *     vsMs, vsWallMs, refMs, refKind, refSource, value, refValue,
 *     agree, note} ] }
 *
 * Rules (adapted from cohost.cljc dev/bench_report.clj): an entry earns a
 * ratio in report.mjs only when both sides ran and the answer tokens
 * agree. Everything else is recorded here with its status/reason —
 * missing is a recorded state, never an absence.
 *
 * VS times are `vs run` wall clock (compile + run) unless the bench
 * self-times (jolt `mean: X ms`, languages harness CSV mean), in which
 * case vsMs is the self-timed figure and vsWallMs keeps the wall clock.
 */
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { entries as baseEntries, joltPublishedSource } from './registry.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '../..');
const args = process.argv.slice(2);
const opt = (name, dflt) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : dflt;
};
const box = opt('--box', process.env.BENCH_BOX || 'unknown-box');
const suiteFilter = opt('--suite', null);
const only = opt('--only', null)?.split(',') ?? null;
const timeoutMs = parseInt(opt('--timeout-ms', '600000'), 10);
const date = new Date().toISOString().slice(0, 10);
const outFile = opt('--out', path.join(here, 'runs', `${box}-${date}.json`));

// ---- jolt entries from the published scorecard -------------------------
function joltEntries() {
  const md = fs.readFileSync(path.join(root, 'bench/jolt/UPSTREAM-README.md'), 'utf8');
  const rows = [];
  for (const line of md.split('\n')) {
    const m = line.match(/^\| `([^`]+)` \| \*\*[\d.]+×\*\* \| ([\d.]+) \| ([\d.]+) \|/);
    if (m) rows.push({ name: m[1], joltMs: parseFloat(m[2]), jvmMs: parseFloat(m[3]) });
  }
  return rows.map(({ name, jvmMs }) => {
    const file = `bench/jolt/${name.replace(/-/g, '_')}.clj`;
    return {
      id: `jolt/${name}`, suite: 'jolt', size: 'upstream default (self-timed mean)',
      vs: ['./bin/vs', 'run', file],
      ref: { publishedMs: jvmMs, publishedSource: joltPublishedSource },
      value: 'jolt-mean',
      fileExists: fs.existsSync(path.join(root, file)),
    };
  });
}

const all = [...baseEntries, ...joltEntries()];
const selected = all.filter(e =>
  (!suiteFilter || e.suite === suiteFilter) && (!only || only.includes(e.id)));

// ---- data fixtures ------------------------------------------------------
function ensureData(e) {
  if (e.needsData && !fs.existsSync('/tmp/1.json')) {
    run('node', ['bench/kostya/generate_data.js'], 300000);
  }
  if (e.needs1brcData && !fs.existsSync('/tmp/1brc_1m.txt')) {
    run('node', ['bench/1brc/generate.js', '--rows', '1000000', '--output', '/tmp/1brc_1m.txt'], 300000);
  }
}

function run(cmd, argv, timeout) {
  const t0 = process.hrtime.bigint();
  const r = spawnSync(cmd, argv, {
    cwd: root, timeout, maxBuffer: 512 * 1024 * 1024,
    env: { ...process.env, PATH: `/home/hatch/.local/bin:${process.env.PATH}` },
    encoding: 'utf8',
  });
  const wallMs = Number(process.hrtime.bigint() - t0) / 1e6;
  return { wallMs, status: r.status, error: r.error?.code ?? null, stdout: r.stdout ?? '', stderr: (r.stderr ?? '').slice(0, 400) };
}

function token(mode, stdout) {
  const lines = stdout.split('\n').filter(l => l.trim() !== '');
  switch (mode) {
    case 'first-line': return lines[0]?.trim() ?? null;
    case 'stdout-md5': return createHash('md5').update(stdout).digest('hex');
    case 'csv-result': return lines[0]?.split(',').pop()?.trim() ?? null;
    case 'jolt-mean': {
      const res = stdout.match(/result\s+(-?[\d.]+)/);
      return res ? res[1] : null;
    }
    default: return null;
  }
}

function selfTimedMs(e, stdout) {
  if (e.vsMsFromStdout === 'csv-mean' || e.value === 'jolt-mean') {
    if (e.value === 'jolt-mean') {
      const m = stdout.match(/mean:\s*([\d.]+)\s*ms/);
      return m ? parseFloat(m[1]) : null;
    }
    const first = stdout.split('\n')[0]?.split(',')[0];
    const v = parseFloat(first);
    return Number.isFinite(v) ? v : null;
  }
  return null;
}

// ---- run the sitting ----------------------------------------------------
const vsCommit = spawnSync('git', ['rev-parse', 'HEAD'], { cwd: root, encoding: 'utf8' }).stdout.trim();
const results = [];

// Write the runs file after every entry: a killed sitting keeps its data.
function writeOut() {
  fs.mkdirSync(path.dirname(outFile), { recursive: true });
  fs.writeFileSync(outFile, JSON.stringify({
    box, date, vsCommit, node: process.version, entries: results,
  }, null, 2) + '\n');
}

for (const e of selected) {
  const rec = { id: e.id, suite: e.suite, size: e.size ?? '', note: e.note ?? null };
  console.log(`== ${e.id}`);
  if (e.blocked) {
    rec.status = 'blocked'; rec.note = e.blocked;
    results.push(rec); writeOut(); continue;
  }
  if (e.fileExists === false) {
    rec.status = 'missing'; rec.note = 'bench file not present in bench/jolt (scorecard row without a file)';
    results.push(rec); writeOut(); continue;
  }
  ensureData(e);
  const vsRun = run(e.vs[0], [...e.vs.slice(1)], timeoutMs);
  rec.vsWallMs = Math.round(vsRun.wallMs);
  rec.vsStderr = vsRun.status !== 0 ? vsRun.stderr : null;
  if (vsRun.status !== 0) {
    rec.status = vsRun.error === 'ETIMEDOUT' || vsRun.wallMs >= timeoutMs ? 'timeout' : 'failed';
    rec.note = `vs run exited ${vsRun.status}`;
    results.push(rec); writeOut(); continue;
  }
  const selfMs = selfTimedMs(e, vsRun.stdout);
  if (selfMs === 0) {
    rec.status = 'failed'; rec.note = 'self-timed mean was 0 ms (not a measurement)';
    rec.vsMs = 0; rec.vsMsKind = 'self-timed';
    rec.value = token(e.value, vsRun.stdout);
    results.push(rec); writeOut(); continue;
  }
  rec.vsMs = selfMs ?? Math.round(vsRun.wallMs);
  rec.vsMsKind = selfMs ? 'self-timed' : 'wall (compile+run)';
  rec.value = token(e.value, vsRun.stdout);

  if (!e.ref) {
    rec.status = 'no-reference'; rec.note = e.missingReason ?? 'no reference';
    results.push(rec); writeOut(); continue;
  }
  if (e.ref.run) {
    const refRun = run(e.ref.run[0], [...e.ref.run.slice(1)], timeoutMs);
    rec.refWallMs = Math.round(refRun.wallMs);
    if (refRun.status !== 0) {
      rec.status = 'ref-failed'; rec.note = `reference exited ${refRun.status}`;
      results.push(rec); writeOut(); continue;
    }
    rec.refMs = Math.round(refRun.wallMs);
    rec.refKind = 'same-sitting';
    rec.refValue = token(e.value, refRun.stdout);
  } else {
    rec.refMs = e.ref.publishedMs;
    rec.refKind = 'published';
    rec.refSource = e.ref.publishedSource;
    rec.refValue = e.expectValue ?? null;
  }
  // agreement: explicit expectValue, else vs token vs ref token, else rc0.
  if (e.expectValue != null) rec.agree = rec.value === e.expectValue;
  else if (rec.refValue != null && rec.value != null) rec.agree = rec.value === rec.refValue;
  else if (e.value === 'rc0' || e.value === 'jolt-mean') rec.agree = true; // self-verifying: clean run is the check
  else rec.agree = null;
  rec.status = rec.agree === false ? 'disagree' : 'ok';
  results.push(rec); writeOut();
}

console.log(`\nwrote ${outFile} (${results.length} entries)`);
