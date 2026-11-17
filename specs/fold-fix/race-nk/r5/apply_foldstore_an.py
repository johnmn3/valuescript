#!/usr/bin/env python3
"""R5 THE FOLD STORE (race-nk, 2026-11-16): the ROW helpers ask the host's fold store for the merged window first and
put it after a fold. Forms: rd-tpl-20, rd-tpl-21, rd-tpl-22, rd-names-free? (posted in LOG.md 8:30 PM ET).
Usage: apply_foldstore_an.py <analyzer.vs>   (idempotent: refuses a file it already changed)"""
import sys
p = sys.argv[1]
s = open(p).read()
if '__row-cget' in s:
    sys.exit('apply_foldstore_an: already applied')
helpers = (
    # a fold-store request: the input's path and its stamp's size and mtime ride with it; the HOST keys the entry by the
    # file's real stat (WASI's filestat reports no ctime and a virtual dev/ino: MEASURED 2026-11-16 8:33 PM ET)
    "(defn __row-dbop [op addr len fr] (let [st (vs.core/rt-struct-get fr 1)] (loop [] (let [c (mmap/cas-i32! 2147418112 0 3)] "
    "(if (= c 0) nil (do (mmap/wait-i32 2147418112 c 0.2) (recur))))) (mmap/store-i32! 2147418116 op) "
    "(mmap/store-i32! 2147418120 addr) (mmap/i64! 2147418128 len) (mmap/i64! 2147418136 (nth st 2)) "
    "(mmap/f64! 2147418168 (nth st 3)) (mmap/store-i32! 2147418160 (mmap/bytes! 2147418176 (vs.core/rt-struct-get fr 0))) "
    "(mmap/store-i32! 2147418112 1) (loop [] (if (= 2 (mmap/load-i32 2147418112)) nil (do (mmap/wait-i32 2147418112 1 0.2) (recur)))) "
    "(let [e (mmap/load-i32 2147418144) z (mmap/i64 2147418152)] (mmap/store-i32! 2147418112 0) (if (= e 0) z (- 0 e))))) "
    "(defn __row-cget [fr m0] (if (if __row-db (< (count (vs.core/rt-struct-get fr 0)) 1000) false) "
    "(let [room (bit-shift-left 1 23) a0 (mmap/reserve! (+ room 65536)) "
    "w (bit-and (+ a0 65535) -65536) z (__row-dbop 12 w room fr)] (if (< z 128) nil "
    "(if (if (<= (mmap/i64 (+ w 16)) (mmap/i64 (+ w 24))) (= z (+ (mmap/i64 (+ w 48)) (mmap/i64 (+ w 8)))) false) "
    "(__row-map w m0) nil))) nil)) "
    "(defn __row-mapc [fr w m0] (if (if __row-db (< (count (vs.core/rt-struct-get fr 0)) 1000) false) "
    "(__row-dbop 11 w (+ (mmap/i64 (+ w 48)) (mmap/i64 (+ w 8))) fr) nil) (__row-map w m0)) ")
def edit(old, new, n=1):
    global s
    c = s.count(old)
    if c != n:
        sys.exit(f'apply_foldstore_an: expected {n} of {old[:70]!r}, found {c}')
    s = s.replace(old, new)
# rd-tpl-20: the helpers between __row-map's end and __row-try (the helpers are one sequential let: users after)
edit('(persistent! m))))))) (defn __row-try [fr m0 kb]', '(persistent! m))))))) ' + helpers + '(defn __row-try [fr m0 kb]')
# rd-tpl-21: the merged window put, then mapped; __row-run asks the store first
edit('out (if (< mc 0) mc (__row-map dst m0))', 'out (if (< mc 0) mc (__row-mapc fr dst m0))')
edit('(defn __row-run [fr m0] (if (= (vs.core/rt-struct-get fr 2) 0) (let [r (__row-try fr m0 12)] (if (number? ")',
     '(defn __row-run [fr m0] (if (= (vs.core/rt-struct-get fr 2) 0) (let [c (__row-cget fr m0)] (if (map? c) c (let [r (__row-try fr m0 12)] (if (number? ")')
# rd-tpl-22: the two new closers (the cget let and its if)
edit('(def rd-tpl-22 "r) (if (= r -2) (let [r2 (__row-try fr m0 16)] (if (number? r2) nil r2)) nil) r)) nil))")',
     '(def rd-tpl-22 "r) (if (= r -2) (let [r2 (__row-try fr m0 16)] (if (number? r2) nil r2)) nil) r)))) nil))")')
# rd-names-free?: the four new names
edit('''        (rd-ok4? ns "__row-try" "__row-run" "n__f6" "s__f6")
        false)''', '''        (if (rd-ok4? ns "__row-try" "__row-run" "n__f6" "s__f6")
          (rd-ok4? ns "__row-dbop" "__row-cget" "__row-mapc" "__row-pool")
          false)
        false)''')
open(p, 'w').write(s)
print('apply_foldstore_an: applied (rd-tpl-20, rd-tpl-21, rd-tpl-22, rd-names-free?)')
