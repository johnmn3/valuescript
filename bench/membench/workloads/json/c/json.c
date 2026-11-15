/* json-parse-reserialize — Track 2. Lane C. Variant:
 * rules-faithful. REFERENCE for this row.
 *
 * Parses the generator's document (../gen.c) into a small DOM,
 * computes the aggregates from the tree (count, id sum, score
 * sum, total name characters), re-serializes the tree
 * canonically, and prints the aggregates plus the FNV-1a/64 of
 * the canonical bytes and of the input bytes — a correct round
 * trip makes them equal, and equal to the generator's input_fnv.
 *
 * Grammar: the JSON subset the generator emits (objects, arrays,
 * strings, numbers, true/false/null) parsed by a general
 * recursive-descent parser — whitespace skipped, standard string
 * escapes decoded. DOM numbers keep their source literal text
 * (re-emitted verbatim) and a parsed double for aggregation;
 * object key order is preserved.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

typedef enum { J_NULL, J_BOOL, J_NUM, J_STR, J_ARR, J_OBJ } Kind;

typedef struct Node Node;
struct Node {
    Kind kind;
    int boolean;          /* J_BOOL */
    char *literal;        /* J_NUM: source text */
    double dval;          /* J_NUM: parsed value */
    char *str;            /* J_STR: decoded value */
    Node **items;         /* J_ARR */
    char **keys;          /* J_OBJ */
    Node **vals;          /* J_OBJ */
    size_t n, cap;
};

static const char *cur;
static void skip_ws(void) { while (*cur == ' ' || *cur == '\t' || *cur == '\n' || *cur == '\r') cur++; }
static Node *parse_value(void);
static void die(const char *msg) { fprintf(stderr, "parse error: %s at %.20s\n", msg, cur); exit(1); }

static Node *node_new(Kind k) {
    Node *n = (Node *)calloc(1, sizeof(Node));
    n->kind = k;
    return n;
}

static void node_push(Node *n, char *key, Node *val) {
    if (n->n == n->cap) {
        n->cap = n->cap * 2 + 4;
        n->items = (Node **)realloc(n->items, n->cap * sizeof(Node *));
        n->keys = (char **)realloc(n->keys, n->cap * sizeof(char *));
        n->vals = (Node **)realloc(n->vals, n->cap * sizeof(Node *));
    }
    n->items[n->n] = val;
    if (n->kind == J_OBJ) { n->keys[n->n] = key; n->vals[n->n] = val; }
    n->n++;
}

static char *parse_string_raw(void) {
    if (*cur != '"') die("expected string");
    cur++;
    size_t cap = 32, len = 0;
    char *out = (char *)malloc(cap);
    while (*cur && *cur != '"') {
        char c = *cur++;
        if (c == '\\') {
            char e = *cur++;
            switch (e) {
                case 'n': c = '\n'; break;
                case 't': c = '\t'; break;
                case 'r': c = '\r'; break;
                case 'b': c = '\b'; break;
                case 'f': c = '\f'; break;
                case '/': c = '/'; break;
                case '\\': c = '\\'; break;
                case '"': c = '"'; break;
                case 'u': {
                    unsigned code = 0;
                    for (int i = 0; i < 4; i++) {
                        char h = *cur++;
                        code = code * 16 + (h <= '9' ? (unsigned)(h - '0')
                                            : h <= 'f' ? (unsigned)(h - 'a' + 10)
                                                       : (unsigned)(h - 'A' + 10));
                    }
                    /* generator never emits \u; store '?' for
                     * non-ASCII rather than encode UTF-8 here */
                    c = code < 128 ? (char)code : '?';
                    break;
                }
                default: die("bad escape");
            }
        }
        if (len + 1 >= cap) { cap *= 2; out = (char *)realloc(out, cap); }
        out[len++] = c;
    }
    if (*cur != '"') die("unterminated string");
    cur++;
    out[len] = '\0';
    return out;
}

static Node *parse_value(void) {
    skip_ws();
    Node *n;
    switch (*cur) {
        case '{': {
            cur++;
            n = node_new(J_OBJ);
            skip_ws();
            if (*cur == '}') { cur++; return n; }
            for (;;) {
                skip_ws();
                char *key = parse_string_raw();
                skip_ws();
                if (*cur != ':') die("expected :");
                cur++;
                Node *val = parse_value();
                node_push(n, key, val);
                skip_ws();
                if (*cur == ',') { cur++; continue; }
                if (*cur == '}') { cur++; return n; }
                die("expected , or }");
            }
        }
        case '[': {
            cur++;
            n = node_new(J_ARR);
            skip_ws();
            if (*cur == ']') { cur++; return n; }
            for (;;) {
                Node *val = parse_value();
                node_push(n, NULL, val);
                skip_ws();
                if (*cur == ',') { cur++; continue; }
                if (*cur == ']') { cur++; return n; }
                die("expected , or ]");
            }
        }
        case '"': {
            n = node_new(J_STR);
            n->str = parse_string_raw();
            return n;
        }
        case 't':
            if (strncmp(cur, "true", 4)) die("bad literal");
            cur += 4;
            n = node_new(J_BOOL); n->boolean = 1;
            return n;
        case 'f':
            if (strncmp(cur, "false", 5)) die("bad literal");
            cur += 5;
            n = node_new(J_BOOL); n->boolean = 0;
            return n;
        case 'n':
            if (strncmp(cur, "null", 4)) die("bad literal");
            cur += 4;
            return node_new(J_NULL);
        default: {
            const char *start = cur;
            while ((*cur >= '0' && *cur <= '9') || *cur == '-' || *cur == '+' ||
                   *cur == '.' || *cur == 'e' || *cur == 'E') cur++;
            if (cur == start) die("bad number");
            size_t len = (size_t)(cur - start);
            n = node_new(J_NUM);
            n->literal = (char *)malloc(len + 1);
            memcpy(n->literal, start, len);
            n->literal[len] = '\0';
            n->dval = strtod(n->literal, NULL);
            return n;
        }
    }
}

/* canonical serialization into a growing buffer with FNV */
static char *sbuf;
static size_t slen, scap;
static uint64_t fnv;
static void sputc(char c) {
    if (slen + 1 >= scap) { scap = scap * 2 + 1024; sbuf = (char *)realloc(sbuf, scap); }
    sbuf[slen++] = c;
    fnv ^= (unsigned char)c;
    fnv *= 1099511628211ULL;
}
static void sputs(const char *s) { while (*s) sputc(*s++); }

static void serialize(Node *n) {
    switch (n->kind) {
        case J_NULL: sputs("null"); break;
        case J_BOOL: sputs(n->boolean ? "true" : "false"); break;
        case J_NUM: sputs(n->literal); break;
        case J_STR: {
            sputc('"');
            for (const char *p = n->str; *p; p++) {
                if (*p == '"' || *p == '\\') { sputc('\\'); sputc(*p); }
                else sputc(*p);
            }
            sputc('"');
            break;
        }
        case J_ARR: {
            sputc('[');
            for (size_t i = 0; i < n->n; i++) {
                if (i) sputc(',');
                serialize(n->items[i]);
            }
            sputc(']');
            break;
        }
        case J_OBJ: {
            sputc('{');
            for (size_t i = 0; i < n->n; i++) {
                if (i) sputc(',');
                sputc('"');
                sputs(n->keys[i]);
                sputc('"');
                sputc(':');
                serialize(n->vals[i]);
            }
            sputc('}');
            break;
        }
    }
}

static Node *obj_get(Node *o, const char *key) {
    for (size_t i = 0; i < o->n; i++) {
        if (strcmp(o->keys[i], key) == 0) return o->vals[i];
    }
    return NULL;
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s <input.json>\n", argv[0]); return 1; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror("open"); return 1; }
    fseek(f, 0, SEEK_END);
    long flen = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *text = (char *)malloc((size_t)flen + 1);
    if (fread(text, 1, (size_t)flen, f) != (size_t)flen) { perror("read"); return 1; }
    fclose(f);
    text[flen] = '\0';

    uint64_t input_fnv = 14695981039346656037ULL;
    for (long i = 0; i < flen; i++) {
        input_fnv ^= (unsigned char)text[i];
        input_fnv *= 1099511628211ULL;
    }

    cur = text;
    Node *root = parse_value();

    long long sum_ids = 0;
    double sum_scores = 0.0;
    long long name_chars = 0;
    for (size_t i = 0; i < root->n; i++) {
        Node *rec = root->items[i];
        sum_ids += strtoll(obj_get(rec, "id")->literal, NULL, 10);
        sum_scores += obj_get(rec, "score")->dval;
        name_chars += (long long)strlen(obj_get(rec, "name")->str);
    }

    fnv = 14695981039346656037ULL;
    serialize(root);

    printf("count %zu\n", root->n);
    printf("sum_ids %lld\n", sum_ids);
    printf("sum_scores %.3f\n", sum_scores);
    printf("name_chars %lld\n", name_chars);
    printf("roundtrip_fnv %016llx\n", (unsigned long long)fnv);
    printf("input_fnv %016llx\n", (unsigned long long)input_fnv);
    return 0;
}
