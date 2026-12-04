#!/usr/bin/env python3
"""post-string-nth kernel-direct probe (tooling, not product code): python `wasmtime` over kernel.wasm alone.

Proves the two kernel halves of THE INDEX WORD (program_runtime.vs) on a kernel module:
  word     string.vs string_create writes the STRING_LEAF word @+20 as 0 into a REUSED block whose bytes were stale
           (rule 12: never zeroed, so the builder writes every field). The old kernel left the stale word.
  mode2    an owned class-15 STRING_LEAF whose word names its 'cpix' index table, released, releases the table too (the
           old kernel leaked it). Since atom-domain Phase 3 Unit B the release is THE TALLY's (its holder's drop, the
           flush) — the owned-blob arms of retire_free_stats / retire_diff_stats are deleted.
  sweep    the same through the epoch gate (a drop queues it at zero, tally_flush frees it two epochs on).
  foreign  a word that names a block which is no table of this leaf ('cpix' missing, or another leaf named) is left
           alone: that block is still allocated after the leaf's release.

usage: kernel_direct_ix.py <kernel.wasm> [check...]   (default: all)
A block's liveness is read as L04's kernel_direct.py reads it: free_block_off answers 0 for a block already free."""
import ctypes, os, struct, sys
import wasmtime as w
from wasmtime import _ffi as _ffi
def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

CPIX = int.from_bytes(b"cpix", "little")
LEAF = struct.pack("<QQ", 0x9798999A9B9C9D32, 0xAAAAAAAAAAAAAAAA)

class Kern:
    def __init__(self, path):
        c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
        self.engine = w.Engine(c)
        self.module = w.Module.from_file(self.engine, path)
        self.mem = w.SharedMemory(self.engine, w.MemoryType(w.Limits(2048, 32768), shared=True))
        self.store = w.Store(self.engine)
        linker = w.Linker(self.engine); linker.define(self.store, "env", "memory", self.mem)
        self.inst = linker.instantiate(self.store, self.module)
        self.ex = self.inst.exports(self.store)
        for i in range(32): ctypes.cast(self.base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def base(self): return ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
    def ld(self, off): return ctypes.cast(self.base() + off, ctypes.POINTER(ctypes.c_int32))[0]
    def st(self, off, v): ctypes.cast(self.base() + off, ctypes.POINTER(ctypes.c_int32))[0] = v
    def put(self, off, b): ctypes.memmove(self.base() + off, b, len(b))
    def stats_buf(self):
        s = self.f("alloc_block", 3)
        for i in range(6): self.st(s + 4*i, 0x5a5a5a5a)
        return s
    def leaf15(self, n=12000):
        """a class-15 STRING_LEAF of n payload bytes (L04 kernel_direct.py c_m8's construction), word 0"""
        cls = self.ld(452)
        if cls == 0:
            cls = self.f("alloc_coalesc_page", 0); self.st(452, cls)
        b = self.f("coalesc_alloc_in_page", cls, n + 24)
        assert b > 0, b
        self.put(b, LEAF); self.st(b + 16, n); self.st(b + 20, 0)
        self.put(b + 24, ("é" * (n // 2)).encode("utf-8")[:n])
        return b
    def table(self, leaf, tag=CPIX):
        t = self.f("alloc_block", 4); assert t > 0, t
        self.st(t, tag); self.st(t + 4, leaf); self.st(t + 8, 6000); self.st(t + 12, 12000); self.st(t + 16, 0)
        return t

ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)
    if not cond: ok_all = False

def c_word(path):
    k = Kern(path)
    src = 65536 + 4096
    seen = []
    for n in (0, 5, 40, 200, 3000):
        # reuse: string_create's own class for 24 + n bytes, stamped stale, freed, then string_create again
        stamped = []
        for _ in range(64):
            b = k.f("string_create", src, n); assert b > 0, b
            k.st(b + 20, 0x5a5a5a5a); stamped.append(b)
        for b in stamped: k.f("free_block_off", b)
        fresh = [k.f("string_create", src, n) for _ in range(64)]
        reused = len(set(fresh) & set(stamped))
        words = [k.ld(b + 20) for b in fresh]
        stale = sum(1 for x in words if x != 0)
        seen.append((n, reused, stale))
        check(f"string_create({n} B) writes the word @+20 as 0 over a reused stale block", reused > 0 and stale == 0,
              f"reused {reused}/64, nonzero words {stale}/64 (first {words[0]:#x})")
    return ok_all

def tally_release(k, leaf):
    """THE TALLY's release of a leaf (atom-domain Phase 3 Unit B deleted the owned-blob arms of retire_free_stats /
    retire_diff_stats): its one holder lets go, the flush frees it two epochs on (rt_leaf_ix: its table with it).
    Answers 1 when the leaf is free after the flush (free_block_off of it answers 0)"""
    k.f("tally_hold", leaf); k.f("tally_drop", leaf)
    for _ in range(4): k.f("retire_epoch_inc")
    k.f("tally_flush")
    return 1 if k.f("free_block_off", leaf) == 0 else 0

def c_mode2(path):
    k = Kern(path)
    leaf = k.leaf15(); t = k.table(leaf); k.st(leaf + 20, t)
    released = tally_release(k, leaf); r = [released]
    tfree = k.f("free_block_off", t)      # 0: already free
    check("mode 2: the owned leaf is released (receipt 'released' 1)", released == 1, str(r))
    check("mode 2: its 'cpix' table is released with it", tfree == 0, f"free_block_off(table) -> {tfree} (1 = it was still allocated)")
    return ok_all

def c_sweep(path):
    k = Kern(path)
    leaf = k.leaf15(); t = k.table(leaf); k.st(leaf + 20, t)
    # THE TALLY (atom-domain Phase 3 Unit B deleted the owned-blob retire and the retired list): the leaf's last holder
    # lets go — a drop queues it at zero, the flush frees it two epochs on, and its index table with it (rt_leaf_ix)
    for _ in range(3): k.f("retire_epoch_inc")
    k.f("tally_hold", leaf); k.f("tally_drop", leaf)
    r = [1 if k.f("tally_count", leaf) == 0 else 0] * 6
    alive_before = k.ld(t) == CPIX
    for _ in range(4): k.f("retire_epoch_inc")
    sw = k.f("tally_flush")
    tfree = k.f("free_block_off", t)
    check("sweep: the leaf is queued, then swept", r[5] == 1 and sw >= 1, f"queued at zero {r[5]}, swept {sw}")
    check("sweep: the table survives while the leaf is only queued, and is released by the leaf's sweep", alive_before and tfree == 0,
          f"tag before sweep {alive_before}, free_block_off(table) after -> {tfree}")
    return ok_all

def c_foreign(path):
    k = Kern(path)
    for label, tag, who in (("no 'cpix' tag", 0x12345678, None), ("a table of another leaf", CPIX, "other")):
        leaf = k.leaf15()
        other = k.leaf15(100) if who else 0
        t = k.table(other if who else leaf, tag); k.st(leaf + 20, t)
        r = [0] * 5 + [tally_release(k, leaf)]
        tfree = k.f("free_block_off", t)
        check(f"foreign word ({label}): the leaf is released, the named block is not", r[5] == 1 and tfree == 1,
              f"receipt {r}, free_block_off(block) -> {tfree}")
    return ok_all

CHECKS = {"word": c_word, "mode2": c_mode2, "sweep": c_sweep, "foreign": c_foreign}
if __name__ == "__main__":
    path = sys.argv[1]
    for c in (sys.argv[2:] or list(CHECKS)):
        CHECKS[c](path)
    print("KERNEL-DIRECT-IX " + ("PASS" if ok_all else "FAIL"))
    sys.exit(0 if ok_all else 1)
