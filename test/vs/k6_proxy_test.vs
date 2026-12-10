(ns k6-proxy-test
  (:require [clojure.test :refer [deftest is]]))

;; proxy expands to reify (vs.macros/proxy-core): each method arity takes `this` first, the superclass constructor's
;; arguments are not evaluated. MEASURED before (usermanager on the default core, THE SESSION):
;; ring.middleware.multipart-params' `(proxy [AbstractFileUpload] [])` stopped the compile,
;; `E 5 2151 2 … Unable to resolve symbol: proxy in this context`.

(deftest a-proxy-answers-its-methods
  (let [p (proxy [Object] []
            (toString [] "proxied"))]
    (is (= "proxied" (.toString p)))))

(deftest a-proxy-with-no-methods-compiles
  (is (some? (proxy [Object] []))))

(deftest a-local-named-proxy-is-a-call
  ;; compojure.core/pre-init binds a local named proxy and calls it
  (let [proxy (fn [x] (* 2 x))]
    (is (= 6 (proxy 3)))))
