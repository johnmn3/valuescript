/* k-nucleotide — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. REFERENCE for
 * this row.
 *
 * Read FASTA from stdin; take the sequence of the section whose
 * description begins ">THREE"; uppercase it. Print the frequency
 * table of all length-1 frames, then all length-2 frames: each
 * line "FRAME COUNT PCT" with PCT = count/total*100 at 3 decimals,
 * sorted by count descending, ties by frame ascending (the row
 * rule, stated in ../README.md). Then the counts of five specific
 * frames, each "%d\tFRAME".
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

static char *seq = NULL;
static size_t seq_len = 0, seq_cap = 0;

static void seq_push(char c) {
    if (seq_len == seq_cap) {
        seq_cap = seq_cap * 2 + 4096;
        seq = (char *)realloc(seq, seq_cap);
    }
    seq[seq_len++] = c;
}

/* Tiny open table for the k<=2 frames (at most 16+4 distinct). */
typedef struct { char key[3]; long count; } Entry;
static Entry table[64];
static int table_n = 0;

static void bump(const char *key, int k) {
    for (int i = 0; i < table_n; i++) {
        if (memcmp(table[i].key, key, (size_t)k) == 0) {
            table[i].count++;
            return;
        }
    }
    memcpy(table[table_n].key, key, (size_t)k);
    table[table_n].key[k] = '\0';
    table[table_n].count = 1;
    table_n++;
}

static int cmp_entries(const void *a, const void *b) {
    const Entry *ea = (const Entry *)a, *eb = (const Entry *)b;
    if (ea->count != eb->count) return ea->count < eb->count ? 1 : -1;
    return strcmp(ea->key, eb->key);
}

static void print_table(int k) {
    table_n = 0;
    long total = (long)seq_len - k + 1;
    for (long i = 0; i + k <= (long)seq_len; i++) bump(seq + i, k);
    qsort(table, (size_t)table_n, sizeof(Entry), cmp_entries);
    for (int i = 0; i < table_n; i++) {
        printf("%s %ld %.3f\n", table[i].key, table[i].count,
               (double)table[i].count / (double)total * 100.0);
    }
    printf("\n");
}

static long count_frame(const char *frame) {
    size_t k = strlen(frame);
    long count = 0;
    for (size_t i = 0; i + k <= seq_len; i++) {
        if (memcmp(seq + i, frame, k) == 0) count++;
    }
    return count;
}

int main(void) {
    char *line = NULL;
    size_t cap = 0;
    ssize_t len;
    int in_three = 0;
    while ((len = getline(&line, &cap, stdin)) >= 0) {
        if (len > 0 && line[len - 1] == '\n') line[--len] = '\0';
        if (line[0] == '>') {
            in_three = (strncmp(line, ">THREE", 6) == 0);
        } else if (in_three) {
            for (ssize_t i = 0; i < len; i++) seq_push((char)toupper((unsigned char)line[i]));
        }
    }
    print_table(1);
    print_table(2);
    static const char *frames[] = {
        "GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"
    };
    for (int i = 0; i < 5; i++) printf("%ld\t%s\n", count_frame(frames[i]), frames[i]);
    free(line);
    free(seq);
    return 0;
}
