(ns lazy-test
  "Laziness at the REPL (vs/repl/OUTPUT-CONTROL.md §11): map / filter / remove over an infinite seq answer a lazy
   seq, read as far as it is read, and print under the output bounds. Before the core.vs fix (prog-h-hof-lzmap)
   `(first (map inc (range)))` realized `(range)` until the slab's end and the engine trapped (~6 s at the prompt;
   the host rebuilt the session). Run with VS_TEST_DIR=vs/repl/test vs/bin/vs test -v lazy_test."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.repl.session :as rs]))

(rs/install! [])
(def outbuf (atom ""))

(defn run-in
  "evaluates text in session map s -> [s' printed-or-error-of-each-form output]"
  [s text]
  (reset! outbuf "")
  (let [[s2 rs] (rs/eval-input s "t" text (fn [x] (swap! outbuf str x)))]
    [s2 (mapv (fn [r] (or (:error r) (:printed r))) rs) @outbuf]))

(def sess (atom (rs/new-session)))
(defn run1 [text] (let [[s2 ps _] (run-in @sess text)] (reset! sess s2) (last ps)))
(defn fresh! [] (reset! sess (rs/new-session)))

(def marker-64k "… [output truncated at 65536 bytes]")

(deftest map-filter-over-infinite-seqs-at-the-prompt
  (fresh!)
  (testing "the defect's own forms"
    (is (= "1" (run1 "(first (map inc (range)))")))
    (is (= "(0 2 4)" (run1 "(take 3 (filter even? (range)))")))
    (is (= "(1 2 3 4 5)" (run1 "(take 5 (map inc (range)))"))))
  (testing "remove, the other generators, map over two colls"
    (is (= "(1 3 5)" (run1 "(take 3 (remove even? (range)))")))
    (is (= "1" (run1 "(first (map inc (iterate inc 0)))")))
    (is (= "(2 3 2 3)" (run1 "(take 4 (map inc (cycle [1 2])))")))
    (is (= "([0 :a] [1 :b])" (run1 "(map vector (range) [:a :b])")))
    (is (= "10001" (run1 "(nth (map inc (range)) 10000)"))))
  (testing "interpreted fns as the mapped fn and the predicate"
    (is (= "(0 1 4)" (run1 "(take 3 (map (fn [x] (* x x)) (range)))")))
    (run1 "(defn lz-sq [x] (* x x))")
    (is (= "(1 4 9)" (run1 "(take 3 (map lz-sq (iterate inc 1)))")))
    (is (= "(3 6 9)" (run1 "(take 3 (filter (fn [x] (= 0 (mod x 3))) (iterate inc 1)))"))))
  (testing "over a lazy-seq written at the prompt"
    (run1 "(defn lz-nats [n] (lazy-seq (cons n (lz-nats (inc n)))))")
    (is (= "(1 3 5)" (run1 "(take 3 (filter odd? (lz-nats 0)))")))
    (is (= "(10 11)" (run1 "(take 2 (map (fn [x] (+ x 10)) (lz-nats 0)))")))))

(deftest the-other-hofs-and-zipmap-at-the-prompt
  (fresh!)
  (is (= "(10 30 50)" (run1 "(take 3 (keep (fn [x] (when (odd? x) (* 10 x))) (range)))")))
  (is (= "([0 :a] [1 :b])" (run1 "(take 2 (map-indexed vector (cycle [:a :b])))")))
  (is (= "(0 0 1 1)" (run1 "(take 4 (mapcat (fn [x] [x x]) (range)))")))
  (is (= "(0 3 6)" (run1 "(take 3 (take-nth 3 (range)))")))
  (is (= "{:a 0, :b 1}" (run1 "(zipmap [:a :b] (range))")))
  (is (= "{:x 10, :y 11}" (run1 "(zipmap [:x :y] (map (fn [i] (+ i 10)) (range)))")))
  (is (= ":deep" (run1 "(get-in {1 {2 :deep}} (map inc (lazy-seq [0 1])))"))))

(deftest map-stays-lazy-at-the-prompt
  (fresh!)
  (run1 "(def lz-calls (atom 0))")
  (run1 "(def lz-m (map (fn [x] (swap! lz-calls inc) x) (range)))")
  (is (= "0" (run1 "@lz-calls")) "nothing runs at construction")
  (is (= "(0 1 2)" (run1 "(take 3 lz-m)")))
  (is (= "3" (run1 "@lz-calls")))
  (is (= "0" (run1 "(first lz-m)")))
  (is (= "3" (run1 "@lz-calls")) "each element runs once"))

(deftest an-infinite-map-prints-under-the-bounds
  (fresh!)
  (let [p (run1 "(map inc (range))")]
    (is (str/starts-with? p "(1 2 3 4 5 6 7 8 9 10 "))
    (is (str/ends-with? p marker-64k)))
  (is (= "2" (run1 "(+ 1 1)")) "the session goes on")
  (run1 "(set! *print-length* 3)")
  (is (= "(1 2 3 ...)" (run1 "(map inc (range))")))
  (is (= "(0 2 4 ...)" (run1 "(filter even? (range))")))
  (fresh!))

(deftest finite-map-filter-unchanged
  (fresh!)
  (is (= "(2 3 4)" (run1 "(map inc [1 2 3])")))
  (is (= "(1 3 5)" (run1 "(filter odd? [1 2 3 4 5])")))
  (is (= "(2 4)" (run1 "(remove odd? [1 2 3 4])")))
  (is (= "(11 22)" (run1 "(map + [1 2 3] [10 20])")))
  (is (= "[4 6]" (run1 "(mapv + [1 2] [3 4])")))
  (is (= "(0 1 4 9 16)" (run1 "(map (fn [x] (* x x)) (range 5))")))
  (is (= "(2 3 4)" (run1 "(map inc (lazy-seq [1 2 3]))"))))
