;; work: L15 host-interop · constraint: C9, gap G9
;; Clojure citation: clojure.core/slurp (f & opts) -- :encoding; spit (f content & options) -- :append, :encoding; the
;; deprecated positional (slurp f "utf-16") is a map-destructuring error: IllegalArgumentException "No value supplied
;; for key: utf-16". Self-contained: the test writes its own file into the preopened cwd and removes it (no fixture).
;; Replaces HI-G8-04, HI-G9-04/05 (fixture-gated: "0 passed, 0 failed").
(ns hi-slurp-spit-options-test
  "L15 C9: spit :append, slurp :encoding, and Clojure's rejection of the positional encoding."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [g] (try (g) (catch :default e [:threw (ex-message e)])))

(deftest hi-c9-spit-append-slurp-encoding
  (testing "append, then the encoding option, then a plain spit truncates"
    (is (= "xy" (do (spit "hi_l15_ap2.txt" "x") (spit "hi_l15_ap2.txt" "y" :append true) (slurp "hi_l15_ap2.txt"))))
    (is (= "xy" (slurp "hi_l15_ap2.txt" :encoding "UTF-8")))
    (is (= "x" (do (spit "hi_l15_ap2.txt" "x") (slurp "hi_l15_ap2.txt"))))
    (.delete (java.io.File. "hi_l15_ap2.txt"))))

(deftest hi-c9-positional-encoding-rejected-as-clojure
  (testing "(slurp f \"utf-16\") is Clojure's 'No value supplied for key'"
    (spit "hi_l15_ap3.txt" "x")
    (let [r (caught (fn [] (slurp "hi_l15_ap3.txt" "utf-16")))]
      (is (and (vector? r) (re-find #"No value supplied for key: utf-16" (str (second r)))) (pr-str r)))
    (.delete (java.io.File. "hi_l15_ap3.txt"))))
