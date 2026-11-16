;; 1BRC — STREAMING vanilla for files larger than the wasm32 heap (a 1B-row file is ~14 GB;
;; wasm32 can address at most 4 GiB). Same parse/format/output as vanilla_main, but the fold
;; is a 64-bit ROW v2 driver: workers pread (WASI fd_pread) newline-aligned ranges in
;; fixed-size blocks and fold into one tally. The file is never one string.
;;
;; Size and offset are 64-bit end to end. The banked pair 11 core still stamps a FileRange
;; through fr-u64 (32-bit bit-shift-left, shift count mod 32) and stores off/len as int32,
;; so vs.core/file-range-size of a 13,705,407,689-byte file is 820505801 — MAIN rows
;; 59866292 on John's M5 (2026-11-16). This file therefore carries the ROW v2 helpers
;; itself (analyzer.vs rd-tpl-*, plus path-based __row-*-path wrappers): they take the
;; size from (wasi/file-size fd) — the kernel i64-load of filestat @32 — and pread from
;; the path, with no FileRange stamp. Ranges stay newline-aligned past 4 GiB (__row-align
;; / __row-tail / __row-unit-path). There is no slurp / split-lines: a materialised
;; slurp of a 4+ GiB file OOMs the slab, and the analyzer's deferred-slurp rewrite only
;; arms when the reduce/pmap/partition-all site is written (which would also inject the
;; 32-bit __row-run). A hand-rolled fd_read + split-lines loop was tried and rejected
;; for the same slab reason on 100M rows.
;;
;;   vs-mesh vanilla_stream.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-1brc
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

(defn parse-tenths
  "\"-12.3\" -> -123, as an integer (the file's temperatures have exactly one decimal)"
  [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(defn fmt-tenths [v]
  (let [neg (neg? v) a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

;; ROW v2 helpers (analyzer.vs rd-helper-text), 64-bit size via wasi/file-size.
(def __row-pool (atom [])) (defn __row-zero [a0 n0] (let [a (long a0) n (long n0)] (loop [i 0] (if (< i n) (do (mmap/i32! (unchecked-add a (bit-shift-left i 5)) 0) (recur (unchecked-inc i))) nil)))) (defn __row-window [kb bs] (let [s (bit-shift-left 1 kb) ents (+ 128 (* 32 s)) names (+ ents (* 2 s)) data (+ names (+ (* 32 s) 64)) w (mmap/reserve! (+ data (+ bs 65536)))] (mmap/i64! w (dec s)) (mmap/i64! (+ w 8) 0) (mmap/i64! (+ w 16) 0) (mmap/i64! (+ w 24) (dec (quot s 2))) (mmap/i64! (+ w 32) (- (* 32 s) 8)) (mmap/i64! (+ w 40) ents) (mmap/i64! (+ w 48) names) (mmap/i64! (+ w 56) data) (mmap/i64! (+ w 64) bs) (__row-zero (+ w 140) s) w)) (defn __row-take [kb bs] (let [mask (dec (bit-shift-left 1 kb))] (loop [] (let [v (deref __row-pool) n (count v) j (loop [j 0] (if (< j n) (if (= (mmap/i64 (nth v j)) mask) j (recur (inc j))) -1))] (if (< j 0) (__row-window kb bs) (let [w (nth v j) v2 (loop [i 0 a []] (if (< i n) (recur (inc i) (if (= i j) a (conj a (nth v i)))) a))] (if (compare-and-set! __row-pool v v2) w (recur)))))))) (defn __row-give [w] (let [n (long (mmap/i64 (+ w 16))) ents (long (+ w (mmap/i64 (+ w 40)))) cnt (long (+ w 140))] (loop [j 0] (if (< j n) (do (mmap/i32! (unchecked-add cnt (bit-shift-left (mmap/i32 (unchecked-add ents (bit-shift-left j 2))) 5)) 0) (recur (unchecked-inc j))) nil)) (mmap/i64! (+ w 8) 0) (mmap/i64! (+ w 16) 0) (swap! __row-pool conj w) nil)) (defn __row-scan [b0 start end w0] (let [w (long w0) b (long b0) endl (long end) tb (unchecked-add w 128) mask (long (mmap/i64 w)) ecap (long (mmap/i64 (unchecked-add w 24))) ncap (long (mmap/i64 (unchecked-add w 32))) ents (unchecked-add w (long (mmap/i64 (unchecked-add w 40)))) names (unchecked-add w (long (mmap/i64 (unchecked-add w 48)))) semi (bit-or (bit-shift-left 993737531 32) 993737531) nls (bit-or (bit-shift-left 168430090 32) 168430090) ones (bit-or (bit-shift-left 16843009 32) 16843009) high (bit-or (bit-shift-left (bit-or (bit-shift-left 32896 16) 32896) 32) (bit-or (bit-shift-left 32896 16) 32896)) kmul (bit-or (bit-shift-left (bit-or (bit-shift-left 40503 16) 31161) 32) 2135587861) m32 (bit-or (bit-shift-left 65535 16) 65535) pat (bit-or (bit-shift-left 10 32) 808333360) okm (bit-or (bit-shift-left 16773375 16) 61680)] (loop [lstart (long start) p (long start) h 0 rows 0 idx -1 temp 0 namelen 0 nl 0 cpk -1 ntop (long (mmap/i64 (unchecked-add w 8)))] (cond (>= idx 0) (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 0) (if (< (mmap/i64 (unchecked-add w 16)) ecap) (if (< (unchecked-add ntop namelen) ncap) (do (mmap/i32! (unchecked-add tb (bit-shift-left idx 5)) h) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4) temp) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) 1) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16) namelen) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 20) ntop) (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) temp) (mmap/i32! (unchecked-add ents (bit-shift-left (mmap/i64 (unchecked-add w 16)) 2)) idx) (mmap/i64! (unchecked-add w 16) (unchecked-inc (mmap/i64 (unchecked-add w 16)))) (recur lstart p h rows -1 temp namelen nl 0 ntop)) -2) -2) (if (= (bit-and (mmap/i32 (unchecked-add tb (bit-shift-left idx 5))) m32) h) (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16)) namelen) (let [d (bit-xor (mmap/i64 (unchecked-add b (unchecked-add lstart cpk))) (mmap/i64 (unchecked-add names (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 20)) cpk)))) rk (unchecked-subtract namelen cpk)] (if (> rk 8) (if (= d 0) (recur lstart p h rows idx temp namelen nl (unchecked-add cpk 8) ntop) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)) (if (= (bit-shift-left (bit-shift-left d (bit-shift-left (unchecked-subtract 8 rk) 2)) (bit-shift-left (unchecked-subtract 8 rk) 2)) 0) (do (if (< temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4))) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4) temp) nil) (if (> temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8))) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp) nil) (let [c1 (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 1) sm (unchecked-add (mmap/i64 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24)) temp)] (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) c1) (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) sm) (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) -1 0 0 0 -1 ntop))) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)))) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))) (>= cpk 0) (if (< cpk namelen) (do (mmap/u8! (unchecked-add names (unchecked-add ntop cpk)) (mmap/u8 (unchecked-add b (unchecked-add lstart cpk)))) (recur lstart p h rows -1 temp namelen nl (unchecked-inc cpk) ntop)) (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) -1 0 0 0 -1 (unchecked-add ntop namelen))) (>= lstart endl) (do (mmap/i64! (unchecked-add w 8) ntop) rows) :else (let [wd (mmap/i64 (unchecked-add b p)) x (bit-xor wd semi) t (bit-and (bit-and (unchecked-subtract x ones) (bit-xor x -1)) high) y (bit-xor wd nls) u (bit-and (bit-and (unchecked-subtract y ones) (bit-xor y -1)) high) tu (bit-or t u)] (if (= tu 0) (recur lstart (unchecked-add p 8) (unchecked-multiply (bit-xor h wd) kmul) rows -1 0 0 0 -1 ntop) (let [lb (bit-and tu (unchecked-subtract 0 tu))] (if (= (bit-and t lb) 0) -1 (let [pos (unchecked-subtract (unsigned-bit-shift-right (unchecked-multiply (bit-and (unchecked-subtract lb 1) ones) ones) 56) 1) hw (unchecked-multiply (bit-xor h (bit-and wd (unchecked-subtract (bit-shift-left 1 (bit-shift-left pos 3)) 1))) kmul) hk (bit-and (bit-xor hw (unsigned-bit-shift-right hw 29)) m32) ts (unchecked-add p (unchecked-add pos 1)) tw (mmap/i64 (unchecked-add b ts)) sgn (bit-shift-right (bit-shift-left (bit-xor tw -1) 59) 63) sh (unsigned-bit-shift-right tw (bit-and sgn 8)) d1 (bit-and (unsigned-bit-shift-right (bit-xor sh -1) 12) 1) n (bit-or (bit-shift-left sh (bit-shift-left d1 3)) (unchecked-multiply d1 48)) v (bit-xor n pat) bad (bit-or (bit-and v okm) (bit-or (bit-and (unchecked-add v 100664838) 268439568) (bit-and sgn (bit-xor (bit-and tw 255) 45))))] (if (= bad 0) (recur lstart p hk rows (bit-and hk mask) (unchecked-subtract (bit-xor (unchecked-add (unchecked-add (unchecked-multiply (bit-and v 15) 100) (unchecked-multiply (bit-and (unsigned-bit-shift-right v 8) 15) 10)) (bit-and (unsigned-bit-shift-right v 24) 15)) sgn) sgn) (unchecked-subtract (unchecked-add p pos) lstart) (unchecked-add ts (unchecked-subtract (unchecked-add (bit-and sgn 1) 4) d1)) 0 ntop) -1)))))))))) (defn __row-align [fd at lim w] (let [d (+ w (mmap/i64 (+ w 56)))] (loop [pos (dec at)] (if (>= pos lim) lim (let [want (min 4096 (- lim pos)) got (wasi/pread! fd pos d want)] (if (< got 1) -1 (let [k (loop [k 0] (if (< k got) (if (= (mmap/u8 (+ d k)) 10) k (recur (inc k))) -1))] (if (< k 0) (recur (+ pos got)) (min lim (+ pos (inc k))))))))))) (defn __row-tail [fd size w] (let [d (+ w (mmap/i64 (+ w 56))) n (min size 65536) st (- size n) got (if (< 0 n) (wasi/pread! fd st d n) 0)] (if (= got n) (loop [e n] (if (if (< 0 e) (= (mmap/u8 (+ d (dec e))) 10) false) (let [e1 (dec e)] (recur (if (if (< 0 e1) (= (mmap/u8 (+ d (dec e1))) 13) false) (dec e1) e1))) (if (if (= e 0) (< 0 st) false) -1 (+ st e)))) -1))) (defn __row-last-nl [a n] (loop [k (dec n)] (if (< k 0) -1 (if (= (mmap/u8 (+ a k)) 10) k (recur (dec k)))))) (defn __row-unit [fr e i k w] (let [fd (vs.core/fr-open-stamped fr)] (try (let [d (+ w (mmap/i64 (+ w 56))) bs (mmap/i64 (+ w 64)) step (quot (+ e (dec k)) k) s (* i step) t (min e (* (inc i) step)) rs (if (= i 0) 0 (if (< s e) (__row-align fd s e w) e)) re (if (< t e) (__row-align fd t e w) e) r (if (if (< rs 0) true (< re 0)) -1 (loop [pos rs] (if (< pos re) (let [want (min bs (- re pos)) got (wasi/pread! fd pos d want)] (if (= got want) (let [lim (if (< (+ pos got) re) (inc (__row-last-nl d got)) (if (= (mmap/u8 (+ d (dec got))) 10) got (do (mmap/u8! (+ d got) 10) (inc got))))] (if (< 0 lim) (let [n (__row-scan (- d 8) 8 (+ lim 8) w)] (if (< n 0) n (recur (+ pos (min lim got))))) -1)) -1)) 0)))] (vs.core/fr-restamp! fr fd) r) (finally (wasi/close fd))))) (defn __row-merge [dst src] (let [dtb (+ dst 128) stb (+ src 128) mask (mmap/i64 dst) ecap (mmap/i64 (+ dst 24)) ncap (mmap/i64 (+ dst 32)) dents (+ dst (mmap/i64 (+ dst 40))) dnames (+ dst (mmap/i64 (+ dst 48))) sents (+ src (mmap/i64 (+ src 40))) snames (+ src (mmap/i64 (+ src 48))) n (mmap/i64 (+ src 16)) cmax (bit-shift-left 1 31)] (loop [j 0] (if (< j n) (let [ss (+ stb (* 32 (mmap/i32 (+ sents (* 4 j))))) h (mmap/i32 ss) len (mmap/i32 (+ ss 16)) sn (+ snames (mmap/i32 (+ ss 20))) di (loop [i (bit-and h mask)] (if (= (mmap/i32 (+ (+ dtb (* 32 i)) 12)) 0) i (if (if (= (mmap/i32 (+ dtb (* 32 i))) h) (= (mmap/i32 (+ (+ dtb (* 32 i)) 16)) len) false) (if (= 1 (loop [c 0] (if (< c len) (if (= (mmap/u8 (+ (+ dnames (mmap/i32 (+ (+ dtb (* 32 i)) 20))) c)) (mmap/u8 (+ sn c))) (recur (inc c)) 0) 1))) i (recur (bit-and (inc i) mask))) (recur (bit-and (inc i) mask))))) ds (+ dtb (* 32 di))] (if (= (mmap/i32 (+ ds 12)) 0) (let [ne (mmap/i64 (+ dst 16)) ntop (mmap/i64 (+ dst 8))] (if (if (< ne ecap) (< (+ ntop len) ncap) false) (do (mmap/i32! ds h) (mmap/i32! (+ ds 4) (mmap/i32 (+ ss 4))) (mmap/i32! (+ ds 8) (mmap/i32 (+ ss 8))) (mmap/i32! (+ ds 12) (mmap/i32 (+ ss 12))) (mmap/i32! (+ ds 16) len) (mmap/i32! (+ ds 20) ntop) (mmap/i64! (+ ds 24) (mmap/i64 (+ ss 24))) (loop [c 0] (if (< c len) (do (mmap/u8! (+ (+ dnames ntop) c) (mmap/u8 (+ sn c))) (recur (inc c))) nil)) (mmap/i32! (+ dents (* 4 ne)) di) (mmap/i64! (+ dst 16) (inc ne)) (mmap/i64! (+ dst 8) (+ ntop len)) (recur (inc j))) -2)) (let [c (+ (mmap/i32 (+ ds 12)) (mmap/i32 (+ ss 12)))] (if (< c cmax) (do (if (< (mmap/i32 (+ ss 4)) (mmap/i32 (+ ds 4))) (mmap/i32! (+ ds 4) (mmap/i32 (+ ss 4))) nil) (if (< (mmap/i32 (+ ds 8)) (mmap/i32 (+ ss 8))) (mmap/i32! (+ ds 8) (mmap/i32 (+ ss 8))) nil) (mmap/i32! (+ ds 12) c) (mmap/i64! (+ ds 24) (+ (mmap/i64 (+ ds 24)) (mmap/i64 (+ ss 24)))) (recur (inc j))) -1)))) 0)))) (defn __row-map [w m0] (let [tb (+ w 128) ents (+ w (mmap/i64 (+ w 40))) names (+ w (mmap/i64 (+ w 48))) n (mmap/i64 (+ w 16))] (loop [j 0 m (transient m0)] (if (< j n) (let [s (+ tb (* 32 (mmap/i32 (+ ents (* 4 j)))))] (recur (inc j) (assoc! m (mmap/bytes (+ names (mmap/i32 (+ s 20))) (mmap/i32 (+ s 16))) [(mmap/i32 (+ s 4)) (mmap/i64 (+ s 24)) (mmap/i32 (+ s 8)) (mmap/i32 (+ s 12))]))) (persistent! m))))) (defn __row-try [fr m0 kb] (let [nw (vs.core/prog--available-processors--0) k0 (if (< nw 2) 1 (* 2 nw)) bs (max 262144 (min 8388608 (quot 268435456 k0))) w0 (__row-take kb bs) fd (vs.core/fr-open-stamped fr) e (__row-tail fd (wasi/file-size fd) w0)] (wasi/close fd) (__row-give w0) (if (< e 1) -1 (let [k (if (< e (* k0 65536)) 1 k0) idxs (loop [i 0 v []] (if (< i k) (recur (inc i) (conj v i)) v)) rs (vs.core/prog--thread-pmap-chunks--2 (fn [i] (let [w (__row-take kb bs) c (__row-unit fr e i k w)] (if (= c 0) w (do (__row-give w) c)))) idxs) worst (loop [j 0 b 0] (if (< j k) (let [x (nth rs j)] (recur (inc j) (if (< x 0) (if (= x -1) -1 (if (= b -1) -1 -2)) b))) b))] (if (< worst 0) (do (loop [j 0] (if (< j k) (do (if (< 0 (nth rs j)) (__row-give (nth rs j)) nil) (recur (inc j))) nil)) worst) (let [dst (nth rs 0) mc (loop [j 1] (if (< j k) (let [c (__row-merge dst (nth rs j))] (if (< c 0) c (recur (inc j)))) 0)) out (if (< mc 0) mc (__row-map dst m0))] (loop [j 0] (if (< j k) (do (__row-give (nth rs j)) (recur (inc j))) nil)) out)))))) (defn __row-run [fr m0] (if (= (vs.core/rt-struct-get fr 2) 0) (let [r (__row-try fr m0 12)] (if (number? r) (if (= r -2) (let [r2 (__row-try fr m0 16)] (if (number? r2) nil r2)) nil) r)) nil))

;; Path-based driver: do not slurp or split-lines. On pair 11, slurp of a 4+ GiB
;; file is not deferred unless the analyzer's ROW site rewrite arms it, and a
;; materialised slurp / split-lines vector OOMs the slab. __row-unit-path opens
;; the path and preads by 64-bit wasi/file-size, with no FileRange stamp (the
;; bench file is not rewritten mid-run).
(defn __row-unit-path [path e i k w]
  (let [fd (wasi/open path)]
    (try
      (let [d (+ w (mmap/i64 (+ w 56)))
            bs (mmap/i64 (+ w 64))
            step (quot (+ e (dec k)) k)
            s (* i step)
            t (min e (* (inc i) step))
            rs (if (= i 0) 0 (if (< s e) (__row-align fd s e w) e))
            re (if (< t e) (__row-align fd t e w) e)
            r (if (if (< rs 0) true (< re 0))
                -1
                (loop [pos rs]
                  (if (< pos re)
                    (let [want (min bs (- re pos))
                          got (wasi/pread! fd pos d want)]
                      (if (= got want)
                        (let [lim (if (< (+ pos got) re)
                                    (inc (__row-last-nl d got))
                                    (if (= (mmap/u8 (+ d (dec got))) 10)
                                      got
                                      (do (mmap/u8! (+ d got) 10) (inc got))))]
                          (if (< 0 lim)
                            (let [n (__row-scan (- d 8) 8 (+ lim 8) w)]
                              (if (< n 0) n (recur (+ pos (min lim got)))))
                            -1))
                        -1))
                    0)))]
        r)
      (finally (wasi/close fd)))))

(defn __row-try-path [path m0 kb]
  (let [nw (vs.core/prog--available-processors--0)
        k0 (if (< nw 2) 1 (* 2 nw))
        bs (max 262144 (min 8388608 (quot 268435456 k0)))
        w0 (__row-take kb bs)
        fd (wasi/open path)
        e (__row-tail fd (wasi/file-size fd) w0)]
    (wasi/close fd)
    (__row-give w0)
    (if (< e 1)
      -1
      (let [k (if (< e (* k0 65536)) 1 k0)
            idxs (loop [i 0 v []] (if (< i k) (recur (inc i) (conj v i)) v))
            rs (vs.core/prog--thread-pmap-chunks--2
                (fn [i]
                  (let [w (__row-take kb bs)
                        c (__row-unit-path path e i k w)]
                    (if (= c 0) w (do (__row-give w) c))))
                idxs)
            worst (loop [j 0 b 0]
                    (if (< j k)
                      (let [x (nth rs j)]
                        (recur (inc j) (if (< x 0) (if (= x -1) -1 (if (= b -1) -1 -2)) b)))
                      b))]
        (if (< worst 0)
          (do (loop [j 0]
                (if (< j k)
                  (do (if (< 0 (nth rs j)) (__row-give (nth rs j)) nil)
                      (recur (inc j)))
                  nil))
              worst)
          (let [dst (nth rs 0)
                mc (loop [j 1]
                     (if (< j k)
                       (let [c (__row-merge dst (nth rs j))]
                         (if (< c 0) c (recur (inc j))))
                       0))
                out (if (< mc 0) mc (__row-map dst m0))]
            (loop [j 0]
              (if (< j k)
                (do (__row-give (nth rs j)) (recur (inc j)))
                nil))
            out))))))

(defn __row-run-path [path m0]
  (let [r (__row-try-path path m0 12)]
    (if (number? r)
      (if (= r -2)
        (let [r2 (__row-try-path path m0 16)]
          (if (number? r2) nil r2))
        nil)
      r)))

(def t0 (System/nanoTime))
(def t-slurp t0)
(def t-split t0)
(def stats
  (let [m (__row-run-path file {})]
    (if (nil? m)
      (throw (ex-info "streamed 1BRC fold failed (nil from __row-run-path)" {:file file}))
      m)))
(def t-fold (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))
