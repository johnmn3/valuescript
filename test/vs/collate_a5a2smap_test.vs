(ns collate-a5a2smap-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The collation of UP1 A5 (Vars and metadata), UP1 A2 (the numeric tower) and the source maps over main, which carries
;; A1 (keywords and chars as value classes), A3 (the exception model) and A4 (lazy seqs). A5 and A2 were written on
;; 3c0c9d39, before A3 and A4; the source maps on 54bb8b91. Each deftest pins one interaction the merges carried.
;; Operands go through `id` so no compile-time fold sees a constant.

(defn- id [x] x)

(defn- thrown
  "the value f throws, or :no-throw"
  [f]
  (try (f) :no-throw (catch :default e e)))

(defn- cls [f] (:vs-type (thrown f)))

(def vx 10)
(defn add3 [a b c] (+ a b c))

(deftest a-var-and-an-exact-number-key-apart
  ;; A5 keyed a var [1][0x05][name] and A2 an exact number [1][0x05][class][bytes]: one prefix, two classes. The var
  ;; key is 0x06 since the collation; each key reads back as the value that made it
  (let [m {(id #'vx) :var (id 1/2) :ratio (id 2N) :bigint (id 1.5M) :bigdec}]
    (is (= :var (get m #'vx)))
    (is (= :ratio (get m 1/2)))
    (is (= :bigint (get m 2N)))
    (is (= :bigdec (get m 1.5M)))
    (is (= 4 (count m)))
    (is (= #{#'vx 1/2 2N 1.5M} (set (keys m)))))
  (testing "a var key reads back as the var, deref and all"
    (is (var? (first (keys {(id #'vx) 1}))))
    (is (= 10 @(first (keys {(id #'vx) 1})))))
  (testing "a string led by either prefix byte keys as the string"
    (is (= [(str (char 5) "a")] (vec (keys {(id (str (char 5) "a")) 1}))))
    (is (= [(str (char 6) "a")] (vec (keys {(id (str (char 6) "a")) 1}))))
    (is (string? (first (keys {(id (str (char 6) "collate-a5a2smap-test/vx")) 1}))))))

(deftest the-printer-has-both-lanes-arms
  ;; print-scalar: A5's var and namespace arms beside A2's exact-number and Double / Long arms
  (is (= "[#'collate-a5a2smap-test/vx 1/2 2N 1.5M 1.0]" (pr-str (id [#'vx 1/2 2N 1.5M 1.0]))))
  (is (= "#'collate-a5a2smap-test/vx 1/2" (str (id #'vx) " " (id 1/2)))))

(deftest a-var-applies-over-a-lazy-coll
  ;; A4's lazy apply (prog-h-hof-lzapply, prog-h-hof-applyv) and A5's Var.applyTo: the var is deref'd on every path.
  ;; A var of a VARIADIC fn called with four or more args walls on A5's own tip too (MEASURED on its landing
  ;; e71d884c: `((id #'sum*) 1 2 3 4)` an ArityException) — A5's, not pinned here
  (is (= 3 (apply (id #'add3) (range 3))))
  (is (= 4 (apply (id #'add3) 1 (map inc (range 2)))))
  (is (= 6 (apply (id #'add3) 1 2 (lazy-seq [3]))))
  (is (= 3 (apply (id #'add3) [0 1 2])))
  (is (= 6 (apply (id #'add3) 1 2 [3]))))

(deftest a3-raises-keep-a5-metadata
  ;; the core.vs resolutions: each keeps A3's classed refusal and A5's metadata rule
  (testing "deref"
    (is (= 10 (deref (id #'vx))))
    (is (= "java.lang.ClassCastException" (cls #(deref (id {:a 1}))))))
  (testing "pop"
    (is (= {:m 1} (meta (pop (with-meta (id '(1)) {:m 1})))))
    (is (= "java.lang.IllegalStateException" (cls #(pop (id '())))))
    (is (= "java.lang.ClassCastException" (cls #(pop (id #{1}))))))
  (testing "select-keys"
    (is (= {:m 1} (meta (select-keys (with-meta (id {:a 1 :b 2}) {:m 1}) [:a]))))
    (is (= {0 :x 2 :z} (select-keys (id [:x :y :z]) [0 2]))))
  (testing "subvec"
    (is (nil? (meta (subvec (with-meta (id [1 2 3]) {:m 1}) 0))))
    (is (= [2 3] (subvec (id [1 2 3]) 1)))
    (is (= "java.lang.ClassCastException" (cls #(subvec (id '(1 2)) 0))))))

(deftest metadata-rides-on-the-tower
  (is (= {:a 1} (meta (with-meta (id [1/2 2N]) {:a 1}))))
  (is (= [1/2 2N] (with-meta (id [1/2 2N]) {:a 1})))
  (is (= 3/2 (reduce + (id [1/2 1/2 1/2])))))

(deftest a2-bit-operations-raise-a3-classes
  ;; A2's operand read (bitl) took nil as the raw word only; nil as the NIL block reached the class refusal, and A3's
  ;; catch by class made that IllegalArgumentException observable (A2's own pin, (catch NullPointerException …),
  ;; caught any throw before A3)
  (is (= "java.lang.NullPointerException" (cls #(bit-set (id nil) 1))))
  (is (= "java.lang.NullPointerException" (cls #(bit-and nil 1))))
  (is (= :npe (try (bit-not nil) (catch NullPointerException _ :npe))))
  (is (= "java.lang.IllegalArgumentException" (cls #(bit-and (id 1.5) 1)))))

(deftest a-routed-core-fns-var
  ;; A2 reads a user namespace's `>` as the tower's (vs.core/num-gt), A1 its `count` in chars: a core fn's var derefs
  ;; to the value its bare name reads as, and keeps its own name
  (is (identical? > @#'clojure.core/>))
  (is (identical? > (var-get #'>)))
  (is (identical? count @#'count))
  (is (= "#'clojure.core/>" (str #'clojure.core/>)))
  (is (true? (@#'> 2 1)))
  (is (= 2 (@#'count "ab"))))

(deftest a-set-is-a-flagged-map-root
  ;; rt-set? read the flag byte (+517) of any value: a short string's lies past its block, in whatever followed it
  (is (= [nil] (vector (empty (id "abc")))))
  (is (= [nil] (vector (empty "xyz"))))
  (is (= [nil] (vector (empty "xyz"))))
  (is (= #{} (empty #{1})))
  (is (false? (set? (id "abc")))))

(deftest a-range-of-doubles-is-chunked
  ;; A2's tower range answers the SEQ-marked builder A4's Long generator answers
  (is (chunked-seq? (range 0 1.0 0.1)))
  (is (chunked-seq? (range 0 3)))
  (is (= [0 0.25 0.5 0.75] (vec (range 0 1 0.25))))
  (is (= [1/2 3/2 5/2] (vec (range 1/2 3))))
  (testing "an empty range of doubles is the empty list, Clojure's EmptyList"
    (is (= (class '()) (class (range (id 0.0) 0.0))))
    (is (= () (range 0.0 (id 0.0))))
    (is (nil? (seq (range 1.5 (id 0.5)))))))

(deftest a-sorted-map-of-longs-scans-no-keys
  ;; A2's sorted root finds a number by `compare`: a number absent under its own key was answered by decoding and
  ;; comparing EVERY stored key, on each insert and each absent read — slab a compiled program never frees. A Long
  ;; scans only when the root holds a number that is not a Long (program-runtime's flag bit 0x80)
  (testing "the stored key that compares 0 still answers, across kinds and through a transient"
    (is (= :a (get (sorted-map (id 1.0) :a) 1)))
    (is (= :a (get (sorted-map (id 1) :a) 1.0)))
    (is (contains? (sorted-set (id 1.0)) 1))
    (is (= [1.0] (vec (keys (assoc (sorted-map (id 1.0) :a) 1 :b)))))
    (is (= [:b] (vec (vals (assoc (sorted-map (id 1.0) :a) 1 :b)))))
    (is (= [2.0M] (vec (keys (assoc (sorted-map (id 2.0M) :a) 2 :b)))))
    (is (= [1.0 3] (vec (keys (assoc (assoc (sorted-map (id 3) :c) 1.0 :a) 1 :b)))))
    (is (= [1.0] (vec (conj (sorted-set (id 1.0)) 1))))
    (is (= [1.0 2] (vec (keys (into (sorted-map) [[(id 1.0) :a] [1 :b] [2 :c]])))))
    (let [t (persistent! (assoc! (transient (sorted-map)) (id 1.0) :a))]
      (is (= :a (get t 1)))
      (is (= [1.0] (vec (keys (assoc t 1 :b)))))))
  (testing "600 Long keys cost what a hash map's do (MEASURED before: 21,840 pages; main 96)"
    (let [p0 (vs.core/rt-memory-pages)
          m (reduce (fn [m n] (assoc m n (contains? m n))) (sorted-map) (range (id 600)))
          p1 (vs.core/rt-memory-pages)]
      (is (= 600 (count m)))
      (is (= [0 1 2] (vec (take 3 (keys m)))))
      (is (< (- p1 p0) 1000)))))
