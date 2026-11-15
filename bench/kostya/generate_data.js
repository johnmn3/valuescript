#!/usr/bin/env node
/**
 * Generate test data for kostya/benchmarks.
 *
 * Produces /tmp/1.json — a ~115 MB JSON document with 524,288 coordinate
 * objects, matching the format from kostya's generate_json.rb.
 *
 * Usage: node bench/kostya/generate_data.js
 */
import fs from 'node:fs';

const COUNT = 524288;
const OUTPUT = '/tmp/1.json';

function randomName() {
  const chars = 'abcdefghijklmnopqrstuvwxyz';
  let name = '';
  for (let i = 0; i < 6; i++) {
    name += chars[Math.floor(Math.random() * chars.length)];
  }
  return name + ' ' + Math.floor(Math.random() * 10000);
}

console.log(`Generating ${COUNT} coordinates to ${OUTPUT}...`);
const t0 = Date.now();

// Stream-write to avoid holding the entire string in memory
const fd = fs.openSync(OUTPUT, 'w');
fs.writeSync(fd, '{\n  "coordinates": [\n');

for (let i = 0; i < COUNT; i++) {
  const obj = {
    x: Math.random() * -1e-29,
    y: Math.random() * 1e31,
    z: Math.random(),
    name: randomName(),
    opts: { '1': [1, true] },
  };
  const prefix = i === 0 ? '    ' : ',\n    ';
  fs.writeSync(fd, prefix + JSON.stringify(obj));
}

fs.writeSync(fd, '\n  ],\n  "info": "some info"\n}\n');
fs.closeSync(fd);

const size = fs.statSync(OUTPUT).size;
const elapsed = ((Date.now() - t0) / 1000).toFixed(1);
console.log(`Done: ${(size / 1048576).toFixed(1)} MB in ${elapsed}s`);
