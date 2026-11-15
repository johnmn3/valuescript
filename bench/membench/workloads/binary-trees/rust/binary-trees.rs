// binary-trees — Benchmarks Game task, written from the published spec.
// Lane C Track 1 port. Variant: rules-faithful.
//
// Same algorithm as the C reference (../c/binary-trees.c): stretch tree,
// long-lived tree, then for depths 4,6,...,maxDepth build and check
// 2^(maxDepth-depth+4) trees each. One heap allocation per node
// (Box<Node>), freed by drop when the tree goes out of scope — NO pool,
// arena, or free list. Default allocator, no tuning.

struct Node {
    left: Option<Box<Node>>,
    right: Option<Box<Node>>,
}

fn make_tree(depth: i32) -> Box<Node> {
    if depth <= 0 {
        Box::new(Node { left: None, right: None })
    } else {
        Box::new(Node {
            left: Some(make_tree(depth - 1)),
            right: Some(make_tree(depth - 1)),
        })
    }
}

fn item_check(node: &Node) -> i64 {
    match (&node.left, &node.right) {
        (Some(l), Some(r)) => 1 + item_check(l) + item_check(r),
        _ => 1,
    }
}

fn main() {
    let min_depth: i32 = 4;
    let n: i32 = std::env::args()
        .nth(1)
        .and_then(|a| a.parse().ok())
        .unwrap_or(21);
    let max_depth = if min_depth + 2 > n { min_depth + 2 } else { n };
    let stretch_depth = max_depth + 1;

    {
        let tree = make_tree(stretch_depth);
        println!(
            "stretch tree of depth {}\t check: {}",
            stretch_depth,
            item_check(&tree)
        );
    }

    let long_lived = make_tree(max_depth);

    let mut depth = min_depth;
    while depth <= max_depth {
        let iterations = 1i64 << (max_depth - depth + min_depth);
        let mut check: i64 = 0;
        for _ in 0..iterations {
            let t = make_tree(depth);
            check += item_check(&t);
        }
        println!("{}\t trees of depth {}\t check: {}", iterations, depth, check);
        depth += 2;
    }

    println!(
        "long lived tree of depth {}\t check: {}",
        max_depth,
        item_check(&long_lived)
    );
}
