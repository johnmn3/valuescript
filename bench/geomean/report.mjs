#!/usr/bin/env node
/**
 * report.mjs — per-bench table + suite geomean from a sitting runs file.
 *
 *   node bench/geomean/report.mjs bench/geomean/runs/<box>-<date>.json
 *
 * Rules (cohost.cljc dev/bench_report.clj shape): a bench enters the
 * geomean only with a VS number, a reference number, and agreeing
 * answers. Every other bench is named in the missing list with its
 * reason. Coverage is stated as "k of N benches in the geomean" —
 * benches are never silently dropped.
 *
 * ratio = vs-ms / ref-ms (< 1: VS faster). Published references are
 * cross-box numbers and are flagged per row; a geomean mixing kinds is
 * labelled with its composition.
 */
import fs from 'node:fs';

const file = process.argv[2];
if (!file) { console.error('usage: report.mjs <runs.json>'); process.exit(2); }
const sitting = JSON.parse(fs.readFileSync(file, 'utf8'));
const es = sitting.entries;

const fmt = x => x == null ? '—' : x >= 100 ? x.toFixed(0) : x >= 10 ? x.toFixed(1) : x.toFixed(2);
const counted = [], missing = [];
for (const e of es) {
  if (e.status === 'ok' && e.vsMs != null && e.refMs != null && e.agree === true && e.vsMs > 0 && e.refMs > 0) {
    counted.push({ ...e, ratio: e.vsMs / e.refMs });
  } else {
    missing.push(e);
  }
}
const geomean = xs => xs.length ? Math.exp(xs.reduce((a, r) => a + Math.log(r), 0) / xs.length) : null;

console.log(`# VS bench geomean — ${sitting.box}, ${sitting.date}`);
console.log(`VS @ ${sitting.vsCommit} · node ${sitting.node} · box: ${sitting.box}`);
console.log('VS ms are compile+run wall clock unless marked self-timed (bench-reported mean).\n');
console.log('| bench | size | VS ms | ref ms | ratio | ref kind |');
console.log('|---|---|---:|---:|---:|---|');
for (const e of counted) {
  console.log(`| ${e.id} | ${e.size} | ${fmt(e.vsMs)}${e.vsMsKind === 'self-timed' ? ' (self)' : ''} | ${fmt(e.refMs)} | ${e.ratio < 0.995 ? '×' + e.ratio.toFixed(2) : '×' + e.ratio.toFixed(1)} | ${e.refKind} |`);
}
const g = geomean(counted.map(e => e.ratio));
const sameSitting = counted.filter(e => e.refKind === 'same-sitting').length;
console.log(`\n**Suite geomean: ${g ? '×' + g.toFixed(2) : '—'}** over ${counted.length} benches ` +
  `(${sameSitting} same-sitting refs, ${counted.length - sameSitting} published refs).`);
console.log(`**Coverage: ${counted.length} of ${es.length} benches in the geomean.**\n`);

if (missing.length) {
  console.log('## Not in the geomean (named, with reason)');
  for (const e of missing) {
    const why = (e.vsMs === 0 || e.refMs === 0) ? 'a side timed 0 ms — not a measurement, excluded'
      : e.status === 'blocked' ? `blocked: ${e.note}`
      : e.status === 'no-reference' ? `no reference: ${e.note}`
      : e.status === 'disagree' ? `answers disagree (vs ${e.value} vs ref ${e.refValue})`
      : e.status === 'missing' ? `missing: ${e.note}`
      : e.status === 'timeout' ? `timed out in this sitting`
      : e.status === 'failed' ? `failed: ${e.note}`
      : e.status === 'ref-failed' ? `reference failed: ${e.note}`
      : e.status;
    console.log(`- ${e.id} — ${why}`);
  }
}

const bySuite = {};
for (const e of counted) (bySuite[e.suite] ??= []).push(e.ratio);
console.log('\n## Per-suite geomeans (counted benches only)');
for (const [s, rs] of Object.entries(bySuite)) {
  console.log(`- ${s}: ×${geomean(rs).toFixed(2)} over ${rs.length} benches`);
}
