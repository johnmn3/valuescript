/* cross-compile stand-in: codegen/timing only (no target libc on this box); the size is the larger of Darwin x86_64 (37 int) / arm64 (48 int) */
typedef int jmp_buf[48]; int setjmp(jmp_buf); __attribute__((noreturn)) void longjmp(jmp_buf, int);
