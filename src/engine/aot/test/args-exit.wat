;; The launcher's contract module (docs/chicory-selfhost/STATUS.md, native runner): a WASI command that is not a
;; VS program. It writes its argv to stdout (each arg NUL-terminated, as args_get lays them out) and exits with
;; argc, so one run checks argument passing and exit-code propagation against wasmtime's.
;;   vs-aot args-exit.wasm a b       -> stdout "program\0a\0b\0", exit 3
;;   wasmtime run args-exit.wasm a b  -> stdout "args-exit.wasm\0a\0b\0", exit 3
(module
  (import "wasi_snapshot_preview1" "args_sizes_get" (func $args_sizes_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "args_get" (func $args_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "proc_exit" (func $proc_exit (param i32)))
  (memory (export "memory") 1)
  ;; [0] argc  [4] argv buffer size  [8] iovec {ptr, len}  [16..] argv pointers  [256..] argv bytes  [2000] nwritten
  (func (export "_start")
    (drop (call $args_sizes_get (i32.const 0) (i32.const 4)))
    (drop (call $args_get (i32.const 16) (i32.const 256)))
    (i32.store (i32.const 8) (i32.const 256))
    (i32.store (i32.const 12) (i32.load (i32.const 4)))
    (drop (call $fd_write (i32.const 1) (i32.const 8) (i32.const 1) (i32.const 2000)))
    (call $proc_exit (i32.load (i32.const 0)))))
