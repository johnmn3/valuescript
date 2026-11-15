;; vs/test/kernel-seal-scratch/sealscratch.wat — the seal's content-mask save area is call-local
;; (thread-fix-seal, P0-4). seal_block allocates EVE_SEAL_MASK_SIZE per call via alloc_block
;; (freed before return -- rule 12) instead of the fixed EVE_SEAL_MASK_SCRATCH, so two workers
;; sealing concurrently cannot share parked addressing bytes. Read through kernel.wasm itself:
;; instantiated over a kernel.wasm preloaded as `kernel` and the shared memory it imports
;; (mem.wat, preloaded as `env`); `run` builds both, runs this and judges its lines.
;;
;; Two equal vecs minted apart seal alike (the vec-root mask path); two equal maps minted apart
;; seal alike (the hamt mask + _seal_kv_values path); and both structures read back intact
;; (the mask is undone -- the per-call scratch restores exactly what it parked). One line per
;; check, its first word the check's name (`run` holds what each must read):
;;   <name> EQUAL <hex8 a> <hex8 b>   two 32-byte digests compared (first 8 bytes of each printed)
;;   <name> OK|BAD                    structure reads back intact after the seal
;; ExtCID v3 : a block's SHA sits at EXTCID_SHA_OFF 32 (was 80), and every element is a block — the integers
;; are box_i32 blocks ($box: class 3, eve_int32_cid, the payload at +16), read back through the payload; the harness no
;; longer hands vec_conj_off a raw integer as a block address (the dual meaning R9 removes).
(module
  (import "env" "memory" (memory 1 32768 shared))
  (export "memory" (memory 0))
  (import "kernel" "alloc_block" (func $alloc (param i32) (result i32)))
  (import "kernel" "vec_create" (func $vec_create (result i32)))
  (import "kernel" "vec_conj_off" (func $vec_conj (param i32 i32) (result i32)))
  (import "kernel" "vec_nth_off" (func $vec_nth (param i32 i32) (result i32)))
  (import "kernel" "vec_count" (func $vec_count (param i32) (result i32)))
  (import "kernel" "hm_create" (func $hm_create (result i32)))
  (import "kernel" "hm_assoc_off" (func $hm_assoc_off (param i32 i32 i32) (result i32)))
  (import "kernel" "hm_get_off" (func $hm_get_off (param i32 i32) (result i32)))
  (import "kernel" "string_create" (func $str_create (param i32 i32) (result i32)))
  (import "kernel" "eve_int32_cid" (func $int32_cid (param i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (global $buf (mut i32) (i32.const 0))
  (global $n (mut i32) (i32.const 0))
  (global $io (mut i32) (i32.const 0))
  (func $ch (param $c i32)
    (i32.store8 (i32.add (global.get $buf) (global.get $n)) (local.get $c))
    (global.set $n (i32.add (global.get $n) (i32.const 1))))
  (func $word (param $w i64)
    (block $d (loop $l
      (br_if $d (i64.eqz (local.get $w)))
      (call $ch (i32.wrap_i64 (i64.and (local.get $w) (i64.const 255))))
      (local.set $w (i64.shr_u (local.get $w) (i64.const 8)))
      (br $l))))
  (func $sp (call $ch (i32.const 32)))
  (func $box (param $v i32) (result i32)
    (local $b i32)
    (local.set $b (call $alloc (i32.const 3)))
    (call $int32_cid (local.get $b))
    (i32.store offset=16 (local.get $b) (local.get $v))
    (local.get $b))
  (func $line
    (call $ch (i32.const 10))
    (i32.store (global.get $io) (global.get $buf))
    (i32.store offset=4 (global.get $io) (global.get $n))
    (drop (call $fd_write (i32.const 1) (global.get $io) (i32.const 1) (i32.add (global.get $io) (i32.const 8))))
    (global.set $n (i32.const 0)))
  (func $same32 (param $a i32) (param $b i32) (result i32)
    (i32.and (i32.and (i64.eq (i64.load (local.get $a)) (i64.load (local.get $b)))
                      (i64.eq (i64.load offset=8 (local.get $a)) (i64.load offset=8 (local.get $b))))
             (i32.and (i64.eq (i64.load offset=16 (local.get $a)) (i64.load offset=16 (local.get $b)))
                      (i64.eq (i64.load offset=24 (local.get $a)) (i64.load offset=24 (local.get $b))))))
  (func $hex8 (param $p i32)
    (local $i i32) (local $b i32)
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (i32.const 8)))
      (local.set $b (i32.load8_u (i32.add (local.get $p) (local.get $i))))
      (call $ch (i32.load8_u (i32.add (global.get $io) (i32.add (i32.const 16) (i32.shr_u (local.get $b) (i32.const 4))))))
      (call $ch (i32.load8_u (i32.add (global.get $io) (i32.add (i32.const 16) (i32.and (local.get $b) (i32.const 15))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l))))
  (func (export "_start")
    (local $va i32) (local $vb i32) (local $ma i32) (local $mb i32)
    (local $i i32) (local $ok i32) (local $kb i32) (local $ka i32)
    (local $va2 i32) (local $vb2 i32) (local $va3 i32) (local $vb3 i32) (local $kc i32)
    (global.set $buf (call $alloc (i32.const 7)))
    (global.set $io (call $alloc (i32.const 5)))
    ;; hex digits
    (local.set $i (i32.const 0))
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (i32.const 16)))
      (i32.store8 (i32.add (global.get $io) (i32.add (i32.const 16) (local.get $i)))
        (select (i32.add (i32.const 48) (local.get $i)) (i32.add (i32.const 87) (local.get $i))
                (i32.lt_u (local.get $i) (i32.const 10))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    ;; two equal vecs [10 20 30 40 50], minted apart
    (local.set $va (call $vec_create))
    (local.set $vb (call $vec_create))
    (local.set $i (i32.const 0))
    (block $dv (loop $lv
      (br_if $dv (i32.ge_u (local.get $i) (i32.const 5)))
      (local.set $va (call $vec_conj (local.get $va) (call $box (i32.mul (local.get $i) (i32.const 10)))))
      (local.set $vb (call $vec_conj (local.get $vb) (call $box (i32.mul (local.get $i) (i32.const 10)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $lv)))
    ;; vec digests equal? (mask works)
    (call $word (i64.const 0x7165636576)) (call $sp)  ;; "veceq"
    (call $word (select (i64.const 0x4c41555145) (i64.const 0x524546464944)
                        (call $same32 (i32.add (local.get $va) (i32.const 32)) (i32.add (local.get $vb) (i32.const 32)))))
    (call $sp)
    (call $hex8 (i32.add (local.get $va) (i32.const 32))) (call $sp)
    (call $hex8 (i32.add (local.get $vb) (i32.const 32)))
    (call $line)
    ;; vec structure intact? (restore works) — nth + count on both
    (local.set $ok (i32.const 1))
    (if (i32.ne (call $vec_count (local.get $va)) (i32.const 5)) (then (local.set $ok (i32.const 0))))
    (if (i32.ne (call $vec_count (local.get $vb)) (i32.const 5)) (then (local.set $ok (i32.const 0))))
    (local.set $i (i32.const 0))
    (block $dc (loop $lc
      (br_if $dc (i32.ge_u (local.get $i) (i32.const 5)))
      (if (i32.ne (i32.load offset=16 (call $vec_nth (local.get $va) (local.get $i))) (i32.mul (local.get $i) (i32.const 10)))
        (then (local.set $ok (i32.const 0))))
      (if (i32.ne (i32.load offset=16 (call $vec_nth (local.get $vb) (local.get $i))) (i32.mul (local.get $i) (i32.const 10)))
        (then (local.set $ok (i32.const 0))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $lc)))
    (call $word (i64.const 0x746E69636576)) (call $sp)  ;; "vecint"
    (call $word (select (i64.const 0x4b4f) (i64.const 0x444142) (local.get $ok)))
    (call $line)
    ;; two equal maps {"k00":v .. "k19":v}, minted apart (string keys, vec values)
    (local.set $kb (call $alloc (i32.const 3)))
    (local.set $ma (call $hm_create))
    (local.set $mb (call $hm_create))
    (local.set $i (i32.const 0))
    (block $dm (loop $lm
      (br_if $dm (i32.ge_u (local.get $i) (i32.const 20)))
      ;; key bytes "k" ++ two digits at $kb
      (i32.store8 (local.get $kb) (i32.const 107))
      (i32.store8 (i32.add (local.get $kb) (i32.const 1)) (i32.add (i32.const 48) (i32.div_u (local.get $i) (i32.const 10))))
      (i32.store8 (i32.add (local.get $kb) (i32.const 2)) (i32.add (i32.const 48) (i32.rem_u (local.get $i) (i32.const 10))))
      (local.set $ka (call $str_create (local.get $kb) (i32.const 3)))
      (local.set $va2 (call $vec_conj (call $vec_create) (call $box (local.get $i))))
      (local.set $ma (call $hm_assoc_off (local.get $ma) (local.get $ka) (local.get $va2)))
      (local.set $ka (call $str_create (local.get $kb) (i32.const 3)))
      (local.set $vb2 (call $vec_conj (call $vec_create) (call $box (local.get $i))))
      (local.set $mb (call $hm_assoc_off (local.get $mb) (local.get $ka) (local.get $vb2)))
      ;; stash one value pointer per map for the integrity check
      (if (i32.eq (local.get $i) (i32.const 7))
        (then (local.set $va3 (local.get $va2)) (local.set $vb3 (local.get $vb2))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $lm)))
    ;; map digests equal? (mask works, incl _seal_kv_values path)
    (call $word (i64.const 0x716570616D)) (call $sp)  ;; "mapeq"
    (call $word (select (i64.const 0x4c41555145) (i64.const 0x524546464944)
                        (call $same32 (i32.add (local.get $ma) (i32.const 32)) (i32.add (local.get $mb) (i32.const 32)))))
    (call $sp)
    (call $hex8 (i32.add (local.get $ma) (i32.const 32))) (call $sp)
    (call $hex8 (i32.add (local.get $mb) (i32.const 32)))
    (call $line)
    ;; map values read back? (restore works) — "k07" must fetch the stashed vecs
    (i32.store8 (local.get $kb) (i32.const 107))
    (i32.store8 (i32.add (local.get $kb) (i32.const 1)) (i32.const 48))
    (i32.store8 (i32.add (local.get $kb) (i32.const 2)) (i32.const 55))
    (local.set $kc (call $str_create (local.get $kb) (i32.const 3)))
    (local.set $ok (i32.const 1))
    ;; the fetched value must be a 1-vec holding 7 (proves the child's bytes survived)
    (if (i32.ne (call $vec_count (call $hm_get_off (local.get $ma) (local.get $kc))) (i32.const 1))
      (then (local.set $ok (i32.const 0))))
    (if (i32.ne (i32.load offset=16 (call $vec_nth (call $hm_get_off (local.get $ma) (local.get $kc)) (i32.const 0))) (i32.const 7))
      (then (local.set $ok (i32.const 0))))
    (if (i32.ne (call $vec_count (call $hm_get_off (local.get $mb) (local.get $kc))) (i32.const 1))
      (then (local.set $ok (i32.const 0))))
    (if (i32.ne (i32.load offset=16 (call $vec_nth (call $hm_get_off (local.get $mb) (local.get $kc)) (i32.const 0))) (i32.const 7))
      (then (local.set $ok (i32.const 0))))
    (call $word (i64.const 0x746E6970616D)) (call $sp)  ;; "mapint"
    (call $word (select (i64.const 0x4b4f) (i64.const 0x444142) (local.get $ok)))
    (call $line)))
