#!/usr/bin/env node
/**
 * jsref.mjs — the JavaScript reference of record for the 1BRC lanes (perf-1brc 2026-10-18, re-written for
 * perf-1brc-revive 2026-10-24 because the Oct 18 copy lived outside the tree).
 *
 * The parallel_fast.js algorithm (FNV-1a over the name bytes, a flat open-addressing table, integer tenths) with
 * fs range reads in place of the eve.atom native mmap addon (absent from this tree), VS-exact output semantics
 * (the bench's format: `{name=min/mean/max, ...}` then `stations=N`; the mean is round-div — round half away
 * from zero — over integer tenths, exactly as bench_parallel_wasm.vs computes it), and the bench's chunk rule
 * (a chunk past the first starts at the line after the first newline at or after start-1; a row belongs to the
 * chunk its first byte is in). Unlike the VS table it matches on the full name bytes, not (hash, length):
 * an independent reference, not a port.
 *
 *   node jsref.mjs <file> [--workers N] [--inline] [--dump]   --inline: run the chunks on the main thread (the serial
 *                                                       number); otherwise one worker_thread per chunk; --dump: the
 *                                                       orchestrator's exact per-station form (name|min|sum|max|count)
 * stderr at exit: `jsref: wall_ms=W workers=N rows=R`.
 */
import { openSync, readSync, closeSync, statSync } from 'node:fs';
import { Worker, isMainThread, parentPort, workerData } from 'node:worker_threads';
import { fileURLToPath } from 'node:url';

const TABLE_SIZE = 4096, TABLE_MASK = TABLE_SIZE - 1;
const F = 6; // slot: hash, min, max, count, nameOff, nameLen
const TAIL = 256; // a row that starts before `end` may run past it (name ≤ 100 B + ';' + 5 + '\n')

function processRange(file, start, end) {
  const fd = openSync(file, 'r');
  const rstart = start > 0 ? start - 1 : 0;
  const size = statSync(file).size;
  const rend = Math.min(size, end + TAIL);
  const buf = Buffer.allocUnsafe(rend - rstart);
  let got = 0;
  while (got < buf.length) {
    const n = readSync(fd, buf, got, buf.length - got, rstart + got);
    if (n <= 0) break;
    got += n;
  }
  closeSync(fd);
  const base = rstart; // buf[i - base] is file byte i
  const table = new Int32Array(TABLE_SIZE * F);
  const sums = new Float64Array(TABLE_SIZE);
  const names = Buffer.allocUnsafe(128 * TABLE_SIZE);
  let nameTop = 0;
  let rows = 0;
  let pos;
  if (start > 0) {
    let i = start - 1;
    while (i < end && buf[i - base] !== 10) i++;
    pos = i + 1;
  } else pos = start;
  while (pos < end) {
    const lstart = pos;
    let p = pos, h = 0x811c9dc5;
    let b;
    while ((b = buf[p - base]) !== 0x3B) { h = Math.imul(h ^ b, 0x01000193) >>> 0; p++; }
    const namelen = p - lstart;
    let tp = p + 1;
    const neg = buf[tp - base] === 0x2D;
    if (neg) tp++;
    const d1 = buf[tp - base] - 0x30;
    tp++;
    const twodig = buf[tp - base] !== 0x2E;
    let val = twodig ? d1 * 100 + (buf[tp - base] - 0x30) * 10 + (buf[tp + 2 - base] - 0x30)
                     : d1 * 10 + (buf[tp + 1 - base] - 0x30);
    const temp = neg ? -val : val;
    const nl = tp + (twodig ? 3 : 2);
    let idx = h & TABLE_MASK;
    for (;;) {
      const s = idx * F;
      const cnt = table[s + 3];
      if (cnt === 0) {
        table[s] = h | 0; table[s + 1] = temp; table[s + 2] = temp; table[s + 3] = 1;
        table[s + 4] = nameTop; table[s + 5] = namelen;
        buf.copy(names, nameTop, lstart - base, p - base);
        nameTop += namelen;
        sums[idx] = temp;
        break;
      }
      if (table[s] === (h | 0) && table[s + 5] === namelen && names.compare(buf, lstart - base, p - base, table[s + 4], table[s + 4] + namelen) === 0) {
        if (temp < table[s + 1]) table[s + 1] = temp;
        if (temp > table[s + 2]) table[s + 2] = temp;
        sums[idx] += temp;
        table[s + 3] = cnt + 1;
        break;
      }
      idx = (idx + 1) & TABLE_MASK;
    }
    rows++;
    pos = nl + 1;
  }
  const out = [];
  for (let i = 0; i < TABLE_SIZE; i++) {
    const s = i * F;
    if (table[s + 3] > 0) {
      out.push([names.toString('utf8', table[s + 4], table[s + 4] + table[s + 5]), table[s + 1], sums[i], table[s + 2], table[s + 3]]);
    }
  }
  return { out, rows };
}

function fmtTenths(v) {
  const neg = v < 0, a = neg ? -v : v;
  return (neg ? '-' : '') + Math.floor(a / 10) + '.' + (a % 10);
}
function roundDiv(a, b) {
  const neg = a < 0; const aa = neg ? -a : a;
  const q = Math.floor((aa + Math.floor(b / 2)) / b);
  return neg ? -q : q;
}

if (isMainThread) {
  const args = process.argv.slice(2);
  let file = null, workers = 1, inline = false, dump = false;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--workers') workers = parseInt(args[++i], 10);
    else if (args[i] === '--inline') inline = true;
    else if (args[i] === '--dump') dump = true;
    else if (args[i] === '--') continue;
    else file = args[i];
  }
  if (!file) { console.error('usage: jsref.mjs <file> [--workers N] [--inline]'); process.exit(2); }
  const t0 = performance.now();
  const len = statSync(file).size;
  const cs = Math.ceil(len / workers);
  const ranges = [];
  for (let i = 0; i < workers; i++) {
    const s = i * cs, e = Math.min((i + 1) * cs, len);
    if (s < len) ranges.push([s, e]);
  }
  const results = inline
    ? Promise.resolve(ranges.map(([s, e]) => processRange(file, s, e)))
    : Promise.all(ranges.map(([s, e]) => new Promise((res, rej) => {
        const w = new Worker(fileURLToPath(import.meta.url), { workerData: { file, s, e } });
        w.once('message', res); w.once('error', rej);
      })));
  results.then((parts) => {
    const m = new Map();
    let rows = 0;
    for (const { out, rows: r } of parts) {
      rows += r;
      for (const [name, mn, sm, mx, cnt] of out) {
        const s = m.get(name);
        if (s) { if (mn < s[0]) s[0] = mn; s[1] += sm; if (mx > s[2]) s[2] = mx; s[3] += cnt; }
        else m.set(name, [mn, sm, mx, cnt]);
      }
    }
    if (dump) {
      // the orchestrator's exact form (run_slices.py): name|min|sum|max|count in integer tenths, one line a station
      const lines = [...m.entries()].sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0))
        .map(([name, s]) => `${name}|${s[0]}|${s[1]}|${s[2]}|${s[3]}`);   // sorted by NAME, as bench_dump.vs sorts its keys
      process.stdout.write(lines.join('\n') + '\n');
    } else {
      const entries = [...m.entries()].map(([name, s]) => `${name}=${fmtTenths(s[0])}/${fmtTenths(roundDiv(s[1], s[3]))}/${fmtTenths(s[2])}`);
      entries.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
      process.stdout.write('{' + entries.join(', ') + '}\n' + 'stations=' + m.size + '\n');
    }
    process.stderr.write(`jsref: wall_ms=${(performance.now() - t0).toFixed(0)} workers=${ranges.length} rows=${rows}\n`);
  });
} else {
  const { file, s, e } = workerData;
  parentPort.postMessage(processRange(file, s, e));
}
