;; line_range_seq_test.vs — c-speed Unit 1, THE LINE RANGE (core.vs line-range-of, vs/bench/runs-2026-11-05/cspeed/PLAN.md §2.C
;; F1 "LineRange must be a full seq", §3 Unit 1 tests). A LineRange is the lines of one string leaf's byte range [lo, hi) up to
;; lim, `(deftype LineRange [leaf ^:int32 lo ^:int32 hi ^:int32 lim])` built by core.vs. This file compares it, as PLAN.md names,
;; against the vector of the same lines (str/split-lines, which is vs.core/rt-cs-split with crlf 1) on first, next, seq, seq?,
;; sequential?, count, = and hash; against rt-cs-split on "", "\n\n", "a\r\n" and "\n\na"; and pins the three int32 aks (2625 lo,
;; 2657 hi, 2689 lim) and the ref ak (2116 leaf) under the layout keyword :vs-lay-<rt-str-hash32 of the signature>.
;; THIS FILE GATES arm 1 of F1 and F6's LineRange hand-off (PLAN §2.C): if a row fails, F6 hands each worker a vector it builds
;; itself and arm 1 is off until it passes. KNOWN at writing (the core.vs implementer's and reviewer's reports, 2026-11-06, read
;; from program_runtime.vs, not executed): `=` and `hash` are kernel rows ($eqv_m, prog:hash) that read a struct block as itself,
;; so the deftest `line-range-equals-its-lines` is expected to FAIL on Unit 1's records-only landing until a kernel arm lands
;; (Unit 2's kernel list). It is written as the plan states it, not weakened to (seq lr).
;; Not called here: into / vec / set / with-meta / shuffle over a LineRange — they reach the kernel's $pitems, which traps on a
;; struct (the reviewer's note 2); a trap would wall the file and hide every other row.
(ns line-range-seq-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(def texts ["a\nb\nc" "a\r\nb\r\n" "x\r\r\n\n" "a\r" "\r" "\n\na" "ab\ncd\n\n" "a\n\n\nb\n\n" "é\nü\r\nz" "abc" "a\n" "\n\n" "\r\n"])

(deftest line-range-of-builds-a-line-range
  (doseq [s texts]
    (is (vs.core/line-range? (vs.core/line-range-of s)) (pr-str s)))
  (testing "\"\" is one empty line: line-range-of answers split-lines' vector itself"
    (is (= [""] (vs.core/line-range-of "")))
    (is (not (vs.core/line-range? (vs.core/line-range-of "")))))
  (testing "line-range? is false for everything else"
    (is (not (vs.core/line-range? [])))
    (is (not (vs.core/line-range? ["a"])))
    (is (not (vs.core/line-range? nil)))
    (is (not (vs.core/line-range? "a\nb")))
    (is (not (vs.core/line-range? 42)))
    (is (not (vs.core/line-range? :k)))
    (is (not (vs.core/line-range? '("a"))))
    (is (not (vs.core/line-range? {:lo 0}))))
  (testing "rt-indexed? (arm 2's door) is a vector"
    (is (vs.core/rt-indexed? []))
    (is (vs.core/rt-indexed? ["a" "b"]))
    (is (not (vs.core/rt-indexed? '("a"))))
    (is (not (vs.core/rt-indexed? "ab")))
    (is (not (vs.core/rt-indexed? nil)))
    (is (not (vs.core/rt-indexed? {:a 1})))
    (is (not (vs.core/rt-indexed? (vs.core/line-range-of "a\nb"))))))

(deftest line-range-reads-as-its-lines
  (doseq [s texts]
    (let [lr (vs.core/line-range-of s)
          v (str/split-lines s)]
      (testing (pr-str s)
        (is (= (first v) (first lr)) "first")
        (is (= (next v) (next lr)) "next")
        (is (= (rest v) (rest lr)) "rest")
        (is (= (seq v) (seq lr)) "seq")
        (is (= (count v) (count lr)) "count")
        (is (seq? lr) "a LineRange is a seq")
        (is (= (sequential? v) (sequential? lr)) "sequential?")
        (is (coll? lr))
        (is (= (seq v) (seq (seq lr))) "seq of its seq")
        (is (= (reduce conj [] v) (reduce conj [] lr)) "reduce/3")
        (is (= (map count v) (map count lr)) "map over it")
        (is (= (filter #(pos? (count %)) v) (filter #(pos? (count %)) lr)) "filter over it")
        (is (= (hash (seq v)) (hash (seq lr))) "its seq hashes as the lines")))))

(deftest line-range-reduce-rules
  (let [lr (vs.core/line-range-of "a\nb\nstop\nc")]
    (is (= ["a" "b"] (reduce (fn [a x] (if (= x "stop") (reduced a) (conj a x))) [] lr)) "reduced ends the walk")
    (is (= "ab" (reduce str (vs.core/line-range-of "a\nb"))) "reduce/2")
    (is (= "a" (reduce (fn [a x] (throw (ex-info "f called on one line" {}))) (vs.core/line-range-of "a\n"))) "one line, no call")
    (is (= :none (reduce (fn [a x] (throw (ex-info "f called on no line" {}))) :none (vs.core/line-range-of "\n\n"))))
    (is (= "()" (pr-str (vs.core/line-range-of "\n\n"))) "no lines prints as the empty seq")
    (is (= (pr-str (seq ["a" "b"])) (pr-str (vs.core/line-range-of "a\nb\n"))) "prints as its lines' seq")))

;; THE GATE ROWS: PLAN.md §3 names `=` and `hash` against the vector. Expected to fail until the kernel reads a LineRange as its
;; lines (see the header); the failure turns arm 1 and the hand-off off (PLAN §2.C), it is not to be worked around here.
(deftest line-range-equals-its-lines
  (doseq [s ["a\nb\nc" "a\r\nb\r\n" "\n\na" "é\nü\r\nz" "\n\n"]]
    (let [lr (vs.core/line-range-of s)
          v (str/split-lines s)]
      (testing (pr-str s)
        (is (= v lr) "= vector LineRange")
        (is (= lr v) "= LineRange vector")
        (is (= (hash v) (hash lr)) "hash")))))

(deftest against-rt-cs-split-on-the-four-edges
  (doseq [s ["" "\n\n" "a\r\n" "\n\na"]]
    (let [w (vs.core/rt-cs-split s "\n" 1)
          lr (vs.core/line-range-of s)]
      (testing (pr-str s)
        (is (= w (str/split-lines s)))
        (is (= (seq w) (seq lr)))
        (is (= (count w) (count lr)))
        (is (= (first w) (first lr))))))
  (is (= [""] (vs.core/rt-cs-split "" "\n" 1)))
  (is (= [] (vs.core/rt-cs-split "\n\n" "\n" 1)))
  (is (= ["a"] (vs.core/rt-cs-split "a\r\n" "\n" 1)))
  (is (= ["" "" "a"] (vs.core/rt-cs-split "\n\na" "\n" 1))))

;; THE LAYOUT. The keyword is :vs-lay-<rt-str-hash32 of "vs.core/LineRange|leaf:4|lo:1|hi:1|lim:1"> (macros.vs -leg-layout, core.vs
;; line-range-shape); each read below names a key that is no field (:not-a-field), so it answers the field only when the layout
;; keyword AND the ak match — a mismatched keyword falls to (get lr :not-a-field), nil. "ab\ncd\n\n": lo 0, hi 7 (its bytes), lim 5
;; (the start of its trailing run of empty lines).
(deftest the-three-aks
  (is (= 1981831716 (vs.core/rt-str-hash32 "vs.core/LineRange|leaf:4|lo:1|hi:1|lim:1")))
  (let [s "ab\ncd\n\n"
        lr (vs.core/line-range-of s)]
    (is (= 0 (vs.core/rt-field lr :vs-lay-1981831716 2625 :not-a-field)) "lo: offset 328, int32")
    (is (= 7 (vs.core/rt-field lr :vs-lay-1981831716 2657 :not-a-field)) "hi: offset 332, int32")
    (is (= 5 (vs.core/rt-field lr :vs-lay-1981831716 2689 :not-a-field)) "lim: offset 336, int32")
    (is (= s (vs.core/rt-field lr :vs-lay-1981831716 2116 :not-a-field)) "leaf: the ref slot at 264")
    (is (= (vs.core/rt-addr s) (vs.core/rt-addr (vs.core/rt-field lr :vs-lay-1981831716 2116 :not-a-field))) "the same leaf, not a copy")
    (is (= ["ab" "cd"] (seq lr)))))

(deftest the-window-and-the-byte-length
  (is (= "é" (vs.core/bw-view "héllo" 1 3)) "bytes [1, 3): é is two bytes")
  (is (= "llo" (vs.core/bw-view "héllo" 3 6)))
  (is (= "cd" (vs.core/bw-view (vs.core/line-range-of "ab\ncd\n") 3 5)) "a LineRange's window is its leaf's")
  (is (= 6 (vs.core/rt-text-bytes "héllo")))
  (is (= 0 (vs.core/rt-text-bytes "")))
  (is (thrown? IllegalArgumentException (vs.core/rt-text-bytes 42))))
