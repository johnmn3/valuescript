;; line_chunk_test.vs — THE LINE CHUNK (core.vs prog-h-line-chunk, 2026-11-24): a chunk of a text's lines as the seq of
;; them — a generator carrier over the text's ONE leaf, cut by vs.core/prog-h-fold-line-chunks for the direct fold
;; walk's arm A' and by vs.core/line-chunk-of for F1's source door. It replaces the LineRange struct there (whose build
;; hashes the whole text). The contract: the chunks ARE (partition-all n (str/split-lines text)) — the same lines, in
;; the same chunks — whatever reads them: seq, count, first / rest, reduce with and without an init, reduced, map,
;; into; and a text the door cannot view (a rope, "", n no positive count) is refused with nil.
;; split-lines' own answers are pinned to the JVM's by split_lines_contract_test.vs; these rows compare with it.
(ns line-chunk-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(def texts
  ["a\nb\nc\n"
   "a\nb\nc"
   "a\r\nb\r\nc\r\n"
   "a\n\nb\n\n\nc\n"
   "one line, no newline"
   "x\n"
   "a\nb\n\n\n"
   "a\r\nb\r\n\r\n\r\n"
   "\na\nb"
   "\n\na"
   "héllo;1.5\nwörld;-2.0\nÅ;3.3\n"
   "ends with cr\r"
   "cr in the\rmiddle\nnext\n"
   "a\n\r\nb\n"])

(defn flat-leaf [s]
  ;; a fresh flat string leaf holding s's bytes (a literal may be interned; str of two halves makes a leaf)
  (str (subs s 0 (quot (count s) 2)) (subs s (quot (count s) 2))))

(defn chunks-of [text n] (vs.core/prog-h-fold-line-chunks text n))

(deftest the-chunks-are-partition-alls
  (doseq [t texts n [1 2 3 4 100]]
    (let [text (flat-leaf t)
          want (map vec (partition-all n (str/split-lines t)))
          cs (chunks-of text n)]
      (if (nil? cs)
        ;; the door refuses what it cannot view; then the site runs as written — never a wrong chunk
        (is (or (= "" t) (not (vs.core/line-range-leaf? text))) (pr-str t n))
        (do (is (= want (map vec cs)) (pr-str t n))
            (is (= (map count want) (map count cs)) (pr-str t n)))))))

(deftest a-chunk-reads-as-the-seq-of-its-lines
  (let [text (flat-leaf "a;1\nbb;2\r\nccc;3\n\ndddd;5\n")
        lines (str/split-lines text)
        c (first (chunks-of text 100))]
    (is (= ["a;1" "bb;2" "ccc;3" "" "dddd;5"] lines))
    (testing "seq, first, rest, next, count, nth, last"
      (is (seq? (seq c)))
      (is (= lines (vec c)))
      (is (= "a;1" (first c)))
      (is (= (rest lines) (rest c)))
      (is (= (next lines) (next c)))
      (is (= 5 (count c)))
      (is (= "ccc;3" (nth c 2)))
      (is (= "dddd;5" (last c))))
    (testing "read twice, it is the same lines"
      (is (= (vec c) (vec c))))
    (testing "reduce: with an init, without one, and stopped by reduced"
      (is (= 18 (reduce (fn [n l] (+ n (count l))) 0 c)))   ;; 3 + 4 + 5 + 0 + 6 (JVM Clojure 1.12.0 over the same five lines)
      (is (= "a;1bb;2ccc;3dddd;5" (reduce str c)))
      (is (= ["a;1" "bb;2"] (reduce (fn [acc l] (if (= (count acc) 2) (reduced acc) (conj acc l))) [] c))))
    (testing "map, filter, into, sequence over it"
      (is (= [3 4 5 0 6] (map count c)))
      (is (= ["a;1" "bb;2" "ccc;3" "dddd;5"] (filter seq c)))
      (is (= lines (into [] c)))
      (is (= ["A;1" "BB;2"] (take 2 (map str/upper-case c)))))
    (testing "it is a seq of lines, not a vector of four things"
      (is (sequential? c))
      (is (not (vector? c))))))

(deftest one-line-chunks-and-empty-reduce
  (let [text (flat-leaf "only\n")
        cs (chunks-of text 1)]
    (is (= 1 (count cs)))
    (is (= ["only"] (vec (first cs))))
    (is (= "only" (reduce str (first cs))))))

(deftest what-the-door-refuses
  (is (nil? (chunks-of "" 2)))
  ;; n no positive count: nil, the site runs its own form (prog-h-fold-line-chunks' contract)
  (is (nil? (chunks-of (flat-leaf "a\nb\n") 0))))

(deftest the-whole-text-door
  (testing "line-chunk-of a leaf is its lines; of \"\" it is split-lines' own answer"
    (doseq [t texts]
      (is (= (str/split-lines t) (vec (vs.core/line-chunk-of (flat-leaf t)))) (pr-str t)))
    (is (= [""] (vs.core/line-chunk-of "")))))

(defn parse [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-long (subs line (inc i)))]))
(defn add [acc [k v]] (assoc! acc k (+ v (get acc k 0))))
(defn fold-chunk [lines] (persistent! (reduce add (transient {}) (map parse lines))))

(deftest a-fused-fold-over-each-chunk-answers-the-written-fold
  (let [t (str/join "\n" (map (fn [i] (str "k" (mod i 5) ";" i)) (range 200)))
        text (flat-leaf t)
        want (reduce (fn [m [k v]] (assoc m k (+ v (get m k 0)))) {} (map parse (str/split-lines t)))]
    (doseq [n [1 7 64 200 1000]]
      (is (= want (reduce (fn [a b] (merge-with + a b)) {} (map fold-chunk (chunks-of text n)))) (str "n " n)))))
