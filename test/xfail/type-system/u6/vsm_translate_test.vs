;; vs-test-timeout: 120
;; gaps: TS-U6.2
(ns vsm-translate-test
  "U6 step 4 (docs/type-system/U6-vsm-model.md §2.4, §2.6, §7 Q3): VS source → VsM's deep syntax, as EDN terms, by
   vs.toolchain.vsm-translate — in .vs, with VS's own reader and macro expansion, because Clojure's macros are not VS's.
   Where CljM refuses (ansatz doc/clojure-model-contract.md 'Refused forms': :mutable-state, :eval, :try-catch), VsM
   must translate: atoms and swap!, eval, try are what VS programs and the corpus do. A form outside the subset is
   refused BY NAME — a reason keyword and the form — never translated silently and never dropped. Red today:
   src/vs/toolchain/vsm_translate.vs does not exist."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.vsm-translate :as tr]))

(defn- nodes
  "every constructor node of a translated program (§2.4: one vector per constructor, its head a keyword)"
  [t]
  (filter #(and (vector? %) (keyword? (first %))) (tree-seq coll? seq t)))
(defn- heads [t] (set (map first (nodes t))))
(defn- prim-ops [t] (set (keep (fn [n] (when (= :prim (first n)) (second n))) (nodes t))))
(defn- user [form] (tr/translate-form form {:mode :user}))

(deftest a-fn-translates-to-a-lam
  (let [r (user '(fn [x] (+ x 1)))]
    (is (nil? (:refused r)))
    (is (= :lam (first (:entry (:term r)))))
    (is (contains? (prim-ops (:term r)) :add))
    (is (= :user (:mode (:term r))))))

(deftest loop-recur-translates
  (let [t (:term (user '(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))))]
    (is (every? (heads t) [:loop1 :recur1 :if1]))))

(deftest atoms-and-swap-translate
  ;; CljM refuses this as :mutable-state; THE TALLY's cells are what VsM exists to model
  (let [t (:term (user '(fn [] (let [a (atom 0)] (swap! a inc) @a))))]
    (is (some? t))
    (is (every? (prim-ops t) [:atom :swap :deref]))))

(deftest eval-translates-to-evalf
  ;; CljM refuses :eval; PLAN §4.1: the ceiling travels with the call, so eval is a modelled step
  (let [t (:term (user '(fn [f] (eval f))))]
    (is (contains? (heads t) :evalf))))

(deftest try-translates
  (let [t (:term (user '(fn [x] (try (inc x) (catch Exception e 0)))))]
    (is (every? (heads t) [:try1]))))

(deftest a-lang-namespace-translates-in-lang-mode
  ;; every corpus file is {:vs/lang true} (docs/semantics.md:6-20): its definitions are modelled with JS numbers
  ;; vs.core/-atom? (core.vs:3528) calls js/kr.runtime_atom_p, a host primitive: refused by name or translated, never
  ;; neither; translated, it is in lang mode
  (let [r (tr/translate-def 'vs.core/-atom?)]
    (is (= 1 (count (filter some? [(:term r) (:refused r)]))))
    (when (:term r) (is (= :lang (:mode (:term r)))))))

(deftest a-corpus-def-translates-from-its-record
  ;; the source span is read from records/<ns>/<name>/record (source, span), not searched for in the text
  ;; vs.core/smoke-c is core.vs:385, (defn smoke-c [] 42); its record is records/vs.core/smoke-c/record
  (let [r (tr/translate-def 'vs.core/smoke-c)]
    (is (some? (:term r)))
    (is (= "src/vs/core.vs" (:source r)))
    (is (= :lang (:mode (:term r))))))

;; ── NEGATIVE: refused by name
(deftest interop-is-refused-by-name
  (let [r (user '(fn [s] (.length s)))]
    (is (nil? (:term r)))
    (is (= :interop (get-in r [:refused :reason])))
    (is (some? (get-in r [:refused :form])))))

(deftest spawn-is-refused-by-name
  ;; concurrency is outside the model in this unit (§2.2, §7 Q8)
  (is (= :spawn (get-in (user '(fn [] @(future 1))) [:refused :reason]))))

(deftest no-refusal-is-silent
  (doseq [f '[(fn [s] (.length s)) (fn [] @(future 1)) (fn [x] (java.util.UUID/randomUUID))]]
    (let [r (user f)]
      (testing (pr-str f)
        (is (= 1 (count (filter some? [(:term r) (:refused r)]))) "exactly one of :term and :refused")
        (when (:refused r) (is (keyword? (get-in r [:refused :reason]))))))))
