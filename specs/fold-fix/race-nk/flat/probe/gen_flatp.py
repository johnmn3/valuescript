#!/usr/bin/env python3
"""gen_flatp.py — the VSF probe (race-nk, 2026-11-17): vanilla's program with the ROW site written out by hand as the
analyzer emits it (the helpers bound as locals of the site's def, analyzer.vs rd-site-form-row), except that the fold's
merged window becomes ONE EVS1 chunk in ONE string leaf (eve FORMAT-V1 §2/§4/§5: KMAP over a utf-8 key COL and a VEC of
i64 COL tuples, keys in eve's key-byte order) instead of a HAMT, and the format / phases forms read that chunk by cursor
(a row index; raw loads) — what the stage-2 rewrite would emit. A measuring aid; nothing here ships.
   python3 gen_flatp.py <analyzer.vs> > flatp.vs"""
import re, sys

src = open(sys.argv[1]).read()
parts = {}
for m in re.finditer(r'^\(def rd-tpl-(\d+) "((?:[^"\\]|\\.)*)"\)$', src, re.M):
    s = m.group(2)
    out, i = [], 0
    while i < len(s):
        if s[i] == '\\':
            out.append(s[i + 1]); i += 2
        else:
            out.append(s[i]); i += 1
    parts[int(m.group(1))] = ''.join(out)
text = ''.join(parts[i] for i in range(len(parts)))

def forms(t):
    """top-level forms of t (strings, char literals and comments respected)"""
    res, depth, start, i = [], 0, None, 0
    while i < len(t):
        c = t[i]
        if c == '"':
            i += 1
            while t[i] != '"':
                i += 2 if t[i] == '\\' else 1
        elif c == '\\':
            i += 1
        elif c == ';':
            while i < len(t) and t[i] != '\n': i += 1
        elif c in '([{':
            if depth == 0: start = i
            depth += 1
        elif c in ')]}':
            depth -= 1
            if depth == 0: res.append(t[start:i + 1])
        i += 1
    return res

fs = forms(text)
names = [re.match(r'\((?:defn|def) (\S+)', f).group(1) for f in fs]
assert names[0] == '__row-pool', names

def edit(f, old, new):
    assert f.count(old) == 1, (old, f[:80])
    return f.replace(old, new)

out = []
for nm, f in zip(names, fs):
    if nm == '__row-cget': f = edit(f, '(__row-map w m0)', '(__row-flat w)')
    if nm == '__row-mapc': f = edit(f, '(__row-map w m0))', '(__row-flat w))')
    if nm == '__row-run': f = edit(f, '(if (map? c) c', '(if (some? c) c')
    out.append((nm, f))

FLAT = r'''
(defn __flat-lenlt [la0 lb0]
  (let [la (long la0) lb (long lb0)]
    (loop [k 0] (let [x (bit-and (bit-shift-right la (bit-shift-left k 3)) 255) y (bit-and (bit-shift-right lb (bit-shift-left k 3)) 255)] (if (= x y) (recur (unchecked-inc k)) (< x y))))))
(defn __flat-sort [tb0 names0 ents0 n0]
  (let [tb (long tb0) names (long names0) ents (long ents0) n (long n0)
        a (long (mmap/reserve! (unchecked-add (bit-shift-left n 3) 64)))
        b (unchecked-add a (bit-shift-left n 2))]
    (loop [j 0] (if (< j n) (do (mmap/i32! (unchecked-add a (bit-shift-left j 2)) (mmap/i32 (unchecked-add ents (bit-shift-left j 2)))) (recur (unchecked-inc j))) nil))
    (loop [width 1 src a dst b]
      (if (< width n)
        (do (loop [lo 0]
              (if (< lo n)
                (let [mid (min (unchecked-add lo width) n) hi (min (unchecked-add lo (bit-shift-left width 1)) n)]
                  (loop [i lo j mid k lo]
                    (if (< k hi)
                      (if (if (< i mid)
                            (if (< j hi)
                              (let [x (long (mmap/i32 (unchecked-add src (bit-shift-left i 2))))
                                    y (long (mmap/i32 (unchecked-add src (bit-shift-left j 2))))
                                    sx (unchecked-add tb (bit-shift-left x 5)) sy (unchecked-add tb (bit-shift-left y 5))
                                    lx (long (mmap/i32 (unchecked-add sx 16))) ly (long (mmap/i32 (unchecked-add sy 16)))]
                                (if (= lx ly)
                                  (let [px (unchecked-add names (long (mmap/i32 (unchecked-add sx 20)))) py (unchecked-add names (long (mmap/i32 (unchecked-add sy 20))))]
                                    (loop [c 0] (if (< c lx) (let [u (long (mmap/u8 (unchecked-add px c))) v (long (mmap/u8 (unchecked-add py c)))] (if (= u v) (recur (unchecked-inc c)) (< u v))) true)))
                                  (if (< lx 256) (if (< ly 256) (< lx ly) true) (if (< ly 256) false (__flat-lenlt lx ly)))))
                              true)
                            false)
                        (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) (recur (unchecked-inc i) j (unchecked-inc k)))
                        (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left j 2)))) (recur i (unchecked-inc j) (unchecked-inc k))))
                      nil))
                  (recur (unchecked-add lo (bit-shift-left width 1))))
                nil))
            (recur (bit-shift-left width 1) dst src))
        src))))
(defn __row-flat [w0]
  (let [t0 (System/nanoTime)
        w (long w0)
        tb (unchecked-add w 128) ents (unchecked-add w (long (mmap/i64 (unchecked-add w 40)))) names (unchecked-add w (long (mmap/i64 (unchecked-add w 48))))
        n (long (mmap/i64 (unchecked-add w 16)))
        ix (long (__flat-sort tb names ents n))
        kbytes (loop [j 0 t 0] (if (< j n) (recur (unchecked-inc j) (unchecked-add t (long (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ents (bit-shift-left j 2)))) 5)) 16))))) t))
        nv (if (< n 128) 1 (if (< n 16384) 2 3))
        kdata (bit-and (unchecked-add 32 (unchecked-add nv 5)) -4)
        kby (unchecked-add kdata (bit-shift-left (unchecked-inc n) 2))
        vstart (bit-and (unchecked-add (unchecked-add kby kbytes) 7) -8)
        vecn (unchecked-add vstart (unchecked-multiply 40 n))
        wide (> (unchecked-add (unchecked-add vecn (unchecked-add 1 nv)) (unchecked-add (bit-shift-left n 1) (unchecked-add nv 5))) 65528)
        ow (if wide 4 2)
        root (unchecked-add (unchecked-add vecn (unchecked-add 1 nv)) (unchecked-multiply ow n))
        len (bit-and (unchecked-add (unchecked-add root (unchecked-add (unchecked-add 1 nv) (bit-shift-left ow 1))) 7) -8)
        leaf (vs.core/rt-strleaf len)
        b (unchecked-add (long (vs.core/rt-addr leaf)) 24)]
    (mmap/i32! b 827545157) (mmap/u8! (unchecked-add b 4) 1) (mmap/u8! (unchecked-add b 5) 0) (mmap/u16! (unchecked-add b 6) (if wide 1 0))
    (mmap/i32! (unchecked-add b 8) len) (mmap/i32! (unchecked-add b 12) root) (mmap/i32! (unchecked-add b 16) 0)
    (mmap/i32! (unchecked-add b 20) 0) (mmap/i32! (unchecked-add b 24) 0) (mmap/i32! (unchecked-add b 28) 0)
    (mmap/u8! (unchecked-add b 32) 35)
    (loop [p (unchecked-add b 33) v n] (if (< v 128) (do (mmap/u8! p v) (mmap/u8! (unchecked-inc p) 19) (loop [q (unchecked-add p 2)] (if (< q (unchecked-add b kdata)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil))) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))
    (loop [j 0 at 0]
      (if (< j n)
        (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left j 2)))) 5)) l (long (mmap/i32 (unchecked-add s 16))) src (unchecked-add names (long (mmap/i32 (unchecked-add s 20)))) dst (unchecked-add (unchecked-add b kby) at)]
          (mmap/i32! (unchecked-add (unchecked-add b kdata) (bit-shift-left j 2)) at)
          (loop [k 0] (if (< k l) (do (mmap/i64! (unchecked-add dst k) (mmap/i64 (unchecked-add src k))) (recur (unchecked-add k 8))) nil))
          (recur (unchecked-inc j) (unchecked-add at l)))
        (mmap/i32! (unchecked-add (unchecked-add b kdata) (bit-shift-left n 2)) at)))
    (loop [q (unchecked-add (unchecked-add b kby) kbytes)] (if (< q (unchecked-add b vstart)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil))
    (loop [j 0]
      (if (< j n)
        (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left j 2)))) 5)) o (unchecked-add (unchecked-add b vstart) (unchecked-multiply 40 j))]
          (mmap/i64! o 656419)
          (mmap/i64! (unchecked-add o 8) (mmap/i32 (unchecked-add s 4)))
          (mmap/i64! (unchecked-add o 16) (mmap/i64 (unchecked-add s 24)))
          (mmap/i64! (unchecked-add o 24) (mmap/i32 (unchecked-add s 8)))
          (mmap/i64! (unchecked-add o 32) (mmap/i32 (unchecked-add s 12)))
          (recur (unchecked-inc j)))
        nil))
    (mmap/u8! (unchecked-add b vecn) 34)
    (let [p0 (loop [p (unchecked-add (unchecked-add b vecn) 1) v n] (if (< v 128) (do (mmap/u8! p v) (unchecked-inc p)) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))]
      (loop [j 0 p p0] (if (< j n) (do (if wide (mmap/i32! p (unchecked-add vstart (unchecked-multiply 40 j))) (mmap/u16! p (unchecked-add vstart (unchecked-multiply 40 j)))) (recur (unchecked-inc j) (unchecked-add p ow))) nil)))
    (mmap/u8! (unchecked-add b root) 39)
    (let [p (loop [p (unchecked-add (unchecked-add b root) 1) v n] (if (< v 128) (do (mmap/u8! p v) (unchecked-inc p)) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))]
      (if wide (do (mmap/i32! p 32) (mmap/i32! (unchecked-add p 4) vecn)) (do (mmap/u16! p 32) (mmap/u16! (unchecked-add p 2) vecn)))
      (loop [q (unchecked-add p (bit-shift-left ow 1))] (if (< q (unchecked-add b len)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil)))
    (reset! __flat-us (quot (- (System/nanoTime) t0) 1000))
    leaf))
'''

HEAD = r''';; GENERATED by gen_flatp.py — the VSF probe (race-nk 2026-11-17); see the header of gen_flatp.py
(ns flatp
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

(defn fmt-tenths [v]
  (let [neg (neg? v) a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

(def __flat-us (atom 0))
(def t0 (System/nanoTime))
(def fr (vs.core/file-range-of file))
(def t-slurp (System/nanoTime))
(def t-split (System/nanoTime))
'''

TAIL = r'''
(def t-fold (System/nanoTime))
;; the cursor: the root KMAP's key COL (n+1 u32 offsets, then the bytes) and its VEC of i64 COL tuples, read raw
(def entries (sort (let [b (unchecked-add (long (vs.core/rt-addr stats)) 24)
                         wide (= 1 (bit-and (mmap/u16 (+ b 6)) 1))
                         root (+ b (mmap/i32 (+ b 12)))
                         n (loop [p (inc root) sh 0 v 0] (let [x (mmap/u8 p)] (if (< x 128) (bit-or v (bit-shift-left x sh)) (recur (inc p) (+ sh 7) (bit-or v (bit-shift-left (bit-and x 127) sh))))))
                         nv (if (< n 128) 1 (if (< n 16384) 2 3))
                         ow (if wide 4 2)
                         kc (+ b (if wide (mmap/i32 (+ root (+ 1 nv))) (mmap/u16 (+ root (+ 1 nv)))))
                         vc (+ b (if wide (mmap/i32 (+ root (+ (+ 1 nv) ow))) (mmap/u16 (+ root (+ (+ 1 nv) ow)))))
                         ko (bit-and (+ (+ kc (+ 2 nv)) 3) -4)
                         kb (+ ko (* 4 (inc n)))
                         vo (+ vc (+ 1 nv))]
                     (persistent! (loop [i 0 out (transient [])]
                       (if (< i n)
                         (let [a (long (mmap/i32 (unchecked-add ko (bit-shift-left i 2))))
                               name (mmap/bytes (unchecked-add kb a) (unchecked-subtract (long (mmap/i32 (unchecked-add ko (bit-shift-left (unchecked-inc i) 2)))) a))
                               d (unchecked-add (unchecked-add b (long (if wide (mmap/i32 (unchecked-add vo (bit-shift-left i 2))) (mmap/u16 (unchecked-add vo (bit-shift-left i 1)))))) 8)]
                           (recur (unchecked-inc i) (conj! out (str name "=" (fmt-tenths (mmap/i64 d)) "/" (fmt-tenths (round-div (mmap/i64 (unchecked-add d 8)) (mmap/i64 (unchecked-add d 24)))) "/" (fmt-tenths (mmap/i64 (unchecked-add d 16)))))))
                         out))))))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (let [b (unchecked-add (long (vs.core/rt-addr stats)) 24)
                             wide (= 1 (bit-and (mmap/u16 (+ b 6)) 1))
                             root (+ b (mmap/i32 (+ b 12)))
                             n (loop [p (inc root) sh 0 v 0] (let [x (mmap/u8 p)] (if (< x 128) (bit-or v (bit-shift-left x sh)) (recur (inc p) (+ sh 7) (bit-or v (bit-shift-left (bit-and x 127) sh))))))
                             nv (if (< n 128) 1 (if (< n 16384) 2 3))
                             ow (if wide 4 2)
                             vc (+ b (if wide (mmap/i32 (+ root (+ (+ 1 nv) ow))) (mmap/u16 (+ root (+ (+ 1 nv) ow)))))
                             vo (+ vc (+ 1 nv))]
                         (loop [i 0 a 0] (if (< i n) (recur (unchecked-inc i) (+ a (long (mmap/i64 (unchecked-add (unchecked-add b (long (if wide (mmap/i32 (unchecked-add vo (bit-shift-left i 2))) (mmap/u16 (unchecked-add vo (bit-shift-left i 1)))))) 32))))) a)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)
           "flat-us" (deref __flat-us)))
'''

flat_fs = forms(FLAT)
flat_names = [re.match(r'\(defn (\S+)', f).group(1) for f in flat_fs]
binds = []
for nm, f in out[1:]:
    if f.startswith('(defn '):
        binds.append(f'{nm} (fn {f[len("(defn ") + len(nm) + 1:-1]})')
    else:
        binds.append(f'{nm} {f[len("(def ") + len(nm) + 1:-1]}')
# __row-flat and its helpers bound before the helpers that call them (__row-cget, __row-mapc)
fbinds = [f'{nm} (fn {f[len("(defn ") + len(nm) + 1:-1]})' for nm, f in zip(flat_names, flat_fs)]
k = [nm for nm, _ in out[1:]].index('__row-cget')
binds = binds[:k] + fbinds + binds[k:]
site = '(def stats (let [' + '\n  '.join(binds) + ']\n  (let [m (__row-run fr {})] (if (nil? m) (throw (ex-info "flatp: the ROW path refused" {})) m))))'
sys.stdout.write(HEAD + out[0][1] + '\n' + site + '\n' + TAIL)
