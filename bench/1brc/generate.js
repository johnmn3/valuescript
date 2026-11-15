#!/usr/bin/env node
/**
 * 1BRC data generator.
 *
 * Usage: node bench/1brc/generate.js [--rows N] [--output path]
 *
 * Default: 1,000,000 rows to stdout.
 */
import { STATIONS } from './stations.js';
import { createWriteStream } from 'node:fs';

const args = process.argv.slice(2);
let rows = 1_000_000;
let output = null;

for (let i = 0; i < args.length; i++) {
  if (args[i] === '--rows' && args[i+1]) { rows = parseInt(args[++i], 10); }
  if (args[i] === '--output' && args[i+1]) { output = args[++i]; }
}

const out = output ? createWriteStream(output) : process.stdout;
const stationCount = STATIONS.length;

// Box-Muller Gaussian
function gaussian(mean, stddev) {
  const u1 = Math.random();
  const u2 = Math.random();
  const z = Math.sqrt(-2 * Math.log(u1)) * Math.cos(2 * Math.PI * u2);
  return mean + stddev * z;
}

function roundTemp(t) {
  // Clamp to -99.9..99.9, round to 1 decimal
  t = Math.max(-99.9, Math.min(99.9, t));
  return (Math.round(t * 10) / 10).toFixed(1);
}

// Stream in chunks to avoid backpressure issues
const CHUNK_SIZE = 10_000;
let written = 0;

function writeChunk() {
  let ok = true;
  while (written < rows && ok) {
    const end = Math.min(written + CHUNK_SIZE, rows);
    let buf = '';
    for (let i = written; i < end; i++) {
      const st = STATIONS[(Math.random() * stationCount) | 0];
      buf += st.name + ';' + roundTemp(gaussian(st.meanTemp, 10)) + '\n';
    }
    written = end;
    ok = out.write(buf);
  }
  if (written < rows) {
    out.once('drain', writeChunk);
  } else if (output) {
    out.end();
  }
}

writeChunk();
