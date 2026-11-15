// kostya-brainfuck — Track 2 port of vs/bench/kostya/brainfuck.js.
// Variant: rules-faithful — this IS the original interpreter
// (op-tree parser, Int32Array tape, >0 loop condition, the
// original's %255 checksum printer) with the TCP timing harness
// and the hello-world self-verify stripped; it prints the raw
// program output, then the checksum line.

import fs from "fs";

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

class Printer {
  constructor() {
    this.sum1 = 0;
    this.sum2 = 0;
    this.out = [];
  }
  print(n) {
    this.out.push(String.fromCharCode(n));
    this.sum1 = (this.sum1 + n) % 255;
    this.sum2 = (this.sum2 + this.sum1) % 255;
  }
  get checksum() {
    return (this.sum2 << 8) | this.sum1;
  }
}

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

function main() {
  const text = fs.readFileSync(process.argv[2], "utf8");
  const printer = new Printer();
  run(parse(text), new Tape(), printer);
  process.stdout.write(printer.out.join(""));
  process.stdout.write(`checksum ${printer.checksum}\n`);
}

main();
