/* The recognition fixture in C: a library with no WIT and no source shipped beside its .wasm — C strings in and out,
   a (pointer, length) buffer, a static string in .data, a 64-bit result, and the allocator a host must call to hand
   the module a string. Built twice: clang -nostdlib (its own bump allocator, no table, nothing imported) and
   emscripten (libc's malloc / free, a table, the reactor's _initialize). polyglot/raw/README.md has the commands. */
#ifdef BUMP_ALLOC
static unsigned char heap[65536];
static unsigned long top = 0;
void *malloc(unsigned long n) { unsigned long p = (top + 7) & ~7ul; top = p + n; return heap + p; }
void free(void *p) { (void)p; }
#else
#include <stdlib.h>
#endif

static const char greeting_text[] = "hello from C";

/* a NUL-terminated string in, a fresh NUL-terminated string out (the caller frees it) */
char *shout(const char *s) {
  unsigned long n = 0;
  while (s[n]) n++;
  char *r = malloc(n + 1);
  for (unsigned long i = 0; i < n; i++) { char c = s[i]; r[i] = (c >= 'a' && c <= 'z') ? c - 32 : c; }
  r[n] = 0;
  return r;
}

/* a NUL-terminated string in, a count out */
int count_vowels(const char *s) {
  int k = 0;
  for (; *s; s++) { char c = *s; if (c == 'a' || c == 'e' || c == 'i' || c == 'o' || c == 'u') k++; }
  return k;
}

/* a (pointer, length) byte buffer in */
unsigned sum_bytes(const unsigned char *p, int n) {
  unsigned t = 0;
  for (int i = 0; i < n; i++) t += p[i];
  return t;
}

/* a static string's address out */
const char *greeting(void) { return greeting_text; }

/* scalars, 64-bit */
unsigned long long fib(unsigned n) {
  unsigned long long a = 0, b = 1;
  for (unsigned i = 0; i < n; i++) { unsigned long long t = a + b; a = b; b = t; }
  return a;
}
