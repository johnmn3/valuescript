;; c12_probe.wat — L14 C12 host-direct probe of vs-eve-host --cache-path OP_PAGE / OP_TIER (tooling, not product code).
;; With any argument: nothing (the run that formats the slab directory). Without: reads EVERY page file the directory holds
;; (3,072: 1,025 past slot 2046) page by page through a WINDOW of 64 regions (slots 1..64) the host remaps over one file
;; after another (OP_PAGE 8), checks each file's marker (the i32 at +100 is its index k, the driver wrote it) and touches
;; 16 of its 4 KiB pages; then the window is mapped back over its own files. Exit 0, or: 120 a marker read wrong ·
;; 121 the remap count (OP_TIER) is not 3,072 + 3 + 64 · 122 the directory does not hold 3,072 page files · 123 the bytes
;; the reading left resident grew past the window's (RssFile delta > 64 regions x 64 KiB + 8 MiB slack: the bound limits
;; resident bytes, not the 192 MiB read) · 124 a PRIVATE remap (OP_PAGE flags bit 1, the value window of L14 unit 7)
;; wrote through to its file (page 2047 mapped private, its marker overwritten in memory, page 2048 mapped over the slot,
;; page 2047 mapped again: the marker must read 2047 — the file never saw the write) · the host's errno.
(module
  (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
  (import "wasi_snapshot_preview1" "args_sizes_get" (func $argsz (param i32 i32) (result i32)))
  (memory (export "memory") 1 32768 shared)
  (data (i32.const 0) "\01\00\00\00")            ;; REGION_CTR_OFF: one region claimed by the image
  (global $db i32 (i32.const 0x7FFF0000))
  (func $call (param $op i32) (param $addr i32) (param $len i64) (result i32)   ;; -> result (errno); size at +40
    (i32.store offset=4 (global.get $db) (local.get $op))
    (i32.store offset=8 (global.get $db) (local.get $addr))
    (i64.store offset=16 (global.get $db) (local.get $len))
    (i32.atomic.store (global.get $db) (i32.const 1))
    (block $done (loop $spin
      (br_if $done (i32.eq (i32.atomic.load (global.get $db)) (i32.const 2)))
      (br $spin)))
    (i32.atomic.store (global.get $db) (i32.const 0))
    (i32.load offset=32 (global.get $db)))
  (func $callf (param $op i32) (param $addr i32) (param $len i64) (param $flags i32) (result i32)
    (i32.store offset=12 (global.get $db) (local.get $flags))
    (call $call (local.get $op) (local.get $addr) (local.get $len)))
  (func $slot (param $s i32) (result i32) (i32.add (i32.const 65536) (i32.mul (local.get $s) (i32.const 1048576))))
  (func $rss (result i64) (local $r i32)                 ;; RssFile bytes (OP_TIER +80)
    (local.set $r (call $call (i32.const 9) (i32.const 0) (i64.const 0)))
    (if (local.get $r) (then (call $exit (local.get $r))))
    (i64.load offset=80 (global.get $db)))
  (func (export "_start") (local $k i32) (local $a i32) (local $j i32) (local $r i32) (local $sum i32) (local $r0 i64)
    (drop (call $argsz (i32.const 65600) (i32.const 65604)))
    (if (i32.gt_u (i32.load (i32.const 65600)) (i32.const 1)) (then (call $exit (i32.const 0))))
    (local.set $r0 (call $rss))
    (block $done (loop $files
      (br_if $done (i32.ge_u (local.get $k) (i32.const 3072)))
      (local.set $a (call $slot (i32.add (i32.const 1) (i32.rem_u (local.get $k) (i32.const 64)))))
      (local.set $r (call $call (i32.const 8) (local.get $a) (i64.extend_i32_u (local.get $k))))
      (if (local.get $r) (then (call $exit (local.get $r))))
      (if (i32.ne (i32.load offset=100 (local.get $a)) (local.get $k)) (then (call $exit (i32.const 120))))
      (local.set $j (i32.const 0))
      (block $t (loop $touch
        (br_if $t (i32.ge_u (local.get $j) (i32.const 16)))
        (local.set $sum (i32.add (local.get $sum) (i32.load (i32.add (local.get $a) (i32.mul (local.get $j) (i32.const 4096))))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $touch)))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br $files)))
    (if (i64.gt_u (i64.sub (call $rss) (local.get $r0)) (i64.const 12582912)) (then (call $exit (i32.const 123))))
    ;; a PRIVATE value window: written in memory, never in its file (three remaps)
    (local.set $a (call $slot (i32.const 1)))
    (local.set $r (call $callf (i32.const 8) (local.get $a) (i64.const 2047) (i32.const 2)))
    (if (local.get $r) (then (call $exit (local.get $r))))
    (i32.store offset=100 (local.get $a) (i32.const 30583))
    (local.set $r (call $callf (i32.const 8) (local.get $a) (i64.const 2048) (i32.const 2)))
    (if (local.get $r) (then (call $exit (local.get $r))))
    (local.set $r (call $callf (i32.const 8) (local.get $a) (i64.const 2047) (i32.const 2)))
    (if (local.get $r) (then (call $exit (local.get $r))))
    (if (i32.ne (i32.load offset=100 (local.get $a)) (i32.const 2047)) (then (call $exit (i32.const 124))))
    (drop (call $callf (i32.const 5) (i32.const 0) (i64.const 0) (i32.const 0)))
    ;; the window back over its own files (slot s <- page.s)
    (local.set $k (i32.const 1))
    (block $d2 (loop $back
      (br_if $d2 (i32.gt_u (local.get $k) (i32.const 64)))
      (local.set $r (call $call (i32.const 8) (call $slot (local.get $k)) (i64.extend_i32_u (local.get $k))))
      (if (local.get $r) (then (call $exit (local.get $r))))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br $back)))
    (drop (call $rss))
    (if (i64.ne (i64.load offset=64 (global.get $db)) (i64.const 3139)) (then (call $exit (i32.const 121))))
    (if (i64.ne (i64.load offset=72 (global.get $db)) (i64.const 3072)) (then (call $exit (i32.const 122))))
    (call $exit (i32.const 0))))
