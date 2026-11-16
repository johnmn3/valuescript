;; 1BRC — vanilla with D's F5 SITE WRITTEN BY HAND on today's primitives, site spelling (b: `reduce` with a generated step)
;; (cspeed PLAN.md §2.D tier 1 and §3 Unit 0 item 3; the sibling file vanilla_f5_1brc_loop.vs is the other spelling).
;;
;; What changes vs vs/bench/1brc/vanilla_1brc.vs (everything else — parse-tenths, parse-line, add-row, merge-stats, the
;; format, the args, `phases`, the pmap over partition-all — is the same text):
;;   - fold-chunk: `(persistent! (reduce add-row (transient {}) (map parse-line lines)))` is replaced by the site F5's
;;     tier 1 emits: the rows of `(map parse-line lines)` (parse-line unchanged, `[name t]` still built) go to the
;;     helper `add-row__agg [tab name t]` instead of add-row, over an aggregate table in a `(mmap/reserve! …)` window
;;     (a foreign run: neither the allocator nor the tally touches it). At the end the table is promoted once
;;     (agg-promote: the log walked in insertion order, `(mmap/bytes …)` for each key, a `[min sum max count]` vector
;;     for each value, assoc! into a transient {}, then persistent!) — the same map vanilla's fold-chunk answers.
;;   - add-row__agg's door (the test always stays, §2.D "The door"): `(int? t)` — today's closest primitive; `rt-long?` is
;;     a Unit 2 kernel row, and int? also answers true for an integral Double (core.vs:6595), a hole this hand site has;
;;     `(string? name)`; and `(neg? (.charCodeAt name 8190))`, i.e. the name's UTF-8 text is at most 8,190 bytes (the
;;     door refuses 8,191 B or more, §2.D). A refusal answers 2 (deopt).
;;   - the key is COPIED each row with `(mmap/bytes! (+ tab KTMP) name)` into the window, and hashed and compared from
;;     the copy: F5 proper reads the leaf in place (op 68), so this figure is a LOWER BOUND on F5's gain (PLAN §3 U0.3).
;;   - agg-probe [tab klen t] is one numeric `loop` (bench_mmap.vs's state-machine shape: literal offsets, unchecked
;;     address math, `(bit-or (mmap/… ) 0)` on bare memory reads, nested `if`s, never `and`): a word-at-a-time multiply
;;     hash (the masked final load skipped when no bytes remain), then linear probing on a 1-byte ctrl tag, then h32,
;;     then the length, then a FULL word-by-word key compare with the last word masked. On a hit the four new field
;;     values are bound to locals and stored (min/max compare-and-select; `+` and `inc` checked). It answers 0 for a
;;     hit, 16+idx for "insert at idx".
;;   - agg-insert! (a miss; plain code, at most once per station per chunk): the reserve step runs BEFORE any store and
;;     answers 2 (deopt) when the count has reached 2,048 (half of cap 4,096: no growth in this hand site; D grows by
;;     log re-insertion up to 2^20) or the key-record area is full. Then the key record, the slot's fields, the ctrl tag
;;     LAST, the log entry, the count.
;;   - deopt by promotion: the table is promoted to a transient equal to the generic one after the same rows, and the
;;     generic `(reduce add-row …)` continues from the row that deopted. Never taken on the 1BRC data (≤ 413 stations).
;;   - NOT reproduced from D: the var-identity check at site entry and the `^:dynamic` refusal (compile-time
;;     machinery); xxh3_128 key records (a record here is [i64 hash][i32 klen][i32 0][text][pad to 8][8 B slack]);
;;     window reuse — each fold-chunk call reserves one 1 MiB region that is never released (today's mmap has no
;;     release; 20 regions at 5M rows / 250,000-line chunks).
;;
;; Window layout (offsets from tab, the window base; one region: 983,040 usable bytes):
;;   +0 header 128 B: +0 'PTAB' i32, +4 cap 4096, +8 mask 4095, +12 count, +16 nf 4, +20 stride 64, +24 shape 0,
;;      +28 flags 0, +32 ctrl, +40 slots, +48 log (absolute i64 addresses), +56 key top (i64), +64 key end (i64),
;;      +72 the P2 combiner spec, one byte a field (0 min, 1 checked +, 2 max, 1 checked +), +88 h32 of the last miss
;;      (agg-probe → agg-insert!), +96 rows taken by the table (i64; the reduce spelling's deopt continuation drops these)
;;   +128 ctrl: cap + 8 bytes, 0x80 empty, else the 7-bit tag (h32 >> 24) & 127 — agg-open! writes every byte
;;   +4288 slots, 64 B each: +0 h32, +4 key text address (inside this table's key record), +8 klen, +12 entry index,
;;      +16 tag 0x1A, +17 flags 0x84, +20 shape 0, +24 min, +32 sum, +40 max, +48 count (i64 each)
;;   +266432 log: [record i32][slot i32] in insertion order
;;   +299200 the row's key copy (8,200 B: 8,190 + one masked word)
;;   +307400 key records, bumped from the key top up to +983040
;;
;;   vs-mesh vanilla_f5_1brc_reduce.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-f5-1brc-reduce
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

;; ── the aggregate table (F5, hand-written) ──
(defn agg-open! []
  (let [tab (mmap/reserve! 983040)]
    (if tab
      (do
        (mmap/i32! tab 1111577680)
        (mmap/i32! (+ tab 4) 4096)
        (mmap/i32! (+ tab 8) 4095)
        (mmap/i32! (+ tab 12) 0)
        (mmap/i32! (+ tab 16) 4)
        (mmap/i32! (+ tab 20) 64)
        (mmap/i32! (+ tab 24) 0)
        (mmap/i32! (+ tab 28) 0)
        (mmap/i64! (+ tab 32) (+ tab 128))
        (mmap/i64! (+ tab 40) (+ tab 4288))
        (mmap/i64! (+ tab 48) (+ tab 266432))
        (mmap/i64! (+ tab 56) (+ tab 307400))
        (mmap/i64! (+ tab 64) (+ tab 983040))
        (mmap/u8! (+ tab 72) 0)
        (mmap/u8! (+ tab 73) 1)
        (mmap/u8! (+ tab 74) 2)
        (mmap/u8! (+ tab 75) 1)
        (mmap/i32! (+ tab 88) 0)
        (mmap/i64! (+ tab 96) 0)
        (loop [k 0]
          (if (< k 4104)
            (do (mmap/i64! (+ (+ tab 128) k) -9187201950435737472)
                (recur (+ k 8)))
            tab)))
      nil)))

;; hash the key copy, probe, compare, update in place on a hit. 0 = hit (updated), 16+idx = a miss at idx (h32 left in
;; the header at +88)
(defn agg-probe [tab klen t]
  (loop [k 0
         h 0
         idx -1
         ck -1
         tg 0
         h32 0]
    (cond
      (>= ck 0)
      (let [sl (unchecked-add (unchecked-add tab 4288) (bit-shift-left idx 6))
            ka (bit-or (mmap/i32 (unchecked-add sl 4)) 0)]
        (if (<= (unchecked-add ck 8) klen)
          (if (= (bit-or (mmap/i64 (unchecked-add (unchecked-add tab 299200) ck)) 0)
                 (bit-or (mmap/i64 (unchecked-add ka ck)) 0))
            (recur k h idx (unchecked-add ck 8) tg h32)
            (recur k h (bit-and (unchecked-inc idx) 4095) -1 tg h32))
          (let [d (if (< ck klen)
                    (bit-and (bit-xor (bit-or (mmap/i64 (unchecked-add (unchecked-add tab 299200) ck)) 0)
                                      (bit-or (mmap/i64 (unchecked-add ka ck)) 0))
                             (unchecked-subtract (bit-shift-left 1 (bit-shift-left (unchecked-subtract klen ck) 3)) 1))
                    0)]
            (if (= d 0)
              (let [mn (bit-or (mmap/i64 (unchecked-add sl 24)) 0)
                    sm (bit-or (mmap/i64 (unchecked-add sl 32)) 0)
                    mx (bit-or (mmap/i64 (unchecked-add sl 40)) 0)
                    cn (bit-or (mmap/i64 (unchecked-add sl 48)) 0)
                    rw (bit-or (mmap/i64 (unchecked-add tab 96)) 0)
                    nmn (if (< t mn) t mn)
                    nsm (+ sm t)
                    nmx (if (> t mx) t mx)
                    ncn (inc cn)
                    nrw (unchecked-inc rw)]
                (mmap/i64! (unchecked-add sl 24) nmn)
                (mmap/i64! (unchecked-add sl 32) nsm)
                (mmap/i64! (unchecked-add sl 40) nmx)
                (mmap/i64! (unchecked-add sl 48) ncn)
                (mmap/i64! (unchecked-add tab 96) nrw)
                0)
              (recur k h (bit-and (unchecked-inc idx) 4095) -1 tg h32)))))
      (>= idx 0)
      (let [c (bit-or (mmap/u8 (unchecked-add (unchecked-add tab 128) idx)) 0)]
        (if (= c 128)
          (do (mmap/i32! (unchecked-add tab 88) h32)
              (unchecked-add 16 idx))
          (if (= c tg)
            (let [sl (unchecked-add (unchecked-add tab 4288) (bit-shift-left idx 6))]
              (if (= (bit-and (mmap/i32 sl) 0xFFFFFFFF) h32)
                (if (= (bit-or (mmap/i32 (unchecked-add sl 8)) 0) klen)
                  (recur k h idx 0 tg h32)
                  (recur k h (bit-and (unchecked-inc idx) 4095) -1 tg h32))
                (recur k h (bit-and (unchecked-inc idx) 4095) -1 tg h32)))
            (recur k h (bit-and (unchecked-inc idx) 4095) -1 tg h32))))
      :else
      (if (<= (unchecked-add k 8) klen)
        (recur (unchecked-add k 8)
               (unchecked-multiply (bit-xor h (bit-or (mmap/i64 (unchecked-add (unchecked-add tab 299200) k)) 0))
                                   -7046029254386353131)
               -1 -1 0 0)
        (let [hw (if (< k klen)
                   (unchecked-multiply
                     (bit-xor h (bit-and (bit-or (mmap/i64 (unchecked-add (unchecked-add tab 299200) k)) 0)
                                         (unchecked-subtract (bit-shift-left 1 (bit-shift-left (unchecked-subtract klen k) 3)) 1)))
                     -7046029254386353131)
                   h)
              hk (bit-and (bit-xor hw (unsigned-bit-shift-right hw 29)) 0xFFFFFFFF)]
          (recur k hw (bit-and hk 4095) -1 (bit-and (unsigned-bit-shift-right hk 24) 127) hk))))))

;; a miss at idx: the reserve step first (2 = deopt, nothing stored), then the record, the slot, the ctrl tag last, the
;; log entry, the count. 1 = inserted
(defn agg-insert! [tab klen t idx]
  (let [n (mmap/i32 (+ tab 12))
        top (mmap/i64 (+ tab 56))
        need (+ 24 (bit-and (+ klen 7) -8))]
    (if (>= n 2048)
      2
      (if (> (+ top need) (mmap/i64 (+ tab 64)))
        2
        (let [h32 (bit-and (mmap/i32 (+ tab 88)) 0xFFFFFFFF)
              sl (+ (+ tab 4288) (* idx 64))
              ka (+ top 16)
              lg (+ (+ tab 266432) (* n 8))]
          (mmap/copy! ka (+ tab 299200) klen)
          (mmap/i64! top h32)
          (mmap/i32! (+ top 8) klen)
          (mmap/i32! (+ top 12) 0)
          (mmap/i64! (+ tab 56) (+ top need))
          (mmap/i32! sl h32)
          (mmap/i32! (+ sl 4) ka)
          (mmap/i32! (+ sl 8) klen)
          (mmap/i32! (+ sl 12) n)
          (mmap/u8! (+ sl 16) 26)
          (mmap/u8! (+ sl 17) 132)
          (mmap/u16! (+ sl 18) 0)
          (mmap/i32! (+ sl 20) 0)
          (mmap/i64! (+ sl 24) t)
          (mmap/i64! (+ sl 32) t)
          (mmap/i64! (+ sl 40) t)
          (mmap/i64! (+ sl 48) 1)
          (mmap/u8! (+ (+ tab 128) idx) (bit-and (bit-shift-right h32 24) 127))
          (mmap/i32! lg top)
          (mmap/i32! (+ lg 4) sl)
          (mmap/i32! (+ tab 12) (inc n))
          (mmap/i64! (+ tab 96) (inc (mmap/i64 (+ tab 96))))
          1)))))

;; tier 1's helper: the door, the key copy, the probe. 0 hit, 1 inserted, 2 deopt (the row NOT taken)
(defn add-row__agg [tab name t]
  (if (int? t)
    (if (string? name)
      (if (neg? (.charCodeAt name 8190))
        (let [klen (mmap/bytes! (+ tab 299200) name)
              r (agg-probe tab klen t)]
          (if (= r 0) 0 (agg-insert! tab klen t (- r 16))))
        2)
      2)
    2))

;; the table as a transient map {name [min sum max count]}, its log walked in insertion order
(defn agg-promote [tab]
  (let [n (mmap/i32 (+ tab 12))]
    (loop [j 0 m (transient {})]
      (if (>= j n)
        m
        (let [rec (mmap/i32 (+ (+ tab 266432) (* j 8)))
              sl (mmap/i32 (+ (+ tab 266432) (+ (* j 8) 4)))]
          (recur (inc j)
                 (assoc! m (mmap/bytes (+ rec 16) (mmap/i32 (+ rec 8)))
                         [(mmap/i64 (+ sl 24)) (mmap/i64 (+ sl 32)) (mmap/i64 (+ sl 40)) (mmap/i64 (+ sl 48))])))))))

;; the F5 site, spelling (b): reduce with a generated step (the accumulator is the table's address); a deopt answers
;; (reduced -1) and the generic reduce continues over the rows the table did not take (parse-line is pure, so the rows
;; are re-derived rather than holding the chunk's head)
(defn fold-chunk [lines]
  (let [tab (agg-open!)]
    (if tab
      (let [r (reduce (fn [tb [name t]]
                        (if (= 2 (add-row__agg tb name t)) (reduced -1) tb))
                      tab
                      (map parse-line lines))]
        (if (= r -1)
          (persistent! (reduce add-row (agg-promote tab) (drop (mmap/i64 (+ tab 96)) (map parse-line lines))))
          (persistent! (agg-promote tab))))
      (persistent! (reduce add-row (transient {}) (map parse-line lines))))))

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

(def t0 (System/nanoTime))
(def text (slurp file))
(def t-slurp (System/nanoTime))
(def lines (str/split-lines text))
(def t-split (System/nanoTime))
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines))))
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
