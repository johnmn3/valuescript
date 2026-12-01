/* fiblib.wasm: a library module for vs_module_test (no imports; built with -nostdlib -Wl,--no-entry) */
#include <stdint.h>
#define EXPORT(n) __attribute__((export_name(n)))
EXPORT("fib") int32_t fib(int32_t n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
EXPORT("add64") int64_t add64(int64_t a, int64_t b) { return a + b; }
EXPORT("half") double half(void) { return 0.5; }
EXPORT("third") float third(void) { return 1.0f / 3.0f; }
EXPORT("scale") double scale(double x) { return x * 2; }
EXPORT("boom") int32_t boom(int32_t x) { if (x) __builtin_trap(); return 0; }
static int32_t counter;
EXPORT("bump") int32_t bump(void) { return ++counter; }
