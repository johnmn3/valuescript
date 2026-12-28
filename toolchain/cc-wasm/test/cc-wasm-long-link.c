/*
 * cc-wasm-long-link — a link whose line is over 1 MB, through cc-wasm-boot: every object reaches the linker.
 *
 *   cc -o cc-wasm-long-link cc-wasm-long-link.c && ./cc-wasm-long-link <cc-wasm-boot> <an empty folder>
 *
 * One object is compiled and linked to under 3,000 names of over 400 bytes; each is an argument of the one link. MEASURED
 * before (2026-12-27, the front's native build, over 10,000 objects): the line was read into 1 MB and cut in a name.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define N 3000

static int run(char **a) {
  int st = 0;
  pid_t p = fork();
  if (p == 0) { execv(a[0], a); _exit(127); }
  waitpid(p, &st, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
}

int main(int argc, char **argv) {
  static char *a[N + 16];
  char dir[2000], src[2100], obj[2100], so[2100];
  if (argc != 3) { fprintf(stderr, "usage: cc-wasm-long-link <cc-wasm-boot> <an empty folder>\n"); return 64; }
  snprintf(dir, sizeof dir, "%s/%0200d", argv[2], 1);
  mkdir(dir, 0755);
  snprintf(dir + strlen(dir), 210, "/%0200d", 2);
  mkdir(dir, 0755);
  snprintf(src, sizeof src, "%s/a.c", argv[2]);
  snprintf(obj, sizeof obj, "%s/a.o", argv[2]);
  snprintf(so, sizeof so, "%s/a.so", argv[2]);
  FILE *f = fopen(src, "w");
  if (!f) { perror(src); return 1; }
  fputs("static int x;\n", f);
  fclose(f);
  char *c[] = {argv[1], "-fPIC", "-c", src, "-o", obj, 0};
  if (run(c)) { printf("FAIL the object did not compile\n"); return 1; }
  int n = 0;
  size_t bytes = 0;
  a[n++] = argv[1]; a[n++] = "-shared"; a[n++] = "-o"; a[n++] = so;
  for (int i = 0; i < N; i++) {
    char *p = malloc(2100);
    snprintf(p, 2100, "%s/%d.o", dir, i);
    if (link(obj, p)) { perror(p); return 1; }
    bytes += strlen(p);
    a[n++] = p;
  }
  int rc = run(a);
  if (rc == 0 && access(so, R_OK) != 0) rc = 1;
  printf("%s %d objects, %zu bytes of names, link exit %d\n", rc == 0 ? "ok" : "FAIL", N, bytes, rc);
  return rc != 0;
}
