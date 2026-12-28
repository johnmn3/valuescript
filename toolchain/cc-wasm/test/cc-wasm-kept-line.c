/*
 * cc-wasm-kept-line — the linker's line cc-wasm-boot keeps (line_name, line_keep, line_link) is another compiler's or other
 * flags' never.
 *
 *   cc -o cc-wasm-kept-line cc-wasm-kept-line.c && ./cc-wasm-kept-line <cc-wasm-boot> <the clang module, .wasm> <an empty folder>
 *
 * The module is copied into the folder, so the kept lines are the folder's. The
 * driver's wasmtime is this program under the name wasmtime (WASMTIME_BIN): it notes each start that asks (-###) and is the
 * real one from then on. First link: asked. Again: not asked, the same bytes.
 * Another flag, another folder to work in, another compiler (the module's file time, as an upgrade or a replacement in place changes
 * it), a line that no longer links: asked each. The precompiled module is off (VS_CC_WASM_PRECOMPILED=0) where the module's own
 * identity is what is tested, so wasmtime's cache serves it.
 */
#include <fcntl.h>
#include <glob.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

static int FAILS;
static char D[1500], ERR[1600], NOTE[1600], O[1600], SO[1600], M[1600];
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); if (!ok) FAILS++; fflush(stdout); }
/* the driver run in folder cwd: its exit; *asked: how many times it asked clang for the line */
static int run(const char *cwd, char **a, int *asked) {
  int st = 0;
  pid_t p = fork();
  if (p == 0) {
    int fd = open(ERR, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    dup2(fd, 2);
    if (chdir(cwd) != 0) _exit(126);
    execv(a[0], a);
    _exit(127);
  }
  waitpid(p, &st, 0);
  *asked = 0;
  FILE *f = fopen(NOTE, "r");
  for (int c; f && (c = fgetc(f)) != EOF;) *asked += c == '\n';
  if (f) fclose(f);
  unlink(NOTE);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
}
static char *text(const char *p, long *n) {
  FILE *f = fopen(p, "rb");
  if (!f) return 0;
  fseek(f, 0, SEEK_END); *n = ftell(f); rewind(f);
  char *t = malloc((size_t) *n + 1);
  *n = (long) fread(t, 1, (size_t) *n, f);
  fclose(f);
  return t;
}
static int lines(int spoil) {
  glob_t g;
  char p[1700];
  snprintf(p, sizeof p, "%s/link-*", D);
  if (glob(p, 0, 0, &g) != 0) return 0;
  int n = (int) g.gl_pathc;
  for (int i = 0; spoil && i < n; i++) { FILE *f = fopen(g.gl_pathv[i], "a"); if (f) { fputs("/no/such/crt.o\n", f); fclose(f); } }
  globfree(&g);
  return n;
}
int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  if (!strcmp(b, "wasmtime")) {
    for (int i = 1; i < argc; i++) if (!strcmp(argv[i], "-###")) { FILE *f = fopen(getenv("KEPT_LINE_NOTE"), "a"); if (f) { fputs("asked\n", f); fclose(f); } }
    execvp("wasmtime", argv);
    return 127;
  }
  if (argc != 4) { fprintf(stderr, "usage: cc-wasm-kept-line <cc-wasm-boot> <the clang module, .wasm> <an empty folder>\n"); return 64; }
  char src[1600], sub[1600], res[1600];
  int asked, rc;
  snprintf(D, sizeof D, "%s", argv[3]);
  snprintf(ERR, sizeof ERR, "%s/err", D); snprintf(O, sizeof O, "%s/a.o", D); snprintf(SO, sizeof SO, "%s/a.so", D);
  snprintf(src, sizeof src, "%s/a.c", D); snprintf(sub, sizeof sub, "%s/sub", D); snprintf(M, sizeof M, "%s/%s", D, strrchr(argv[2], '/') ? strrchr(argv[2], '/') + 1 : argv[2]);
  mkdir(sub, 0755);
  /* a copy: its time is set below, and the module's own file is nobody's to change */
  char *cp[] = {"/bin/cp", argv[2], M, 0};
  if (run("/", cp, &asked)) { printf("FAIL no copy of the module\n"); return 1; }
  snprintf(res, sizeof res, "%s", argv[2]);
  { char *s = strrchr(res, '/'); if (s) strcpy(s, "/resource"); }
  char bin[1700], tob[1700];
  snprintf(bin, sizeof bin, "%.*s/bin", (int) (strlen(res) - 9), res); snprintf(tob, sizeof tob, "%s/bin", D);
  /* its bin/ is links to the module by its name. Copied: the module is a WASI program, and follows no link that leaves its folder */
  char *cb[] = {"/bin/cp", "-a", bin, tob, 0};
  if (run("/", cb, &asked)) { printf("FAIL no copy of %s\n", bin); return 1; }
  setenv("VS_CC_WASM", M, 1); setenv("VS_CC_WASM_RESOURCE", res, 1); 
  char me[1600], wt[1600];
  ssize_t ml = readlink("/proc/self/exe", me, sizeof me - 1);
  snprintf(wt, sizeof wt, "%s/wasmtime", D); snprintf(NOTE, sizeof NOTE, "%s/note", D);
  if (ml <= 0 || (me[ml] = 0, symlink(me, wt)) != 0) { perror(wt); return 1; }
  setenv("WASMTIME_BIN", wt, 1); setenv("KEPT_LINE_NOTE", NOTE, 1);
  setenv("VS_CC_WASM_PRECOMPILED", "0", 1);
  FILE *f = fopen(src, "w");
  if (!f) { perror(src); return 1; }
  fputs("static int x = 3;\nint ask(void) { return x; }\n", f);
  fclose(f);
  char *c[] = {argv[1], "-fPIC", "-c", src, "-o", O, 0}, *l[] = {argv[1], "-shared", "-o", SO, O, "-lm", 0},
       *l2[] = {argv[1], "-shared", "-Wl,-z,now", "-o", SO, O, "-lm", 0};
  if (run("/", c, &asked)) { printf("FAIL the object did not compile\n"); return 1; }
  long n1 = 0, n2 = 0;
  rc = run(D, l, &asked);
  char *t1 = text(SO, &n1);
  check(rc == 0 && asked == 1 && lines(0) == 1 && t1, "the first link asks, and keeps its line");
  unlink(SO);
  rc = run(D, l, &asked);
  char *t2 = text(SO, &n2);
  check(rc == 0 && asked == 0 && t2 && n1 == n2 && !memcmp(t1, t2, (size_t) n1), "the second does not ask, and writes the same bytes");
  rc = run(D, l2, &asked);
  check(rc == 0 && asked == 1 && lines(0) == 2, "another flag: asked");
  rc = run(sub, l, &asked);
  check(rc == 0 && asked == 1 && lines(0) == 3, "another folder to work in: asked");
  struct timeval tv[2] = {{1000000000, 0}, {1000000000, 0}};
  if (utimes(M, tv) != 0) perror(M);
  rc = run(D, l, &asked);
  check(rc == 0 && asked == 1 && lines(0) == 4, "the compiler's module replaced under its name: asked");
  rc = run(D, l, &asked);
  check(rc == 0 && asked == 0, "and kept again for that one");
  lines(1);
  unlink(SO);
  rc = run(D, l, &asked);
  check(rc == 0 && asked == 1 && access(SO, R_OK) == 0, "a kept line that no longer links is forgotten: asked, and the link is there");
  rc = run(D, l, &asked);
  check(rc == 0 && asked == 0, "and the new line serves");
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS != 0;
}
