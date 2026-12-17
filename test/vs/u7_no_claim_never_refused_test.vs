;; vs-test-timeout: 300
(ns ^{:vs/repl true} u7-no-claim-never-refused-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.2; PLAN §4 \"Never refuse a program\"): a definition whose bound
   cannot be inferred COMPILES with no claim — its certificate says why (`cost none <reason> <node>`) and that
   certificate checks — and is refused only when it DECLARES a claim. Recursion that allocates (v1 has no rule for it,
   R12) and a call through resolve (Any, R11) give no bound; a recursion that allocates nothing solves at zero and proves
   ^:no-alloc. The namespace carries :vs/repl because the refusals are evals, and a refusal's data is the compile
   failure's cause's (vs.repl.session/compiler-exception).

   `down` passes (dec n) to itself: each n past 65,535 is boxed on its way into the call (S7). MEASURED 2026-12-16 on
   the probe pair pmt4 (ts/unit-7 cc6e40182ee): 68,899 blocks at n = 100,000 (its let-bound twin down3) — so its
   ^:no-alloc is refused, and the zero-cost recursion is `settle`, whose argument is never a number.

   Green on the probe pair pmt6 (ts/unit-7 b32915a4f3a, byform 0de2ab7cfb2f7f65): 12 passed, 0 failed, 2026-12-16 6:03 PM
   ET; on pmt5 (8b9dca7a614) it read 10 passed, 2 failed, the two the self call's vector result as conj receiver."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn build [n] (if (< n 1) [] (conj (build (dec n)) n)))
(defn by-name [x] ((resolve 'clojure.core/inc) x))
(defn ^:no-alloc settle [done?] (if done? 0 (settle true)))

(defn- none-line [cert] (first (filter #(str/starts-with? % "cost none ") (str/split-lines cert))))
(defn- refusal [form] (:vs.cost/refused (ex-data (ex-cause (try (eval form) nil (catch Exception e e))))))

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
  (is (= 0 (settle false)))
  (let [r (check/check (check/cert-of #'settle))]
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)))))

(deftest a-recursion-that-boxes-its-argument-is-refused-no-alloc
  (let [r (refusal '(defn ^:no-alloc down [n] (if (< n 1) 0 (down (dec n)))))]
    (is (some? r) "(dec n) past 65,535 is boxed into each call: the claim must be refused, not compiled")
    (is (= :no-alloc (:claim r)))))
