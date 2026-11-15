;; vs-test-timeout: 600
;; work: L15 host-interop · constraint: C8
;; Clojure citation: clojure.core/slurp takes :encoding, clojure.core/spit takes :append and :encoding; the compiled
;; path lowers them to vs.interop/-slurp / -spit (vs/src/vs/analyzer.vs java-io-form, interop.vs). The REPL path must
;; answer the same values (vs.repl.embed composes vs.interop and clojure.java.io). Before (8f9b319): `Unable to resolve
;; symbol: vs.interop/-slurp in this context`.
(ns ^{:vs/repl true} hi-repl-io-test
  "L15 C8: on the REPL path (spit f x :append true) appends and (slurp f :encoding \"UTF-8\") decodes."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- ev [s] (try (eval (read-string s)) (catch :default e [:threw (ex-message e)])))

(deftest hi-c8-slurp-spit-options-repl
  (testing "spit :append appends, slurp :encoding decodes"
    (is (= "xy" (ev "(do (spit \"hi_l15_ap.txt\" \"x\") (spit \"hi_l15_ap.txt\" \"y\" :append true) (slurp \"hi_l15_ap.txt\"))")))
    (is (= "xy" (ev "(slurp \"hi_l15_ap.txt\" :encoding \"UTF-8\")")))
    (.delete (java.io.File. "hi_l15_ap.txt"))))
