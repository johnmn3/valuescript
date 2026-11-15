;; vs/test/kernel-map-values/mapvals.wat — a map's seal folds each VALUE by its content image (sim-fixes-3 F13b),
;; read through kernel.wasm itself: instantiated over a kernel.wasm preloaded as `kernel` and the shared memory it
;; imports (mem.wat, preloaded as `env`); `run` builds both, runs this and judges its lines.
;;
;; Equal value blocks minted at different offsets — two FLOAT64 boxes of 1.5, an interned and a fresh "ab", two
;; vectors [1.5], two maps {"k" 1.5}, two NIL blocks — each the value of a one-entry map {"k" v}: the two maps' root
;; digests, and tkr's keys of them. A forced 128-bit key-hash collision puts the values in a collision bucket. The raw
;; HAMT surface (hm_assoc, value bytes verbatim) stays byte-sensitive: 4-B values, a 64-B value that is not a
;; reference; a 64-B value that is exactly a v3 slot (FORMAT.md §2.1) is a reference (the boundary, judged). And the
;; masking is undone: every value of a 40-entry map, and of the collision bucket, reads back as the block it stored.
;; One line per check, its first word the check's name (`run` holds what each must read):
;;   <name> EQUAL|DIFFER <hex8> <hex8>    two 32-byte digests compared (the first 8 bytes of each printed)
;;   tkrget HIT|MISS                      a map keyed by tkr of one map, read with tkr of the other
;;   restore <ok> <of>                    values read back as the very blocks stored (40-entry map + the bucket)
;; The self-test leg (`run --self-test`) runs the export `plant` on the SAME kernel: the same lines, with one stored image
;; perturbed in memory before each content check reads it — byte 0 of the first map's own SHA (@+32) flipped, and of the
;; keyed map's before tkr reads it — so every content check must read the defect (DIFFER / MISS) and every control and
;; `restore` must not: the checks bite (A0's ruling 2026-10-23, replacing the pre-F13 kernel leg).
(module
  (import "env" "memory" (memory 1 32768 shared))
  (export "memory" (memory 0))                                  ;; WASI's fd_write reads the caller's `memory`
  (import "kernel" "alloc_block" (func $alloc (param i32) (result i32)))
  (import "kernel" "string_create" (func $str_create (param i32 i32) (result i32)))
  (import "kernel" "string_intern" (func $str_intern (param i32 i32) (result i32)))
  (import "kernel" "vec_create" (func $vec_create (result i32)))
  (import "kernel" "vec_conj_off" (func $vec_conj (param i32 i32) (result i32)))
  (import "kernel" "hm_create" (func $hm_create (result i32)))
  (import "kernel" "hm_assoc_off" (func $hm_assoc_off (param i32 i32 i32) (result i32)))
  (import "kernel" "hm_get_off" (func $hm_get_off (param i32 i32) (result i32)))
  (import "kernel" "hm_assoc" (func $hm_assoc (param i32 i32 i32 i32 i32 i32 i32) (result i32)))
  (import "kernel" "hm_get" (func $hm_get (param i32 i32 i32 i32 i32) (result i32)))
  (import "kernel" "xxh3_128" (func $xxh3 (param i32 i32 i32)))
  (import "kernel" "tkr" (func $tkr (param i32) (result i32)))
  (import "kernel" "slot_store" (func $image (param i32 i32)))   ;; eve.vs: writes the whole 64-B slot
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))

  (global $buf (mut i32) (i32.const 0))   ;; the line being written (a class-7 block, 576 B)
  (global $n (mut i32) (i32.const 0))     ;; its length
  (global $io (mut i32) (i32.const 0))    ;; iovec @0, nwritten @8, the hex digits @16 (a class-5 block, 128 B)
  (global $tmp (mut i32) (i32.const 0))   ;; key bytes, a hash, an out pair (a class-7 block)
  (global $K (mut i32) (i32.const 0))     ;; the key "k", an interned STRING_LEAF
  (global $SL_LO i64 (i64.const -7523094288207667918))   ;; STRING_LEAF_CID (string.vs:29-30)
  (global $F_LO i64 (i64.const -651061555542690058))     ;; FLOAT64 value-block CID (eve.vs EVE_FLOAT64_CID_LO/HI)
  (global $F_HI i64 (i64.const -795741901218843404))
  (global $plant (mut i32) (i32.const 0))                       ;; 1 under the self-test leg's entry, `plant`

  (func $ch (param $c i32)
    (i32.store8 (i32.add (global.get $buf) (global.get $n)) (local.get $c))
    (global.set $n (i32.add (global.get $n) (i32.const 1))))
  (func $word (param $w i64)                                     ;; up to 8 ASCII bytes, packed little-endian
    (block $d (loop $l
      (br_if $d (i64.eqz (local.get $w)))
      (call $ch (i32.wrap_i64 (i64.and (local.get $w) (i64.const 255))))
      (local.set $w (i64.shr_u (local.get $w) (i64.const 8)))
      (br $l))))
  (func $sp (call $ch (i32.const 32)))
  (func $dec (param $v i32)
    (if (i32.ge_u (local.get $v) (i32.const 10)) (then (call $dec (i32.div_u (local.get $v) (i32.const 10)))))
    (call $ch (i32.add (i32.const 48) (i32.rem_u (local.get $v) (i32.const 10)))))
  (func $hex (param $p i32) (param $len i32)
    (local $i i32) (local $b i32)
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (local.get $len)))
      (local.set $b (i32.load8_u (i32.add (local.get $p) (local.get $i))))
      (call $ch (i32.load8_u (i32.add (global.get $io) (i32.add (i32.const 16) (i32.shr_u (local.get $b) (i32.const 4))))))
      (call $ch (i32.load8_u (i32.add (global.get $io) (i32.add (i32.const 16) (i32.and (local.get $b) (i32.const 15))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l))))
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
  ;; `<name> EQUAL|DIFFER <hex8 a> <hex8 b>` for the root digests (@+32, EXTCID_SHA_OFF) of the maps a and b
  (func $cmp (param $name i64) (param $a i32) (param $b i32)
    (call $word (local.get $name)) (call $sp)
    (call $word (select (i64.const 0x4c41555145) (i64.const 0x524546464944)                    ;; "EQUAL" / "DIFFER"
                        (call $same32 (i32.add (local.get $a) (i32.const 32)) (i32.add (local.get $b) (i32.const 32)))))
    (call $sp) (call $hex (i32.add (local.get $a) (i32.const 32)) (i32.const 8))
    (call $sp) (call $hex (i32.add (local.get $b) (i32.const 32)) (i32.const 8))
    (call $line))

  ;; value blocks
  (func $f64box (param $v f64) (result i32)                      ;; a FLOAT64 value block [cid:16][f64]
    (local $b i32)
    (local.set $b (call $alloc (i32.const 3)))
    (i64.store (local.get $b) (global.get $F_LO))
    (i64.store offset=8 (local.get $b) (global.get $F_HI))
    (f64.store offset=16 (local.get $b) (local.get $v))
    (local.get $b))
  (func $leaf (param $s i64) (param $len i32) (param $interned i32) (result i32)   ;; a string of <= 8 bytes
    (i64.store (global.get $tmp) (local.get $s))
    (if (result i32) (local.get $interned)
      (then (call $str_intern (global.get $tmp) (local.get $len)))
      (else (call $str_create (global.get $tmp) (local.get $len)))))
  (func $nilblk (result i32)                                     ;; a fresh NIL block: hm_get_off's miss answer
    (call $hm_get_off (call $hm_create) (global.get $K)))
  ;; the plant: under `plant`, byte 0 of root x's own SHA (@+32, EXTCID_SHA_OFF) flipped in memory; answers x
  (func $pl (param $x i32) (result i32)
    (if (global.get $plant)
      (then (i32.store8 offset=32 (local.get $x) (i32.xor (i32.load8_u offset=32 (local.get $x)) (i32.const 1)))))
    (local.get $x))
  (func $vec1 (param $x i32) (result i32) (call $vec_conj (call $vec_create) (local.get $x)))
  (func $m1 (param $v i32) (result i32) (call $hm_assoc_off (call $hm_create) (global.get $K) (local.get $v)))   ;; {"k" v}
  ;; a 64-B value reference to v, laid down as hamt.vs write_extcid_local does it (eve.vs slot_store, for the raw surface)
  (func $ref (param $v i32) (result i32)
    (local $r i32)
    (local.set $r (call $alloc (i32.const 4)))                   ;; class 4: one 64-B slot
    (call $image (local.get $r) (local.get $v))
    (local.get $r))
  ;; raw hm_assoc of key bytes (<= 8, packed) → value bytes (val, vlen); `hash` 0 = xxh3 of the key, else that hash
  (func $raw (param $root i32) (param $key i64) (param $klen i32) (param $val i32) (param $vlen i32) (param $hash i32) (result i32)
    (local $kb i32) (local $h i32)
    (local.set $kb (call $alloc (i32.const 3)))
    (i64.store (local.get $kb) (local.get $key))
    (local.set $h (local.get $hash))
    (if (i32.eqz (local.get $h))
      (then (local.set $h (i32.add (global.get $tmp) (i32.const 64)))
            (call $xxh3 (local.get $kb) (local.get $klen) (local.get $h))))
    (call $hm_assoc (local.get $root) (local.get $h) (local.get $kb) (local.get $klen)
                    (local.get $val) (local.get $vlen) (i32.add (global.get $tmp) (i32.const 96))))
  ;; the value (an offset) a raw entry stores through its reference: hm_get with that key and hash, then +16
  (func $rawget (param $root i32) (param $key i64) (param $klen i32) (param $hash i32) (result i32)
    (local $kb i32)
    (local.set $kb (call $alloc (i32.const 3)))
    (i64.store (local.get $kb) (local.get $key))
    (if (i32.eqz (call $hm_get (local.get $root) (local.get $hash) (local.get $kb) (local.get $klen)
                               (i32.add (global.get $tmp) (i32.const 112))))
      (then (return (i32.const -1))))
    (i32.load offset=16 (i32.load (i32.add (global.get $tmp) (i32.const 112)))))
  ;; a 64-B raw value (a slot's length) that is NOT a reference: opens 0xEE 0xDB (an eve wire form), `tag` at byte 16,
  ;; VERSION byte 22 zero (every byte written: the value's own bytes)
  (func $rawbytes (param $tag i32) (result i32)
    (local $r i32)
    (local.set $r (call $alloc (i32.const 4)))
    (memory.fill (local.get $r) (i32.const 0) (i32.const 64))
    (i32.store16 (local.get $r) (i32.const 0xDBEE))
    (i32.store offset=16 (local.get $r) (local.get $tag))
    (local.get $r))

  ;; the interned key "k<tens><units>" of i < 100
  (func $key3 (param $i i32) (result i32)
    (call $leaf (i64.or (i64.const 0x6b)
                        (i64.or (i64.shl (i64.extend_i32_u (i32.add (i32.const 48) (i32.div_u (local.get $i) (i32.const 10)))) (i64.const 8))
                                (i64.shl (i64.extend_i32_u (i32.add (i32.const 48) (i32.rem_u (local.get $i) (i32.const 10)))) (i64.const 16))))
                (i32.const 3) (i32.const 1)))

  (func $main
    (local $i i32) (local $a i32) (local $b i32) (local $m i32) (local $v i32) (local $ok i32) (local $of i32)
    (local $h i32) (local $x i32) (local $y i32) (local $p i32) (local $q i32)
    (global.set $buf (call $alloc (i32.const 7)))
    (global.set $io (call $alloc (i32.const 5)))
    (global.set $tmp (call $alloc (i32.const 7)))
    (block $d (loop $l                                                                         ;; "0123456789abcdef"
      (br_if $d (i32.ge_u (local.get $i) (i32.const 16)))
      (i32.store8 (i32.add (global.get $io) (i32.add (i32.const 16) (local.get $i)))
        (select (i32.add (i32.const 48) (local.get $i)) (i32.add (i32.const 87) (local.get $i))
                (i32.lt_u (local.get $i) (i32.const 10))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (global.set $K (call $leaf (i64.const 0x6b) (i32.const 1) (i32.const 1)))                ;; "k"
    ;; the value kinds: two equal blocks minted apart, each the value of {"k" v}
    (call $cmp (i64.const 0x74616f6c66)                                                        ;; "float"
      (call $pl (call $m1 (call $f64box (f64.const 1.5)))) (call $m1 (call $f64box (f64.const 1.5))))
    (call $cmp (i64.const 0x676e69727473)                                                      ;; "string"
      (call $pl (call $m1 (call $leaf (i64.const 0x6261) (i32.const 2) (i32.const 1))))
      (call $m1 (call $leaf (i64.const 0x6261) (i32.const 2) (i32.const 0))))
    (call $cmp (i64.const 0x726f74636576)                                                      ;; "vector"
      (call $pl (call $m1 (call $vec1 (call $f64box (f64.const 1.5))))) (call $m1 (call $vec1 (call $f64box (f64.const 1.5)))))
    (call $cmp (i64.const 0x64657473656e)                                                      ;; "nested"
      (call $pl (call $m1 (call $m1 (call $f64box (f64.const 1.5))))) (call $m1 (call $m1 (call $f64box (f64.const 1.5)))))
    (call $cmp (i64.const 0x6c696e) (call $pl (call $m1 (call $nilblk))) (call $m1 (call $nilblk)))   ;; "nil"
    ;; tkr: a map keyed by {"k" 1.5} (one box) read with {"k" 1.5} (the other)
    (local.set $a (call $m1 (call $f64box (f64.const 1.5))))
    (local.set $b (call $m1 (call $f64box (f64.const 1.5))))
    (local.set $m (call $hm_assoc_off (call $hm_create) (call $tkr (call $pl (local.get $a))) (call $f64box (f64.const 9))))
    (local.set $v (call $hm_get_off (local.get $m) (call $tkr (local.get $b))))
    (call $word (i64.const 0x746567726b74)) (call $sp)                                         ;; "tkrget HIT|MISS"
    (call $word (select (i64.const 0x544948) (i64.const 0x5353494d)                            ;; the 9.0 box, or NIL
                        (i64.eq (i64.load (local.get $v)) (global.get $F_LO))))
    (call $line)
    ;; a collision bucket: "k1" and "k2" forced onto one 16-B hash, their values two boxes of 1.5 — twice
    (local.set $h (i32.add (global.get $tmp) (i32.const 32)))
    (i64.store (local.get $h) (i64.const 0x0123456789abcdef))
    (i64.store offset=8 (local.get $h) (i64.const 0x0fedcba987654321))
    (local.set $x (call $f64box (f64.const 1.5)))
    (local.set $a (call $raw (call $raw (call $hm_create) (i64.const 0x316b) (i32.const 2) (call $ref (local.get $x))
                                        (i32.const 64) (local.get $h))
                             (i64.const 0x326b) (i32.const 2) (call $ref (call $f64box (f64.const 2.5)))
                             (i32.const 64) (local.get $h)))
    (local.set $y (call $f64box (f64.const 1.5)))
    (local.set $b (call $raw (call $raw (call $hm_create) (i64.const 0x316b) (i32.const 2) (call $ref (local.get $y))
                                        (i32.const 64) (local.get $h))
                             (i64.const 0x326b) (i32.const 2) (call $ref (call $f64box (f64.const 2.5)))
                             (i32.const 64) (local.get $h)))
    (call $cmp (i64.const 0x74656b637562) (call $pl (local.get $a)) (local.get $b))           ;; "bucket"
    ;; controls — the same verdict on any kernel
    (call $cmp (i64.const 0x666669642d6c7463)                                                  ;; "ctl-diff": 1.5 vs 2.5
      (call $m1 (call $f64box (f64.const 1.5))) (call $m1 (call $f64box (f64.const 2.5))))
    (local.set $v (call $f64box (f64.const 1.5)))
    (call $cmp (i64.const 0x79656b2d6c7463)                                                    ;; "ctl-key": {"k" v} vs {"j" v}
      (call $m1 (local.get $v))
      (call $hm_assoc_off (call $hm_create) (call $leaf (i64.const 0x6a) (i32.const 1) (i32.const 1)) (local.get $v)))
    (call $cmp (i64.const 0x656d61732d6c7463) (call $m1 (local.get $v)) (call $m1 (local.get $v)))   ;; "ctl-same"
    (i32.store offset=128 (global.get $tmp) (i32.const 7))
    (local.set $p (call $raw (call $hm_create) (i64.const 0x6b) (i32.const 1) (i32.add (global.get $tmp) (i32.const 128)) (i32.const 4) (i32.const 0)))
    (i32.store offset=128 (global.get $tmp) (i32.const 8))
    (local.set $q (call $raw (call $hm_create) (i64.const 0x6b) (i32.const 1) (i32.add (global.get $tmp) (i32.const 128)) (i32.const 4) (i32.const 0)))
    (call $cmp (i64.const 0x62342d776172) (local.get $p) (local.get $q))                      ;; "raw-4b": 4-B values 7 vs 8
    (call $cmp (i64.const 0x34362d776172)                                                      ;; "raw-64": not a reference
      (call $raw (call $hm_create) (i64.const 0x6b) (i32.const 1) (call $rawbytes (i32.const 7)) (i32.const 64) (i32.const 0))
      (call $raw (call $hm_create) (i64.const 0x6b) (i32.const 1) (call $rawbytes (i32.const 8)) (i32.const 64) (i32.const 0)))
    ;; the boundary: a raw 64-B value that is exactly a v3 slot IS a reference — two references to
    ;; equal boxes (equal images, different offsets) seal alike
    (call $cmp (i64.const 0x6665722d776172)                                                    ;; "raw-ref"
      (call $pl (call $raw (call $hm_create) (i64.const 0x6b) (i32.const 1) (call $ref (call $f64box (f64.const 1.5))) (i32.const 64) (i32.const 0)))
      (call $raw (call $hm_create) (i64.const 0x6b) (i32.const 1) (call $ref (call $f64box (f64.const 1.5))) (i32.const 64) (i32.const 0)))
    ;; restore: a 40-entry map {"k00".."k39" -> a box of i}: bitmap nodes holding child slots AND values; every
    ;; value read back as its own box (the mask is undone), and the bucket's first values as the very blocks stored
    (local.set $m (call $hm_create))
    (local.set $i (i32.const 0))
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (i32.const 40)))
      (local.set $m (call $hm_assoc_off (local.get $m) (call $key3 (local.get $i))
                                        (call $f64box (f64.convert_i32_u (local.get $i)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (local.set $i (i32.const 0))
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (i32.const 40)))
      (local.set $v (call $hm_get_off (local.get $m) (call $key3 (local.get $i))))
      (local.set $of (i32.add (local.get $of) (i32.const 1)))
      (if (i32.and (i64.eq (i64.load (local.get $v)) (global.get $F_LO))
                   (f64.eq (f64.load offset=16 (local.get $v)) (f64.convert_i32_u (local.get $i))))
        (then (local.set $ok (i32.add (local.get $ok) (i32.const 1)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (local.set $of (i32.add (local.get $of) (i32.const 2)))
    (if (i32.eq (call $rawget (local.get $a) (i64.const 0x316b) (i32.const 2) (local.get $h)) (local.get $x))
      (then (local.set $ok (i32.add (local.get $ok) (i32.const 1)))))
    (if (i32.eq (call $rawget (local.get $b) (i64.const 0x316b) (i32.const 2) (local.get $h)) (local.get $y))
      (then (local.set $ok (i32.add (local.get $ok) (i32.const 1)))))
    (call $word (i64.const 0x65726f74736572)) (call $sp)                                       ;; "restore"
    (call $dec (local.get $ok)) (call $sp) (call $dec (local.get $of))
    (call $line))
  (func (export "_start") (call $main))
  ;; the self-test leg's entry: the same lines with the plant (the header)
  (func (export "plant") (global.set $plant (i32.const 1)) (call $main))
)
