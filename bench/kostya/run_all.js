#!/usr/bin/env node
/**
 * Run all kostya benchmarks standalone (no TCP measurement harness).
 *
 * Measures wall-clock time and peak RSS for each benchmark.
 * Generates test data if /tmp/1.json doesn't exist.
 *
 * Usage:
 *   node bench/kostya/run_all.js              # all benchmarks
 *   node bench/kostya/run_all.js json         # single benchmark
 *   node bench/kostya/run_all.js json primes  # multiple benchmarks
 */
import { execSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '../..');

// ---------------------------------------------------------------------------
// Test data
// ---------------------------------------------------------------------------
if (!fs.existsSync('/tmp/1.json')) {
  console.log('Generating /tmp/1.json...');
  execSync(`node ${path.join(__dirname, 'generate_data.js')}`, { stdio: 'inherit' });
}

// ---------------------------------------------------------------------------
// Benchmark definitions
// ---------------------------------------------------------------------------
const benchmarks = {
  json: {
    label: 'JSON (typed)',
    cmd: ['node', path.join(__dirname, 'json.js')],
  },
  'json-heap': {
    label: 'JSON (heap)',
    cmd: ['node', path.join(__dirname, 'json.js'), 'heap'],
  },
  'json-slab': {
    label: 'JSON (slab)',
    cmd: ['node', path.join(__dirname, 'json.js'), 'slab'],
  },
  brainfuck: {
    label: 'Brainfuck',
    cmd: ['node', path.join(__dirname, 'brainfuck.js'), path.join(__dirname, 'data/bench.b')],
    env: { QUIET: '1' },
  },
  base64: {
    label: 'Base64',
    cmd: ['node', path.join(__dirname, 'base64.js')],
  },
  matmul: {
    label: 'Matmul (1500)',
    cmd: ['node', path.join(__dirname, 'matmul.js'), '1500'],
  },
  primes: {
    label: 'Primes',
    cmd: ['node', path.join(__dirname, 'primes.js')],
  },
  'primes-slab': {
    label: 'Primes (slab)',
    cmd: ['node', path.join(__dirname, 'primes.js'), 'slab'],
  },
};

// ---------------------------------------------------------------------------
// Run
// ---------------------------------------------------------------------------
const selected = process.argv.slice(2);
const toRun = selected.length > 0
  ? Object.entries(benchmarks).filter(([k]) => selected.includes(k))
  : Object.entries(benchmarks);

if (toRun.length === 0) {
  console.error('No matching benchmarks. Available:', Object.keys(benchmarks).join(', '));
  process.exit(1);
}

console.log();
console.log('  kostya/benchmarks — ValueScript');
console.log('  ' + '─'.repeat(60));
console.log('  ' + 'benchmark'.padEnd(25) + 'time (s)'.padStart(12) + '  RSS (MB)'.padStart(12));
console.log('  ' + '─'.repeat(60));

for (const [name, bench] of toRun) {
  const env = { ...process.env, ...(bench.env || {}) };
  const t0 = process.hrtime.bigint();
  const result = spawnSync(bench.cmd[0], bench.cmd.slice(1), {
    cwd: root,
    env,
    stdio: ['ignore', 'pipe', 'pipe'],
    maxBuffer: 256 * 1024 * 1024,
  });
  const elapsed = Number(process.hrtime.bigint() - t0) / 1e9;

  if (result.status !== 0) {
    const stderr = result.stderr?.toString().trim();
    console.log(`  ${bench.label.padEnd(25)} FAILED`);
    if (stderr) console.log(`    ${stderr.split('\n')[0]}`);
    continue;
  }

  // maxrss is in KB on Linux
  const rss = (result.maxrss || 0) > 0
    ? ((result.maxrss || 0) / 1024).toFixed(1)
    : '?';

  console.log(
    `  ${bench.label.padEnd(25)}` +
    `${elapsed.toFixed(3).padStart(12)}` +
    `${rss.padStart(12)}`
  );
}

console.log('  ' + '─'.repeat(60));
console.log();
