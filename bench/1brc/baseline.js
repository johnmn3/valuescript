#!/usr/bin/env node
/**
 * 1BRC baseline — naive single-threaded Node.js solution.
 *
 * Usage: node bench/1brc/baseline.js <data-file>
 *
 * Uses readFileSync + line split + JS Map. No slab, no workers, no mmap.
 * Establishes the performance floor.
 */
import { readFileSync } from 'node:fs';

const file = process.argv[2];
if (!file) { console.error('Usage: node baseline.js <data-file>'); process.exit(1); }

const t0 = performance.now();

const data = readFileSync(file);
const stats = new Map();

// Parse as bytes to avoid UTF-8 decode overhead
let lineStart = 0;
for (let i = 0; i < data.length; i++) {
  if (data[i] === 0x0A) { // \n
    // Find semicolon
    let semi = lineStart;
    while (semi < i && data[semi] !== 0x3B) semi++;
    if (semi === i) { lineStart = i + 1; continue; }

    const name = data.toString('utf8', lineStart, semi);

    // Parse temperature as float (match reference rounding)
    const temp = parseFloat(data.toString('utf8', semi + 1, i));

    let s = stats.get(name);
    if (!s) {
      stats.set(name, { min: temp, max: temp, sum: temp, count: 1 });
    } else {
      if (temp < s.min) s.min = temp;
      if (temp > s.max) s.max = temp;
      s.sum += temp;
      s.count++;
    }
    lineStart = i + 1;
  }
}

const elapsed = performance.now() - t0;

// Format output
const sorted = [...stats.entries()].sort((a, b) => a[0] < b[0] ? -1 : 1);
const parts = sorted.map(([name, s]) => {
  const min = s.min.toFixed(1);
  const max = s.max.toFixed(1);
  const mean = (Math.round(s.sum / s.count * 10) / 10).toFixed(1);
  return `${name}=${min}/${mean}/${max}`;
});
process.stdout.write('{' + parts.join(', ') + '}\n');
process.stderr.write(`baseline: ${elapsed.toFixed(0)}ms\n`);
