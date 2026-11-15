/* reverse-complement — Benchmarks Game task, from the published
 * spec. Lane C Track 1 port. Variant: rules-faithful. REFERENCE
 * for this row.
 *
 * Read FASTA sections from stdin. For each section: print the
 * description line unchanged, then the reverse complement of the
 * sequence, wrapped at 60 bases per line. Complement table is the
 * game's IUPAC table; lowercase input complements to the UPPERCASE
 * complement (the classic entries' behaviour).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char comp[256];

static void build_table(void) {
    for (int i = 0; i < 256; i++) comp[i] = (char)i;
    comp['A'] = 'T'; comp['a'] = 'T';
    comp['B'] = 'V'; comp['b'] = 'V';
    comp['C'] = 'G'; comp['c'] = 'G';
    comp['D'] = 'H'; comp['d'] = 'H';
    comp['H'] = 'D'; comp['h'] = 'D';
    comp['K'] = 'M'; comp['k'] = 'M';
    comp['M'] = 'K'; comp['m'] = 'K';
    comp['N'] = 'N'; comp['n'] = 'N';
    comp['R'] = 'Y'; comp['r'] = 'Y';
    comp['S'] = 'S'; comp['s'] = 'S';
    comp['T'] = 'A'; comp['t'] = 'A';
    comp['U'] = 'A'; comp['u'] = 'A';
    comp['V'] = 'B'; comp['v'] = 'B';
    comp['W'] = 'W'; comp['w'] = 'W';
    comp['Y'] = 'R'; comp['y'] = 'R';
}

static char *seq = NULL;
static size_t seq_len = 0, seq_cap = 0;

static void flush_section(const char *header) {
    if (header == NULL) return;
    puts(header);
    size_t i = seq_len;
    while (i > 0) {
        size_t take = i < 60 ? i : 60;
        char line[61];
        for (size_t j = 0; j < take; j++) line[j] = comp[(unsigned char)seq[i - 1 - j]];
        line[take] = '\0';
        puts(line);
        i -= take;
    }
    seq_len = 0;
}

int main(void) {
    build_table();
    char *line = NULL;
    size_t cap = 0;
    ssize_t len;
    char header[1024];
    int have_header = 0;
    while ((len = getline(&line, &cap, stdin)) >= 0) {
        if (len > 0 && line[len - 1] == '\n') line[--len] = '\0';
        if (line[0] == '>') {
            if (have_header) flush_section(header);
            strncpy(header, line, sizeof(header) - 1);
            header[sizeof(header) - 1] = '\0';
            have_header = 1;
        } else {
            if (seq_len + (size_t)len > seq_cap) {
                seq_cap = (seq_len + (size_t)len) * 2 + 1024;
                seq = (char *)realloc(seq, seq_cap);
            }
            memcpy(seq + seq_len, line, (size_t)len);
            seq_len += (size_t)len;
        }
    }
    if (have_header) flush_section(header);
    free(line);
    free(seq);
    return 0;
}
