#!/usr/bin/env node
/**
 * 1BRC parallel mmap implementation.
 *
 * Usage: node bench/1brc/parallel.js <data-file> [--workers N]
 *
 * Mmap's the file, partitions across N workers (default: CPU count - 1),
 * each worker scans its byte range and builds a local hash map, main
 * thread merges results.
 */
import { statSync } from 'node:fs';
import { Worker, isMainThread, parentPort, workerData } from 'node:worker_threads';
import { cpus } from 'node:os';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { resolve, dirname } from 'node:path';

if (isMainThread) {
  // ── Main thread ──────────────────────────────────────────────────
  const args = process.argv.slice(2);
  let file = null;
  let numWorkers = Math.max(1, cpus().length - 1);

  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--workers' && args[i+1]) { numWorkers = parseInt(args[++i], 10); }
    else if (!args[i].startsWith('-')) { file = args[i]; }
  }
  if (!file) { console.error('Usage: node parallel.js <data-file> [--workers N]'); process.exit(1); }

  const t0 = performance.now();
  const fileSize = statSync(file).size;

  // Partition file into byte ranges. Each worker adjusts its start to
  // the nearest newline.
  const chunkSize = Math.ceil(fileSize / numWorkers);
  const ranges = [];
  for (let i = 0; i < numWorkers; i++) {
    const start = i * chunkSize;
    const end = Math.min((i + 1) * chunkSize, fileSize);
    if (start < fileSize) ranges.push({ start, end });
  }

  // Spawn workers
  const thisFile = fileURLToPath(import.meta.url);
  const workerPromises = ranges.map(range =>
    new Promise((resolve, reject) => {
      const w = new Worker(thisFile, {
        workerData: { file, ...range, fileSize },
      });
      w.on('message', resolve);
      w.on('error', reject);
    })
  );

  const workerResults = await Promise.all(workerPromises);
  const tWorkers = performance.now();

  // Merge: combine all worker maps
  const merged = new Map();
  for (const result of workerResults) {
    for (const [name, s] of Object.entries(result)) {
      const existing = merged.get(name);
      if (!existing) {
        merged.set(name, { min: s.min, max: s.max, sum: s.sum, count: s.count });
      } else {
        if (s.min < existing.min) existing.min = s.min;
        if (s.max > existing.max) existing.max = s.max;
        existing.sum += s.sum;
        existing.count += s.count;
      }
    }
  }

  // Format output
  const sorted = [...merged.entries()].sort((a, b) => a[0] < b[0] ? -1 : 1);
  const parts = sorted.map(([name, s]) => {
    const min = s.min.toFixed(1);
    const max = s.max.toFixed(1);
    const mean = (Math.round(s.sum / s.count * 10) / 10).toFixed(1);
    return `${name}=${min}/${mean}/${max}`;
  });
  process.stdout.write('{' + parts.join(', ') + '}\n');

  const elapsed = performance.now() - t0;
  process.stderr.write(`parallel: ${elapsed.toFixed(0)}ms (workers: ${(tWorkers - t0).toFixed(0)}ms, merge: ${(elapsed - (tWorkers - t0)).toFixed(0)}ms, ${ranges.length} workers)\n`);

} else {
  // ── Worker thread ────────────────────────────────────────────────
  const { file, start, end, fileSize } = workerData;

  // Mmap the file (each worker mmaps independently — OS deduplicates pages)
  const req = createRequire(import.meta.url);
  const path = req('node:path');
  const ngb = req('node-gyp-build');
  const eveAtomDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..', 'eve.atom');
  const native = ngb(eveAtomDir);
  const buf = native.open(file, fileSize);

  // Adjust start to nearest newline (skip partial first line)
  let pos = start;
  if (pos > 0) {
    while (pos < end && buf[pos] !== 0x0A) pos++;
    if (pos < end) pos++; // skip the \n itself
  }

  // Process lines
  const stats = Object.create(null); // plain object, no prototype

  while (pos < end) {
    // Find semicolon
    let semi = pos;
    while (semi < end && buf[semi] !== 0x3B) semi++;
    if (semi >= end) break;

    // Station name
    const name = buf.toString('utf8', pos, semi);

    // Parse temperature
    let tPos = semi + 1;
    const temp = parseTemperature(buf, tPos);

    // Advance past newline
    while (tPos < end && buf[tPos] !== 0x0A) tPos++;
    pos = tPos + 1;

    // Update stats
    let s = stats[name];
    if (!s) {
      stats[name] = { min: temp, max: temp, sum: temp, count: 1 };
    } else {
      if (temp < s.min) s.min = temp;
      if (temp > s.max) s.max = temp;
      s.sum += temp;
      s.count++;
    }
  }

  parentPort.postMessage(stats);
}

function parseTemperature(buf, pos) {
  // Input: X.X, -X.X, XX.X, or -XX.X (always 1 decimal)
  let neg = false;
  if (buf[pos] === 0x2D) { neg = true; pos++; }
  let val = buf[pos] - 0x30;
  pos++;
  if (buf[pos] !== 0x2E) { // '.'
    val = val * 10 + (buf[pos] - 0x30);
    pos++;
  }
  pos++; // skip '.'
  val = val * 10 + (buf[pos] - 0x30);
  const result = neg ? -val : val;
  return result / 10; // return as float to match reference rounding
}
