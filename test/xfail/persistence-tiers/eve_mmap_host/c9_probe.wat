;; c9_probe.wat — L14 C9 / C10 host-direct measurement of the working-set mechanism under vs-eve-host --cache-path
;; (tooling, not product code). It runs vs.tier's policy (src/vs/tier.vs -policy: past the bound, the OLDEST-CLAIMED
;; resident regions are evicted — synced to their page files and dropped, EVICT 6; a region evicted earlier and resident
;; again is a RELOAD, VSv1's promotion) over 256 regions with a bound of 64, the host's RESIDENT 7 the only input:
;;   C9   region r (1..256) holds r*7 at +100 and 64 KiB of r-stamped pages; the policy runs every 16 regions written; every
;;        region reads back right after the evictions (the refault reads the file: dirty pages were flushed); evictions > 0,
;;        reloads > 0, and no policy run leaves more than the bound resident.
;;   C10  a region written AFTER its eviction (an old version modified) and evicted again reads the new value.
;; Prints "c9 <evictions> <reloads> <max-resident> <bad>" and exits 0, or 120 bad reads · 121 no eviction · 122 no reload
;; · 123 a policy run left more than the bound resident · the host's errno.
(module
  (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (memory (export "memory") 1 32768 shared)
  (data (i32.const 0) "\01\00\00\00")            ;; REGION_CTR_OFF: one region claimed by the image
  (global $db i32 (i32.const 0x7FFF0000))
  (global $ev (mut i32) (i32.const 0))            ;; evictions
  (global $rl (mut i32) (i32.const 0))            ;; reloads
  (global $mx (mut i32) (i32.const 0))            ;; the most regions a policy run left resident
  (func $call (param $op i32) (param $addr i32) (param $len i64) (result i32)
    (i32.store offset=4 (global.get $db) (local.get $op))
    (i32.store offset=8 (global.get $db) (local.get $addr))
    (i64.store offset=16 (global.get $db) (local.get $len))
    (i32.atomic.store (global.get $db) (i32.const 1))
    (block $done (loop $spin
      (br_if $done (i32.eq (i32.atomic.load (global.get $db)) (i32.const 2)))
      (br $spin)))
    (i32.atomic.store (global.get $db) (i32.const 0))
    (i32.load offset=32 (global.get $db)))
  (func $reg (param $r i32) (result i32) (i32.add (i32.const 65536) (i32.mul (local.get $r) (i32.const 1048576))))
  ;; is region r resident in the last RESIDENT answer (the bitmap at +64)
  (func $res (param $r i32) (result i32)
    (i32.and (i32.shr_u (i32.load8_u (i32.add (i32.add (global.get $db) (i32.const 64)) (i32.shr_u (local.get $r) (i32.const 3))))
                        (i32.and (local.get $r) (i32.const 7))) (i32.const 1)))
  ;; the evicted set: one byte per region at 32768 + r (inside the header page, below any region)
  (func $evd (param $r i32) (result i32) (i32.load8_u (i32.add (i32.const 32768) (local.get $r))))
  (func $set_evd (param $r i32) (param $v i32) (i32.store8 (i32.add (i32.const 32768) (local.get $r)) (local.get $v)))
  ;; vs.tier -policy over regions 0..n-1, bound b
  (func $policy (param $n i32) (param $b i32) (local $c i32) (local $r i32) (local $x i32) (local $e i32)
    (local.set $e (call $call (i32.const 7) (i32.const 0) (i64.extend_i32_u (local.get $n))))
    (if (local.get $e) (then (call $exit (local.get $e))))
    (local.set $c (i32.wrap_i64 (i64.load offset=40 (global.get $db))))
    ;; reloads: evicted earlier, resident again
    (local.set $r (i32.const 0))
    (block $d (loop $l (br_if $d (i32.ge_u (local.get $r) (local.get $n)))
      (if (i32.and (call $evd (local.get $r)) (call $res (local.get $r)))
        (then (global.set $rl (i32.add (global.get $rl) (i32.const 1))) (call $set_evd (local.get $r) (i32.const 0))))
      (local.set $r (i32.add (local.get $r) (i32.const 1))) (br $l)))
    ;; past the bound: the oldest-claimed (lowest) resident regions are evicted
    (local.set $x (i32.sub (local.get $c) (local.get $b)))
    (local.set $r (i32.const 0))
    (block $d2 (loop $l2 (br_if $d2 (i32.or (i32.le_s (local.get $x) (i32.const 0)) (i32.ge_u (local.get $r) (local.get $n))))
      (if (call $res (local.get $r))
        (then
          (local.set $e (call $call (i32.const 6) (call $reg (local.get $r)) (i64.const 1048576)))
          (if (local.get $e) (then (call $exit (local.get $e))))
          (call $set_evd (local.get $r) (i32.const 1))
          (global.set $ev (i32.add (global.get $ev) (i32.const 1)))
          (local.set $x (i32.sub (local.get $x) (i32.const 1)))
          (local.set $c (i32.sub (local.get $c) (i32.const 1)))))
      (local.set $r (i32.add (local.get $r) (i32.const 1))) (br $l2)))
    (if (i32.gt_u (local.get $c) (global.get $mx)) (then (global.set $mx (local.get $c)))))
  (func $write (param $r i32) (param $v i32) (local $a i32) (local $j i32)
    (local.set $a (call $reg (local.get $r)))
    (i32.store offset=100 (local.get $a) (local.get $v))
    (local.set $j (i32.const 1))
    (block $d (loop $l (br_if $d (i32.ge_u (local.get $j) (i32.const 16)))
      (i32.store (i32.add (local.get $a) (i32.mul (local.get $j) (i32.const 4096))) (local.get $r))
      (local.set $j (i32.add (local.get $j) (i32.const 1))) (br $l))))
  ;; print "c9: evictions E reloads R max-resident M bad B\n"
  (func $num (param $p i32) (param $v i32) (result i32) (local $q i32) (local $n i32)   ;; decimal at p, -> end
    (local.set $q (local.get $v)) (local.set $n (i32.const 1))
    (block $d (loop $l (local.set $q (i32.div_u (local.get $q) (i32.const 10))) (br_if $d (i32.eqz (local.get $q)))
      (local.set $n (i32.add (local.get $n) (i32.const 1))) (br $l)))
    (local.set $q (i32.add (local.get $p) (local.get $n)))
    (block $d2 (loop $l2
      (local.set $q (i32.sub (local.get $q) (i32.const 1)))
      (i32.store8 (local.get $q) (i32.add (i32.const 48) (i32.rem_u (local.get $v) (i32.const 10))))
      (local.set $v (i32.div_u (local.get $v) (i32.const 10)))
      (br_if $d2 (i32.eqz (local.get $v))) (br $l2)))
    (i32.add (local.get $p) (local.get $n)))
  (func $sp (param $p i32) (result i32) (i32.store8 (local.get $p) (i32.const 32)) (i32.add (local.get $p) (i32.const 1)))
  ;; prints "c9 <evictions> <reloads> <max-resident> <bad>\n"
  (func $report (param $bad i32) (local $p i32)
    (i32.store16 (i32.const 40000) (i32.const 0x3963))                          ;; "c9"
    (local.set $p (call $sp (i32.const 40002)))
    (local.set $p (call $sp (call $num (local.get $p) (global.get $ev))))
    (local.set $p (call $sp (call $num (local.get $p) (global.get $rl))))
    (local.set $p (call $sp (call $num (local.get $p) (global.get $mx))))
    (local.set $p (call $num (local.get $p) (local.get $bad)))
    (i32.store8 (local.get $p) (i32.const 10))
    (i32.store (i32.const 39980) (i32.const 40000))
    (i32.store (i32.const 39984) (i32.sub (i32.add (local.get $p) (i32.const 1)) (i32.const 40000)))
    (drop (call $fd_write (i32.const 1) (i32.const 39980) (i32.const 1) (i32.const 39988))))
  (func (export "_start") (local $r i32) (local $bad i32) (local $e i32)
    ;; C9: 256 regions written, the policy every 16
    (local.set $r (i32.const 1))
    (block $d (loop $l (br_if $d (i32.gt_u (local.get $r) (i32.const 256)))
      (call $write (local.get $r) (i32.mul (local.get $r) (i32.const 7)))
      (if (i32.eqz (i32.and (local.get $r) (i32.const 15))) (then (call $policy (i32.const 257) (i32.const 64))))
      (local.set $r (i32.add (local.get $r) (i32.const 1))) (br $l)))
    ;; every region reads back right (the evicted ones refault from their files), the policy every 16 reads
    (local.set $r (i32.const 1))
    (block $d2 (loop $l2 (br_if $d2 (i32.gt_u (local.get $r) (i32.const 256)))
      (if (i32.ne (i32.load offset=100 (call $reg (local.get $r))) (i32.mul (local.get $r) (i32.const 7)))
        (then (local.set $bad (i32.add (local.get $bad) (i32.const 1)))))
      (if (i32.ne (i32.load offset=4096 (call $reg (local.get $r))) (local.get $r))
        (then (local.set $bad (i32.add (local.get $bad) (i32.const 1)))))
      (if (i32.eqz (i32.and (local.get $r) (i32.const 15))) (then (call $policy (i32.const 257) (i32.const 64))))
      (local.set $r (i32.add (local.get $r) (i32.const 1))) (br $l2)))
    ;; C10: region 3 (evicted by now) modified, evicted again, read back
    (i32.store offset=100 (call $reg (i32.const 3)) (i32.const 424242))
    (local.set $e (call $call (i32.const 6) (call $reg (i32.const 3)) (i64.const 1048576)))
    (if (local.get $e) (then (call $exit (local.get $e))))
    (if (i32.ne (i32.load offset=100 (call $reg (i32.const 3))) (i32.const 424242)) (then (local.set $bad (i32.add (local.get $bad) (i32.const 1000)))))
    (call $report (local.get $bad))
    (if (local.get $bad) (then (call $exit (i32.const 120))))
    (if (i32.eqz (global.get $ev)) (then (call $exit (i32.const 121))))
    (if (i32.eqz (global.get $rl)) (then (call $exit (i32.const 122))))
    (if (i32.gt_u (global.get $mx) (i32.const 64)) (then (call $exit (i32.const 123))))
    (call $exit (i32.const 0))))
