/* binary-trees — Benchmarks Game task, written from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful.
 *
 * Same algorithm as the C reference (../c/binary-trees.c). One object
 * allocation per node, reclaimed by the GC when the tree becomes
 * unreachable — NO pool, arena, or free list, and no GC tuning flags:
 * the pilot runs this with default JVM settings.
 */
public class BinaryTrees {

    static final class Node {
        Node left, right;
    }

    static Node makeTree(int depth) {
        Node node = new Node();
        if (depth > 0) {
            node.left = makeTree(depth - 1);
            node.right = makeTree(depth - 1);
        }
        return node;
    }

    static long itemCheck(Node node) {
        if (node.left == null) return 1;
        return 1 + itemCheck(node.left) + itemCheck(node.right);
    }

    public static void main(String[] args) {
        final int minDepth = 4;
        int n = (args.length > 0) ? Integer.parseInt(args[0]) : 21;
        int maxDepth = (minDepth + 2 > n) ? minDepth + 2 : n;
        int stretchDepth = maxDepth + 1;

        Node tree = makeTree(stretchDepth);
        System.out.printf("stretch tree of depth %d\t check: %d\n",
                          stretchDepth, itemCheck(tree));
        tree = null;

        Node longLived = makeTree(maxDepth);

        for (int depth = minDepth; depth <= maxDepth; depth += 2) {
            int iterations = 1 << (maxDepth - depth + minDepth);
            long check = 0;
            for (int i = 0; i < iterations; i++) {
                Node t = makeTree(depth);
                check += itemCheck(t);
            }
            System.out.printf("%d\t trees of depth %d\t check: %d\n",
                              iterations, depth, check);
        }

        System.out.printf("long lived tree of depth %d\t check: %d\n",
                          maxDepth, itemCheck(longLived));
    }
}
