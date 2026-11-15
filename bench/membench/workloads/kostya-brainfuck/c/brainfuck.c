/* kostya-brainfuck — Track 2 port of vs/bench/kostya/brainfuck.js.
 * Lane C. Variant: rules-faithful — the original interpreter's
 * semantics exactly. REFERENCE for this row.
 *
 * Semantics (from the JS entry):
 *  - Parse the source into an op tree; only + - > < . [ ] are
 *    ops, every other character is ignored. No run compression:
 *    each character is its own op.
 *  - Tape cells are signed 32-bit integers (JS Int32Array
 *    wraparound); the tape grows by doubling.
 *  - A loop runs while the current cell is > 0 (signed).
 *  - Output: each print emits the cell value as a character
 *    (the bench program prints ASCII-range values) and folds it
 *    into the original's checksum: sum1 = (sum1 + n) % 255,
 *    sum2 = (sum2 + sum1) % 255 (truncated remainder, as in JS
 *    and C), checksum = (sum2 << 8) | sum1.
 * Input: the bench.b program vendored beside the ports
 * (../bench.b; attribution in ../../ATTRIBUTION.md).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

enum { OP_INC, OP_MOVE, OP_LOOP, OP_PRINT };

typedef struct Op Op;
struct Op {
    int kind;
    int v;          /* INC/MOVE delta */
    Op *children;   /* LOOP body */
    size_t n_children, cap_children;
};

static Op op_new(int kind, int v) {
    Op o;
    o.kind = kind; o.v = v;
    o.children = NULL; o.n_children = 0; o.cap_children = 0;
    return o;
}

static void op_push(Op *parent, Op child) {
    if (parent->n_children == parent->cap_children) {
        parent->cap_children = parent->cap_children * 2 + 8;
        parent->children = (Op *)realloc(parent->children, parent->cap_children * sizeof(Op));
    }
    parent->children[parent->n_children++] = child;
}

static const char *src;
static size_t src_len, pos;

static Op parse_block(void) {
    Op block = op_new(OP_LOOP, 0); /* kind marks a container here */
    block.kind = -1;
    while (pos < src_len) {
        char ch = src[pos++];
        switch (ch) {
            case '+': op_push(&block, op_new(OP_INC, 1)); break;
            case '-': op_push(&block, op_new(OP_INC, -1)); break;
            case '>': op_push(&block, op_new(OP_MOVE, 1)); break;
            case '<': op_push(&block, op_new(OP_MOVE, -1)); break;
            case '.': op_push(&block, op_new(OP_PRINT, 0)); break;
            case '[': {
                Op loop = op_new(OP_LOOP, 0);
                Op body = parse_block();
                loop.children = body.children;
                loop.n_children = body.n_children;
                loop.cap_children = body.cap_children;
                op_push(&block, loop);
                break;
            }
            case ']': return block;
            default: break;
        }
    }
    return block;
}

typedef struct {
    int32_t *cells;
    size_t len, pos;
} Tape;

static void tape_move(Tape *t, int delta) {
    t->pos = (size_t)((long)t->pos + delta);
    if (t->pos >= t->len) {
        size_t nl = t->len * 2;
        t->cells = (int32_t *)realloc(t->cells, nl * sizeof(int32_t));
        memset(t->cells + t->len, 0, (nl - t->len) * sizeof(int32_t));
        t->len = nl;
    }
}

static long sum1 = 0, sum2 = 0;

static void emit(int32_t n) {
    putchar(n);
    sum1 = (sum1 + n) % 255;
    sum2 = (sum2 + sum1) % 255;
}

static void run(const Op *block, Tape *tape) {
    for (size_t i = 0; i < block->n_children; i++) {
        const Op *op = &block->children[i];
        switch (op->kind) {
            case OP_INC:
                tape->cells[tape->pos] = (int32_t)((uint32_t)tape->cells[tape->pos] + (uint32_t)op->v);
                break;
            case OP_MOVE: tape_move(tape, op->v); break;
            case OP_LOOP: while (tape->cells[tape->pos] > 0) run(op, tape); break;
            case OP_PRINT: emit(tape->cells[tape->pos]); break;
        }
    }
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s <bf-source-file>\n", argv[0]);
        return 1;
    }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror("open"); return 1; }
    fseek(f, 0, SEEK_END);
    long flen = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *buf = (char *)malloc((size_t)flen + 1);
    if (fread(buf, 1, (size_t)flen, f) != (size_t)flen) { perror("read"); return 1; }
    fclose(f);
    src = buf; src_len = (size_t)flen; pos = 0;

    Op program = parse_block();
    Tape tape;
    tape.len = 4096; tape.pos = 0;
    tape.cells = (int32_t *)calloc(tape.len, sizeof(int32_t));
    run(&program, &tape);
    printf("checksum %ld\n", (sum2 << 8) | sum1);
    return 0;
}
