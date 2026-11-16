;; line_view_test.vs — c-speed U2.2 LV (PLAN §1 L-CORE pair 1): THE LINE VIEW.
;; clojure.string/split-lines over a string leaf answers a LineView: a slab struct
;; (shape vs.core/LineView, fields leaf/lo/hi/lim beside THE LINE RANGE in core.vs)
;; whose lines are read lazily through a claim/publish-CAS cache in core, so a line's
;; string is made ONCE and every reader — core or port, this thread or another —
;; reads the one cached string (identical? across reads and across walkers).
;; Rows marked PAIR-GATED ride L-SEQPORT's pair-1 port arms (seqkind/seqn/seqat
;; kind 5, = /hash by the lines): on a builder carrying only L-CORE's core.vs they
;; cannot pass, and they are written as the plan states them, not weakened.
;; The concurrency row is NOT carried here (a serial vs test cannot carry it):
;; its mesh leg is vs/wasm-threads/tests/progs/u22_lv_concurrent_nth.vs, registered
;; in vs/wasm-threads/tests/run.py as u22-lv-concurrent-nth (4 workers), to be run
;; on the pair/mesh run. The serial thread-future leg below mirrors its checks.
;; VS_LINEVIEW=force rerun note: no test file in the corpus calls split-lines
;; (0 files), so a force rerun of the vector deftest set proves nothing for SPL;
;; this file carries the battery.
(ns line-view-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.thread :refer [thread-future thread-join]]))

;; the view under test is line-view-of's (split-lines answers plain strings since 2026-11-09; see core.vs)
(defn lv [s] (vs.core/line-view-of s))
(def text3 "a\nbb\nccc")
(def text-crlf "x\r\ny\r\nz")
(def big-text (apply str (map (fn [i] (str "l" i "\n")) (range 5000))))

(deftest split-lines-answers-a-view
  (let [v (lv text3)]
    (testing "a view is a vector for the predicates a vector answers"
      (is (vector? v))
      (is (counted? v))
      (is (indexed? v))
      (is (associative? v))
      (is (sequential? v))
      (is (not (seq? v))))
    (testing "count, nth, first, peek read the lines; nothing is a copy"
      (is (= 3 (count v)))
      (is (= "a" (nth v 0)))
      (is (= "bb" (nth v 1)))
      (is (= "ccc" (nth v 2)))
      (is (= "a" (first v)))
      (is (= "ccc" (peek v))))
    (testing "nth's not-found and get"
      (is (= :nf (nth v 3 :nf)))
      (is (= :nf (nth v -1 :nf)))
      (is (= "bb" (get v 1)))
      (is (= :nf (get v :k :nf))))
    (testing "out-of-bounds nth throws, as a vector's does"
      (is (thrown? IndexOutOfBoundsException (nth v 3))))))

(deftest identical-across-reads
  (let [v (lv text3)]
    (testing "the same line read twice is the one cached string"
      (is (identical? (nth v 1) (nth v 1)))
      (is (identical? (first v) (nth v 0)))
      (is (identical? (peek v) (nth v 2))))
    (testing "vec's elements are the cached strings"
      (let [w (vec v)]
        (is (identical? (nth w 1) (nth v 1)))
        (is (identical? (nth w 2) (peek v)))))
    (testing "a second view over the same leaf and bounds shares the cache"
      (is (identical? (nth (lv text3) 1) (nth v 1))))))

(deftest line-rule-edges
  (testing "crlf: the \\r is not part of the line; a trailing empty line is dropped"
    (let [v (lv text-crlf)]
      (is (= 3 (count v)))
      (is (= ["x" "y" "z"] (vec v)))))
  (testing "a trailing newline makes no empty line"
    (is (= ["a"] (vec (lv "a\n")))))
  (testing "only newlines: no lines"
    (is (= 0 (count (lv "\n\n"))))
    (is (= [] (vec (lv "\n\n"))))
    (is (nil? (peek (lv "\n\n")))))
  (testing "the empty string still answers the one empty line (cs_split's answer)"
    (is (= [""] (lv ""))))
  (testing "no separator: the one line is the string itself"
    (let [v (lv "abc")]
      (is (= 1 (count v)))
      (is (identical? "abc" (nth v 0))))))

(deftest nth-past-4096
  (let [v (lv big-text)]
    (is (= 5000 (count v)))
    (is (= "l4099" (nth v 4099)))
    (is (= "l4999" (nth v 4999)))
    (is (= "l4999" (peek v)))
    (is (identical? (nth v 4099) (nth v 4099)))))

(deftest first-of-map-realises-one-chunk
  (let [calls (atom 0)
        v (lv big-text)
        f (fn [x] (swap! calls inc) x)]
    (is (= "l0" (first (map f v))))
    (testing "(first (map f lines)) realises 32 (one chunk), not 5000"
      (is (= 32 @calls)))))

(deftest subvec-and-partition-share-the-cache
  (let [v (lv "a\nbb\nccc\ndddd")
        sv (subvec v 1 3)]
    (is (vector? sv))
    (is (= 2 (count sv)))
    (is (= ["bb" "ccc"] (vec sv)))
    (testing "a sub-view's elements are identical? to the parent's"
      (is (identical? (nth sv 0) (nth v 1)))
      (is (identical? (nth sv 1) (nth v 2))))
    (testing "partition's elements are identical? to the parent's (PAIR-GATED: seqat kind 5)"
      (let [ps (partition 2 v)]
        (is (identical? (ffirst ps) (nth v 0)))
        (is (identical? (second (first ps)) (nth v 1)))))))

(deftest promotes
  (let [v (lv text3)]
    (testing "conj promotes to a real vector"
      (let [w (conj v "dd")]
        (is (vector? w))
        (is (= ["a" "bb" "ccc" "dd"] w))
        (is (identical? (nth w 1) (nth v 1)))))
    (testing "assoc promotes, the view unchanged"
      (is (= ["a" "XX" "ccc"] (assoc v 1 "XX")))
      (is (= "bb" (nth v 1))))
    (testing "pop promotes; pop of an empty view throws as an empty vector's does"
      (is (= ["a" "bb"] (pop v)))
      (is (thrown? IllegalStateException (pop (lv "\n\n")))))
    (testing "with-meta promotes (a view carries no meta)"
      (is (nil? (meta v)))
      (is (= {:m 1} (meta (with-meta v {:m 1})))))
    (testing "transient over a view edits the promoted vector"
      (is (= ["a" "bb" "ccc" "dd"] (persistent! (conj! (transient v) "dd")))))
    (testing "vec is the vector of the lines"
      (is (= ["a" "bb" "ccc"] (vec v))))
    (testing "rseq reads the lines back to front (PAIR-GATED: seqat kind 5)"
      (is (= ["ccc" "bb" "a"] (vec (rseq v)))))))

(deftest seq-equality-and-hash
  (testing "PAIR-GATED: seqkind/seqn/seqat kind 5 (L-SEQPORT pair 1)"
    (let [v (lv text3)]
      (is (= ["a" "bb" "ccc"] v))
      (is (= (hash ["a" "bb" "ccc"]) (hash v)))
      (is (= ["a" "bb" "ccc"] (seq v)))
      (is (= "bb" (second v))))))

(deftest concurrent-nth-serial-futures
  (testing "the mesh leg is u22_lv_concurrent_nth.vs (4 workers, run.py row
            u22-lv-concurrent-nth) for the pair/mesh run; on vs test the futures
            share one thread and this leg mirrors its checks serially"
    (let [v (lv big-text)
          band (fn [b] (fn [] (loop [i (* b 1000) ok 0]
                                 (if (< i (* (inc b) 1000))
                                   (recur (inc i) (if (identical? (nth v i) (nth v i)) (inc ok) ok))
                                   ok))))
          rs (mapv thread-join (mapv (fn [b] (thread-future (band b))) [0 1 2 3 4]))]
      (is (= [1000 1000 1000 1000 1000] rs)))))

;; ── C2 (2026-11-09, STATUS-CLOJURE-RUNTIME entry 5 C): a sub-view's lines carry no \r on CRLF input, and the shared
;; cache holds the ONE right string. MEASURED on bfbf1d2b221250a6: (subvec (lv "a\r\nb\r\nc\r\n") 0 2)
;; answered ["a" "b\r"], the root's (nth v 1) read "b\r" after it (first-writer-wins through the shared cache), and a
;; two-slice fold over "a\r\nb\r\nc\r\nd\r\n" answered ["a" "b\r" "c" "d\r"] — the sub-view's hi was the eol of its last
;; line, so line-range-line's \r rule (strip only when the \n is below hi) never fired for that line. The fix: the
;; sub-view carries its parent's hi (core.vs line-view-subvec). The sub-view is read FIRST here, the poisoning order.
;; `fold` is spelled clojure.core/fold: the bare name does not resolve in a program on that builder.
(def text-crlf4 "a\r\nb\r\nc\r\nd\r\n")
(deftest crlf-sub-views-and-slices-keep-no-cr
  (let [v (lv text-crlf4)
        sv (subvec v 0 2)]
    (is (= ["a" "b"] (vec sv)) "the sub-view's last line is \"b\", not \"b\\r\"")
    (is (= "b" (nth v 1)) "the root reads the same cached string, and it is \"b\"")
    (is (identical? (nth sv 1) (nth v 1)) "one string per line, shared")
    (is (= ["b" "c"] (vec (subvec v 1 3))))
    (is (= ["c" "d"] (vec (subvec v 2 4))) "a sub-view ending at the root's last line")
    (is (= ["a" "b" "c" "d"] (clojure.core/fold 2 (fn ([] []) ([a b] (into a b))) conj v)) "the fold's slices are sub-views")))

(deftest split-lines-answers-strings
  (testing "split-lines is an eager vector of plain strings with Clojure's line semantics"
    (is (= ["a" "bb" "ccc"] (str/split-lines text3)))
    (is (string? (nth (str/split-lines text3) 1)))
    (is (not (vs.core/line-view? (str/split-lines text3))))
    (is (= ["x" "y" "z"] (str/split-lines text-crlf)))
    (is (= ["a"] (str/split-lines "a\n")))
    (is (= [] (str/split-lines "\n\n")))
    (is (= [""] (str/split-lines "")))
    (is (= 5000 (count (str/split-lines big-text))))
    (is (= "l4999" (peek (str/split-lines big-text))))))
