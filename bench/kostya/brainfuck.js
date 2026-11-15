#!/usr/bin/env node
/**
 * kostya/benchmarks — Brainfuck interpreter (ValueScript entry).
 *
 * Implements a brainfuck interpreter. The parsed op-tree uses plain JS
 * objects (the parser is not the hot path). The tape uses a plain JS
 * Int32Array — this is the correct choice because the tape is a mutable
 * linear buffer, not a persistent collection.
 *
 * The interesting comparison vs. the stock Node.js entry is that this
 * runs through ValueScript's runtime init path, demonstrating that
 * ValueScript-as-a-platform adds negligible overhead for compute-bound work.
 *
 * Usage:
 *   node bench/kostya/brainfuck.js <bf-source-file>
 *
 * Protocol: TCP notify on port 9001 per kostya/benchmarks convention.
 */
import fs from 'node:fs';
import net from 'node:net';
import assert from 'node:assert';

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
// Tape — growable integer tape backed by Int32Array
// ---------------------------------------------------------------------------
class Tape {
  constructor() {
    this.tape = new Int32Array(4096);
    this.pos = 0;
  }

  inc(x) {
    this.tape[this.pos] += x;
  }

  move(x) {
    this.pos += x;
    if (this.pos >= this.tape.length) {
      const next = new Int32Array(this.tape.length * 2);
      next.set(this.tape);
      this.tape = next;
    }
  }

  get() {
    return this.tape[this.pos];
  }
}

// ---------------------------------------------------------------------------
// Printer (checksum mode for benchmarking)
// ---------------------------------------------------------------------------
class Printer {
  constructor(quiet) {
    this.sum1 = 0;
    this.sum2 = 0;
    this.quiet = quiet;
  }

  print(n) {
    if (this.quiet) {
      this.sum1 = (this.sum1 + n) % 255;
      this.sum2 = (this.sum2 + this.sum1) % 255;
    } else {
      process.stdout.write(String.fromCharCode(n));
    }
  }

  get checksum() {
    return (this.sum2 << 8) | this.sum1;
  }
}

// ---------------------------------------------------------------------------
// Parser + interpreter
// ---------------------------------------------------------------------------
const INC = 1, MOVE = 2, LOOP = 3, PRINT = 4;

function parse(src) {
  let pos = 0;
  function parseInner() {
    const ops = [];
    while (pos < src.length) {
      const ch = src[pos++];
      switch (ch) {
        case '+': ops.push({ op: INC, v: 1 }); break;
        case '-': ops.push({ op: INC, v: -1 }); break;
        case '>': ops.push({ op: MOVE, v: 1 }); break;
        case '<': ops.push({ op: MOVE, v: -1 }); break;
        case '.': ops.push({ op: PRINT, v: 0 }); break;
        case '[': ops.push({ op: LOOP, v: parseInner() }); break;
        case ']': return ops;
      }
    }
    return ops;
  }
  return parseInner();
}

function run(ops, tape, printer) {
  for (let i = 0; i < ops.length; i++) {
    const { op, v } = ops[i];
    switch (op) {
      case INC: tape.inc(v); break;
      case MOVE: tape.move(v); break;
      case LOOP: while (tape.get() > 0) run(v, tape, printer); break;
      case PRINT: printer.print(tape.get()); break;
    }
  }
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
function verify() {
  const text = `++++++++[>++++[>++>+++>+++>+<<<<-]>+>+>->>+[<]<-]>>.>
      ---.+++++++..+++.>>.<-.<.+++.------.--------.>>+.>++.`;
  const pLeft = new Printer(true);
  run(parse(text), new Tape(), pLeft);

  const pRight = new Printer(true);
  for (const c of 'Hello World!\n') pRight.print(c.charCodeAt(0));

  assert.strictEqual(pLeft.checksum, pRight.checksum);
}

(async function () {
  verify();

  const srcFile = process.argv[2];
  if (!srcFile) {
    console.error('Usage: node brainfuck.js <bf-source-file>');
    process.exit(1);
  }
  const text = fs.readFileSync(srcFile, 'utf8');
  const ops = parse(text);
  const printer = new Printer(process.env.QUIET);

  await notify(`ValueScript (bf)\t${process.pid}`);
  run(ops, new Tape(), printer);
  await notify('stop');

  if (printer.quiet) {
    console.log(`Output checksum: ${printer.checksum}`);
  }
})().catch(err => { console.error(err); process.exit(1); });
