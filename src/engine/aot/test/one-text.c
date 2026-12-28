/*
 * aot/test/one-text.c: a small module's files compiled as one text (vs-aot.c one_text) give the module its parts give.
 *
 *   cc -Wno-format-truncation -o <aot>/out/one-text-test <aot>/test/one-text.c && <aot>/out/one-text-test
 *
 * Each case is a module of parts and a main file in a fresh folder, built once as compile_native decides and once in its
 * parts (NO_ONE_TEXT); both are loaded and asked, and the compiler's starts are counted (the cc is this program under the
 * name count-cc: it notes the file and execs the real one). Before one_text every module was as many starts as files.
 */
#define main vs_aot_main
#include "../vs-aot.c"
#undef main
#include <dlfcn.h>

static int FAILS;
static char T[PATH_MAX / 2];
static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); if (!ok) FAILS++; }

/* the module `name` built (apart: in its parts): what its ask() says in *said, the starts of the compiler for a .c in *starts */
static int build(const char *name, const char *const *files, const char *header, int apart, int *starts, int *said) {
  char d[PATH_MAX], p[PATH_MAX + 80], host[PATH_MAX + 8], obj[PATH_MAX + 16], cdir[PATH_MAX + 8], log[PATH_MAX + 16];
  int st, in[2], ans[2] = {-1, -1};
  snprintf(d, sizeof d, "%s/%s%s", T, name, apart ? "-apart" : "");
  snprintf(cdir, sizeof cdir, "%s/c", d); snprintf(host, sizeof host, "%s/host", d);
  snprintf(obj, sizeof obj, "%s/module.so", d); snprintf(log, sizeof log, "%s/starts", d);
  mkdir(d, 0755); mkdir(cdir, 0755);
  snprintf(p, sizeof p, "%s/vsmod.h", cdir); put(p, "#include <stdint.h>\n#define VS_HIDDEN __attribute__((visibility(\"hidden\")))\n");
  snprintf(p, sizeof p, "%s/module.h", cdir); put(p, header);
  for (int i = 0; files[i]; i += 2) { snprintf(p, sizeof p, "%s/%s", cdir, files[i]); put(p, files[i + 1]); }
  setenv("COUNT_CC", log, 1);
  fflush(stdout); fflush(stderr);
  if (pipe(in) != 0) return 2;
  pid_t c = fork();
  if (c == 0) {
    NO_ONE_TEXT = apart;
    compile_native(cdir, host, obj, 0, 1);
    void *h = dlopen(obj, RTLD_NOW);
    int (*ask)(void) = h ? (int (*)(void)) dlsym(h, "ask") : 0;
    if (!ask) { fprintf(stderr, "%s\n", dlerror()); _exit(98); }
    int v = ask();
    _exit(write(in[1], &v, sizeof v) == sizeof v ? 0 : 97);
  }
  close(in[1]);
  if (read(in[0], ans, sizeof ans[0]) != sizeof ans[0]) ans[0] = -1;
  close(in[0]);
  waitpid(c, &st, 0);
  *said = ans[0];
  *starts = 0;
  FILE *f = fopen(log, "r");
  for (int ch; f && (ch = fgetc(f)) != EOF;) *starts += ch == '\n';
  if (f) fclose(f);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}

static void both(const char *name, const char *const *files, const char *header, int want, int starts, const char *what) {
  int s1, v1, s2, v2, e1 = build(name, files, header, 0, &s1, &v1), e2 = build(name, files, header, 1, &s2, &v2);
  if (e1 || e2 || v1 != want || v2 != want || s1 != starts) printf("  exit %d and %d, answers %d and %d (want %d), starts %d (want %d) and %d\n", e1, e2, v1, v2, want, s1, starts, s2);
  check(!e1 && !e2 && v1 == want && v2 == want && s1 == starts, what);
}

#define H "#include \"module.h\"\n"
int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX], cc[PATH_MAX];
  if (!strcmp(b, "count-cc")) {
    for (int i = 1; i < argc; i++) {
      size_t l = strlen(argv[i]);
      if (l > 2 && !strcmp(argv[i] + l - 2, ".c")) { FILE *f = fopen(getenv("COUNT_CC"), "a"); if (f) { fprintf(f, "%s\n", argv[i]); fclose(f); } }
    }
    argv[0] = "cc";
    execvp("cc", argv);
    return 127;
  }
  snprintf(T, sizeof T, "/tmp/one-text.XXXXXX");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  ssize_t k = readlink("/proc/self/exe", self, sizeof self - 1);
  if (k <= 0) { perror("readlink"); return 2; }
  self[k] = 0;
  snprintf(cc, sizeof cc, "%s/count-cc", T);
  if (symlink(self, cc) != 0) { perror("symlink"); return 2; }
  setenv("CC", cc, 1);
  setenv("VS_AOT_JOBS", "2", 1);
  const char *h = "#include \"vsmod.h\"\nVS_HIDDEN int f0(int);\nVS_HIDDEN int f1(int);\n__attribute__((visibility(\"default\"))) int ask(void);\n";
  const char *mainc = H "static const int K[] = {7};\nint ask(void) { return f0(K[0]) * 100 + f1(K[0]); }\n";
  { const char *f[] = {"module.c", mainc, "module.p0.c", H "VS_HIDDEN int f0(int a) { return a + 1; }\n", "module.p1.c", H "VS_HIDDEN int f1(int a) { return f0(a) * 2; }\n", 0};
    both("plain", f, h, 816, 1, "parts and main: one start, the answer of the parts"); }
  { const char *f[] = {"module.c", mainc, "module.p0.c", H "static const int A[] = {1};\nVS_HIDDEN int f0(int a) { return a + A[0]; }\n",
                       "module.p1.c", H "static const int A[] = {5};\nVS_HIDDEN int f1(int a) { return a + A[0]; }\n", 0};
    both("static-value", f, h, 812, 4, "one static name with two values: the text is refused by the compiler, the parts are built"); }
  { const char *f[] = {"module.c", mainc, "module.p0.c", H "static int g(int a) { return a + 1; }\nVS_HIDDEN int f0(int a) { return g(a); }\n",
                       "module.p1.c", H "static int g(int a) { return a + 5; }\nVS_HIDDEN int f1(int a) { return g(a); }\n", 0};
    both("static-fn", f, h, 812, 4, "one static function's name twice: the parts are built"); }
  { const char *f[] = {"module.c", mainc, "module.p0.c", H "static int N;\nVS_HIDDEN int f0(int a) { N += a; return N; }\n",
                       "module.p1.c", H "static int N;\nVS_HIDDEN int f1(int a) { N += a; return N; }\n", 0};
    both("static-novalue", f, h, 707, 3, "one static variable's name twice with no value (one variable in one text): never one text"); }
  { const char *f[] = {"module.c", H "int ask(void) { return f0(7) * 100 + f1(7); }\n", "module.p0.c", H "#define A 1\nVS_HIDDEN int f0(int a) { return a + A; }\n",
                       "module.p1.c", H "#ifdef A\nVS_HIDDEN int f1(int a) { return 99; }\n#else\nVS_HIDDEN int f1(int a) { return a; }\n#endif\n", 0};
    both("macro", f, h, 807, 3, "a macro of one part, asked for in the next: never one text"); }
  { char *big = malloc(ONE_TEXT_BYTES + 200), *fit = malloc(ONE_TEXT_BYTES + 200);
    const char *p0 = H "VS_HIDDEN int f0(int a) { return a + 1; }\n", *p1 = H "VS_HIDDEN int f1(int a) { return a; }\n/*";
    /* the text is p0, p1, the main file, their include once */
    size_t rest = strlen(p0) + strlen(mainc) - strlen(H) + strlen(p1) - strlen(H) + 3, pad = ONE_TEXT_BYTES - rest;
    for (int i = 0; i < 2; i++) { char *t = i ? big : fit; size_t n = strlen(p1); memcpy(t, p1, n); memset(t + n, 'x', pad + i); strcpy(t + n + pad + i, "*/\n"); }
    const char *f[] = {"module.c", mainc, "module.p0.c", p0, "module.p1.c", fit, 0}, *g[] = {"module.c", mainc, "module.p0.c", p0, "module.p1.c", big, 0};
    both("at-limit", f, h, 807, 1, "a module of exactly the limit: one text");
    both("over-limit", g, h, 807, 3, "a module one byte over the limit: its parts"); }
  { const char *f[] = {"module.c", mainc, "module.p0.c", H "VS_HIDDEN int f0(int a) { return a + 1; }\n", "module.p1.c", "/* no header first */\n" H "VS_HIDDEN int f1(int a) { return a; }\n", 0};
    both("other-start", f, h, 807, 3, "a file that begins otherwise: the parts"); }
  { const char *f[] = {"module.c", H "int ask(void) { return 1 +; }\n", "module.p0.c", H "VS_HIDDEN int f0(int a) { return a; }\n", 0};
    int s, v, e = build("wrong", f, h, 0, &s, &v);
    check(e == 73, "a module that is wrong in its parts too: exit 73"); }
  rm_rf(T);
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
