;; gaps: none · constraints: L17/C5
;; A library that reads Java statics while it LOADS gets their values: the launcher composes the Java layer (the class files the
;; libraries' spellings name) BEFORE the libraries, not after (scripts/vs-wasm-leg, "the Java layer first"). MEASURED before (landed builder
;; 459e9d46, c28): test.check's generators.cljc `(def byte (fmap core/byte (choose Byte/MIN_VALUE Byte/MAX_VALUE)))` ran with
;; java.lang.Byte composed after it — the var read unbound, `(long <it>)` threw ClassCastException "class java.lang.Object cannot be cast
;; to class java.lang.Number" (cljs/test_check_test.cljs, form 547). The JVM answers every assertion below.
(ns java-static-load-test
  (:require [clojure.test :refer [deftest is]]
            [java-static-load-lib :as lib]))

(deftest statics-read-at-load
  (is (= -128 lib/lo))
  (is (= 127 lib/hi))
  (is (= 9223372036854775807 lib/mx))
  (is (= ##Inf lib/pos-inf))
  (is (NaN? lib/nan))
  (is (NaN? lib/fnan))
  (is (= 255 lib/width)))
