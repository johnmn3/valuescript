#ifndef LATE_HOST_H
#define LATE_HOST_H
#include <wasmtime.h>

/* C port of teavm/late/host/late-host.mjs. The C host already *registers*
 * every function import (including late::*) at instantiate time, so a
 * fresh-process instantiate does not fail with "unknown import". These
 * hooks implement the late module so the first put/link/tramp call works. */

void late_host_init(wasm_engine_t *engine, const char *wasm_or_cwasm_path);
void late_host_set_instance(wasmtime_context_t *cx, wasmtime_instance_t inst);
wasm_trap_t *late_import(wasmtime_caller_t *caller, const char *name,
                         const wasmtime_val_t *args, size_t nargs,
                         wasmtime_val_t *results, size_t nresults);

#endif
