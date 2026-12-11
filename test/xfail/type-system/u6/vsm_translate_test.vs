;; vs-test-timeout: 120
;; gaps: TS-U6.2
(ns vsm-translate-test
  "U6 step 5 (docs/type-system/U6-vsm-model.md §2.6, §7 Q1): a form, or a recorded definition, → VsM's deep syntax, by
   vs.vsm.translate, in .vs, over the analyzer's node for the form (step 10 puts it in the analyzer). Where CljM refuses
   (ansatz doc/clojure-model-contract.md 'Refused forms': :mutable-state, :eval, :try-catch), VsM must translate: atoms
   and swap!, eval and try are what VS programs and the corpus do. The answer is in the short form (one vector per
   constructor, its head the constructor's name); vs.vsm.model/term makes the kernel term, which the kernel types as
   VsM.E. Numbers are Clojure/JVM's only (PLAN §9 point 8): the translator does not read the namespace marker and has no
   reason or tag for the marked model; a marked definition translates like any other (unit N removes the marker). A form outside the
   subset is refused BY NAME — a reason keyword and the form — never translated silently and never dropped. Red today:
   src/vs/vsm/ does not exist."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.vsm.kernel :as k]
            [vs.vsm.model :as m]
            [vs.vsm.translate :as tr]))

(defn- nodes
  "every constructor node of a translated program (one vector per constructor, its head a keyword)"
  [t]
  (filter #(and (vector? %) (keyword? (first %))) (tree-seq coll? seq t)))
(defn- heads [t] (set (map first (nodes t))))
(defn- prim-ops [t] (set (keep (fn [n] (when (= :prim (first n)) (second n))) (nodes t))))

(deftest a-fn-translates-to-a-lam
  (let [r (tr/translate-form '(fn [x] (+ x 1)))]
    (is (nil? (:refused r)))
    (is (= :lam (first (:entry (:term r)))))
    (is (contains? (prim-ops (:term r)) :add))
    (is (not (contains? (:term r) :mode)) "Clojure/JVM numbers only: a program carries no mode")))

(deftest loop-recur-translates
  (let [t (:term (tr/translate-form '(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))))]
    (is (every? (heads t) [:loop1 :recur1 :if1]))))

(deftest atoms-and-swap-translate
  ;; CljM refuses this as :mutable-state; THE TALLY's cells are what VsM exists to model
  (let [t (:term (tr/translate-form '(fn [] (let [a (atom 0)] (swap! a inc) @a))))]
    (is (some? t))
    (is (every? (prim-ops t) [:atom :swap :deref]))))

(deftest eval-translates-to-evalf
  ;; CljM refuses :eval; PLAN §4.1: the ceiling travels with the call, so eval is a modelled step
  (is (contains? (heads (:term (tr/translate-form '(fn [f] (eval f))))) :evalf)))

(deftest try-translates
  (is (contains? (heads (:term (tr/translate-form '(fn [x] (try (inc x) (catch Exception e 0)))))) :try1)))

(deftest a-def-translates-from-its-record
  ;; the source is found through records/<ns>/<name>/record: `source`, and the text whose sha256 and length equal its
  ;; `span`. eve.bin/varint-len is vendor/eve/src/eve/bin.cljc:172, a 95-byte span; eve.bin carries no marker
  (let [r (tr/translate-def 'eve.bin/varint-len)]
    (is (nil? (:refused r)) (pr-str (:refused r)))
    (is (= "vendor/eve/src/eve/bin.cljc" (:source r)))
    (is (every? (heads (:term r)) [:loop1 :recur1 :if1]))
    (is (contains? (prim-ops (:term r)) :bit-shift-right))))

(deftest a-term-is-a-kernel-term-of-type-E
  ;; the translator's answer is VsM syntax the kernel types, not an encoding beside it
  (let [entry (:entry (:term (tr/translate-form '(fn [x] (+ x 1)))))
        env (m/env)]
    (is (k/defeq? env [:const "VsM.E" []] (k/infer env (m/term entry))))))

(deftest a-marked-def-carries-no-tag
  ;; vs.core still carries the marker today (unit N removes it); the translator neither refuses nor tags it.
  ;; vs.core/smoke-c is core.vs:385, (defn smoke-c [] 42)
  (let [r (tr/translate-def 'vs.core/smoke-c)]
    (is (some? (:term r)))
    (is (nil? (:refused r)))
    (is (= "src/vs/core.vs" (:source r)))
    (is (not-any? #(contains? (:term r) %) [:mode :lang :marker]) "no mode and no tag for the marked model")))

;; ── NEGATIVE: refused by name

(deftest interop-is-refused-by-name
  (let [r (tr/translate-form '(fn [s] (.length s)))]
    (is (nil? (:term r)))
    (is (= :interop (get-in r [:refused :reason])))
    (is (some? (get-in r [:refused :form])))))

(deftest spawn-is-refused-by-name
  ;; concurrency is outside the model in this unit (§2.3, §7 Q7)
  (is (= :spawn (get-in (tr/translate-form '(fn [] @(future 1))) [:refused :reason]))))

(deftest no-refusal-is-silent
  (doseq [f '[(fn [s] (.length s)) (fn [] @(future 1)) (fn [x] (java.util.UUID/randomUUID))]]
    (let [r (tr/translate-form f)]
      (testing (pr-str f)
        (is (= 1 (count (filter some? [(:term r) (:refused r)]))) "exactly one of :term and :refused")
        (when (:refused r) (is (keyword? (get-in r [:refused :reason]))))))))
