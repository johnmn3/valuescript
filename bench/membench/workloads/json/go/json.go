// json-parse-reserialize — Track 2. Variant: rules-faithful.
// Hand-rolled recursive-descent parser to an ordered DOM
// (encoding/json cannot preserve key order into a generic DOM),
// aggregates, canonical serializer — the same design as the C
// reference (numbers keep their literal text).
package main

import (
	"fmt"
	"os"
	"strconv"
	"strings"
)

type Kind int

const (
	JNull Kind = iota
	JBool
	JNum
	JStr
	JArr
	JObj
)

type Node struct {
	kind    Kind
	boolean bool
	literal string
	dval    float64
	str     string
	items   []*Node
	keys    []string
	vals    []*Node
}

type parser struct {
	b []byte
	i int
}

func (p *parser) ws() {
	for p.i < len(p.b) && (p.b[p.i] == ' ' || p.b[p.i] == '\t' || p.b[p.i] == '\n' || p.b[p.i] == '\r') {
		p.i++
	}
}

func (p *parser) value() *Node {
	p.ws()
	switch p.b[p.i] {
	case '{':
		p.i++
		n := &Node{kind: JObj}
		p.ws()
		if p.b[p.i] == '}' {
			p.i++
			return n
		}
		for {
			p.ws()
			key := p.str()
			p.ws()
			if p.b[p.i] != ':' {
				panic("expected :")
			}
			p.i++
			n.keys = append(n.keys, key)
			n.vals = append(n.vals, p.value())
			p.ws()
			if p.b[p.i] == ',' {
				p.i++
				continue
			}
			if p.b[p.i] == '}' {
				p.i++
				return n
			}
			panic("expected , or }")
		}
	case '[':
		p.i++
		n := &Node{kind: JArr}
		p.ws()
		if p.b[p.i] == ']' {
			p.i++
			return n
		}
		for {
			n.items = append(n.items, p.value())
			p.ws()
			if p.b[p.i] == ',' {
				p.i++
				continue
			}
			if p.b[p.i] == ']' {
				p.i++
				return n
			}
			panic("expected , or ]")
		}
	case '"':
		return &Node{kind: JStr, str: p.str()}
	case 't':
		p.i += 4
		return &Node{kind: JBool, boolean: true}
	case 'f':
		p.i += 5
		return &Node{kind: JBool, boolean: false}
	case 'n':
		p.i += 4
		return &Node{kind: JNull}
	default:
		start := p.i
		for p.i < len(p.b) && strings.IndexByte("0123456789-+.eE", p.b[p.i]) >= 0 {
			p.i++
		}
		lit := string(p.b[start:p.i])
		d, _ := strconv.ParseFloat(lit, 64)
		return &Node{kind: JNum, literal: lit, dval: d}
	}
}

func (p *parser) str() string {
	if p.b[p.i] != '"' {
		panic("expected string")
	}
	p.i++
	var sb strings.Builder
	for {
		c := p.b[p.i]
		p.i++
		switch c {
		case '"':
			return sb.String()
		case '\\':
			e := p.b[p.i]
			p.i++
			switch e {
			case 'n':
				sb.WriteByte('\n')
			case 't':
				sb.WriteByte('\t')
			case 'r':
				sb.WriteByte('\r')
			case 'b':
				sb.WriteByte('\b')
			case 'f':
				sb.WriteByte('\f')
			case 'u':
				code, _ := strconv.ParseUint(string(p.b[p.i:p.i+4]), 16, 32)
				p.i += 4
				if code < 128 {
					sb.WriteByte(byte(code))
				} else {
					sb.WriteByte('?')
				}
			default:
				sb.WriteByte(e)
			}
		default:
			sb.WriteByte(c)
		}
	}
}

var fnv uint64

func emit(s string) {
	for i := 0; i < len(s); i++ {
		fnv ^= uint64(s[i])
		fnv *= 1099511628211
	}
}

func serialize(n *Node) {
	switch n.kind {
	case JNull:
		emit("null")
	case JBool:
		if n.boolean {
			emit("true")
		} else {
			emit("false")
		}
	case JNum:
		emit(n.literal)
	case JStr:
		emit("\"")
		for i := 0; i < len(n.str); i++ {
			if n.str[i] == '"' || n.str[i] == '\\' {
				emit("\\")
			}
			emit(n.str[i : i+1])
		}
		emit("\"")
	case JArr:
		emit("[")
		for i, item := range n.items {
			if i > 0 {
				emit(",")
			}
			serialize(item)
		}
		emit("]")
	case JObj:
		emit("{")
		for i := range n.keys {
			if i > 0 {
				emit(",")
			}
			emit("\"")
			emit(n.keys[i])
			emit("\":")
			serialize(n.vals[i])
		}
		emit("}")
	}
}

func objGet(o *Node, key string) *Node {
	for i, k := range o.keys {
		if k == key {
			return o.vals[i]
		}
	}
	return nil
}

func main() {
	data, err := os.ReadFile(os.Args[1])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	inputFnv := uint64(14695981039346656037)
	for _, b := range data {
		inputFnv ^= uint64(b)
		inputFnv *= 1099511628211
	}
	p := &parser{b: data}
	root := p.value()

	var sumIds int64
	var sumScores float64
	var nameChars int
	for _, rec := range root.items {
		id, _ := strconv.ParseInt(objGet(rec, "id").literal, 10, 64)
		sumIds += id
		sumScores += objGet(rec, "score").dval
		nameChars += len(objGet(rec, "name").str)
	}

	fnv = 14695981039346656037
	serialize(root)

	fmt.Printf("count %d\n", len(root.items))
	fmt.Printf("sum_ids %d\n", sumIds)
	fmt.Printf("sum_scores %.3f\n", sumScores)
	fmt.Printf("name_chars %d\n", nameChars)
	fmt.Printf("roundtrip_fnv %016x\n", fnv)
	fmt.Printf("input_fnv %016x\n", inputFnv)
}
