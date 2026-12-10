(ns k6-letfn-multi-arity-test
  (:require [clojure.test :refer [deftest is]]))

;; A letfn spec in fn's multi-arity shape, (f ([x] …) ([x y] …)), is valid Clojure. analyzer.vs vs-letfn-core lowers it
;; as let-bound fns (cljs-letfn-form). MEASURED before (2026-12-09 ~5:53 PM ET): compojure.core/make-context's
;; (letfn [(handler ([request] …) ([request respond raise] …))] …) stopped usermanager's session at form 1966,
;; "unsupported form letfn".

(defn make-handler [k]
  (letfn [(handler
            ([request] (handler request identity identity))
            ([request respond raise] (respond [k request])))]
    handler))

(deftest a-multi-arity-spec-calls-each-arity
  (is (= [:a 1] ((make-handler :a) 1)))
  (is (= [:b 2] ((make-handler :b) 2 identity identity))))

(deftest a-multi-arity-spec-beside-a-plain-one
  (is (= 7 (letfn [(add ([x] (add x 1)) ([x y] (+ x y)))
                   (twice [x] (add (add x) 1))]
             (+ (twice 2) (add 2 1))))))
