/* binary-trees, iterative driver — pilot calibration fixture.
 *
 * The workload body is fixtures/binarytrees.c's algorithm unchanged
 * (same tree shapes, one malloc per node, free per node, no pool).
 * The driver invokes it K times in one process (JMH-style harness
 * loop) and after each iteration prints one MBITER line with the
 * iteration's wall time, the cumulative requested bytes / allocation
 * count from a counting interposer (dlsym mb_counts, when one is
 * LD_PRELOADed — Lane B's table version at small scale, the
 * table-free fixtures/count_alloc_notable.c at workload scale), and
 * the allocator's live in-use bytes at the settle point (all trees
 * freed) from glibc mallinfo2 — the allocator's own figure, chunk
 * headers included, identical semantics at every scale. A final
 * MBLB line reports the whole-run Layer B totals. The per-iteration
 * total check lets a reader verify the body against the standalone
 * program: the sum of the standalone's printed checks equals one
 * iteration's total here (verified at N = 6, 12, 18).
 *
 * Build: gcc -O2 -o binarytrees_iter binarytrees_iter.c -ldl
 * Run:   LD_PRELOAD=./count_alloc_notable.so ./binarytrees_iter 21 10
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <dlfcn.h>
#include <malloc.h>

static long long settle_live_bytes(void) {
    struct mallinfo2 mi = mallinfo2();
    return (long long)mi.uordblks;
}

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

/* One full pass of the standalone program's computation; returns the
 * sum of every check the standalone prints. */
static long run_once(int n) {
    const int min_depth = 4;
    const int max_depth = (min_depth + 2 > n) ? min_depth + 2 : n;
    const int stretch_depth = max_depth + 1;
    long total = 0;

    Node *tree = make_tree(stretch_depth);
    total += item_check(tree);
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
        total += check;
    }

    total += item_check(long_lived);
    delete_tree(long_lived);
    return total;
}

typedef void (*mb_counts_fn)(unsigned long long *, unsigned long long *,
                             unsigned long long *);

static long long now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

int main(int argc, char *argv[]) {
    const int n = (argc > 1) ? atoi(argv[1]) : 21;
    const int iters = (argc > 2) ? atoi(argv[2]) : 10;
    mb_counts_fn mb_counts =
        (mb_counts_fn)dlsym(RTLD_DEFAULT, "mb_counts");

    for (int i = 1; i <= iters; i++) {
        long long t0 = now_ns();
        long total = run_once(n);
        long long wall_ns = now_ns() - t0;
        long long live = settle_live_bytes();
        printf("iter %d total check: %ld\n", i, total);
        if (mb_counts) {
            unsigned long long req, ignored_live, cnt;
            mb_counts(&req, &ignored_live, &cnt);
            printf("MBITER i=%d wall_ns=%lld live_bytes=%lld "
                   "alloc_bytes=%llu allocations=%llu\n",
                   i, wall_ns, live, req, cnt);
            if (i == iters)
                printf("MBLB bytes_allocated=%llu allocations=%llu "
                       "live_after_settle_bytes=%lld\n", req, cnt, live);
        } else {
            printf("MBITER i=%d wall_ns=%lld live_bytes=%lld\n",
                   i, wall_ns, live);
        }
        fflush(stdout);
    }
    return 0;
}
