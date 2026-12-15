// vs-caps.test.mjs — THE LOADER RULE of release gate G9 for vs-load-node.mjs (vs-caps.mjs), the same checks as
// src/engine/aot/test/loader-caps.c. Run: node --test src/term/hosts/node/vs-caps.test.mjs
// Before (main 3298335813): vs-caps.mjs did not exist and vs-load-node.mjs bound a leaf with no grant check.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { capRefusal, granted, DEFAULT_GRANT } from './vs-caps.mjs';
import fs from 'node:fs';

const unset = {}, only = (g) => ({ VS_GRANT: g });
test('default grant (VS_GRANT unset) is the runtime baseline: System/getenv binds', () => {
  assert.equal(capRefusal('System/getenv', unset), null);
  assert.equal(DEFAULT_GRANT.length, 12);
});
test('a narrower grant refuses System/getenv, naming wasi:cli/environment', () => {
  assert.match(capRefusal('System/getenv', only('wasi:cli/stdout')), /^CAP REFUSED: l\.System\/getenv reaches wasi:cli\/environment/);
});
test('set and empty: nothing granted', () => {
  assert.match(capRefusal('wasi/path-read', only('')), /^CAP REFUSED/);
  assert.equal(granted('wasi:cli/stdout', only('')), false);
});
test('an unmapped host-bound name is refused under the default grant', () => {
  assert.match(capRefusal('System/identityHashCode', unset), /unknown = refused/);
});
test('names the kernel does not export are unknown: System/in, out, err, wasi/fd-write (vs.toolchain.caps)', () => {
  for (const n of ['System/in', 'System/out', 'System/err', 'wasi/fd-write']) assert.match(capRefusal(n, unset), /unknown = refused/);
});
test('js/: js/fetch refused by default, a pure arm passes', () => {
  assert.match(capRefusal('js/fetch', unset), /wasi:http\/outgoing-handler/);
  assert.equal(capRefusal('js/Array.isArray', only('')), null);
});
test('plain leaves pass an empty grant', () => {
  assert.equal(capRefusal('vs.core/conj', only('')), null);
  assert.equal(capRefusal('VS_F6', only('')), null);
});
test('a grant of exactly path-write caps (spaces ignored) passes path-write, refuses fd-read on wasi:cli/stdin', () => {
  const g = only('wasi:filesystem/types, wasi:filesystem/preopens');
  assert.equal(capRefusal('wasi/path-write', g), null);
  assert.match(capRefusal('wasi/fd-read', g), /wasi:cli\/stdin/);
});
test('Thread/sleep is checked: it binds under the default grant, not under one without the monotonic clock', () => {
  assert.equal(capRefusal('Thread/sleep', unset), null);
  assert.match(capRefusal('Thread/sleep', only('wasi:cli/stdout')), /wasi:clocks\/monotonic-clock/);
});
test('known names with no registry cap bind under any grant; an unheld mmap/ or Thread/ name is unknown', () => {
  assert.equal(capRefusal('mmap/i32', only('')), null);
  assert.equal(capRefusal('wasi/close', only('')), null);
  assert.match(capRefusal('mmap/nope', unset), /unknown = refused/);
  assert.match(capRefusal('Thread/nope', unset), /unknown = refused/);
});
test('vs-load-node.mjs applies the rule to an l. import before any binding', () => {
  const src = fs.readFileSync(new URL('./vs-load-node.mjs', import.meta.url), 'utf8');
  const i = src.indexOf('const no = capRefusal(im.name);'), j = src.indexOf('let got = exportsOf');
  assert.ok(i > 0 && j > i);
});
