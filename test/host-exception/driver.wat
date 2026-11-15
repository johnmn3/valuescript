;; vs/test/host-exception/driver.wat — THE EMBEDDER'S start(), in WAT: the guest's `_start` (preloaded as `guest`)
;; runs under a catch of shim.wat's exit sentinel; a caught sentinel exits the process with its code (node:wasi's
;; start() returns kExitCode the same way); any other exception goes on, out of `_start` (as an uncaught JS error
;; would). The memory export is wasmtime's: its WASI proc_exit reads the caller's `memory`.
(module
  (import "shim_snapshot_preview1" "exit_sentinel" (tag $exit_sentinel (param i32)))
  (import "guest" "_start" (func $guest_start))
  (import "wasi_snapshot_preview1" "proc_exit" (func $proc_exit (param i32)))
  (memory (export "memory") 1)
  (func (export "_start")
    (call $proc_exit
      (block $caught (result i32)
        (try_table (catch $exit_sentinel $caught)
          (call $guest_start))
        (i32.const 0)))))
