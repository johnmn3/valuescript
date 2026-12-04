;; slab_probe.wat — L14 C11 / C9 / C10 host-direct probe of vs-eve-host --cache-path (tooling, not product code).
;; A counter in region 0 (65536 + 100) is incremented; region 0 is EVICTED through the doorbell (msync, DONTNEED);
;; RESIDENT must then read it out of memory; the counter read again must be the value written (refaulted from the
;; file at the same address); RESIDENT must read it back in. Exit code: the counter (1 on a fresh --cache-path, 2 on
;; the next run: the slab persisted); with an argument it hangs after the write (the driver kills it); or 120 + a failing step, or the errno the host answered.
;; M3 (L14 round-3 audit, unit 7): the hanging run first marks the RUN-SCOPED header cells a killed run must not leave
;; behind — PR_PAGE_TIER_OFF 156, PR_TIER_POLICY_OFF 164, PR_TIER_TICK_OFF 168, PR_TIER_BUSY_OFF 172 (header-map.vs rows:
;; a policy run CAS-holds 172 at 1) — and every run checks them clear at its start: exit 123 when an adopted slab still
;; carries any of them (the host clears them when it ADOPTS a slab).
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
  (func (export "_start") (local $c i32) (local $r i32)
    (if (i32.or (i32.or (i32.load (i32.const 156)) (i32.load (i32.const 164)))
                (i32.or (i32.load (i32.const 168)) (i32.load (i32.const 172))))
      (then (call $exit (i32.const 123))))
    (local.set $c (i32.add (i32.load (i32.const 65636)) (i32.const 1)))
    (i32.store (i32.const 65636) (local.get $c))
    ;; any argument: the write is done — wait to be killed (the kill-between-write-and-exit check)
    (drop (call $argsz (i32.const 65600) (i32.const 65604)))
    (if (i32.gt_u (i32.load (i32.const 65600)) (i32.const 1))
      (then (i32.store (i32.const 156) (i32.const 88)) (i32.store (i32.const 164) (i32.const 77))
            (i32.store (i32.const 168) (i32.const 4095)) (i32.atomic.store (i32.const 172) (i32.const 1))
            (loop $hang (br $hang))))
    (local.set $r (call $call (i32.const 6) (i32.const 65536) (i64.const 1048576)))
    (if (local.get $r) (then (call $exit (local.get $r))))
    (local.set $r (call $call (i32.const 7) (i32.const 0) (i64.const 1)))
    (if (local.get $r) (then (call $exit (local.get $r))))
    (if (i64.ne (i64.load offset=40 (global.get $db)) (i64.const 0)) (then (call $exit (i32.const 120))))
    (if (i32.ne (i32.load (i32.const 65636)) (local.get $c)) (then (call $exit (i32.const 121))))
    (local.set $r (call $call (i32.const 7) (i32.const 0) (i64.const 1)))
    (if (i64.ne (i64.load offset=40 (global.get $db)) (i64.const 1)) (then (call $exit (i32.const 122))))
    (call $exit (local.get $c))))
