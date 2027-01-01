/*
 * vs-modc.h — the module translator, called as a function: a wasm module in, its C (or the interpreter's register code)
 * out. The translator is written in ValueScript (../emit-c/modc-vs/), is itself one wasm module without imports, and is
 * carried here as the C it writes of itself (vs-modc-seed.c; toolchain/modc-seed.vs makes it and checks it). No process
 * is started, no Java, and nothing is kept between calls: any thread may translate, each call in a memory of its own.
 */
#ifndef VS_MODC_H
#define VS_MODC_H
#include <stddef.h>
#include <stdint.h>

enum { VS_MODC_C = 0, VS_MODC_IR = 1, VS_MODC_ADAPTERS = 2 };
/* what a call answers: done · the module is no valid one · it is valid and holds what no engine here runs · the caller's
 * side failed (no memory, a file that could not be written). `why` says which, in words, for all but the first. */
enum { VS_MODC_OK = 0, VS_MODC_INVALID = 1, VS_MODC_IO = 2, VS_MODC_UNSUPPORTED = 3 };

/* The output comes in order, each file's bytes in as many writes as it takes: `open` names the file the next writes go to.
 * Both answer 0 to stop. A refusal can come after writes: what was written is then no output. */
typedef struct {
  int (*open)(void *to, const char *name);
  int (*write)(void *to, const void *bytes, size_t n);
  void *to;
} vs_modc_sink;

/* names: a .names file's bytes, or 0; base: the output's name without its .c; split: how many files, 1 for one */
int vs_modc(int mode, const void *module, size_t n, const void *names, size_t nnames, const char *base, uint32_t split,
            const vs_modc_sink *sink, char *why, size_t whyn);
/* the same from a file to files: `out`, and beside it what else a split or a names file makes. On anything but
 * VS_MODC_OK the files are gone. */
int vs_modc_file(int mode, const char *module, const char *names, const char *out, uint32_t split, char *why, size_t whyn);
/* which translator this is: the sha256 of its C, so what is kept of its work is kept under it */
const char *vs_modc_id(void);
#endif
