;; fold_site_test.vs — the direct fold walk's site (analyzer.vs F6 DIRECT, arms A and A'):
;;   (reduce rf init (pmap chunk-fn (partition-all n src)))
;; The compiler hands the chunks to the fold engine as its units (vs.core/prog-h-fold-site) and, when src is a unit def
;; written (def src (split-lines text)), cuts them as LineRanges of n lines over the text's one leaf
;; (vs.core/prog-h-fold-line-chunks) instead of partitioning a split. Every row here is the written form's own answer:
;; the chunk boundaries are partition-all's, the combine is reduce's (order, a reduced answer, a reduced partial), and
;; a var that moved since its capture runs the form as written.
(ns fold-site-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(defn collect [ls] (reduce conj [] ls))
(defn cat [a b] (into a b))
(defn count-chunk [ls] (reduce (fn [n _] (inc n)) 0 ls))
(defn conj-count [a n] (conj a n))

;; ---------------------------------------------------------------------------
;; arm A': the line chunks. One text per shape; the site at the top level and inside a defn.
;; ---------------------------------------------------------------------------
(def t-plain "a\nb\nc\nd\ne\nf\ng")
(def l-plain (str/split-lines t-plain))
(def o-plain (reduce cat [] (pmap collect (partition-all 3 l-plain))))
(def c-plain (reduce conj-count [] (pmap count-chunk (partition-all 3 l-plain))))

(def t-trail "a\nb\nc\n")
(def l-trail (str/split-lines t-trail))
(def o-trail (reduce cat [] (pmap collect (partition-all 3 l-trail))))
(def c-trail (reduce conj-count [] (pmap count-chunk (partition-all 3 l-trail))))

(def t-crlf "a\r\nb\r\nc\r\nd\r\n")
(def l-crlf (str/split-lines t-crlf))
(def o-crlf (reduce cat [] (pmap collect (partition-all 2 l-crlf))))
(def c-crlf (reduce conj-count [] (pmap count-chunk (partition-all 3 l-crlf))))

(def t-gaps "a\n\nb\n\n\n")
(def l-gaps (str/split-lines t-gaps))
(def o-gaps (reduce cat [] (pmap collect (partition-all 2 l-gaps))))
(def c-gaps (reduce conj-count [] (pmap count-chunk (partition-all 2 l-gaps))))

(def t-one "x")
(def l-one (str/split-lines t-one))
(def o-one (reduce cat [] (pmap collect (partition-all 64 l-one))))

(def t-none "\n\n")
(def l-none (str/split-lines t-none))
(def o-none (reduce cat [:seed] (pmap collect (partition-all 2 l-none))))

(def t-long (str/join "\n" (map (fn [i] (str "line-" i)) (range 1000))))
(def l-long (str/split-lines t-long))
(def o-long (reduce cat [] (pmap collect (partition-all 64 l-long))))
(def c-long (reduce conj-count [] (pmap count-chunk (partition-all 64 l-long))))

(deftest line-chunks-are-partition-alls
  (testing "no trailing newline: seven lines in threes"
    (is (= ["a" "b" "c" "d" "e" "f" "g"] o-plain))
    (is (= [3 3 1] c-plain)))
  (testing "a trailing newline ends the last line, it starts none"
    (is (= ["a" "b" "c"] o-trail))
    (is (= [3] c-trail)))
  (testing "CRLF: the \\r is not in the line"
    (is (= ["a" "b" "c" "d"] o-crlf))
    (is (= [3 1] c-crlf)))
  (testing "an empty line inside is a line; the trailing run of empty lines is none"
    (is (= (vec (str/split-lines "a\n\nb\n\n\n")) o-gaps))
    (is (= (vec (map count (partition-all 2 (vec (str/split-lines "a\n\nb\n\n\n"))))) c-gaps)))
  (testing "one line; no line at all (the seed alone)"
    (is (= ["x"] o-one))
    (is (= (into [:seed] (str/split-lines "\n\n")) o-none)))
  (testing "a thousand lines in 64s, in order"
    (is (= (vec (map (fn [i] (str "line-" i)) (range 1000))) o-long))
    (is (= (vec (map count (partition-all 64 (vec (range 1000))))) c-long))))

(defn site-lines [n] (reduce cat [] (pmap collect (partition-all n l-plain))))
;; the form as written, kept from every rewrite: what a moved var must answer is whatever THIS answers at the same point
;; of the file (this runtime binds a var a defn names when the defn is compiled, unless a with-redefs form named it
;; first — bench/wr/wr_probe.vs, 2026-11-14: "through an earlier defn: 1" on pairs c0ed2a39 and 23818e80)
(defn twin-lines [n] (no-fuse (reduce cat [] (map collect (partition-all n l-plain)))))

(deftest line-chunks-follow-the-vars
  (testing "the site inside a defn, every chunk size"
    (is (= ["a" "b" "c" "d" "e" "f" "g"] (site-lines 1)))
    (is (= ["a" "b" "c" "d" "e" "f" "g"] (site-lines 3)))
    (is (= ["a" "b" "c" "d" "e" "f" "g"] (site-lines 7)))
    (is (= ["a" "b" "c" "d" "e" "f" "g"] (site-lines 64))))
  (testing "a moved var: the site answers as the form as written answers — the lines, the text"
    (is (= ["q"] (with-redefs [l-plain ["q"]] (site-lines 3))))
    (is (= ["a" "b" "c" "d" "e" "f" "g"] (with-redefs [t-plain "zzz"] (site-lines 3)))))
  (testing "a moved chunk fn or rf: the site and the written form agree"
    (is (= (with-redefs [collect (fn [_] [:x])] (twin-lines 3))
           (with-redefs [collect (fn [_] [:x])] (site-lines 3))))
    (is (= (with-redefs [cat (fn [a b] (conj a b))] (twin-lines 3))
           (with-redefs [cat (fn [a b] (conj a b))] (site-lines 3))))))

;; ---------------------------------------------------------------------------
;; arm A: a counted source's partitions are the engine's units; any other source keeps pmap's window.
;; ---------------------------------------------------------------------------
(defn site-a [n src] (reduce cat [] (pmap collect (partition-all n src))))
(defn twin-a [n src] (no-fuse (reduce cat [] (map collect (partition-all n src)))))

(deftest counted-sources
  (is (= (vec (range 100)) (site-a 7 (vec (range 100)))))
  (is (= (vec (range 100)) (site-a 7 (range 100))))
  (is (= (vec (range 100)) (site-a 1000 (vec (range 100)))))
  (is (= [] (site-a 7 [])))
  (is (= ["a" "b" "c"] (site-a 2 (str/split-lines "a\nb\nc"))))
  (testing "a moved chunk fn: the site and the written form agree"
    (is (= (with-redefs [collect (fn [_] [:x])] (twin-a 50 (vec (range 100))))
           (with-redefs [collect (fn [_] [:x])] (site-a 50 (vec (range 100))))))))

;; ---------------------------------------------------------------------------
;; the combine is REDUCE's: a reduced answer of rf stops the site and is unwrapped; a reduced PARTIAL is an element.
;; Neither defn names `reduced` itself (the walk refuses one that does), so these rows reach the engine.
;; ---------------------------------------------------------------------------
(defn stop-helper [a p] (if (>= (count a) 2) (reduced a) (conj a p)))
(defn stopper [a p] (stop-helper a p))
(defn chunk-sum [ls] (reduce + 0 ls))
(defn stop-site [v] (reduce stopper [] (pmap chunk-sum (partition-all 2 v))))

(defn wrap-helper [x] (reduced x))
(defn wrap-chunk [ls] (wrap-helper (reduce + 0 ls)))
(defn unwrap-rf [a p] (conj a (if (reduced? p) (deref p) p)))
(defn wrap-site [v] (reduce unwrap-rf [] (pmap wrap-chunk (partition-all 2 v))))

(deftest the-combine-is-reduces
  (testing "rf answers reduced through a callee: the walk stops there, the value unwrapped"
    (is (= [1 5] (stop-site (vec (range 10))))))
  (testing "a chunk's partial that is itself reduced reaches rf as the element it is"
    (is (= [1 5 9 13 17] (wrap-site (vec (range 10)))))))

(defn boom-chunk [ls] (reduce (fn [a x] (if (= x 5) (throw (ex-info "boom-5" {})) (+ a x))) 0 ls))
(defn boom-site [v] (reduce conj-count [] (pmap boom-chunk (partition-all 2 v))))

(deftest a-chunks-throw-is-the-sites
  (is (= "boom-5" (try (boom-site (vec (range 10))) (catch :default e (ex-message e)))))
  (is (= [1 5] (boom-site (vec (range 4))))))
