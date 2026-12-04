;; The JVM host's bounce shim (vs.host.jvm --serve, the plain posture): a program that defines its own memory reaches
;; the vs.host bridge through host functions shadowing fd_write / fd_read / poll_oneoff. fd 1 (frames + stdout), fd 2
;; and fd 0 are served by the host directly; every OTHER call is WASI's own, made from THIS module so WASI reads and
;; writes this module's `memory`: the host copies the call's buffers into it (65,536 B of headers at 0, up to 8 MiB of
;; data at 65,536), calls the export, and copies results back. Moves bytes; decides nothing.
(module
  (import "wasi_snapshot_preview1" "fd_write" (func $w (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_read" (func $r (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "poll_oneoff" (func $p (param i32 i32 i32 i32) (result i32)))
  (memory (export "memory") 129)
  (func (export "w") (param i32 i32 i32 i32) (result i32)
    (call $w (local.get 0) (local.get 1) (local.get 2) (local.get 3)))
  (func (export "r") (param i32 i32 i32 i32) (result i32)
    (call $r (local.get 0) (local.get 1) (local.get 2) (local.get 3)))
  (func (export "p") (param i32 i32 i32 i32) (result i32)
    (call $p (local.get 0) (local.get 1) (local.get 2) (local.get 3))))
