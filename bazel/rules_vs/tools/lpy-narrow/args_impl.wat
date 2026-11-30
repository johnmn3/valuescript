(module
  (import "wasi_snapshot_preview1" "fd_pread"
    (func $fd_pread (param i32 i32 i32 i64 i32) (result i32)))
  (import "wasi_snapshot_preview1" "path_open"
    (func $path_open (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_close"
    (func $fd_close (param i32) (result i32)))
  (memory 1)
  (global $sp (mut i32) (i32.const 8388608))

  (func $open_named (param $path i32) (param $plen i32) (result i32)
    (local $dirfd i32) (local $err i32) (local $sp0 i32) (local $slot i32)
    (local.set $sp0 (global.get $sp))
    (local.set $slot (i32.sub (local.get $sp0) (i32.const 16)))
    (global.set $sp (local.get $slot))
    (local.set $dirfd (i32.const 3))
    (loop $L
      (if (i32.gt_u (local.get $dirfd) (i32.const 32))
        (then (global.set $sp (local.get $sp0)) (return (i32.const -1))))
      (local.set $err
        (call $path_open
          (local.get $dirfd) (i32.const 0)
          (local.get $path) (local.get $plen)
          (i32.const 0)
          (i64.const 2105382) (i64.const 2105382)
          (i32.const 0)
          (local.get $slot)))
      (if (i32.eqz (local.get $err))
        (then
          (local.set $err (i32.load (local.get $slot)))
          (global.set $sp (local.get $sp0))
          (return (local.get $err))))
      (local.set $dirfd (i32.add (local.get $dirfd) (i32.const 1)))
      (br $L))
    (global.set $sp (local.get $sp0))
    (i32.const -1))

  (func $read_fd (param $fd i32) (param $buf i32) (param $max i32) (result i32)
    (local $sp0 i32) (local $iov i32) (local $err i32)
    (local.set $sp0 (global.get $sp))
    (local.set $iov (i32.sub (local.get $sp0) (i32.const 16)))
    (global.set $sp (local.get $iov))
    (i32.store (local.get $iov) (local.get $buf))
    (i32.store offset=4 (local.get $iov) (local.get $max))
    (local.set $err
      (call $fd_pread (local.get $fd) (local.get $iov) (i32.const 1)
                      (i64.const 0) (i32.add (local.get $iov) (i32.const 8))))
    (drop (call $fd_close (local.get $fd)))
    (if (local.get $err)
      (then (global.set $sp (local.get $sp0)) (return (i32.const -1))))
    (local.set $err (i32.load offset=8 (local.get $iov)))
    (global.set $sp (local.get $sp0))
    (local.get $err))

  (func $count_nuls (param $buf i32) (param $n i32) (result i32)
    (local $i i32) (local $c i32)
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (if (i32.eqz (i32.load8_u (i32.add (local.get $buf) (local.get $i))))
            (then (local.set $c (i32.add (local.get $c) (i32.const 1)))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L))))
    (if (i32.and (i32.gt_u (local.get $n) (i32.const 0))
                 (i32.ne (i32.load8_u (i32.sub (i32.add (local.get $buf) (local.get $n)) (i32.const 1)))
                         (i32.const 0)))
      (then (local.set $c (i32.add (local.get $c) (i32.const 1)))))
    (local.get $c))

  (func $fill_ptrs (param $buf i32) (param $n i32) (param $ptrs i32)
    (local $i i32) (local $start i32) (local $p i32)
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (if (i32.eqz (i32.load8_u (i32.add (local.get $buf) (local.get $i))))
            (then
              (i32.store
                (i32.add (local.get $ptrs) (i32.shl (local.get $p) (i32.const 2)))
                (i32.add (local.get $buf) (local.get $start)))
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (local.set $start (i32.add (local.get $i) (i32.const 1)))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L))))
    (if (i32.and (i32.gt_u (local.get $n) (i32.const 0))
                 (i32.ne (i32.load8_u (i32.sub (i32.add (local.get $buf) (local.get $n)) (i32.const 1)))
                         (i32.const 0)))
      (then
        (i32.store
          (i32.add (local.get $ptrs) (i32.shl (local.get $p) (i32.const 2)))
          (i32.add (local.get $buf) (local.get $start)))
        (i32.store8 (i32.add (local.get $buf) (local.get $n)) (i32.const 0)))))

  (func $store_argv_name (param $p i32)
    (i32.store (local.get $p) (i32.const 0x706c5f5f))
    (i32.store offset=4 (local.get $p) (i32.const 0x72615f79))
    (i32.store16 offset=8 (local.get $p) (i32.const 0x7667)))

  (func $store_environ_name (param $p i32)
    (i32.store (local.get $p) (i32.const 0x706c5f5f))
    (i32.store offset=4 (local.get $p) (i32.const 0x6e655f79))
    (i32.store offset=8 (local.get $p) (i32.const 0x6f726976))
    (i32.store8 offset=12 (local.get $p) (i32.const 0x6e)))

  (func $store_default_env (param $p i32)
    (i64.store (local.get $p) (i64.const 4704095913211353424))
    (i64.store offset=8 (local.get $p) (i64.const 3476009551706409043))
    (i64.store offset=16 (local.get $p) (i64.const 6864967227893830400))
    (i64.store offset=24 (local.get $p) (i64.const 5715144202620518724))
    (i64.store offset=32 (local.get $p) (i64.const 6077977133852739651))
    (i64.store offset=40 (local.get $p) (i64.const 6292740681698791240))
    (i64.store offset=48 (local.get $p) (i64.const 4995716027826587986))
    (i32.store offset=56 (local.get $p) (i32.const 1162104643))
    (i32.store16 offset=60 (local.get $p) (i32.const 12605))
    (i32.store8 offset=62 (local.get $p) (i32.const 0)))

  (func $store_default_argv0 (param $p i32)
    (i64.store (local.get $p) (i64.const 8458373024036385379))
    (i64.store offset=8 (local.get $p) (i64.const 7886754536979983465))
    (i64.store offset=16 (local.get $p) (i64.const 8100132267251020339))
    (i64.store offset=24 (local.get $p) (i64.const 7957693916049846065))
    (i32.store offset=32 (local.get $p) (i32.const 1935767342))
    (i32.store16 offset=36 (local.get $p) (i32.const 109)))

  ;; read __lpy_argv into $buf (max 4096). Returns nread, or 0 if missing.
  ;; If missing, writes default argv0 into buf and returns 38.
  (func $load_argv (param $buf i32) (result i32)
    (local $sp0 i32) (local $name i32) (local $fd i32) (local $n i32)
    (local.set $sp0 (global.get $sp))
    (local.set $name (i32.sub (local.get $sp0) (i32.const 16)))
    (global.set $sp (local.get $name))
    (call $store_argv_name (local.get $name))
    (local.set $fd (call $open_named (local.get $name) (i32.const 10)))
    (global.set $sp (local.get $sp0))
    (if (i32.eq (local.get $fd) (i32.const -1))
      (then
        (call $store_default_argv0 (local.get $buf))
        (return (i32.const 38))))
    (local.set $n (call $read_fd (local.get $fd) (local.get $buf) (i32.const 4096)))
    (if (i32.eq (local.get $n) (i32.const -1))
      (then
        (call $store_default_argv0 (local.get $buf))
        (return (i32.const 38))))
    (local.get $n))

  (func $load_environ (param $buf i32) (result i32)
    (local $sp0 i32) (local $name i32) (local $fd i32) (local $n i32)
    (local.set $sp0 (global.get $sp))
    (local.set $name (i32.sub (local.get $sp0) (i32.const 16)))
    (global.set $sp (local.get $name))
    (call $store_environ_name (local.get $name))
    (local.set $fd (call $open_named (local.get $name) (i32.const 13)))
    (global.set $sp (local.get $sp0))
    (if (i32.eq (local.get $fd) (i32.const -1))
      (then
        (call $store_default_env (local.get $buf))
        (return (i32.const 63))))
    (local.set $n (call $read_fd (local.get $fd) (local.get $buf) (i32.const 4096)))
    (if (i32.eq (local.get $n) (i32.const -1))
      (then
        (call $store_default_env (local.get $buf))
        (return (i32.const 63))))
    (local.get $n))

  ;; The guest-facing functions copy into the *caller's* buffers. We first
  ;; load into a stack scratch (4100 bytes), then memcpy to the dest? For
  ;; sizes_get we only need count and length. For get we copy to caller buf.
  ;; Scratch lives on the wasm stack.

  (func (export "args_sizes_get") (param $argc i32) (param $bufsize i32) (result i32)
    (local $sp0 i32) (local $buf i32) (local $n i32) (local $c i32)
    (local.set $sp0 (global.get $sp))
    (local.set $buf (i32.sub (local.get $sp0) (i32.const 4112)))
    (global.set $sp (local.get $buf))
    (local.set $n (call $load_argv (local.get $buf)))
    (local.set $c (call $count_nuls (local.get $buf) (local.get $n)))
    ;; if last byte isn't NUL, bufsize is n+1
    (if (i32.and (i32.gt_u (local.get $n) (i32.const 0))
                 (i32.ne (i32.load8_u (i32.sub (i32.add (local.get $buf) (local.get $n)) (i32.const 1)))
                         (i32.const 0)))
      (then (local.set $n (i32.add (local.get $n) (i32.const 1)))))
    (i32.store (local.get $argc) (local.get $c))
    (i32.store (local.get $bufsize) (local.get $n))
    (global.set $sp (local.get $sp0))
    (i32.const 0))

  (func (export "args_get") (param $argv i32) (param $argv_buf i32) (result i32)
    (local $sp0 i32) (local $buf i32) (local $n i32) (local $i i32)
    (local.set $sp0 (global.get $sp))
    (local.set $buf (i32.sub (local.get $sp0) (i32.const 4112)))
    (global.set $sp (local.get $buf))
    (local.set $n (call $load_argv (local.get $buf)))
    ;; memcpy to argv_buf
    (loop $C
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (i32.store8 (i32.add (local.get $argv_buf) (local.get $i))
                      (i32.load8_u (i32.add (local.get $buf) (local.get $i))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $C))))
    (call $fill_ptrs (local.get $argv_buf) (local.get $n) (local.get $argv))
    (global.set $sp (local.get $sp0))
    (i32.const 0))

  (func (export "environ_sizes_get") (param $count i32) (param $bufsize i32) (result i32)
    (local $sp0 i32) (local $buf i32) (local $n i32) (local $c i32)
    (local.set $sp0 (global.get $sp))
    (local.set $buf (i32.sub (local.get $sp0) (i32.const 4112)))
    (global.set $sp (local.get $buf))
    (local.set $n (call $load_environ (local.get $buf)))
    (local.set $c (call $count_nuls (local.get $buf) (local.get $n)))
    (if (i32.and (i32.gt_u (local.get $n) (i32.const 0))
                 (i32.ne (i32.load8_u (i32.sub (i32.add (local.get $buf) (local.get $n)) (i32.const 1)))
                         (i32.const 0)))
      (then (local.set $n (i32.add (local.get $n) (i32.const 1)))))
    (i32.store (local.get $count) (local.get $c))
    (i32.store (local.get $bufsize) (local.get $n))
    (global.set $sp (local.get $sp0))
    (i32.const 0))

  (func (export "environ_get") (param $env i32) (param $env_buf i32) (result i32)
    (local $sp0 i32) (local $buf i32) (local $n i32) (local $i i32)
    (local.set $sp0 (global.get $sp))
    (local.set $buf (i32.sub (local.get $sp0) (i32.const 4112)))
    (global.set $sp (local.get $buf))
    (local.set $n (call $load_environ (local.get $buf)))
    (loop $C
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (i32.store8 (i32.add (local.get $env_buf) (local.get $i))
                      (i32.load8_u (i32.add (local.get $buf) (local.get $i))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $C))))
    (call $fill_ptrs (local.get $env_buf) (local.get $n) (local.get $env))
    (global.set $sp (local.get $sp0))
    (i32.const 0))
)
