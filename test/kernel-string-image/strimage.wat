;; vs/test/kernel-string-image/strimage.wat — the kernel's image of a STRING_LEAF child, read through kernel.wasm
;; itself (sim-fixes-3 F13, the kernel half): instantiated over a kernel.wasm preloaded as `kernel` and the shared
;; memory it imports (mem.wat, preloaded as `env`); `run` builds both, runs this and judges its lines.
;;
;; Two STRING_LEAFs with the same bytes at different slab offsets — A from string_intern (an interned literal), B from
;; string_create (a string a program builds) — inside equal collections. One line per check, its first word the
;; check's name (`run` holds what each must read):
;;   offsets <A> <B>                      the two leaves' offsets (they must differ, or nothing below is shown)
;;   <name> EQUAL|DIFFER <hex8> <hex8>    two 32-byte digests compared (the first 8 bytes of each printed)
;;   mapget HIT|MISS                      a map keyed by tkr of [A] read with tkr of [B]
;;   kat-<s> <hex64>                      a leaf's whole 32-byte image (FORMAT.md §2.6: SHA-256 of its flat value block,
;;                                        §2.4 J — [STRING_LEAF_CID:16][byte count:4][0:4][bytes])
;;   guard REF|OTHER                      a block stamped STRING_LEAF whose length runs past memory: the reference image
;; The self-test leg (`run --self-test`) runs the export `plant` on the SAME kernel: the same lines, with the first image
;; or digest of every content check read through a copy whose byte 0 is flipped (and mapget keyed by a fresh [ab]
;; whose own SHA @+32 is flipped in memory; the kat images printed through the same flip) — so every content check must
;; read the defect (DIFFER / MISS / another tail) and every control must not: the checks bite (A0's ruling 2026-10-23,
;; replacing the pre-F13 kernel leg). Nothing a later line reads is changed in place.
(module
  (import "env" "memory" (memory 1 32768 shared))
  (export "memory" (memory 0))                                  ;; WASI's fd_write reads the caller's `memory`
  (import "kernel" "alloc_block" (func $alloc (param i32) (result i32)))
  (import "kernel" "string_create" (func $str_create (param i32 i32) (result i32)))
  (import "kernel" "string_intern" (func $str_intern (param i32 i32) (result i32)))
  (import "kernel" "vec_create" (func $vec_create (result i32)))
  (import "kernel" "vec_conj_off" (func $vec_conj (param i32 i32) (result i32)))
  (import "kernel" "hm_create" (func $hm_create (result i32)))
  (import "kernel" "hm_assoc_off" (func $hm_assoc (param i32 i32 i32) (result i32)))
  (import "kernel" "hm_get_off" (func $hm_get (param i32 i32) (result i32)))
  (import "kernel" "tkr" (func $tkr (param i32) (result i32)))
  (import "kernel" "slot_store" (func $image (param i32 i32)))   ;; eve.vs: writes the whole 64-B slot, the image @32
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))

  (global $buf (mut i32) (i32.const 0))   ;; the line being written (a class-7 block, 576 B)
  (global $n (mut i32) (i32.const 0))     ;; its length
  (global $io (mut i32) (i32.const 0))    ;; iovec @0, nwritten @8, the hex digits @16 (a class-5 block, 128 B)

  ;; STRING_LEAF_CID (string.vs:29-30), the two halves
  (global $SL_LO i64 (i64.const -7523094288207667918))
  (global $SL_HI i64 (i64.const -6148914691236517206))
  (global $plant (mut i32) (i32.const 0))                       ;; 1 under the self-test leg's entry, `plant`
  (global $pbuf (mut i32) (i32.const 0))                        ;; the plant's copy (a class-3 block, 32 B)

  (func $ch (param $c i32)
    (i32.store8 (i32.add (global.get $buf) (global.get $n)) (local.get $c))
    (global.set $n (i32.add (global.get $n) (i32.const 1))))
  ;; a word of up to 8 ASCII bytes, packed little-endian in an i64
  (func $word (param $w i64)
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
  ;; `<name> EQUAL|DIFFER <hex8 a> <hex8 b>` for the 32-byte digests at a and b
  (func $cmp (param $name i64) (param $a i32) (param $b i32)
    (call $word (local.get $name)) (call $sp)
    (call $word (select (i64.const 0x4c41555145) (i64.const 0x524546464944)                    ;; "EQUAL" / "DIFFER"
                        (call $same32 (local.get $a) (local.get $b))))
    (call $sp) (call $hex (local.get $a) (i32.const 8)) (call $sp) (call $hex (local.get $b) (i32.const 8))
    (call $line))
  ;; a leaf of n bytes copied from src: interned (first) or fresh
  (func $leaf (param $src i32) (param $n i32) (param $interned i32) (result i32)
    (if (result i32) (local.get $interned)
      (then (call $str_intern (local.get $src) (local.get $n)))
      (else (call $str_create (local.get $src) (local.get $n)))))
  (func $vec1 (param $x i32) (result i32) (call $vec_conj (call $vec_create) (local.get $x)))
  ;; `len<n>`: [interned s] vs [fresh s], s = n bytes ('a' + (7i + n) mod 26) — xxh3_128's length paths
  (func $lencase (param $name i64) (param $n i32)
    (local $src i32) (local $i i32)
    (local.set $src (call $alloc (i32.const 9)))                                               ;; 1,024 B
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (local.get $n)))
      (i32.store8 (i32.add (local.get $src) (local.get $i))
        (i32.add (i32.const 97) (i32.rem_u (i32.add (i32.mul (local.get $i) (i32.const 7)) (local.get $n)) (i32.const 26))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (call $cmp (local.get $name)
      (call $pl (i32.add (call $vec1 (call $leaf (local.get $src) (local.get $n) (i32.const 1))) (i32.const 32)))
      (i32.add (call $vec1 (call $leaf (local.get $src) (local.get $n) (i32.const 0))) (i32.const 32))))
  ;; `kat-<s> <hex64>`: the image (slot @32, 32 bytes) of a fresh leaf of the n bytes at src
  (func $kat (param $name i64) (param $src i32) (param $n i32) (param $slot i32)
    (call $image (local.get $slot) (call $str_create (local.get $src) (local.get $n)))
    (call $word (local.get $name)) (call $sp) (call $hex (call $pl (i32.add (local.get $slot) (i32.const 32))) (i32.const 32))
    (call $line))

  ;; the plant: under `plant`, the 32 bytes at x copied with byte 0 flipped, the copy answered; else x
  (func $pl (param $x i32) (result i32)
    (if (result i32) (global.get $plant)
      (then (memory.copy (global.get $pbuf) (local.get $x) (i32.const 32))
            (i32.store8 (global.get $pbuf) (i32.xor (i32.load8_u (global.get $pbuf)) (i32.const 1)))
            (global.get $pbuf))
      (else (local.get $x))))
  (func $main
    (local $i i32) (local $src i32) (local $A i32) (local $A2 i32) (local $B i32) (local $C i32)
    (local $s1 i32) (local $s2 i32) (local $VA i32) (local $VB i32) (local $g i32) (local $x i32)
    (global.set $buf (call $alloc (i32.const 7)))
    (global.set $io (call $alloc (i32.const 5)))
    (global.set $pbuf (call $alloc (i32.const 3)))
    (block $d (loop $l                                                                         ;; "0123456789abcdef"
      (br_if $d (i32.ge_u (local.get $i) (i32.const 16)))
      (i32.store8 (i32.add (global.get $io) (i32.add (i32.const 16) (local.get $i)))
        (select (i32.add (i32.const 48) (local.get $i)) (i32.add (i32.const 87) (local.get $i))
                (i32.lt_u (local.get $i) (i32.const 10))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (local.set $src (call $alloc (i32.const 3)))
    (i32.store (local.get $src) (i32.const 0x63616261))                                        ;; "abac"
    (local.set $A (call $leaf (local.get $src) (i32.const 2) (i32.const 1)))                   ;; "ab", interned
    (local.set $A2 (call $leaf (local.get $src) (i32.const 2) (i32.const 1)))                  ;; the same leaf again
    (local.set $B (call $leaf (local.get $src) (i32.const 2) (i32.const 0)))                   ;; "ab", fresh
    (local.set $C (call $leaf (i32.add (local.get $src) (i32.const 2)) (i32.const 2) (i32.const 0)))   ;; "ac"
    (call $word (i64.const 0x7374657366666f)) (call $sp) (call $dec (local.get $A)) (call $sp) ;; "offsets A B"
    (call $dec (local.get $B)) (call $line)
    ;; the images themselves, into two scratch slots (ExtCID v3: the image is slot+32..63)
    (local.set $s1 (call $alloc (i32.const 5))) (local.set $s2 (call $alloc (i32.const 5)))
    (call $image (local.get $s1) (local.get $A)) (call $image (local.get $s2) (local.get $B))
    (call $cmp (i64.const 0x6567616d69) (call $pl (i32.add (local.get $s1) (i32.const 32))) (i32.add (local.get $s2) (i32.const 32)))   ;; "image"
    ;; [ab] by either leaf, [[ab]] (tier 1 over it), tkr's key of each, a map keyed by one read with the other
    (local.set $VA (call $vec1 (local.get $A)))
    (local.set $VB (call $vec1 (local.get $B)))
    (call $cmp (i64.const 0x636576) (call $pl (i32.add (local.get $VA) (i32.const 32))) (i32.add (local.get $VB) (i32.const 32)))   ;; "vec"
    (call $cmp (i64.const 0x64657473656e)                                                      ;; "nested"
      (call $pl (i32.add (call $vec1 (local.get $VA)) (i32.const 32))) (i32.add (call $vec1 (local.get $VB)) (i32.const 32)))
    (call $cmp (i64.const 0x726b74)                                                            ;; "tkr": [4][sha32] leaves
      (call $pl (i32.add (call $tkr (local.get $VA)) (i32.const 25))) (i32.add (call $tkr (local.get $VB)) (i32.const 25)))
    ;; under the plant the map is keyed by a fresh [ab] whose own SHA (@+32) has byte 0 flipped — VA itself is untouched
    (local.set $x (local.get $VA))
    (if (global.get $plant)
      (then (local.set $x (call $vec1 (local.get $A)))
            (i32.store8 offset=32 (local.get $x) (i32.xor (i32.load8_u offset=32 (local.get $x)) (i32.const 1)))))
    (local.set $g (call $hm_get (call $hm_assoc (call $hm_create) (call $tkr (local.get $x)) (local.get $C))
                                (call $tkr (local.get $VB))))
    (call $word (i64.const 0x74656770616d)) (call $sp)                                          ;; "mapget HIT|MISS"
    (call $word (select (i64.const 0x544948) (i64.const 0x5353494d)                            ;; the stored "ac" leaf, or NIL
                        (i64.eq (i64.load (local.get $g)) (global.get $SL_LO))))
    (call $line)
    ;; a map whose VALUE is the string (hm_assoc_off's value ExtCID): {"ac" A} vs {"ac" B}
    (call $cmp (i64.const 0x6c617670616d)                                                        ;; "mapval"
      (i32.add (call $hm_assoc (call $hm_create) (local.get $C) (local.get $A)) (i32.const 32))
      (i32.add (call $hm_assoc (call $hm_create) (local.get $C) (local.get $B)) (i32.const 32)))
    (call $lencase (i64.const 0x306e656c) (i32.const 0))                                       ;; "len0"
    (call $lencase (i64.const 0x316e656c) (i32.const 1))                                       ;; "len1"
    (call $lencase (i64.const 0x30326e656c) (i32.const 20))                                    ;; "len20"
    (call $lencase (i64.const 0x3030326e656c) (i32.const 200))                                 ;; "len200"
    (call $lencase (i64.const 0x3030336e656c) (i32.const 300))                                 ;; "len300"
    ;; controls — the same verdict on any kernel: content-sensitive, and one leaf is one image
    (call $cmp (i64.const 0x63612d6c7463) (i32.add (local.get $VA) (i32.const 32))             ;; "ctl-ac": [ab] vs [ac]
      (i32.add (call $vec1 (local.get $C)) (i32.const 32)))
    (call $cmp (i64.const 0x656e6f2d6c7463) (i32.add (local.get $VA) (i32.const 32))           ;; "ctl-one": [A] vs [A again]
      (i32.add (call $vec1 (local.get $A2)) (i32.const 32)))
    ;; known answers through the image: "abc" and ""
    (i32.store (local.get $src) (i32.const 0x636261))                                          ;; "abc"
    (call $kat (i64.const 0x6362612d74616b) (local.get $src) (i32.const 3) (local.get $s1))   ;; "kat-abc"
    (call $kat (i64.const 0x302d74616b) (local.get $src) (i32.const 0) (local.get $s2))       ;; "kat-0"
    ;; the guard: a block stamped STRING_LEAF with length 0x7fffffff — no trap; [cid:16][block_off:4][zeros:12]
    (local.set $g (call $alloc (i32.const 3)))
    (i64.store (local.get $g) (global.get $SL_LO))
    (i64.store offset=8 (local.get $g) (global.get $SL_HI))
    (i32.store offset=16 (local.get $g) (i32.const 0x7fffffff))
    (call $image (local.get $s1) (local.get $g))
    (call $word (i64.const 0x6472617567)) (call $sp)                                           ;; "guard REF|OTHER"
    (call $word (select (i64.const 0x464552) (i64.const 0x524548544f)
      (i32.and (i32.and (i64.eq (i64.load offset=32 (local.get $s1)) (global.get $SL_LO))
                        (i64.eq (i64.load offset=40 (local.get $s1)) (global.get $SL_HI)))
               (i32.and (i32.eq (i32.load offset=48 (local.get $s1)) (local.get $g))
                        (i32.and (i32.eqz (i32.load offset=52 (local.get $s1)))
                                 (i64.eqz (i64.load offset=56 (local.get $s1))))))))
    (call $line))
  (func (export "_start") (call $main))
  ;; the self-test leg's entry: the same lines with the plant (the header)
  (func (export "plant") (global.set $plant (i32.const 1)) (call $main))
)
