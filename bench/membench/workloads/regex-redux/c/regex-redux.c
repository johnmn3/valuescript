/* regex-redux — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. REFERENCE for
 * this row.
 *
 * Read FASTA from stdin. Strip description lines and newlines,
 * leaving the concatenated sequence. Count non-overlapping
 * matches of the nine published variant patterns (in order,
 * print "pattern count"). Then replace every IUB ambiguity code
 * by its alternation (single pass) and print three lengths: the
 * input byte count, the stripped sequence length, and the
 * replaced sequence length.
 *
 * POSIX ERE via regcomp/regexec. For these nine patterns the two
 * alternatives are mutually exclusive at any start position and
 * every alternative has a fixed match length, so leftmost-longest
 * (POSIX) and leftmost-first (PCRE/RE2/JS) counts agree.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <regex.h>

static const char *patterns[9] = {
    "agggtaaa|tttaccct",
    "[cgt]gggtaaa|tttaccc[acg]",
    "a[act]ggtaaa|tttacc[agt]t",
    "ag[act]gtaaa|tttac[agt]ct",
    "agg[act]taaa|ttta[agt]cct",
    "aggg[acg]aaa|ttt[cgt]ccct",
    "agggt[cgt]aa|tt[acg]accct",
    "agggta[cgt]a|t[acg]taccct",
    "agggtaa[cgt]|[acg]ttaccct"
};

static long count_matches(const char *pat, const char *s) {
    regex_t re;
    if (regcomp(&re, pat, REG_EXTENDED) != 0) {
        fprintf(stderr, "bad pattern %s\n", pat);
        exit(1);
    }
    long n = 0;
    const char *p = s;
    regmatch_t m;
    while (regexec(&re, p, 1, &m, 0) == 0) {
        n++;
        if (m.rm_eo <= 0) break;
        p += m.rm_eo;
    }
    regfree(&re);
    return n;
}

static const char *replacement(char c) {
    switch (c) {
        case 'B': case 'b': return "(C|G|T)";
        case 'D': case 'd': return "(A|G|T)";
        case 'H': case 'h': return "(A|C|T)";
        case 'K': case 'k': return "(G|T)";
        case 'M': case 'm': return "(A|C)";
        case 'N': case 'n': return "(A|C|G|T)";
        case 'R': case 'r': return "(A|G)";
        case 'S': case 's': return "(C|G)";
        case 'U': case 'u': return "(T)";
        case 'V': case 'v': return "(A|C|G)";
        case 'W': case 'w': return "(A|T)";
        case 'Y': case 'y': return "(C|T)";
        default: return NULL;
    }
}

int main(void) {
    /* read all of stdin */
    size_t cap = 1 << 20, len = 0;
    char *input = (char *)malloc(cap);
    size_t r;
    while ((r = fread(input + len, 1, cap - len, stdin)) > 0) {
        len += r;
        if (len == cap) {
            cap *= 2;
            input = (char *)realloc(input, cap);
        }
    }

    /* strip: skip description lines (from '>' to newline) and
     * newlines; keep every other byte */
    char *seq = (char *)malloc(len + 1);
    size_t sl = 0;
    int in_desc = 0;
    for (size_t i = 0; i < len; i++) {
        char c = input[i];
        if (c == '\n') { in_desc = 0; continue; }
        if (c == '>') { in_desc = 1; continue; }
        if (!in_desc) seq[sl++] = c;
    }
    seq[sl] = '\0';

    for (int i = 0; i < 9; i++) {
        printf("%s %ld\n", patterns[i], count_matches(patterns[i], seq));
    }

    /* single-pass IUB replacement; measure the result length */
    size_t replaced_len = 0;
    for (size_t i = 0; i < sl; i++) {
        const char *rep = replacement(seq[i]);
        replaced_len += rep ? strlen(rep) : 1;
    }

    printf("\n%zu\n%zu\n%zu\n", len, sl, replaced_len);
    free(input);
    free(seq);
    return 0;
}
