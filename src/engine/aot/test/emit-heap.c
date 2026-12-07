/*
 * aot/test/emit-heap.c: the test of THE C EMITTER'S HEAP (vs-aot emit_c). ModC runs with an explicit -Xmx, half of
 * MemAvailable clamped to [EMIT_HEAP_FLOOR_MB, EMIT_HEAP_CEIL_MB], or VS_AOT_EMIT_HEAP_MB outright, under the serial
 * collector and ExitOnOutOfMemoryError. A heap that runs out ends the JVM at once, and vs-aot says so and keeps no
 * <key>.failed.
 *
 *   cc -Wno-format-truncation -o <aot>/out/emit-heap-test <aot>/test/emit-heap.c && <aot>/out/emit-heap-test
 *
 * Checks:
 *   1. the heap from a fake /proc/meminfo, and the override;
 *   2. a real JVM with those flags and a 32 MB heap, made to run out, exits within 60 s with OutOfMemoryError in
 *      its log (no hang);
 *   3. emit_c with JAVA set to this program as fake-java, which records its argv and answers as an out-of-heap
 *      JVM does: exit 72, the message on stderr, <key>.oom.log kept, no <key>.failed, and -Xmx/the flags passed.
 *      Check 3 needs the pinned Endive jar (VS_AOT_ENDIVE_JAR, or the one aot/build fetched into the cache) and
 *      javac, and is skipped without the jar.
 *   4. emit_c with JAVA set to fake-java-nospace, which answers as ModC on a full disk (java.io.IOException: No space
 *      left on device): exit 72, said, <key>.nospace.log kept, no <key>.failed, the build directory removed. Needs
 *      the jar as check 3 does.
 *
 * It prints PASS, FAIL or SKIP for each check and exits 0 only when none fails.
 */
#define main vs_aot_main
#include "../vs-aot.c"
#undef main

static int FAILS;
static char T[PATH_MAX];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); fflush(stdout); if (!ok) FAILS++; }
static long heap_with(const char *meminfo, const char *env) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/meminfo", T);
  put(p, meminfo);
  meminfo_path = p;
  if (env) setenv("VS_AOT_EMIT_HEAP_MB", env, 1); else unsetenv("VS_AOT_EMIT_HEAP_MB");
  long n = emit_heap_mb();
  meminfo_path = "/proc/meminfo";
  unsetenv("VS_AOT_EMIT_HEAP_MB");
  return n;
}
static int fake_java(int argc, char **argv) { /* records its argv, then answers as a JVM out of heap */
  char p[PATH_MAX * 2];
  const char *d = getenv("FAKE_JAVA_DIR");
  snprintf(p, sizeof p, "%s/java-argv", d ? d : "/tmp");
  FILE *f = fopen(p, "w");
  for (int i = 0; f && i < argc; i++) fprintf(f, "%s\n", argv[i]);
  if (f) fclose(f);
  if (strstr(argv[0], "fake-java-nospace")) { /* answers as ModC did on 2026-12-07 18:39 ET on a full disk */
    fprintf(stderr, "Exception in thread \"main\" java.io.IOException: No space left on device\n"
                    "\tat spike.modc.ModC.writeBundle(ModC.java)\n");
    return 1;
  }
  fprintf(stderr, "Terminating due to java.lang.OutOfMemoryError: Java heap space\n");
  return 3;
}
static const char *find_jar(void) {
  static char p[PATH_MAX * 2];
  const char *e = getenv("VS_AOT_ENDIVE_JAR"), *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  if (e && *e && access(e, R_OK) == 0) return e;
  if (x && *x) { snprintf(p, sizeof p, "%s/vs/aot/.toolchain/lib/" JAR_NAME, x); if (access(p, R_OK) == 0) return p; }
  if (h && *h) { snprintf(p, sizeof p, "%s/.cache/vs/aot/.toolchain/lib/" JAR_NAME, h); if (access(p, R_OK) == 0) return p; }
  return 0;
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX];
  if (!strncmp(b, "fake-java", 9)) return fake_java(argc, argv);
  snprintf(T, sizeof T, "/tmp/emit-heap.XXXXXX");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  ssize_t k = readlink("/proc/self/exe", self, sizeof self - 1);
  if (k <= 0) { perror("readlink"); return 2; }
  self[k] = 0;

  /* 1. the heap */
  check(heap_with("MemTotal: 16386000 kB\nMemAvailable: 16000000 kB\n", 0) == EMIT_HEAP_CEIL_MB,
        "MemAvailable 15,625 MB: half is over the ceiling, the heap is the ceiling");
  check(heap_with("MemAvailable: 6000000 kB\n", 0) == 5859 / 2, "MemAvailable 5,859 MB: the heap is half, 2,929 MB");
  check(heap_with("MemAvailable: 2000000 kB\n", 0) == EMIT_HEAP_FLOOR_MB, "MemAvailable 1,953 MB: the heap is the floor");
  check(heap_with("MemTotal: 1 kB\n", 0) == EMIT_HEAP_FLOOR_MB, "no MemAvailable line: the heap is the floor");
  check(heap_with("MemAvailable: 2000000 kB\n", "6144") == 6144, "VS_AOT_EMIT_HEAP_MB=6144 raises it past the ceiling");
  check(heap_with("MemAvailable: 16000000 kB\n", "1500") == 1500, "VS_AOT_EMIT_HEAP_MB=1500 sets it outright");

  /* 2. a real JVM out of heap: it ends, it does not hang */
  {
    char src[PATH_MAX * 2], log[PATH_MAX * 2];
    snprintf(src, sizeof src, "%s/Hog.java", T);
    snprintf(log, sizeof log, "%s/hog.log", T);
    put(src, "public class Hog { public static void main(String[] a) { java.util.List<byte[]> l = new java.util.ArrayList<>();"
             " while (true) l.add(new byte[1 << 20]); } }\n");
    char *jc[] = {"javac", "-d", T, src, 0};
    if (!run(jc, log, 1)) check(0, "javac of the heap hog");
    else {
      double t = now_ms();
      char *jv[] = {"java", "-Xmx32m", EMIT_JVM_FLAGS, "-cp", T, "Hog", 0};
      pid_t pid = spawn(jv, log, 1);
      int st = 0, done = 0;
      while (now_ms() - t < 60000) {
        pid_t r = waitpid(pid, &st, WNOHANG);
        if (r == pid) { done = 1; break; }
        usleep(100000);
      }
      if (!done) { kill(pid, SIGKILL); waitpid(pid, &st, 0); }
      check(done && WIFEXITED(st) && WEXITSTATUS(st) != 0, "a JVM with the emitter's flags out of heap exits nonzero within 60 s");
      check(log_has(log, "OutOfMemoryError"), "its log names OutOfMemoryError");
      check(!log_has(log, "NoSuchThing"), "log_has finds no text that is not there");
    }
  }

  /* 3. emit_c out of heap */
  {
    const char *jar = find_jar();
    if (!jar) printf("SKIP emit_c out of heap (no pinned Endive jar found: set VS_AOT_ENDIVE_JAR)\n");
    else {
      char fj[PATH_MAX * 2], cache[PATH_MAX * 2], keydir[PATH_MAX * 3], wasm[PATH_MAX * 2], errf[PATH_MAX * 2], p[PATH_MAX * 4];
      snprintf(fj, sizeof fj, "%s/fake-java", T);
      if (symlink(self, fj) != 0) { perror("symlink"); return 2; }
      snprintf(cache, sizeof cache, "%s/cache", T);
      snprintf(keydir, sizeof keydir, "%s/0123456789abcdef", cache);
      snprintf(wasm, sizeof wasm, "%s/m.wasm", T);
      snprintf(errf, sizeof errf, "%s/emit.err", T);
      mkdir(cache, 0755);
      put(wasm, "\\0asm stub\n");
      fflush(stdout);
      pid_t c = fork();
      if (c == 0) {
        setenv("VS_AOT_ENDIVE_JAR", jar, 1);
        setenv("JAVA", fj, 1);
        setenv("FAKE_JAVA_DIR", T, 1);
        setenv("VS_AOT_EMIT_HEAP_MB", "2222", 1);
        if (!freopen(errf, "w", stderr)) _exit(98);
        emit_c(wasm, 0, cache, keydir, "test-toolchain");
        _exit(0);
      }
      int st;
      waitpid(c, &st, 0);
      check(WIFEXITED(st) && WEXITSTATUS(st) == 72, "emit_c out of heap exits 72");
      check(log_has(errf, "the C emitter ran out of its heap") && log_has(errf, "VS_AOT_EMIT_HEAP_MB"),
            "it says the emitter ran out of heap, and how to raise it");
      snprintf(p, sizeof p, "%s.failed", keydir);
      check(access(p, F_OK) != 0, "no <key>.failed is kept");
      snprintf(p, sizeof p, "%s.oom.log", keydir);
      check(access(p, F_OK) == 0 && log_has(p, "OutOfMemoryError"), "<key>.oom.log keeps the emitter's log");
      snprintf(p, sizeof p, "%s/java-argv", T);
      check(log_has(p, "-Xmx2222m\n") && log_has(p, "-XX:+UseSerialGC\n") && log_has(p, "-XX:+ExitOnOutOfMemoryError\n"),
            "ModC was given -Xmx (the override, 2222m), the serial collector and ExitOnOutOfMemoryError");
    }
  }

  /* 4. emit_c on a full disk: the disk, not the module, ended it */
  {
    const char *jar = find_jar();
    if (!jar) printf("SKIP emit_c on a full disk (no pinned Endive jar found: set VS_AOT_ENDIVE_JAR)\n");
    else {
      char fj[PATH_MAX * 2], cache[PATH_MAX * 2], keydir[PATH_MAX * 3], wasm[PATH_MAX * 2], errf[PATH_MAX * 2], p[PATH_MAX * 4];
      snprintf(fj, sizeof fj, "%s/fake-java-nospace", T);
      if (symlink(self, fj) != 0) { perror("symlink"); return 2; }
      snprintf(cache, sizeof cache, "%s/cache4", T);
      snprintf(keydir, sizeof keydir, "%s/fedcba9876543210", cache);
      snprintf(wasm, sizeof wasm, "%s/m4.wasm", T);
      snprintf(errf, sizeof errf, "%s/emit4.err", T);
      mkdir(cache, 0755);
      put(wasm, "\\0asm stub\n");
      fflush(stdout);
      pid_t c = fork();
      if (c == 0) {
        setenv("VS_AOT_ENDIVE_JAR", jar, 1);
        setenv("JAVA", fj, 1);
        setenv("FAKE_JAVA_DIR", T, 1);
        if (!freopen(errf, "w", stderr)) _exit(98);
        emit_c(wasm, 0, cache, keydir, "test-toolchain");
        _exit(0);
      }
      int st;
      waitpid(c, &st, 0);
      check(WIFEXITED(st) && WEXITSTATUS(st) == 72, "emit_c on a full disk exits 72");
      check(log_has(errf, "the disk filled") && log_has(errf, "not kept as failed"), "it says the disk filled, not the module");
      snprintf(p, sizeof p, "%s.failed", keydir);
      check(access(p, F_OK) != 0, "no <key>.failed is kept, so the next launch builds again without VS_AOT_RETRY");
      snprintf(p, sizeof p, "%s.nospace.log", keydir);
      check(access(p, F_OK) == 0 && log_has(p, "No space left on device"), "<key>.nospace.log keeps the emitter's log");
      snprintf(p, sizeof p, "%s.tmp.%ld", keydir, (long) c);
      check(access(p, F_OK) != 0, "the build directory is removed");
    }
  }
  rm_rf(T);
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
