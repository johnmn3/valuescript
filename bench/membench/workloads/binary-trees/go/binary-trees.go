// binary-trees — Benchmarks Game task, written from the published spec.
// Lane C Track 1 port. Variant: rules-faithful.
//
// Same algorithm as the C reference (../c/binary-trees.c). One heap
// allocation per node (a *Node from new), reclaimed by the GC when the
// tree becomes unreachable — NO pool, arena, or free list, and no GC
// tuning (no debug.SetGCPercent, no GOGC overrides): defaults only.
package main

import (
	"fmt"
	"os"
	"strconv"
)

type Node struct {
	left, right *Node
}

func makeTree(depth int) *Node {
	node := new(Node)
	if depth > 0 {
		node.left = makeTree(depth - 1)
		node.right = makeTree(depth - 1)
	}
	return node
}

func itemCheck(node *Node) int64 {
	if node.left == nil {
		return 1
	}
	return 1 + itemCheck(node.left) + itemCheck(node.right)
}

func main() {
	const minDepth = 4
	n := 21
	if len(os.Args) > 1 {
		if v, err := strconv.Atoi(os.Args[1]); err == nil {
			n = v
		}
	}
	maxDepth := n
	if minDepth+2 > n {
		maxDepth = minDepth + 2
	}
	stretchDepth := maxDepth + 1

	tree := makeTree(stretchDepth)
	fmt.Printf("stretch tree of depth %d\t check: %d\n", stretchDepth, itemCheck(tree))
	tree = nil

	longLived := makeTree(maxDepth)

	for depth := minDepth; depth <= maxDepth; depth += 2 {
		iterations := 1 << (maxDepth - depth + minDepth)
		var check int64
		for i := 0; i < iterations; i++ {
			t := makeTree(depth)
			check += itemCheck(t)
		}
		fmt.Printf("%d\t trees of depth %d\t check: %d\n", iterations, depth, check)
	}

	fmt.Printf("long lived tree of depth %d\t check: %d\n", maxDepth, itemCheck(longLived))
}
