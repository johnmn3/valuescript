(ns fin-u7-cljs-arrays-test
    "UP1 finish, units 7 and 13 in the CLJS dialect. The core's make-array / int-array / object-array answer Java arrays
   (unit 7: no vector?); in a CLJS namespace vs.cljs reads them as the JavaScript arrays ClojureScript's are — alength,
   aget, aset, array?, .-length, js->clj (vs.cljs -js-arr?). An ex-info, a typed value since unit 13 (no map?), is a
   js/Error (vs.cljs error?). MEASURED on bake 14 before: core_async_test.cljs's RingBuffer read (alength (make-array
   2)) as nil and threw NullPointerException (green at BASE)."
    (:require [clojure.test :refer [deftest is]]))

(deftest the-core-arrays-are-js-arrays
         (let [a (make-array 3) b (int-array 2) c (object-array [1 2])]
              (is (= [3 2 2] [(alength a) (alength b) (alength c)]))
              (is (= [3 2] [(.-length a) (.-length c)]))
              (aset a 1 :x)
              (is (= [nil :x nil] [(aget a 0) (aget a 1) (aget a 2)]))
              (is (= [0 0] [(aget b 0) (aget b 1)]))
              (is (= [true true true] [(array? a) (array? b) (array? c)]))
              (is (= [1 2] (js->clj c)))))

(deftest an-ex-info-is-an-error
         (is (instance? js/Error (ex-info "x" {})))
         (is (= "x" (try (throw (ex-info "x" {:a 1})) (catch js/Error e (ex-message e))))))
