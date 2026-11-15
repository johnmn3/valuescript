;; vs/test/kernel-set-image/setimage.wat — a SET images apart from the MAP with the same entries (sim-fixes-3 F13c),
;; read through kernel.wasm itself: instantiated over a kernel.wasm preloaded as `kernel` and the shared memory it
;; imports (mem.wat, preloaded as `env`); `run` builds both, runs this and judges its lines.
;;
;; A program set is a kernel MAP root carrying KNC_FLAG_SET — bit 0 of the root flag byte @+325, outside the root's
;; sealed payload (hamt.vs ROOT_FLAGS_OFF) — with each member stored as an entry (program-runtime.wat $setof): #{1.5}
;; is the map {tkn(1.5) 1.5} plus the flag, built here exactly so. slot_store's image of a root — the 32
;; bytes every parent folds (a vector slot, a map value) and tkr keys by — must tell the set from the map, and so must
;; every collection built over the two; tkr's registry must decode each key to its own kind. Equal sets built apart
;; still image alike; only bit 0 counts (the SORTED bit, its key class and eve's SLABOBJECT 0x80 make no other kind);
;; the root's own SHA (@+32, ExtCID v3) stays the map's — the seal is unchanged; and a block too small to hold +325 is never read
;; there. One line per check, its first word the check's name (`run` holds what each must read):
;;   <name> EQUAL|DIFFER <hex8> <hex8>    two 32-byte images (or digests) compared, the first 8 bytes of each printed
;;   <name> HIT|MISS                      a map keyed by tkr of one collection, read with tkr of the other
;;   fkr OK|BAD <kind> <kind>             a set's key decodes to a set and a map's to a map (set · map · none)
;;   guard EQUAL|DIFFER|UNSET …           a 288-B block shaped as a sealed map root keeps its plain image
;; The self-test leg (`run --self-test`) runs the export `plant` on the SAME kernel: the same lines, every set built
;; WITHOUT KNC_FLAG_SET (the plant: $setflag a no-op) — a set image that does not carry the flag, F13c's defect — so
;; every content check must read the defect (EQUAL / HIT / BAD) and every control must not: the checks bite (A0's
;; ruling 2026-10-23, replacing the pre-F13c kernel leg).
(module
  (import "env" "memory" (memory 1 32768 shared))
  (export "memory" (memory 0))                                  ;; WASI's fd_write reads the caller's `memory`
  (import "kernel" "alloc_block" (func $alloc (param i32) (result i32)))
  (import "kernel" "string_intern" (func $str_intern (param i32 i32) (result i32)))
  (import "kernel" "vec_create" (func $vec_create (result i32)))
  (import "kernel" "vec_conj_off" (func $vec_conj (param i32 i32) (result i32)))
  (import "kernel" "hm_create" (func $hm_create (result i32)))
  (import "kernel" "hm_assoc_off" (func $hm_assoc_off (param i32 i32 i32) (result i32)))
  (import "kernel" "hm_get_off" (func $hm_get_off (param i32 i32) (result i32)))
  (import "kernel" "hm_set_flag" (func $hm_set_flag (param i32 i32) (result i32)))
  (import "kernel" "hm_get_flag" (func $hm_get_flag (param i32 i32) (result i32)))
  (import "kernel" "tkn" (func $tkn (param f64) (result i32)))
  (import "kernel" "tkr" (func $tkr (param i32) (result i32)))
  (import "kernel" "fkr" (func $fkr (param i32) (result i32)))
  (import "kernel" "slot_store" (func $image (param i32 i32)))   ;; eve.vs: writes the whole 64-B slot
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))

  (global $buf (mut i32) (i32.const 0))   ;; the line being written (a class-7 block, 576 B)
  (global $n (mut i32) (i32.const 0))     ;; its length
  (global $io (mut i32) (i32.const 0))    ;; iovec @0, nwritten @8, the hex digits @16 (a class-5 block, 128 B)
  (global $K (mut i32) (i32.const 0))     ;; the key "k", an interned STRING_LEAF
  (global $F_LO i64 (i64.const -651061555542690058))     ;; FLOAT64 value-block CID (eve.vs EVE_FLOAT64_CID_LO/HI)
  (global $F_HI i64 (i64.const -795741901218843404))
  (global $MAP_LO i64 (i64.const -7378697629483820647))  ;; MAP_ROOT_CID 0x9999… / 0xCCCC… (hamt.vs)
  (global $MAP_HI i64 (i64.const -3689348814741910324))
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
  ;; `<name> EQUAL|DIFFER <hex8 a> <hex8 b>` for the 32 bytes at a and at b
  (func $cmp (param $name i64) (param $a i32) (param $b i32)
    (call $word (local.get $name)) (call $sp)
    (call $word (select (i64.const 0x4c41555145) (i64.const 0x524546464944)                    ;; "EQUAL" / "DIFFER"
                        (call $same32 (local.get $a) (local.get $b))))
    (call $sp) (call $hex (local.get $a) (i32.const 8))
    (call $sp) (call $hex (local.get $b) (i32.const 8))
    (call $line))

  ;; the image a parent folds for x: slot_store into a fresh class-4 slot (64 B) — its bytes 32..63
  (func $img (param $x i32) (result i32)
    (local $s i32)
    (local.set $s (call $alloc (i32.const 4)))
    (call $image (local.get $s) (local.get $x))
    (i32.add (local.get $s) (i32.const 32)))
  (func $f64box (param $v f64) (result i32)                      ;; a FLOAT64 value block [cid:16][f64]
    (local $b i32)
    (local.set $b (call $alloc (i32.const 3)))
    (i64.store (local.get $b) (global.get $F_LO))
    (i64.store offset=8 (local.get $b) (global.get $F_HI))
    (f64.store offset=16 (local.get $b) (local.get $v))
    (local.get $b))
  ;; {v v}: a program's map of the number v to itself — the key minted by tkn, as $k7tokey mints a number's
  (func $mv (param $v f64) (result i32)
    (call $hm_assoc_off (call $hm_create) (call $tkn (local.get $v)) (call $f64box (local.get $v))))
  ;; #{v}: the same entry in a root carrying KNC_FLAG_SET, as $setof builds it (a fresh box: built apart)
  (func $sv (param $v f64) (result i32)
    (call $setflag (call $mv (local.get $v))))
  ;; a root made a set: KNC_FLAG_SET (bit 0 of the root flag byte) — or, under the plant, left a map
  (func $setflag (param $r i32) (result i32)
    (if (result i32) (global.get $plant)
      (then (local.get $r))
      (else (call $hm_set_flag (local.get $r) (i32.const 1)))))
  (func $m1 (param $x i32) (result i32)                          ;; {"k" x}
    (call $hm_assoc_off (call $hm_create) (global.get $K) (local.get $x)))
  (func $s1 (param $x i32) (result i32)                          ;; #{x} of a collection x: keyed by tkr(x), as $k7tokey keys it
    (call $setflag (call $hm_assoc_off (call $hm_create) (call $tkr (local.get $x)) (local.get $x))))
  (func $vec1 (param $x i32) (result i32) (call $vec_conj (call $vec_create) (local.get $x)))
  ;; the 32-byte digest in tkr's key leaf [4][sha32]: the leaf's payload starts @+24 (string.vs STRING_BYTES_OFF)
  (func $tsha (param $x i32) (result i32) (i32.add (call $tkr (local.get $x)) (i32.const 25)))
  ;; `<name> HIT|MISS`: a map keyed by tkr(a) → a box of 9, read with tkr(b)
  (func $tget (param $name i64) (param $a i32) (param $b i32)
    (local $m i32) (local $v i32)
    (local.set $m (call $hm_assoc_off (call $hm_create) (call $tkr (local.get $a)) (call $f64box (f64.const 9))))
    (local.set $v (call $hm_get_off (local.get $m) (call $tkr (local.get $b))))
    (call $word (local.get $name)) (call $sp)
    (call $word (select (i64.const 0x544948) (i64.const 0x5353494d)                            ;; the 9.0 box, or NIL
                        (i64.eq (i64.load (local.get $v)) (global.get $F_LO))))
    (call $line))
  ;; the kind of a block fkr decoded: "none" (no block), "set" (KNC_FLAG_SET), else "map"
  (func $kind (param $x i32) (result i64)
    (if (i32.eqz (local.get $x)) (then (return (i64.const 0x656e6f6e))))
    (select (i64.const 0x746573) (i64.const 0x70616d) (call $hm_get_flag (local.get $x) (i32.const 1))))

  (func $main
    (local $i i32) (local $a i32) (local $b i32) (local $p i32) (local $q i32) (local $x i32) (local $y i32)
    (global.set $buf (call $alloc (i32.const 7)))
    (global.set $io (call $alloc (i32.const 5)))
    (block $d (loop $l                                                                         ;; "0123456789abcdef"
      (br_if $d (i32.ge_u (local.get $i) (i32.const 16)))
      (i32.store8 (i32.add (global.get $io) (i32.add (i32.const 16) (local.get $i)))
        (select (i32.add (i32.const 48) (local.get $i)) (i32.add (i32.const 87) (local.get $i))
                (i32.lt_u (local.get $i) (i32.const 10))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (i32.store8 (global.get $buf) (i32.const 0x6b))
    (global.set $K (call $str_intern (global.get $buf) (i32.const 1)))                        ;; "k"

    ;; ── the set against the map with the same entries ──
    (call $cmp (i64.const 0x6567616d69) (call $img (call $sv (f64.const 1.5))) (call $img (call $mv (f64.const 1.5))))   ;; "image"
    (call $cmp (i64.const 0x7974706d65)                                                        ;; "empty": #{} vs {}
      (call $img (call $setflag (call $hm_create))) (call $img (call $hm_create)))
    (call $cmp (i64.const 0x726b74) (call $tsha (call $sv (f64.const 1.5))) (call $tsha (call $mv (f64.const 1.5))))     ;; "tkr"
    (call $tget (i64.const 0x746567726b74) (call $sv (f64.const 1.5)) (call $mv (f64.const 1.5)))                       ;; "tkrget"
    (call $cmp (i64.const 0x636576)                                                            ;; "vec": [#{1.5}] vs [{1.5 1.5}]
      (call $img (call $vec1 (call $sv (f64.const 1.5)))) (call $img (call $vec1 (call $mv (f64.const 1.5)))))
    (call $cmp (i64.const 0x6c617670616d)                                                      ;; "mapval": {"k" #{1.5}} vs {"k" {1.5 1.5}}
      (call $img (call $m1 (call $sv (f64.const 1.5)))) (call $img (call $m1 (call $mv (f64.const 1.5)))))
    (call $cmp (i64.const 0x7265626d656d)                                                      ;; "member": #{#{1.5}} vs #{{1.5 1.5}}
      (call $img (call $s1 (call $sv (f64.const 1.5)))) (call $img (call $s1 (call $mv (f64.const 1.5)))))
    ;; fkr: tkr's registry keeps the FIRST block of a digest — the map's key is minted first, then the set's
    (local.set $a (call $mv (f64.const 3.5)))
    (local.set $b (call $sv (f64.const 3.5)))
    (local.set $p (call $tkr (local.get $a)))
    (local.set $q (call $tkr (local.get $b)))
    (local.set $x (call $fkr (local.get $q)))                                                  ;; the set's key decoded
    (local.set $y (call $fkr (local.get $p)))                                                  ;; the map's
    (call $word (i64.const 0x726b66)) (call $sp)                                               ;; "fkr OK|BAD <kind> <kind>"
    (call $word (select (i64.const 0x4b4f) (i64.const 0x444142)
                        (i32.and (i64.eq (call $kind (local.get $x)) (i64.const 0x746573))
                                 (i64.eq (call $kind (local.get $y)) (i64.const 0x70616d)))))
    (call $sp) (call $word (call $kind (local.get $x)))
    (call $sp) (call $word (call $kind (local.get $y)))
    (call $line)

    ;; ── controls — the same verdict on any kernel ──
    (call $cmp (i64.const 0x737465732d6c7463)                                                  ;; "ctl-sets": two #{1.5} built apart
      (call $img (call $sv (f64.const 1.5))) (call $img (call $sv (f64.const 1.5))))
    (call $cmp (i64.const 0x7370616d2d6c7463)                                                  ;; "ctl-maps": two {1.5 1.5}
      (call $img (call $mv (f64.const 1.5))) (call $img (call $mv (f64.const 1.5))))
    (call $tget (i64.const 0x7465672d6c7463) (call $sv (f64.const 1.5)) (call $sv (f64.const 1.5)))                     ;; "ctl-get"
    (call $cmp (i64.const 0x74726f732d6c7463)                                                  ;; "ctl-sort": + SORTED, key class 1
      (call $img (call $sv (f64.const 1.5))) (call $img (call $hm_set_flag (call $sv (f64.const 1.5)) (i32.const 6))))
    (call $cmp (i64.const 0x67616c662d6c7463)                                                  ;; "ctl-flag": a map + 0x80, SORTED, class 1
      (call $img (call $mv (f64.const 1.5))) (call $img (call $hm_set_flag (call $mv (f64.const 1.5)) (i32.const 0x86))))
    (call $cmp (i64.const 0x666669642d6c7463)                                                  ;; "ctl-diff": #{1.5} vs #{2.5}
      (call $img (call $sv (f64.const 1.5))) (call $img (call $sv (f64.const 2.5))))
    ;; own: the set root's own SHA is the map root's — the seal does not change (set-ness is in the image)
    (local.set $a (call $sv (f64.const 1.5)))
    (local.set $b (call $mv (f64.const 1.5)))
    (drop (call $img (local.get $a))) (drop (call $img (local.get $b)))
    (call $cmp (i64.const 0x6e776f) (i32.add (local.get $a) (i32.const 32)) (i32.add (local.get $b) (i32.const 32)))   ;; "own"
    ;; guard: two class-6 blocks (288 B), back to back in a fresh page; the first shaped as a sealed map root's header
    ;; (ExtCID v3: MAP_ROOT_CID, self @16, VERSION 3 @22, FLAGS 1 @24, T_MAP @256, a digest @32), and the byte a root
    ;; keeps @+325 — here the second block's +37 — reading KNC_FLAG_SET. A 288-B block has no +325: its image is its digest.
    (local.set $a (call $alloc (i32.const 6)))
    (local.set $b (call $alloc (i32.const 6)))
    (if (i32.ne (local.get $b) (i32.add (local.get $a) (i32.const 288)))
      (then (call $word (i64.const 0x6472617567)) (call $sp) (call $word (i64.const 0x5445534e55)) (call $line))   ;; "guard UNSET"
      (else
        (memory.fill (local.get $a) (i32.const 0) (i32.const 288))
        (i64.store (local.get $a) (global.get $MAP_LO))
        (i64.store offset=8 (local.get $a) (global.get $MAP_HI))
        (i32.store offset=16 (local.get $a) (local.get $a))
        (i32.store8 offset=22 (local.get $a) (i32.const 3))
        (i32.store offset=24 (local.get $a) (i32.const 1))
        (memory.fill (i32.add (local.get $a) (i32.const 32)) (i32.const 0x5a) (i32.const 32))
        (i32.store8 offset=256 (local.get $a) (i32.const 0xED))
        (i32.store8 offset=37 (local.get $b) (i32.const 0xff))
        (call $cmp (i64.const 0x6472617567) (call $img (local.get $a)) (i32.add (local.get $a) (i32.const 32))))))   ;; "guard"
  (func (export "_start") (call $main))
  ;; the self-test leg's entry: the same lines with the plant (the header)
  (func (export "plant") (global.set $plant (i32.const 1)) (call $main))
)
