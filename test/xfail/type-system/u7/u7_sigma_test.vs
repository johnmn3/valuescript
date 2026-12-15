;; vs-test-timeout: 300
;; gaps: TS-U7.8
(ns u7-sigma-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md step 9): the σ resource. A counted loop's certificate carries a σ
   bound (σ v1 of docs/metering.md: S0 operator weights plus the S2 entry fee, over the definition's module) that the
   checker accepts, and the metered σ count of a call is at most the bound at two sizes. Red today: there is no σ
   counter in the tree — the injector vs.toolchain.meter is named (src/vs/meter/schedule.vs:41) but not written, and
   no host reads wasmtime's fuel — and vs.cost does not exist. Until the counter exists a declared ^{:sigma …} is
   refused by name (:no-sigma-counter), which the last deftest pins the other way round: once it exists, it is not."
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
  ;; the claim is the certificate's own σ bound, each term rounded up: it holds by construction, so the only refusal
  ;; left is the missing counter's
  (let [sb (:sigma (check/check (check/cert-of #'long-add)))
        up (fn [[num den]] (quot (+ num (dec den)) den))
        form (list '<= (list '+ (up (:const sb)) (list '* (up (get (:coef sb) "n")) 'n)))
        e (try (eval (list 'defn (with-meta 'sig-add {:sigma (list 'quote form)}) '[n]
                           '(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc))))
               nil (catch Exception e e))]
    (is (nil? e) (pr-str (ex-data e)))))
