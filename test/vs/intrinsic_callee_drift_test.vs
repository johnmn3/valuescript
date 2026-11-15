(ns intrinsic-callee-drift-test
  "sim-fixes-3 F21 (FIXES-sf3-f21.md): `vs.jit-wasm/w5-intrinsic-callee?` is the one list of the emitter's
   intrinsics — every callee TAIL (the name after the last '/') an arm of jit_wasm.vs keys on, lowered in place in any
   namespace — and analyzer.vs `unresolved-noted?` asks it, so F15's end-of-unit check never refuses a name the emitter
   serves. This file reads jit_wasm.vs and checks the list against the arms themselves: every literal tail an arm
   compares (the five spellings `(= cn …)`, `(= cname …)`, `(= tail …)`, `(= (-wcnm x) …)`,
   `(= (w7i-tail-after-slash x) …)`) must be on it, so an arm added without the list fails here, by name. The inputs
   are read relative to the working directory: the suite runs from the repository root, and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.file :as file]
            [vs.jit-wasm :as jw]))

(defn- emitter-source []
  (try (file/read-file "vs/src/vs/jit_wasm.vs")
       (catch Exception e (file/read-file "src/vs/jit_wasm.vs"))))

(def openers ["(= cn \"" "(= cname \"" "(= tail \"" "(= (-wcnm " "(= (w7i-tail-after-slash "])

(defn- first-opener [s]                ;; [index opener] of the earliest opener in s, or nil
  (loop [os openers best nil]
    (if (empty? os)
      best
      (let [o (first os) i (str/index-of s o)]
        (recur (rest os) (if (and i (or (nil? best) (< i (first best)))) [i o] best))))))

(defn- literal-at [o s]                ;; s starts just past opener o: [literal rest], or nil. An opener that ends in
  (let [s (if (str/ends-with? o "\"") ;; the quote is at the literal; `(= (-wcnm x) ` reads on past `x) "`
            s
            (let [j (str/index-of s ") \"")] (when j (subs s (+ j 3)))))
        q (when s (str/index-of s "\""))]
    (when q [(subs s 0 q) (subs s (inc q))])))

(defn- line-tails [line]               ;; the literal tails an arm compares on one line, its comment cut
  (let [c (str/index-of line ";")]
    (loop [s (if c (subs line 0 c) line) acc []]
      (let [hit (first-opener s)]
        (if (nil? hit)
          acc
          (let [[i o] hit
                lit (literal-at o (subs s (+ i (count o))))]
            (if (nil? lit) acc (recur (second lit) (conj acc (first lit))))))))))

(defn- arm-tails []
  (->> (str/split-lines (emitter-source))
       (filter (fn [l] (or (str/includes? l "(= c") (str/includes? l "(= tail") (str/includes? l "(= (-wcnm")
                           (str/includes? l "(= (w7i-tail-after-slash"))))
       (mapcat line-tails)
       (remove (fn [t] (= t "")))
       distinct
       vec))

(defn- intrinsic? [t] (jw/w5-intrinsic-callee? t))   ;; the member in call position, as every suite file calls one

(deftest every-literal-tail-an-arm-keys-on-is-an-intrinsic
  (let [tails (arm-tails)]
    (testing "the scan reads the arms (MEASURED at 73e06d21: 89 distinct literal tails)"
      (is (< 80 (count tails)))
      (is (some (fn [t] (= t "frame-set-slot-offset")) tails))
      (is (some (fn [t] (= t "map-array")) tails)))
    (testing "…and every one is on the list: what this prints is the arm missing from w5-intrinsic-callee?"
      (is (= [] (vec (remove intrinsic? tails)))))))

(deftest the-families-are-their-own-predicates
  (testing "a family with a name predicate of its own is that predicate: no literal tail in an arm names these"
    (is (every? intrinsic?
                ["make-if-node" "make-fn-arity-node" "ir-if-create" "ir-catch-create" "reader-wrap-symbol"
                 "core-name" "jit-core-id?" "unintern" "jit-unintern" "conj-slab-arm" "vector-get-arm"
                 "hash-map-has-arm" "reader-symbol-ns" "scope-form-count"]))))

(deftest a-name-no-arm-keys-on-is-not-an-intrinsic
  (testing "unbound names, near misses of an intrinsic, and names served only BY NAME stay off the list"
    (is (not-any? intrinsic?
                  ["" "A" "nope" "frame-slot" "frame-slot-ints" "frame-slot-nope" "make-if-nodes" "ir-get-x"
                   "new-js-array" "time*" "with-redefs" "*ns*" "file-bytes" "auto>>" "chunk-buffer"
                   "wasm-buffer-put-byte"]))))
