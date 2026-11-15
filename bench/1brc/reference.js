#!/usr/bin/env node
/**
 * 1BRC reference implementation — provably correct, intentionally slow.
 *
 * Usage: node bench/1brc/reference.js <data-file>
 *    or: node bench/1brc/reference.js < measurements.txt
 */
import { readFileSync } from 'node:fs';

const file = process.argv[2] || '/dev/stdin';
const data = readFileSync(file, 'utf8');
const lines = data.split('\n');
const stats = new Map();

for (const line of lines) {
  if (!line) continue;
  const semi = line.indexOf(';');
  if (semi === -1) continue;
  const name = line.slice(0, semi);
  const temp = parseFloat(line.slice(semi + 1));
  let s = stats.get(name);
  if (!s) {
    s = { min: temp, max: temp, sum: temp, count: 1 };
    stats.set(name, s);
  } else {
    if (temp < s.min) s.min = temp;
    if (temp > s.max) s.max = temp;
    s.sum += temp;
    s.count++;
  }
}

// Sort alphabetically, format
const sorted = [...stats.entries()].sort((a, b) => a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0);
const parts = sorted.map(([name, s]) => {
  const mean = Math.round(s.sum / s.count * 10) / 10;
  return `${name}=${s.min.toFixed(1)}/${mean.toFixed(1)}/${s.max.toFixed(1)}`;
});
process.stdout.write('{' + parts.join(', ') + '}\n');
