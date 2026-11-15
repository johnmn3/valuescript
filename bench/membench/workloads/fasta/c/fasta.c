/* fasta — Benchmarks Game task, written from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. REFERENCE for the
 * fasta row, and the deterministic input generator for the
 * reverse-complement / k-nucleotide / regex-redux rows.
 *
 * LCG: last = (last * 3877 + 29573) mod 139968, seed 42; a draw is
 * last/139968 as an IEEE double. Sections: ONE = the ALU sequence
 * repeated for 2n bases; TWO = 3n bases drawn from the IUB table;
 * THREE = 5n bases drawn from the Homo sapiens table. Lines wrap at
 * 60 bases. Cumulative probabilities are built by successive double
 * addition in table order — every port does the same additions in
 * the same order, so selections agree bit for bit.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define IM 139968
#define IA 3877
#define IC 29573

static int last = 42;
static double gen_random(void) {
    last = (last * IA + IC) % IM;
    return (double)last / (double)IM;
}

static const char ALU[] =
    "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG"
    "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA"
    "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT"
    "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA"
    "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG"
    "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC"
    "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA";

typedef struct { char c; double p; } Prob;

static Prob iub[] = {
    {'a', 0.27}, {'c', 0.12}, {'g', 0.12}, {'t', 0.27},
    {'B', 0.02}, {'D', 0.02}, {'H', 0.02}, {'K', 0.02},
    {'M', 0.02}, {'N', 0.02}, {'R', 0.02}, {'S', 0.02},
    {'V', 0.02}, {'W', 0.02}, {'Y', 0.02}
};
static Prob homo[] = {
    {'a', 0.3029549426680}, {'c', 0.1979883004921},
    {'g', 0.1975473066391}, {'t', 0.3015094502008}
};

#define LINE 60

static void make_cumulative(Prob *t, int n) {
    double sum = 0.0;
    for (int i = 0; i < n; i++) { sum += t[i].p; t[i].p = sum; }
}

static char pick(const Prob *t, int n, double r) {
    for (int i = 0; i < n; i++) if (r < t[i].p) return t[i].c;
    return t[n - 1].c;
}

static void write_repeat(int count) {
    char buf[LINE + 1];
    int alen = (int)strlen(ALU);
    int pos = 0;
    while (count > 0) {
        int take = count < LINE ? count : LINE;
        for (int i = 0; i < take; i++) {
            buf[i] = ALU[pos];
            pos = (pos + 1) % alen;
        }
        buf[take] = '\0';
        puts(buf);
        count -= take;
    }
}

static void write_random(const Prob *t, int n, int count) {
    char buf[LINE + 1];
    while (count > 0) {
        int take = count < LINE ? count : LINE;
        for (int i = 0; i < take; i++) buf[i] = pick(t, n, gen_random());
        buf[take] = '\0';
        puts(buf);
        count -= take;
    }
}

int main(int argc, char *argv[]) {
    int n = (argc > 1) ? atoi(argv[1]) : 1000;
    make_cumulative(iub, 15);
    make_cumulative(homo, 4);
    puts(">ONE Homo sapiens alu");
    write_repeat(2 * n);
    puts(">TWO IUB ambiguity codes");
    write_random(iub, 15, 3 * n);
    puts(">THREE Homo sapiens frequency");
    write_random(homo, 4, 5 * n);
    return 0;
}
