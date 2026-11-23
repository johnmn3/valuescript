;; gaps: HOT-2 · constraints: EM0/C8
;; A CLJS deftype with no ^:mutable field and no host block is one struct block since L20 HOT-2. Its fields read through
;; vs.cljs as a typed map's do: (.-f x) its value (a reify held in one keeps its protocol dispatch), (js-in "f" x) true.
;; MEASURED on L20's gen-2 (d0c7a976, 2026-10-18 ET) before vs.cljs's -props-map? took the struct genus: (.-val pb) and
;; (.-handler pb) answered nil while (get pb :handler) answered the reify — core.async's PutBox, so core_async_test.cljs
;; walled on a parked put met by a take! ("No implementation of method: :active?"). ClojureScript compiles a field to an
;; own property, so each assertion is its answer.
(ns cljs-struct-fields-test
    (:require [clojure.test :refer [deftest is]]
              [cljs.core.async.impl.protocols :as impl]))

(defn handler [f] (reify impl/Handler (active? [_] true) (blockable? [_] true) (commit [_] f)))
(deftype PB [handler val])

(deftest a-struct-deftypes-fields-read-through-vs-cljs
         (let [h (handler identity)
               pb (PB. h :v)]
              (is (= :v (.-val pb)))
              (is (identical? h (.-handler pb)))
              (is (= true (impl/active? (.-handler pb))))
              (is (= true (js-in "val" pb)))))
