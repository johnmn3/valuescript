import time, wasmtime, sys
from wasmtime import *
from wasmtime import _ffi as ffi
import ctypes
def _ax(self):
    union = ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return ffi.wasmtime_extern_t(ffi.WASMTIME_EXTERN_SHAREDMEMORY, union)
SharedMemory._as_extern=_ax
shared = sys.argv[1]=="shared"
wat = '''(module
 (import "wasi_snapshot_preview1" "path_open" (func $po (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
 (import "wasi_snapshot_preview1" "fd_read" (func $rd (param i32 i32 i32 i32) (result i32)))
 (import "env" "memory" (memory %s))
 (data (i32.const 64) "workspace/jobs/vol/1brc/w6k/bench6k/m5.txt")
 (export "memory" (memory 0))
 (func (export "go") (param $buf i32) (param $sz i32) (result i32) (local $got i32) (local $calls i32)
   (drop (call $po (i32.const 3) (i32.const 0) (i32.const 64) (i32.const 42) (i32.const 0) (i64.const 2) (i64.const 0) (i32.const 0) (i32.const 16)))
   (block $d (loop $l
     (br_if $d (i32.ge_u (local.get $got) (local.get $sz)))
     (i32.store (i32.const 0) (i32.add (local.get $buf) (local.get $got)))
     (i32.store (i32.const 4) (i32.sub (local.get $sz) (local.get $got)))
     (drop (call $rd (i32.load (i32.const 16)) (i32.const 0) (i32.const 1) (i32.const 8)))
     (br_if $d (i32.eqz (i32.load (i32.const 8))))
     (local.set $calls (i32.add (local.get $calls) (i32.const 1)))
     (local.set $got (i32.add (local.get $got) (i32.load (i32.const 8))))
     (br $l)))
   (local.get $calls)))''' % ("1200 1200 shared" if shared else "1200")
cfg=Config(); cfg.wasm_threads=True; cfg.shared_memory=True
eng=Engine(cfg); st=Store(eng); w=WasiConfig(); w.preopen_dir("/","/"); st.set_wasi(w)
m=Module(eng,wat); l=Linker(eng); l.define_wasi()
mem = SharedMemory(eng, MemoryType(Limits(1200,1200), is_64=False, shared=True)) if shared else Memory(st, MemoryType(Limits(1200,1200)))
l.define(st,"env","memory",mem)
i=l.instantiate(st,m); go=i.exports(st)["go"]
t=time.time(); c=go(st, 1<<20, 68521246); print(sys.argv[1], "fd_read ms %.1f calls %d"%((time.time()-t)*1000, c))
t=time.time(); c=go(st, 1<<20, 68521246); print(sys.argv[1], "fd_read again (warm pages) ms %.1f calls %d"%((time.time()-t)*1000, c))
