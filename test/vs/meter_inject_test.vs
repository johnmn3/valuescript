;; vs-test-timeout: 120
(ns meter-inject-test
  "Type-system unit 7 step 9 (docs/type-system/U7-cost-certificates.md §7 Q1): vs.toolchain.meter, σ v1's injector
   (docs/metering.md), over modules written here byte by byte. The blocks and fees v1 cuts (profile); the metered
   module's import `k.mc` of a type it adds, and the charge `i32.const <fee> · call k.mc · drop` before the block it
   pays for; what it refuses by name."
  (:require [vs.toolchain.meter :as m]
            [clojure.test :refer [deftest is]]))

;; (module (func (result i32) i32.const 1 i32.const 2 i32.add))
(def add3
  [0 97 115 109 1 0 0 0
   1 5 1 96 0 1 127                ;; types: () -> i32
   3 2 1 0                         ;; one function of type 0
   10 9 1 7 0 65 1 65 2 106 11])   ;; its body: no locals, i32.const 1, i32.const 2, i32.add, end

(defn- has-run? [bs xs]            ;; xs appears in bs, contiguous
  (boolean (some (fn [i] (= xs (subvec bs i (+ i (count xs))))) (range (inc (- (count bs) (count xs)))))))

(deftest one-block-one-charge
  (is (= [[[4 0]]] (m/profile add3)) "two consts and an add at 1 each, `end` at 0, and S2's entry fee 1")
  (let [out (m/inject add3)]
    (is (vector? out))
    (is (= [0 97 115 109 1 0 0 0] (subvec out 0 8)) "still a wasm module")
    (is (has-run? out [96 1 127 1 127]) "the type (i32) -> i32 the charge needs, added")
    (is (has-run? out [2 8 1 1 107 2 109 99 0 1]) "an import section of one entry: k.mc, a function of type 1")
    (is (has-run? out [65 4 16 0 26 65 1 65 2 106 11])
        "i32.const 4 · call 0 (k.mc, the one import) · drop, then the body as it was")
    (is (= (+ (count add3) 5 10 5) (count out)) "the type's 5 bytes, the import section's 10, the charge's 5")))

(deftest a-zero-fee-block-gets-no-charge
  ;; (func (result i32) i32.const 7 return): `return` closes the first block (the const 1, `return` 0 in S0 v1, the
  ;; entry 1); the `end` after it is a block of fee 0, which gets no charge
  (let [ret (-> (subvec add3 0 19) (into [10 7 1 5 0 65 7 15 11]))]
    (is (= [[[2 0] [0 0]]] (m/profile ret)))
    (is (has-run? (m/inject ret) [65 2 16 0 26 65 7 15 11]) "one charge, before the first block")))

(deftest what-it-refuses-by-name
  (let [refused (fn [bs] (:vs.meter/refused (ex-data (try (m/inject bs) nil (catch :default e e)))))]
    (is (some? (refused [1 2 3])) "not a wasm module")
    (is (some? (refused [0 97 115 109 1 0 0 0])) "no type section")))
