// binary-trees — Benchmarks Game task, written from the published spec.
// Lane C Track 1 port. Variant: rules-faithful.
//
// Same algorithm as the C reference (../c/binary-trees.c). One object
// allocation per node, reclaimed by the GC when the tree becomes
// unreachable — NO pool, arena, or free list. Default V8 settings.

class Node {
  constructor() {
    this.left = null;
    this.right = null;
  }
}

function makeTree(depth) {
  const node = new Node();
  if (depth > 0) {
    node.left = makeTree(depth - 1);
    node.right = makeTree(depth - 1);
  }
  return node;
}

function itemCheck(node) {
  if (node.left === null) return 1;
  return 1 + itemCheck(node.left) + itemCheck(node.right);
}

function main() {
  const minDepth = 4;
  const n = process.argv.length > 2 ? parseInt(process.argv[2], 10) : 21;
  const maxDepth = minDepth + 2 > n ? minDepth + 2 : n;
  const stretchDepth = maxDepth + 1;

  let tree = makeTree(stretchDepth);
  process.stdout.write(
    `stretch tree of depth ${stretchDepth}\t check: ${itemCheck(tree)}\n`);
  tree = null;

  const longLived = makeTree(maxDepth);

  for (let depth = minDepth; depth <= maxDepth; depth += 2) {
    const iterations = 1 << (maxDepth - depth + minDepth);
    let check = 0;
    for (let i = 0; i < iterations; i++) {
      const t = makeTree(depth);
      check += itemCheck(t);
    }
    process.stdout.write(`${iterations}\t trees of depth ${depth}\t check: ${check}\n`);
  }

  process.stdout.write(
    `long lived tree of depth ${maxDepth}\t check: ${itemCheck(longLived)}\n`);
}

main();
