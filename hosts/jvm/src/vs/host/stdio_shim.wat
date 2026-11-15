;; The JVM host's stdio shim (vs.host.jvm, the session posture): a program whose memory the host made (`env.memory` — THE
;; SESSION's builder copy, vs/toolchain/session-copy.vs) reaches WASI's fd_write / fd_read through this module, so fd 1's
;; writes go to the host's frame reader (vshost.out: it cuts the vs.host bridge frames out of the stream, every other byte
;; passes to stdout) and fd 0's reads to the host's input (vshost.in: the bridge's answers first, then stdin). Every
;; other descriptor is WASI's own, called from here — WASI reads the memory through THIS module's `memory` export, the
;; same shared memory. Moves bytes; decides nothing.
(module
  (import "env" "memory" (memory 1 32768 shared))
  (import "wasi_snapshot_preview1" "fd_write" (func $w (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_read" (func $r (param i32 i32 i32 i32) (result i32)))
  (import "vshost" "out" (func $out (param i32 i32 i32 i32) (result i32)))
  (import "vshost" "in" (func $in (param i32 i32 i32 i32) (result i32)))
  (export "memory" (memory 0))
  (func (export "fd_write") (param i32 i32 i32 i32) (result i32)
    (if (result i32) (i32.eq (local.get 0) (i32.const 1))
      (then (call $out (local.get 0) (local.get 1) (local.get 2) (local.get 3)))
      (else (call $w (local.get 0) (local.get 1) (local.get 2) (local.get 3)))))
  (func (export "fd_read") (param i32 i32 i32 i32) (result i32)
    (if (result i32) (i32.eqz (local.get 0))
      (then (call $in (local.get 0) (local.get 1) (local.get 2) (local.get 3)))
      (else (call $r (local.get 0) (local.get 1) (local.get 2) (local.get 3))))))
