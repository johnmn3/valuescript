// kostya-brainfuck — Track 2 port of vs/bench/kostya/brainfuck.js.
// Variant: rules-faithful — the original interpreter's semantics
// (op tree, i32 wrapping cells, loop while cell > 0, %255
// truncated-remainder checksum). See ../c/brainfuck.c.

use std::io::Read;

#[derive(Debug)]
enum Op {
    Inc(i32),
    Move(i32),
    Loop(Vec<Op>),
    Print,
}

fn parse_block(chars: &[u8], pos: &mut usize) -> Vec<Op> {
    let mut ops = Vec::new();
    while *pos < chars.len() {
        let ch = chars[*pos];
        *pos += 1;
        match ch {
            b'+' => ops.push(Op::Inc(1)),
            b'-' => ops.push(Op::Inc(-1)),
            b'>' => ops.push(Op::Move(1)),
            b'<' => ops.push(Op::Move(-1)),
            b'.' => ops.push(Op::Print),
            b'[' => {
                let body = parse_block(chars, pos);
                ops.push(Op::Loop(body));
            }
            b']' => return ops,
            _ => {}
        }
    }
    ops
}

struct Tape {
    cells: Vec<i32>,
    pos: usize,
}

impl Tape {
    fn move_by(&mut self, delta: i32) {
        self.pos = (self.pos as i64 + delta as i64) as usize;
        if self.pos >= self.cells.len() {
            self.cells.resize(self.cells.len() * 2, 0);
        }
    }
}

fn run(ops: &[Op], tape: &mut Tape, out: &mut String, sum1: &mut i32, sum2: &mut i32) {
    for op in ops {
        match op {
            Op::Inc(d) => {
                tape.cells[tape.pos] = tape.cells[tape.pos].wrapping_add(*d);
            }
            Op::Move(d) => tape.move_by(*d),
            Op::Loop(body) => {
                while tape.cells[tape.pos] > 0 {
                    run(body, tape, out, sum1, sum2);
                }
            }
            Op::Print => {
                let n = tape.cells[tape.pos];
                out.push(char::from_u32(n as u32).unwrap_or('\0'));
                *sum1 = (*sum1 + n) % 255;
                *sum2 = (*sum2 + *sum1) % 255;
            }
        }
    }
}

fn main() {
    let path = std::env::args().nth(1).expect("usage: brainfuck <file>");
    let mut text = Vec::new();
    std::fs::File::open(path).unwrap().read_to_end(&mut text).unwrap();
    let mut pos = 0;
    let program = parse_block(&text, &mut pos);
    let mut tape = Tape { cells: vec![0; 4096], pos: 0 };
    let mut out = String::new();
    let (mut sum1, mut sum2) = (0i32, 0i32);
    run(&program, &mut tape, &mut out, &mut sum1, &mut sum2);
    println!("{}checksum {}", out, (sum2 << 8) | sum1);
}
