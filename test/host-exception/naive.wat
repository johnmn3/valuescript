;; vs/test/host-exception/naive.wat — the NEGATIVE CONTROL (`run --self-test`): a guest whose `try` catches
;; everything (catch_all) and whose exit calls proc_exit INSIDE that try — the naive way to give `try` a foreign
;; arm. Under shim.wat's sentinel proc_exit the handler takes the sentinel, prints "swallowed" and the program
;; carries on to rc 0: the exit-under-a-throwing-proc_exit case must FAIL on it, or that case proves nothing.
(module
  (import "shim_snapshot_preview1" "proc_exit" (func $proc_exit (param i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (memory (export "memory") 1)
  (data (i32.const 16) "swallowed\n")
  (func (export "_start")
    (block $h
      (try_table (catch_all $h)
        (call $proc_exit (i32.const 3)))
      (return))
    (i32.store (i32.const 0) (i32.const 16))
    (i32.store (i32.const 4) (i32.const 10))
    (drop (call $fd_write (i32.const 1) (i32.const 0) (i32.const 1) (i32.const 8)))))
