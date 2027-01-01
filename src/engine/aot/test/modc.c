/*
 * aot/test/modc.c: the module translator (emit-c/modc-vs, carried as vs-modc-seed.c) as its callers see it: `vs-aot --modc`
 * writes a module's C, `vs-aot --ir` its code for the interpreter. A module that is not valid, or that holds an instruction no
 * engine here runs, is refused by name and place and leaves no file: never wrong C.
 *
 *   cc -Wno-format-truncation -o <aot>/out/modc-test <aot>/test/modc.c && <aot>/out/modc-test
 *
 * What the C and the code compute is run.c's to compare, against wasmtime. The modules here are written byte by byte, so no
 * assembler is asked for. PASS or FAIL a row; exit 0 only when none fails.
 */
#define _GNU_SOURCE
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

static char AOT[PATH_MAX], T[PATH_MAX];
static int FAILS, ROWS;
static void check(int ok, const char *what, const char *got) {
  ROWS++;
  if (!ok) FAILS++;
  printf("%s %s%s%s\n", ok ? "PASS" : "FAIL", what, ok || !got ? "" : ": ", ok || !got ? "" : got);
}

typedef struct { unsigned char b[256]; size_t n; } bytes;
#define LIT(...) (bytes) {{__VA_ARGS__}, sizeof((unsigned char[]) {__VA_ARGS__})}
static void add(bytes *o, const unsigned char *b, size_t n) { memcpy(o->b + o->n, b, n); o->n += n; }
#define ADD(o, ...) add(o, (const unsigned char[]) {__VA_ARGS__}, sizeof((unsigned char[]) {__VA_ARGS__}))
/* one function, exported as "f": ps and rs i32s in and out, a memory when mem, then the code */
static bytes module(int ps, int rs, int mem, bytes code) {
  bytes o = LIT(0, 'a', 's', 'm', 1, 0, 0, 0);
  ADD(&o, 1, 4 + ps + rs, 1, 0x60, ps);
  for (int i = 0; i < ps; i++) ADD(&o, 0x7f);
  ADD(&o, rs);
  for (int i = 0; i < rs; i++) ADD(&o, 0x7f);
  ADD(&o, 3, 2, 1, 0);
  if (mem) ADD(&o, 5, 3, 1, 0, 1);
  ADD(&o, 7, 5, 1, 1, 'f', 0, 0, 10, code.n + 4, 1, code.n + 2, 0);
  add(&o, code.b, code.n);
  ADD(&o, 0x0b);
  return o;
}

/* THE OPEN VERSIONS, the copies, the parts. f0 copies the keystream's flag, word 480, to global 0, so that is its mirror; f1 is the
 * kernel's row program/read; f2 has no name, is long and calls f1; f3 is a user's and calls f1. All but f0 test the flag */
static size_t flag_module(unsigned char *o, int stores) {
  static const unsigned char top[] = {0, 'a', 's', 'm', 1, 0, 0, 0, 1, 8, 2, 0x60, 0, 0, 0x60, 0, 1, 0x7f, 3, 5, 4, 0, 1, 1, 1, 5, 3, 1, 0, 1,
      6, 11, 2, 0x7f, 1, 0x41, 0, 0x0b, 0x7f, 0, 0x41, 7, 0x0b, 10},
    f01[] = {4, 11, 0, 0x41, 0xe0, 3, 0xfe, 0x10, 2, 0, 0x24, 0, 0x0b, 8, 0, 0x41, 0, 0x28, 2, 0xe0, 3, 0x0b},
    both[] = {0x41, 0, 0x28, 2, 0xe0, 3, 0x23, 0, 0x6a, 0x6a}, store[] = {0x41, 0, 0x41, 7, 0x36, 2, 0}, end[] = {0x23, 1, 0x6a, 0x0b},
    f3[] = {11, 0, 0x10, 1, 0x41, 0, 0x28, 2, 0xe0, 3, 0x6a, 0x0b};
  size_t n = sizeof top, section = n, body;
#define PUT(x) (memcpy(o + n, x, sizeof x), n += sizeof x)
#define SIZE_AT(at) (o[at] = ((n - at - 3) & 127) | 128, o[at + 1] = ((n - at - 3) >> 7 & 127) | 128, o[at + 2] = (n - at - 3) >> 14)
  memcpy(o, top, n);
  n += 3; PUT(f01);
  body = n; n += 3; o[n++] = 0;
  for (int i = 0; i < stores; i++) PUT(store);
  o[n++] = 0x10; o[n++] = 1;
  for (int i = 0; i < 4; i++) PUT(both);
  for (int i = 0; i < 40; i++) o[n++] = 0x45;   /* i32.eqz: each is a line of C */
  PUT(end);
  SIZE_AT(body); PUT(f3); SIZE_AT(section);
  return n;
}

static char *slurp(const char *p, size_t *n) {
  FILE *f = fopen(p, "rb");
  char *b;
  long k;
  if (!f) return 0;
  fseek(f, 0, SEEK_END); k = ftell(f); rewind(f);
  b = calloc(1, k + 1);
  if (fread(b, 1, k, f) != (size_t) k) k = 0;
  fclose(f);
  if (n) *n = k;
  return b;
}
static const char *put(const char *name, const void *b, size_t n) {
  static char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s", T, name);
  FILE *f = fopen(p, "wb");
  if (!f || fwrite(b, 1, n, f) != n || fclose(f)) { perror(p); exit(2); }
  return p;
}
/* vs-aot with these words; its exit code, its stderr in *err */
static int vs_aot(char **err, const char *const *av) {
  char tool[PATH_MAX * 2], ep[PATH_MAX * 2];
  const char *v[12] = {0};
  int st, n = 1;
  snprintf(tool, sizeof tool, "%s/out/vs-aot", AOT);
  snprintf(ep, sizeof ep, "%s/err", T);
  v[0] = tool;
  while (*av) v[n++] = *av++;
  fflush(stdout);
  pid_t c = fork();
  if (c == 0) {
    int e = open(ep, O_WRONLY | O_CREAT | O_TRUNC, 0644), o = open("/dev/null", O_WRONLY);
    dup2(e, 2); dup2(o, 1);
    execv(tool, (char *const *) v);
    _exit(98);
  }
  waitpid(c, &st, 0);
  *err = slurp(ep, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 256;
}
#define RUN(err, ...) vs_aot(err, (const char *const[]) {__VA_ARGS__, 0})

static const struct { const char *what; int whole, ps, rs, mem; bytes code; const char *said; } BAD[] = {
  {"a file of nothing", 1, 0, 0, 0, {{0}, 0}, "no wasm module of version 1"},
  {"another magic", 1, 0, 0, 0, LIT(0, 'a', 's', 'n', 1, 0, 0, 0), "no wasm module of version 1"},
  {"version 2", 1, 0, 0, 0, LIT(0, 'a', 's', 'm', 2, 0, 0, 0), "no wasm module of version 1"},
  {"a section out of order", 1, 0, 0, 0, LIT(0, 'a', 's', 'm', 1, 0, 0, 0, 3, 2, 1, 0, 1, 4, 1, 0x60, 0, 0),
   "unexpected content after last section, at byte 14 of the module"},
  {"an i64 added to an i32", 0, 2, 1, 0, LIT(0x20, 0, 0x42, 1, 0x6a), "type mismatch, at byte 37 of the module"},
  {"one operand of two", 0, 2, 1, 0, LIT(0x20, 0, 0x6a), "type mismatch: the stack has too few operands, at byte 35 of the module"},
  {"a local past the last", 0, 2, 1, 0, LIT(0x20, 7), "unknown local, at byte 33 of the module"},
  {"a branch out of the function", 0, 0, 0, 0, LIT(0x0c, 4), "unknown label, at byte 30 of the module"},
  {"a load without a memory", 0, 1, 1, 0, LIT(0x20, 0, 0x28, 2, 8), "unknown memory, at byte 34 of the module"},
  {"an alignment over the natural", 0, 1, 1, 1, LIT(0x20, 0, 0x28, 3, 8), "alignment must not be larger than natural, at byte 39 of the module"},
  {"an opcode that is none", 0, 0, 0, 0, LIT(0x27), "illegal opcode 0x27, at byte 30 of the module"},
  {"a prefix's number that is none", 0, 0, 0, 0, LIT(0xfc, 0x60), "illegal opcode 0xfc 0x60, at byte 30 of the module"},
  {"the threads' prefix the same", 0, 0, 0, 0, LIT(0xfe, 0x70), "illegal opcode 0xfe 0x70, at byte 30 of the module"},
  {"a number of two bytes", 0, 0, 0, 0, LIT(0xfd, 0xff, 0x03), "illegal opcode 0xfd 0x1ff, at byte 30 of the module"},
  {"an instruction of the garbage collector's", 0, 0, 0, 0, LIT(0xfb, 0x1c), "opcode REF_I31 in function 0, at byte 30 of the module"},
};

int main(int argc, char **argv) {
  char self[PATH_MAX], w[PATH_MAX * 2], w2[PATH_MAX * 2], c[PATH_MAX * 2], c2[PATH_MAX * 2], names[PATH_MAX * 2], what[300], *err, *a, *b;
  size_t n = 0, m = 0;
  bytes plus = module(2, 1, 0, LIT(0x20, 0, 0x20, 1, 0x6a));
  if (!realpath(argc > 1 ? argv[1] : argv[0], self)) { perror(argv[0]); return 2; }
  if (argc < 2) { *strrchr(self, '/') = 0; *strrchr(self, '/') = 0; }   /* <aot>/out/modc-test */
  snprintf(AOT, sizeof AOT, "%s", self);
  snprintf(T, sizeof T, "%s/modc-test.XXXXXX", getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(c, sizeof c, "%s/cache", T);
  setenv("VS_AOT_CACHE", c, 1);
  snprintf(c, sizeof c, "%s/m.c", T);
  snprintf(c2, sizeof c2, "%s/m2.c", T);

  snprintf(w, sizeof w, "%s", put("m.wasm", plus.b, plus.n));
  snprintf(w2, sizeof w2, "%s", put("m2.wasm", plus.b, plus.n));
  check(RUN(&err, "--modc", w, c) == 0 && !*err, "a function that adds is translated, and nothing is said", err);
  a = slurp(c, &n);
  check(a && strstr(a, "#include \"vsmod.h\"") && strstr(a, "static int32_t f0(vs_inst *I, int32_t l0, int32_t l1)")
        && strstr(a, "si0 = (int32_t) ((uint32_t) si0 + (uint32_t) si1);") && strstr(a, "vsmod_describe(void) { vs_hw_init(); return &DESC; }"),
        "its C: the function, its add and the module's table of itself", 0);
  RUN(&err, "--modc", w2, c2);
  b = slurp(c2, &m);
  check(a && b && n == m && !memcmp(a, b, n), "the same module a second time is the same C", 0);
  snprintf(names, sizeof names, "%s", put("m.names", "0\tmy.ns/plus\n", 13));
  check(RUN(&err, "--modc", w, c, "--split", "8", "--names", names) == 0, "with a file of names", err);
  snprintf(c2, sizeof c2, "%s/m.n.my_2ens.0.c", T);
  b = slurp(c2, 0);
  check(b && strstr(b, "int32_t F_my_2ens_2fplus(vs_inst *I, int32_t l0, int32_t l1) {"), "the function is in its namespace's file, under its name", 0);

  static unsigned char flag[20000];
  snprintf(names, sizeof names, "%s", put("flag.names", "1\tprogram/read\n3\tuser/main\n", 27));
  snprintf(w2, sizeof w2, "%s", put("flag.wasm", flag, flag_module(flag, 0)));
  check(RUN(&err, "--modc", w2, c, "--split", "8", "--names", names) == 0, "a module that tests the keystream's flag", err);
  snprintf(c2, sizeof c2, "%s/m.n._28unnamed_29.0.c", T);
  a = slurp(c2, 0);
  check(a && strstr(a, "VS_HIDDEN int32_t U_2(vs_inst *I) {\n  if (VS_OPEN(I)) { return U_2_o(I); }\n  return U_2_k(I);\n}\n"),
        "a long function of the kernel's is a door: its open version while the flag is off, else its own body", 0);
  b = a ? strstr(a, "VS_HIDDEN int32_t U_2_o(vs_inst *I) {") : 0;
  if (b && strstr(b, "\n}\n")) *strstr(b, "\n}\n") = 0;
  check(b && strstr(b, " = F_program_2fread_o(I);") && !strstr(b, "gget_i(") && !strstr(b, "ld_i32"),
        "the open version tests nothing, and calls the open version of what it calls", b);
  check(a && strstr(a, "VS_COPY int32_t F_program_2fread_o(vs_inst *I) {"), "a small function of another file is copied beside its caller", 0);
  snprintf(c2, sizeof c2, "%s/m.n.user.0.c", T);
  a = slurp(c2, 0);
  check(a && strstr(a, "VS_COPY int32_t F_program_2fread(vs_inst *I) {") && !strstr(a, "VS_OPEN") && !strstr(a, "_o("),
        "a user's function keeps its tests; the kernel's small one is copied there too", 0);
  /* f2 with 2300 stores in a row: a door whose two versions are written in parts. The Java translator renamed part 0 here, not the version */
  snprintf(w2, sizeof w2, "%s", put("flag.wasm", flag, flag_module(flag, 2300)));
  check(RUN(&err, "--modc", w2, c, "--split", "8", "--names", names) == 0, "the same with a long straight function", err);
  snprintf(c2, sizeof c2, "%s/m.n._28unnamed_29.0.c", T);
  a = slurp(c2, 0);
  check(a && strstr(a, "\nstatic __attribute__((noinline)) void part0_U_2_k(vs_inst *I) {") && strstr(a, "\n  part0_U_2_k(I);\n  part1_U_2_k(I);\n")
        && strstr(a, "\n  part0_U_2_o(I);\n  part1_U_2_o(I);\n") && strstr(a, "\nVS_HIDDEN int32_t U_2_k(vs_inst *I) {")
        && strstr(a, " U_2(vs_inst *I) {") && !strstr(strstr(a, " U_2(vs_inst *I) {") + 1, " U_2(vs_inst *I) {"),
        "it is written in parts, called in turn, under the name of the version they are of", 0);

  int wrong = 0;
  for (size_t k = 0; k < plus.n; k++) {
    unlink(c);
    snprintf(w2, sizeof w2, "%s", put("cut.wasm", plus.b, k));
    /* two of them are modules: the bare header, and it with the types */
    int rc = RUN(&err, "--modc", w2, c), ok = k == 8 || k == 8 + 9;
    if (rc != (ok ? 0 : 72) || (access(c, F_OK) == 0) != ok || (!ok && !strstr(err, "not compiled: "))) { wrong++; printf("  cut to %zu bytes: exit %d, %s\n", k, rc, err); }
    free(err);
  }
  check(!wrong, "cut short at each of its bytes: refused with a reason, and no file, but where what is left is a module", 0);

  for (size_t i = 0; i < sizeof BAD / sizeof *BAD; i++) {
    bytes x = BAD[i].whole ? BAD[i].code : module(BAD[i].ps, BAD[i].rs, BAD[i].mem, BAD[i].code);
    unlink(c);
    snprintf(w, sizeof w, "%s", put("bad.wasm", x.b, x.n));
    int rc = RUN(&err, "--modc", w, c);
    snprintf(what, sizeof what, "%s: refused as \"%s\", no file", BAD[i].what, BAD[i].said);
    check(rc == 72 && strstr(err, "not compiled: ") && strstr(err, BAD[i].said) && access(c, F_OK) != 0, what, err);
    rc = RUN(&err, "--ir", w);
    snprintf(what, sizeof what, "%s: the same for the interpreter's code", BAD[i].what);
    check(rc == 72 && strstr(err, BAD[i].said), what, err);
  }
  /* a file of 4.4 GB that holds one byte: it is refused by its size, before a byte of it is read */
  unlink(c);
  snprintf(w, sizeof w, "%s", put("large.wasm", "", 0));
  if (truncate(w, 4400000000) == 0) {
    int rc = RUN(&err, "--modc", w, c);
    check(rc == 72 && strstr(err, "too large for VS: it compiles to a module of 4400 MB") && !strstr(err, "Java") && access(c, F_OK) != 0,
          "a module larger than any that is translated: said in words, with its size", err);
    unlink(w);
  }
#ifdef __linux__
  /* a module of 20 MB (a custom section) and 30 MB of memory: it can be read, and then the machine gives no more. That is said, and it
   * is not called a fault of the module, which would be kept as one */
  enum { BIG = 20000000 };
  static unsigned char big[BIG + 256];
  static const unsigned char custom[] = {0, 0x80, 0xda, 0xc4, 0x09};   /* its size, seven bits at a time */
  memcpy(big, plus.b, plus.n);
  memcpy(big + plus.n, custom, sizeof custom);
  snprintf(w, sizeof w, "%s", put("big.wasm", big, plus.n + sizeof custom + BIG));
  check(RUN(&err, "--modc", w, c) == 0, "20 MB, with the memory there is", err);
  unlink(c);
  struct rlimit was, little = {30000000, RLIM_INFINITY};
  getrlimit(RLIMIT_DATA, &was);
  little.rlim_max = was.rlim_max;
  setrlimit(RLIMIT_DATA, &little);
  int rc = RUN(&err, "--modc", w, c);
  setrlimit(RLIMIT_DATA, &was);
  check(rc == 72 && strstr(err, "out of memory") && !strstr(err, "not compiled: ") && access(c, F_OK) != 0,
        "20 MB, with no memory to be had: said, and not as the module's fault", err);
#endif
  snprintf(what, sizeof what, "rm -r '%s'", T);
  if (system(what)) return 2;
  printf("%s: %d of %d passed, %d failed\n", FAILS ? "FAIL" : "PASS", ROWS - FAILS, ROWS, FAILS);
  return FAILS ? 1 : 0;
}
