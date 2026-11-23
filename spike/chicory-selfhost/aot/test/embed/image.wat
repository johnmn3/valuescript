;; A small image for the native embedder's A/B against vs-embed (dynamic-link-abi.md §3/§4/§6): a fake THE SESSION
;; that answers each request read at its fd 0 with the next row template of its script (`@` = the request's id),
;; plus the members a record reaches. Function indices (imports first): 0 fd_read, 1 fd_write, then f2 … f8, each
;; exported as f<index> as U2.1's builder exports them. The symtab beside it (mk-symtab.py) names the leg rows r.inc
;; (f2) and r.boom (f3) and the function rows vr-row-alloc (f4) and vr-row-record (f5).
(module
  (import "wasi_snapshot_preview1" "fd_read" (func $fd_read (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (memory (export "memory") 2 64 shared)
  (table (export "tbl") 8 4096 funcref)          ;; the image's own rows: 8 / 4 = 2
  (tag $t0 (export "t0") (param i32))
  (global $g0 (export "g0") (export "g:p/gg") (mut i32) (i32.const 7))   ;; g:p/gg: a kernel record's g.p/gg
  ;; the script: request n's template at (16384 + 8n): offset, length
  (data (i32.const 16384) "\40\40\00\00\1c\00\00\00\60\40\00\00\1d\00\00\00\80\40\00\00\13\00\00\00\c0\40\00\00\0f\00\00\00\a0\40\00\00\14\00\00\00")
  (data (i32.const 16448) "V @ 0 0 0 0 x\0aD @ 0 0 0 0 2\0a")
  (data (i32.const 16480) "V @ 0 0 2 0 x\0aD @ 0 0 0 0 13\0a")
  (data (i32.const 16512) "S @ 0 0 0 0 0 stat\0a")
  (data (i32.const 16544) "D @ 0 0 0 0 13 quit\0a")
  (data (i32.const 16576) "D @ 0 0 0 0 13\0a")   ;; a kecall's eval (the kernel arm's emit! is the test's file)
  (global $nscript i32 (i32.const 5))
  (global $req (mut i32) (i32.const 0))

  (func $inc (export "f2") (param i32) (result i32) (i32.add (local.get 0) (i32.const 1)))
  (func $boom (export "f3") (param i32) (result i32) (throw $t0 (local.get 0)))
  ;; vr-row-alloc(base): the shared row word, slab cell 664 (0 = unset: the first row is base)
  (func $rowalloc (export "f4") (param $base i32) (result i32) (local $old i32) (local $r i32)
    (loop $again
      (local.set $old (i32.atomic.load (i32.const 664)))
      (local.set $r (select (local.get $base) (local.get $old) (i32.eqz (local.get $old))))
      (br_if $again (i32.ne (i32.atomic.rmw.cmpxchg (i32.const 664) (local.get $old) (i32.add (local.get $r) (i32.const 1)))
                            (local.get $old))))
    (local.get $r))
  ;; vr-row-record(k, R): k -> R at 1024 + 4k; answers R
  (func $rowrecord (export "f5") (param $k i32) (param $r i32) (result i32)
    (i32.store (i32.add (i32.const 1024) (i32.shl (local.get $k) (i32.const 2))) (local.get $r))
    (local.get $r))
  ;; the session: read a request (one feed is one read), write the next template with its id
  (func $start (export "f6") (local $n i32) (local $p i32) (local $ids i32) (local $idl i32) (local $t i32)
        (local $tl i32) (local $o i32) (local $i i32) (local $c i32)
    (loop $serve
      (i32.store (i32.const 2048) (i32.const 4096))
      (i32.store (i32.const 2052) (i32.const 4096))
      (drop (call $fd_read (i32.const 0) (i32.const 2048) (i32.const 1) (i32.const 2064)))
      (local.set $n (i32.load (i32.const 2064)))
      (if (i32.eqz (local.get $n)) (then (return)))
      ;; the id: the second word of the header
      (local.set $p (i32.const 4096))
      (block $sp (loop $l1
        (br_if $sp (i32.eq (i32.load8_u (local.get $p)) (i32.const 32)))
        (local.set $p (i32.add (local.get $p) (i32.const 1))) (br $l1)))
      (local.set $ids (i32.add (local.get $p) (i32.const 1)))
      (local.set $p (local.get $ids))
      (block $sp2 (loop $l2
        (br_if $sp2 (i32.eq (i32.load8_u (local.get $p)) (i32.const 32)))
        (local.set $p (i32.add (local.get $p) (i32.const 1))) (br $l2)))
      (local.set $idl (i32.sub (local.get $p) (local.get $ids)))
      (if (i32.lt_u (global.get $req) (global.get $nscript)) (then
        (local.set $t (i32.load (i32.add (i32.const 16384) (i32.shl (global.get $req) (i32.const 3)))))
        (local.set $tl (i32.load (i32.add (i32.const 16388) (i32.shl (global.get $req) (i32.const 3)))))
        (local.set $o (i32.const 8192))
        (local.set $i (i32.const 0))
        (block $done (loop $copy
          (br_if $done (i32.ge_u (local.get $i) (local.get $tl)))
          (local.set $c (i32.load8_u (i32.add (local.get $t) (local.get $i))))
          (if (i32.eq (local.get $c) (i32.const 64))
            (then (memory.copy (local.get $o) (local.get $ids) (local.get $idl))
                  (local.set $o (i32.add (local.get $o) (local.get $idl))))
            (else (i32.store8 (local.get $o) (local.get $c))
                  (local.set $o (i32.add (local.get $o) (i32.const 1)))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $copy)))
        (i32.store (i32.const 2048) (i32.const 8192))
        (i32.store (i32.const 2052) (i32.sub (local.get $o) (i32.const 8192)))
        (drop (call $fd_write (i32.const 1) (i32.const 2048) (i32.const 1) (i32.const 2064)))))
      (global.set $req (i32.add (global.get $req) (i32.const 1)))
      ;; quit: the session ends
      (if (i32.eq (i32.load8_u (i32.const 4096)) (i32.const 113)) (then (return)))
      (br $serve)))
  (func $dbl (export "f7") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 2)))
  (func $dir (export "f8") (export "r.dir") (param i32) (result i32) (i32.add (local.get 0) (i32.const 100)))
  (export "_start" (func $start)))
