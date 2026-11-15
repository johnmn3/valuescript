/* pidigits — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. REFERENCE for
 * this row. Pi digits are exact — no tolerance.
 *
 * ROW ALGORITHM (one algorithm in every port): Machin's formula
 *   pi = 16 arctan(1/5) - 4 arctan(1/239)
 * evaluated in scaled integer arithmetic at scale 10^(N+GUARD),
 * GUARD = 15. arctan(1/x) = sum_k (-1)^k / ((2k+1) x^(2k+1)) with
 * terms by repeated integer division (by x^2, then by 2k+1);
 * cumulative truncation error stays far inside the guard digits.
 * Output: digits in rows of 10, "<digits padded to 10>\t:<count>".
 *
 * C has no bignum, so this file carries a minimal one: base 10^9
 * limbs, little-endian, with exactly the operations the algorithm
 * needs (set from small, mul/div by small, add, sub, is-zero,
 * decimal print). The Rust port carries the same design.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#define BASE 1000000000u

typedef struct {
    uint32_t *limb;
    size_t n, cap;
} Big;

static void big_init(Big *b) { b->cap = 64; b->n = 0; b->limb = malloc(b->cap * sizeof(uint32_t)); }
static void big_free(Big *b) { free(b->limb); }
static void big_reserve(Big *b, size_t cap) {
    if (cap > b->cap) { b->cap = cap * 2; b->limb = realloc(b->limb, b->cap * sizeof(uint32_t)); }
}
static void big_trim(Big *b) { while (b->n > 0 && b->limb[b->n - 1] == 0) b->n--; }
static void big_set_small(Big *b, uint32_t v) { big_reserve(b, 1); b->limb[0] = v; b->n = v ? 1 : 0; }
static int big_is_zero(const Big *b) { return b->n == 0; }

static void big_mul_small(Big *b, uint32_t m) {
    if (m == 0) { b->n = 0; return; }
    uint64_t carry = 0;
    for (size_t i = 0; i < b->n; i++) {
        uint64_t cur = (uint64_t)b->limb[i] * m + carry;
        b->limb[i] = (uint32_t)(cur % BASE);
        carry = cur / BASE;
    }
    if (carry) { big_reserve(b, b->n + 1); b->limb[b->n++] = (uint32_t)carry; }
}

/* divide in place by small d; returns nothing (quotient kept). */
static void big_div_small(Big *b, uint32_t d) {
    uint64_t rem = 0;
    for (size_t i = b->n; i-- > 0;) {
        uint64_t cur = rem * BASE + b->limb[i];
        b->limb[i] = (uint32_t)(cur / d);
        rem = cur % d;
    }
    big_trim(b);
}

/* out += a (out and a distinct or same) */
static void big_add(Big *out, const Big *a) {
    size_t n = out->n > a->n ? out->n : a->n;
    big_reserve(out, n + 1);
    uint64_t carry = 0;
    for (size_t i = 0; i < n; i++) {
        uint64_t cur = carry
            + (i < out->n ? out->limb[i] : 0)
            + (i < a->n ? a->limb[i] : 0);
        out->limb[i] = (uint32_t)(cur % BASE);
        carry = cur / BASE;
    }
    out->n = n;
    if (carry) out->limb[out->n++] = (uint32_t)carry;
}

/* out -= a; requires out >= a */
static void big_sub(Big *out, const Big *a) {
    int64_t borrow = 0;
    for (size_t i = 0; i < out->n; i++) {
        int64_t cur = (int64_t)out->limb[i] - borrow - (i < a->n ? (int64_t)a->limb[i] : 0);
        if (cur < 0) { cur += BASE; borrow = 1; } else { borrow = 0; }
        out->limb[i] = (uint32_t)cur;
    }
    big_trim(out);
}

static void big_copy(Big *dst, const Big *src) {
    big_reserve(dst, src->n);
    memcpy(dst->limb, src->limb, src->n * sizeof(uint32_t));
    dst->n = src->n;
}

/* out = arctan(1/x) * scale (scale given as a Big power of ten). */
static void arctan_inv(Big *out, const Big *scale, uint32_t x) {
    Big term, add;
    big_init(&term);
    big_init(&add);
    big_copy(&term, scale);
    big_div_small(&term, x);              /* scale / x */
    big_set_small(out, 0);
    uint32_t x2 = x * x;
    uint32_t k = 1;
    int negate = 0;
    while (!big_is_zero(&term)) {
        big_copy(&add, &term);
        big_div_small(&add, k);           /* term / (2i+1) */
        if (negate) big_sub(out, &add);
        else        big_add(out, &add);
        big_div_small(&term, x2);
        k += 2;
        negate = !negate;
    }
    big_free(&term);
    big_free(&add);
}

int main(int argc, char **argv) {
    int digits = argc > 1 ? atoi(argv[1]) : 1000;
    const int GUARD = 15;
    int total = digits + GUARD;

    /* scale = 10^total as a Big: limb pattern of 10^9 blocks */
    Big scale, a5, a239, pi;
    big_init(&scale); big_init(&a5); big_init(&a239); big_init(&pi);
    /* scale = 10^(total-1): pi's leading 3 is the first of the
     * `digits` output digits, so after the guard drop the value
     * must have exactly `digits` decimal digits. */
    big_set_small(&scale, 1);
    for (int i = 0; i < total - 1; i++) big_mul_small(&scale, 10);

    arctan_inv(&a5, &scale, 5);
    arctan_inv(&a239, &scale, 239);
    big_mul_small(&a5, 16);
    big_mul_small(&a239, 4);
    big_copy(&pi, &a5);
    big_sub(&pi, &a239);

    /* drop the guard digits: divide by 10^GUARD */
    for (int i = 0; i < GUARD; i++) big_div_small(&pi, 10);

    /* decimal string of pi: exactly `digits` characters, most
     * significant first. pi has `digits` digits (leading 3). */
    char *str = malloc((size_t)digits + 1);
    Big tmp;
    big_init(&tmp);
    big_copy(&tmp, &pi);
    for (int i = digits - 1; i >= 0; i--) {
        /* str[i] = tmp mod 10 — via one div_small step on a copy is
         * wasteful; instead peel limb digits: use div by 10 and
         * recover the remainder from a probe copy. Simpler: track
         * remainder by recomputing tmp - (tmp/10)*10 requires mul +
         * sub on copies; digits are cheap here (N <= ~10^4). */
        Big q, back;
        big_init(&q); big_init(&back);
        big_copy(&q, &tmp);
        big_div_small(&q, 10);
        big_copy(&back, &q);
        big_mul_small(&back, 10);
        /* remainder = tmp - back: a single limb's worth */
        Big rem;
        big_init(&rem);
        big_copy(&rem, &tmp);
        big_sub(&rem, &back);
        str[i] = (char)('0' + (rem.n ? (int)rem.limb[0] : 0));
        big_free(&rem);
        big_free(&back);
        big_copy(&tmp, &q);
        big_free(&q);
    }
    str[digits] = '\0';
    big_free(&tmp);

    for (int i = 0; i < digits; i += 10) {
        int take = digits - i < 10 ? digits - i : 10;
        printf("%-10.*s\t:%d\n", take, str + i, i + take);
    }
    free(str);
    big_free(&scale); big_free(&a5); big_free(&a239); big_free(&pi);
    return 0;
}
