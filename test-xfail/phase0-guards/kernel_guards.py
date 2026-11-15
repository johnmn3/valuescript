#!/usr/bin/env python3
"""kernel_guards.py — Phase 0's kernel-leg guards D6 and D9 (model-migration scope §7), read on a kernel module itself.

  python3 -I kernel_guards.py <kernel.wasm> fe-race [seconds]   D6
  python3 -I kernel_guards.py <kernel.wasm> ec-mm-store          D9 (eve_core.vs ec_mm_store_i32)

Neither defect is reachable from a VS program: no program binds the kernel's fe_* (aegis.kernel-crypto binds pos_* / mk_*
of its own merkle.wasm, own memory), and ec_mm_store_i32 is the leg eve's kernel-resident code calls
(vs/toolchain/eve-kernel.vs callee-table). So the pin is the module's own exports, called the way two threads of one
slab call them: two instances over ONE shared memory (the module's only import, env.memory), each driven by its own
Python thread (the call releases the GIL, so the two wasm calls overlap).

fe-race (D6). Thread A runs fe_mul over fixed operands, thread B pos_hash; each compares every answer with the one
the same call gave single-threaded first. fe_* (field_bn254.vs) compute in T_OFF / MONT_* (25728..25928) with no lock;
pos_* compute in the same T_OFF under PS_WORKSPACE_LOCK (516, poseidon2.vs). RED: a wrong answer in either thread.
GREEN: none — fe_* serialized on 516 as pos_* are.
  `FE-RACE RED fe_mul <bad>/<calls> pos_hash <bad>/<calls>`  or  `FE-RACE GREEN fe_mul 0/<calls> pos_hash 0/<calls>`

ec-mm-store (D9). One instance; ec_mm_store_i32(516, 7) — the address a raw scalar, as eve's code passes one. RED: the
store lands on the header band (the word at 516 reads 7 after the call). GREEN: refused (the call traps or throws)
and the word is unchanged.
  `EC-MM-STORE RED word@516 0 -> 7`  or  `EC-MM-STORE GREEN word@516 0 -> 0 (refused: <how>)`

Exit 0 GREEN, 1 RED, 2 usage or a module this cannot drive. Python + the wasmtime package (45.x) only.
"""
import ctypes
import sys
import threading
import time

import wasmtime
from wasmtime import _ffi as ffi


def _shm_as_extern(self):
    # wasmtime-py 45.0.0's SharedMemory._as_extern wraps its pointer once too often (ctypes.pointer(self.ptr()): "incompatible
    # types, LP_LP_wasmtime_sharedmemory instance instead of LP_wasmtime_sharedmemory instance", MEASURED 2026-10-30 3:50 PM
    # ET); the extern union's field takes the pointer itself
    return ffi.wasmtime_extern_t(ffi.WASMTIME_EXTERN_SHAREDMEMORY, ffi.wasmtime_extern_union(sharedmemory=self.ptr()))


wasmtime.SharedMemory._as_extern = _shm_as_extern

A, B, X, Y = 40000, 40032, 40064, 40096          # operands (32-byte LE field elements), in the free header band
OUT_A, OUT_B, OUT_0 = 41000, 42000, 43000        # each caller's own output


def engine():
    cfg = wasmtime.Config()
    cfg.wasm_threads = True
    cfg.shared_memory = True
    cfg.wasm_exceptions = True
    return wasmtime.Engine(cfg)


def instance(eng, mod, shm):
    st = wasmtime.Store(eng)
    ins = wasmtime.Instance(st, mod, [shm])
    return st, ins.exports(st)


def field(n):
    return n.to_bytes(32, 'little')


def fe_race(eng, mod, secs):
    shm = wasmtime.SharedMemory(eng, wasmtime.MemoryType(wasmtime.Limits(1, 32768), shared=True))
    base = ctypes.addressof(shm.data_ptr().contents)
    for off, v in ((A, 0x1d2c3b4a59687786950a1b2c3d4e5f60718293a4b5c6d7e8f9),
                   (B, 0x0f1e2d3c4b5a69788796a5b4c3d2e1f00112233445566778899),
                   (X, 12345678901234567890123456789), (Y, 98765432109876543210987654321)):
        ctypes.memmove(base + off, field(v), 32)
    sa, ea = instance(eng, mod, shm)
    sb, eb = instance(eng, mod, shm)
    for n in ('fe_mul', 'pos_hash'):
        if n not in ea:
            print(f'kernel_guards: the module exports no {n}')
            return 2
    ea['fe_mul'](sa, A, B, OUT_0)
    want_mul = ctypes.string_at(base + OUT_0, 32)
    ea['pos_hash'](sa, X, Y, OUT_0)
    want_hash = ctypes.string_at(base + OUT_0, 32)
    stop = time.monotonic() + secs
    res = {}

    def run(key, st, f, args, out, want):
        calls = bad = 0
        while time.monotonic() < stop:
            f(st, *args)
            if ctypes.string_at(base + out, 32) != want:
                bad += 1
            calls += 1
        res[key] = (bad, calls)

    ta = threading.Thread(target=run, args=('fe_mul', sa, ea['fe_mul'], (A, B, OUT_A), OUT_A, want_mul))
    tb = threading.Thread(target=run, args=('pos_hash', sb, eb['pos_hash'], (X, Y, OUT_B), OUT_B, want_hash))
    ta.start(); tb.start(); ta.join(); tb.join()
    (ma, ca), (mb, cb) = res['fe_mul'], res['pos_hash']
    verdict = 'RED' if ma or mb else 'GREEN'
    print(f'FE-RACE {verdict} fe_mul {ma}/{ca} pos_hash {mb}/{cb} ({secs:g} s, module {sys.argv[1]})')
    return 1 if ma or mb else 0


def ec_mm_store(eng, mod):
    shm = wasmtime.SharedMemory(eng, wasmtime.MemoryType(wasmtime.Limits(1, 32768), shared=True))
    base = ctypes.addressof(shm.data_ptr().contents)
    st, ex = instance(eng, mod, shm)
    if 'ec_mm_store_i32' not in ex:
        print('kernel_guards: the module exports no ec_mm_store_i32')
        return 2
    before = int.from_bytes(ctypes.string_at(base + 516, 4), 'little', signed=True)
    how = 'answered'
    try:
        ex['ec_mm_store_i32'](st, 516, 7)
    except Exception as e:                       # a trap or a thrown kernel exception: the refusal, or a later step's
        how = f'{type(e).__name__}: {str(e).splitlines()[0][:120]}'
    after = int.from_bytes(ctypes.string_at(base + 516, 4), 'little', signed=True)
    landed = after == 7 and before != 7
    print(f'EC-MM-STORE {"RED" if landed else "GREEN"} word@516 {before} -> {after} ({how})')
    return 1 if landed else 0


def main():
    if len(sys.argv) < 3 or sys.argv[2] not in ('fe-race', 'ec-mm-store'):
        print(__doc__.split('\n\n')[1])
        return 2
    eng = engine()
    mod = wasmtime.Module.from_file(eng, sys.argv[1])
    if sys.argv[2] == 'fe-race':
        return fe_race(eng, mod, float(sys.argv[3]) if len(sys.argv) > 3 else 5.0)
    return ec_mm_store(eng, mod)


if __name__ == '__main__':
    sys.exit(main())
