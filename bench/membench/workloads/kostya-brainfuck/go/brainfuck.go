// kostya-brainfuck — Track 2 port of vs/bench/kostya/brainfuck.js.
// Variant: rules-faithful — the original interpreter's semantics
// (op tree, int32 wrapping cells, loop while cell > 0, %255
// truncated-remainder checksum). See ../c/brainfuck.c.
package main

import (
	"fmt"
	"os"
)

type Op struct {
	kind     int // 0 inc, 1 move, 2 loop, 3 print
	v        int32
	children []*Op
}

const (
	opInc = iota
	opMove
	opLoop
	opPrint
)

type parser struct {
	src []byte
	pos int
}

func (p *parser) parseBlock() []*Op {
	var ops []*Op
	for p.pos < len(p.src) {
		ch := p.src[p.pos]
		p.pos++
		switch ch {
		case '+':
			ops = append(ops, &Op{opInc, 1, nil})
		case '-':
			ops = append(ops, &Op{opInc, -1, nil})
		case '>':
			ops = append(ops, &Op{opMove, 1, nil})
		case '<':
			ops = append(ops, &Op{opMove, -1, nil})
		case '.':
			ops = append(ops, &Op{opPrint, 0, nil})
		case '[':
			ops = append(ops, &Op{opLoop, 0, p.parseBlock()})
		case ']':
			return ops
		}
	}
	return ops
}

type tape struct {
	cells []int32
	pos   int
}

func (t *tape) move(delta int32) {
	t.pos += int(delta)
	if t.pos >= len(t.cells) {
		next := make([]int32, len(t.cells)*2)
		copy(next, t.cells)
		t.cells = next
	}
}

var sum1, sum2 int32

func run(ops []*Op, t *tape, out *[]byte) {
	for _, op := range ops {
		switch op.kind {
		case opInc:
			t.cells[t.pos] = int32(uint32(t.cells[t.pos]) + uint32(op.v))
		case opMove:
			t.move(op.v)
		case opLoop:
			for t.cells[t.pos] > 0 {
				run(op.children, t, out)
			}
		case opPrint:
			n := t.cells[t.pos]
			*out = append(*out, byte(n))
			sum1 = (sum1 + n) % 255
			sum2 = (sum2 + sum1) % 255
		}
	}
}

func main() {
	src, err := os.ReadFile(os.Args[1])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	p := &parser{src: src}
	program := p.parseBlock()
	t := &tape{cells: make([]int32, 4096)}
	var out []byte
	run(program, t, &out)
	fmt.Printf("%schecksum %d\n", out, (sum2<<8)|sum1)
}
