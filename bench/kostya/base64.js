#!/usr/bin/env node
/**
 * kostya/benchmarks — Base64 encode/decode (ValueScript entry).
 *
 * Encodes and decodes a 128KB buffer 8192 times each.
 * Uses Node.js Buffer base64 — same as the stock entry.
 * Demonstrates that ValueScript's runtime adds no overhead for
 * compute-bound work that doesn't touch slab collections.
 *
 * Protocol: TCP notify on port 9001 per kostya/benchmarks convention.
 */
import net from 'node:net';
import assert from 'node:assert';
import util from 'node:util';

const STR_SIZE = 131072;
const TRIES = 8192;

// ---------------------------------------------------------------------------
// TCP notify
// ---------------------------------------------------------------------------
function notify(msg) {
  return new Promise(resolve => {
    const client = net.connect(9001, 'localhost', () => {
      client.end(msg, 'utf8', () => {
        client.destroy();
        resolve();
      });
    }).on('error', resolve);
  });
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
(async function () {
  // Verify
  for (const [src, dst] of [['hello', 'aGVsbG8='], ['world', 'd29ybGQ=']]) {
    assert.strictEqual(Buffer.from(src, 'utf8').toString('base64'), dst);
    assert.strictEqual(Buffer.from(dst, 'base64').toString(), src);
  }

  const b = Buffer.from('a'.repeat(STR_SIZE));
  const str2 = b.toString('base64');

  await notify(`ValueScript (b64)\t${process.pid}`);

  let sEncoded = 0;
  const t0 = Date.now();
  for (let i = 0; i < TRIES; i++) {
    sEncoded += b.toString('base64').length;
  }
  const tEncoded = (Date.now() - t0) / 1000;

  let sDecoded = 0;
  const t1 = Date.now();
  for (let i = 0; i < TRIES; i++) {
    sDecoded += Buffer.from(str2, 'base64').length;
  }
  const tDecoded = (Date.now() - t1) / 1000;

  await notify('stop');

  console.log(util.format('encode %s... to %s...: %d, %d',
    b.toString('utf8', 0, 4), str2.substring(0, 4), sEncoded, tEncoded));
  console.log(util.format('decode %s... to %s...: %d, %d',
    str2.substring(0, 4), Buffer.from(str2, 'base64').toString('utf8', 0, 4),
    sDecoded, tDecoded));
})().catch(err => { console.error(err); process.exit(1); });
