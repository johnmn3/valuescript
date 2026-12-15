;; vs-test-timeout: 300
;; gaps: TS-U7.1 TS-U7.5
(ns u7-no-claim-never-refused-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.2; PLAN §4 \"Never refuse a program\"): a definition whose bound
   cannot be inferred COMPILES with no claim — its certificate says why (`cost none <reason> <node>`) and that
   certificate checks — and is refused only when it DECLARES a claim. Recursion that allocates (v1 has no rule for it,
   R12) and a call through resolve (Any, R11) give no bound; a recursion that allocates nothing solves at zero and proves
   ^:no-alloc. Red today: the analyzer's claim hook and vs.cost.check do not exist (step 5)."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn build [n] (if (< n 1) [] (conj (build (dec n)) n)))
(defn by-name [x] ((resolve 'clojure.core/inc) x))
(defn ^:no-alloc down [n] (if (< n 1) 0 (down (dec n))))

(defn- none-line [cert] (first (filter #(str/starts-with? % "cost none ") (str/split-lines cert))))
(defn- refusal [form] (:vs.cost/refused (ex-data (try (eval form) nil (catch Exception e e)))))

(deftest an-unboundable-defn-compiles-and-runs
  (is (= [1 2 3] (build 3)))
  (let [cert (check/cert-of #'build)]
    (is (str/starts-with? (none-line cert) "cost none :recursion"))
    (is (:ok (check/check cert)) "a none certificate is a valid certificate")))

(deftest a-declared-claim-it-cannot-infer-is-refused
  (let [r (refusal '(defn ^{:alloc '(<= (* 100 n))} build2 [n] (if (< n 1) [] (conj (build2 (dec n)) n))))]
    (is (= :recursion (:why r)))
    (is (= :alloc (first (:claim r))))))

(deftest a-dynamic-call-is-any-not-an-error
  (is (= 2 (by-name 1)))
  (is (str/starts-with? (none-line (check/cert-of #'by-name)) "cost none :any")))

(deftest a-zero-cost-recursion-is-no-alloc
  (is (= 0 (down 50)))
  (let [r (check/check (check/cert-of #'down))]
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)))))
