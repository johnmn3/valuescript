;; fd_pwrite against wasmtime's (the mesh link's own call: boot.vs lk_mesh_patch rewrites a 5-byte LEB in bytes it has
;; already written). A WASI command over one preopen (`--dir <d>::/`, fd 3): it creates pw.bin, writes "hello world",
;; rewrites byte 6 with fd_pwrite and appends one byte past the end with another, seeks to 0, reads the file back and
;; prints it with the two pwrites' byte counts. Exit code: the sum of every call's errno (0 when all succeed), so a
;; loader whose fd_pwrite answers ENOSYS (52) exits 104 and prints "hello world" unchanged.
;;   wasmtime run --dir d::/ pwrite.wasm   -> stdout "hello Jorld!\n1 1\n", exit 0
(module
  (import "wasi_snapshot_preview1" "path_open"
    (func $path_open (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_pwrite" (func $fd_pwrite (param i32 i32 i32 i64 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_seek" (func $fd_seek (param i32 i64 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_read" (func $fd_read (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_close" (func $fd_close (param i32) (result i32)))
  (import "wasi_snapshot_preview1" "proc_exit" (func $proc_exit (param i32)))
  (memory (export "memory") 1)
  ;; [0] iovec {ptr, len}  [16] a count  [20] the first pwrite's count  [24] the second's  [32] seek result (u64)
  ;; [100] the fd  [200] "pw.bin"  [300] "hello world"  [320] "J"  [321] "!"  [400] the read buffer  [500] counts text
  (data (i32.const 200) "pw.bin")
  (data (i32.const 300) "hello world")
  (data (i32.const 320) "J!")
  (func $iov (param $p i32) (param $n i32)
    (i32.store (i32.const 0) (local.get $p))
    (i32.store (i32.const 4) (local.get $n)))
  (func (export "_start")
    (local $fd i32) (local $e i32) (local $got i32)
    ;; create pw.bin: oflags CREAT|TRUNC (9); rights FD_READ (2) | FD_SEEK (4) | FD_WRITE (64)
    (local.set $e (call $path_open (i32.const 3) (i32.const 0) (i32.const 200) (i32.const 6) (i32.const 9)
                                   (i64.const 70) (i64.const 0) (i32.const 0) (i32.const 100)))
    (local.set $fd (i32.load (i32.const 100)))
    (call $iov (i32.const 300) (i32.const 11))
    (local.set $e (i32.add (local.get $e) (call $fd_write (local.get $fd) (i32.const 0) (i32.const 1) (i32.const 16))))
    ;; byte 6 rewritten in place, then one byte past the end
    (call $iov (i32.const 320) (i32.const 1))
    (local.set $e (i32.add (local.get $e) (call $fd_pwrite (local.get $fd) (i32.const 0) (i32.const 1) (i64.const 6) (i32.const 20))))
    (call $iov (i32.const 321) (i32.const 1))
    (local.set $e (i32.add (local.get $e) (call $fd_pwrite (local.get $fd) (i32.const 0) (i32.const 1) (i64.const 11) (i32.const 24))))
    ;; read it back from 0
    (local.set $e (i32.add (local.get $e) (call $fd_seek (local.get $fd) (i64.const 0) (i32.const 0) (i32.const 32))))
    (call $iov (i32.const 400) (i32.const 64))
    (local.set $e (i32.add (local.get $e) (call $fd_read (local.get $fd) (i32.const 0) (i32.const 1) (i32.const 16))))
    (local.set $got (i32.load (i32.const 16)))
    (local.set $e (i32.add (local.get $e) (call $fd_close (local.get $fd))))
    ;; stdout: the file's bytes, "\n", the two pwrite counts as digits, "\n"
    (i32.store8 (i32.add (i32.const 400) (local.get $got)) (i32.const 10))
    (call $iov (i32.const 400) (i32.add (local.get $got) (i32.const 1)))
    (drop (call $fd_write (i32.const 1) (i32.const 0) (i32.const 1) (i32.const 16)))
    (i32.store8 (i32.const 500) (i32.add (i32.const 48) (i32.load (i32.const 20))))
    (i32.store8 (i32.const 501) (i32.const 32))
    (i32.store8 (i32.const 502) (i32.add (i32.const 48) (i32.load (i32.const 24))))
    (i32.store8 (i32.const 503) (i32.const 10))
    (call $iov (i32.const 500) (i32.const 4))
    (drop (call $fd_write (i32.const 1) (i32.const 0) (i32.const 1) (i32.const 16)))
    (call $proc_exit (local.get $e))))
