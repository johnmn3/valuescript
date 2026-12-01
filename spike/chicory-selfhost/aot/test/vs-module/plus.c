/* plus.wasm: imports fib from the instance loaded under the name "fiblib" (vs.module load's provider name) */
#include <stdint.h>
__attribute__((import_module("fiblib"), import_name("fib"))) int32_t fib(int32_t);
__attribute__((import_module("fiblib"), import_name("bump"))) int32_t bump(void);
__attribute__((export_name("fib_plus1"))) int32_t fib_plus1(int32_t n) { return fib(n) + 1; }
__attribute__((export_name("bump2"))) int32_t bump2(void) { bump(); return bump(); }
