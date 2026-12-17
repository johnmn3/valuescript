;; vs-test-timeout: 600
;; gaps: TS-U6.2 TS-U6.9
(ns vsm-node-test
  "U6 §3 step 10a: the analyzer's node of a definition as the form vs.vsm.translate reads (vs.vsm.node). The analyzer
   expands every macro and resolves every name, as the compiler compiles the form; vs.vsm.node writes the node as
   special forms; the translator reads that. Checked by the differential: each row's compiled fn beside the model's
   translation of the node of the same source (:model-form), on vs.vsm.check's rows. NEGATIVE: a node the model has
   no form for is refused by name, never translated silently."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.vsm.check :as chk]
            [vs.vsm.node :as node]
            [vs.vsm.translate :as tr]))

(def ^:private user-ns "vsm.node.user")

(defn- form-of
  ([src] (node/form-of src user-ns {} []))
  ([src aliases] (node/form-of src user-ns aliases [])))

(defn- leaves [x] (if (coll? x) (mapcat leaves x) [x]))

(defn- names [x] (set (map str (filter symbol? (leaves x)))))

(deftest a-macro-is-expanded-by-the-analyzer
  (let [f (form-of "(fn [x] (when (pos? x) (cond (= x 1) :one :else (inc x))))")]
    (is (= 'fn* (first f)) (pr-str f))
    (is (not (contains? (names f) "when")) (pr-str f))
    (is (not (contains? (names f) "cond")) (pr-str f))))

(deftest a-name-is-resolved-by-the-analyzer
  (let [f (form-of "(fn [s] (str/join \",\" [s s]))" {"str" "clojure.string"})]
    (is (contains? (names f) "clojure.string/join") (pr-str f))))

(deftest a-long-past-i32-is-its-literal
  ;; the analyzer writes it (vs.core/rt-lng-bits hi lo) in a user namespace (analyzer.vs num-literal-node)
  (let [f (form-of "(fn [x] (+ x 9223372036854775807))")]
    (is (some #(= 9223372036854775807 %) (leaves f)) (pr-str f))
    (is (not (contains? (names f) "vs.core/rt-lng-bits")) (pr-str f))))

(deftest a-defs-self-call-is-its-var
  ;; macros.vs defn-core names the fn after the def; the self-call reads as the var, as the source path reads it
  (let [f (form-of "(defn fact [n] (if (zero? n) 1 (* n (fact (dec n)))))")]
    (is (= 'def (first f)) (pr-str f))
    (is (= 'fn* (first (nth f 2))) (pr-str f))
    (is (not (symbol? (second (nth f 2)))) "the def's own fn is written without its name")))

(deftest the-node-translates
  (doseq [src ["(fn [x y] (+ x y))"
               "(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))"
               "(fn [x] (let [v [x x]] (count v)))"
               "(fn [x] (when (pos? x) (cond (= x 1) :one :else (inc x))))"]]
    (let [r (tr/translate-form (form-of src))]
      (is (some? (:term r)) (str src " → " (pr-str (:refused r)))))))

(deftest the-str-door-and-the-literal-rows-are-their-forms
  ;; analyzer.vs sd-str-form writes (str a b) as its door, bound first unless both operands are symbols; a map or set
  ;; literal is its row's call over the items (lu-literal-form: rt-kvmap-own, rt-setof-own)
  (testing "the str door, operands bound"
    (let [f (form-of "(fn [x] (str \"a\" x))")]
      (is (contains? (names f) "clojure.core/str") (pr-str f))
      (is (not (contains? (names f) "vs.core/rt-str2-door")) (pr-str f))))
  (testing "the str door, two symbols"
    (is (not (contains? (names (form-of "(fn [x y] (str x y))")) "vs.core/rt-str2-door"))))
  (testing "a map literal"
    (is (not (contains? (names (form-of "(fn [x] {:a x :b/c 2})")) "vs.core/rt-kvmap-own"))))
  (doseq [src ["(fn [x] (str \"a\" x))" "(fn [x y] (str x y))" "(fn [x] {:a x :b/c 2})" "(fn [x] #{x 1})"]]
    (let [r (tr/translate-form (form-of src))]
      (is (some? (:term r)) (str src " → " (pr-str (:refused r)))))))

(deftest a-node-with-no-form-is-refused-by-name
  (testing "try"
    (is (= :catch-class (get-in (tr/translate-form (form-of "(fn [x] (try (quot 1 x) (catch Exception e 0)))"))
                                [:refused :reason]))))
  (testing "letfn"
    (is (= :letfn (get-in (tr/translate-form (form-of "(fn [x] (letfn [(g [y] (inc y))] (g x)))"))
                          [:refused :reason])))))

;; the differential over the node: the compiled fn beside the model's translation of the node of the same source
(def rows
  [{:fn (fn [x y] (+ x y)) :form '(fn [x y] (+ x y)) :model-form (form-of "(fn [x y] (+ x y))")
    :params '[[x :long] [y :long]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
    :form '(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
    :model-form (form-of "(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))")
    :params '[[n :small-nat]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [x] (let [v [x x]] (count v))) :form '(fn [x] (let [v [x x]] (count v)))
    :model-form (form-of "(fn [x] (let [v [x x]] (count v)))")
    :params '[[x :long]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [x] (when (pos? x) (cond (= x 1) :one :else (inc x))))
    :form '(fn [x] (when (pos? x) (cond (= x 1) :one :else (inc x))))
    :model-form (form-of "(fn [x] (when (pos? x) (cond (= x 1) :one :else (inc x))))")
    :params '[[x :long]] :runs 20 :max-no-claim 0.0}])

(deftest the-check-agrees-on-the-node
  (let [c (chk/check-rows rows)]
    (println (chk/verdict-line c))
    (is (= (count rows) (:rows c)))
    (is (pos? (:agree c)))
    (is (= 0 (:model-bug c)) (pr-str (:model-bugs c)))
    (is (= 0 (:cost-bug c)) (pr-str (:cost-bugs c)))
    (is (empty? (:over-no-claim c)) (pr-str (:no-claims c)))))

(deftest a-mutant-model-of-the-node-is-caught
  (let [c (chk/check-rows (mapv #(assoc % :mutant :add-off-by-one) (take 1 rows)))]
    (is (pos? (:model-bug c)))))
