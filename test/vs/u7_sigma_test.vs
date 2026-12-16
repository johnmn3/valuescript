;; vs-test-timeout: 300
(ns ^{:vs/repl true} u7-sigma-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §3 step 9, §7 Q1): the σ resource. A counted loop's certificate
   carries a σ bound (σ v1 of docs/metering.md: S0 operator weights plus the S2 entry fee, over the definition's module)
   that the checker accepts, and the metered σ count of a call is at most the bound at two sizes. The namespace asks for
   certificates, so long-add's bounds σ and its module is metered (vs.toolchain.meter, the counter written in unit 7);
   a declared ^{:sigma …} at its own bound compiles.

   Green 2026-12-16 on the probe pair pmt4 (ts/unit-7 cc6e40182ee), 8 passed. It was red until the namespace's request
   for certificates reached the analyzer (cost-form-text, bd70f338e86: cert-of #'long-add had been nil), and the
   namespace carries :vs/repl because the second test evals."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [vs.cost.pin :as pin]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))

(deftest a-sigma-bound-is-certified-and-pinned
  (let [cert (check/cert-of #'long-add)
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (some #(str/starts-with? % "cost bound sigma ") (str/split-lines cert)))
    (is (pos? (first (get (:coef (:sigma r)) "n"))) "σ grows with the loop's count")
    (doseq [n [1000 100000]]
      (let [p (pin/pin-sigma! cert long-add [n])]
        (is (:ok p) (pr-str p))
        (is (pos? (:measured p)))))))

(deftest a-sigma-claim-compiles-once-the-counter-exists
  ;; the claim is the certificate's own σ bound, each term rounded up: it holds by construction, and the counter it
  ;; needs is the thread's meter word (vs.toolchain.meter), so it compiles
  (let [sb (:sigma (check/check (check/cert-of #'long-add)))
        up (fn [[num den]] (quot (+ num (dec den)) den))
        form (list '<= (list '+ (up (:const sb)) (list '* (up (get (:coef sb) "n")) 'n)))
        e (try (eval (list 'defn (with-meta 'sig-add {:sigma (list 'quote form)}) '[n]
                           '(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc))))
               nil (catch Exception e e))]
    (is (nil? e) (pr-str (ex-data e)))))
