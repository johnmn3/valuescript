/* binary-trees — Benchmarks Game task, written from the published spec.
 *
 * Lane C Track 1 port (promoted from the Lane A gate fixture in
 * fixtures/, which remains the Phase 1 gate cell). This file is the
 * REFERENCE implementation for the binary-trees row: every other
 * port's output must match this one's byte for byte at the same N.
 * Variant: rules-faithful.
 *
 * Rules honoured here (plan section 3.1): same algorithm as the spec,
 * one malloc per node and free per node — NO custom pool, arena, or
 * free list (the classic C submission's pool is exactly what the
 * current rules forbid). Default allocator settings, no tuning.
 *
 * Algorithm: build a stretch tree (depth N+1), check and discard it;
 * build a long-lived tree (depth N); then for depths 4,6,...,N build
 * and check 2^(N-depth+4) trees each; finally check the long-lived
 * tree. N comes from argv (gate uses N=21).
 */
#include <stdio.h>
#include <stdlib.h>

typedef struct Node {
    struct Node *left, *right;
} Node;

static Node *make_tree(int depth) {
    Node *node = (Node *)malloc(sizeof(Node));
    if (depth <= 0) {
        node->left = node->right = NULL;
    } else {
        node->left = make_tree(depth - 1);
        node->right = make_tree(depth - 1);
    }
    return node;
}

static long item_check(const Node *node) {
    if (node->left == NULL) return 1;
    return 1 + item_check(node->left) + item_check(node->right);
}

static void delete_tree(Node *node) {
    if (node->left != NULL) {
        delete_tree(node->left);
        delete_tree(node->right);
    }
    free(node);
}

int main(int argc, char *argv[]) {
    const int min_depth = 4;
    const int n = (argc > 1) ? atoi(argv[1]) : 21;
    const int max_depth = (min_depth + 2 > n) ? min_depth + 2 : n;
    const int stretch_depth = max_depth + 1;

    Node *tree = make_tree(stretch_depth);
    printf("stretch tree of depth %d\t check: %ld\n",
           stretch_depth, item_check(tree));
    delete_tree(tree);

    Node *long_lived = make_tree(max_depth);

    for (int depth = min_depth; depth <= max_depth; depth += 2) {
        const int iterations = 1 << (max_depth - depth + min_depth);
        long check = 0;
        for (int i = 0; i < iterations; i++) {
            Node *t = make_tree(depth);
            check += item_check(t);
            delete_tree(t);
        }
        printf("%d\t trees of depth %d\t check: %ld\n",
               iterations, depth, check);
    }

    printf("long lived tree of depth %d\t check: %ld\n",
           max_depth, item_check(long_lived));
    delete_tree(long_lived);
    return 0;
}
