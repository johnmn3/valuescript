(ns wxc-core-ops-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-2 F4 (FIXES-dfound.md): the core ops of a function the emitter frames in wxc — its body builds a
;; collection and the uni frame declines it (here a host-field set!, kept off the run path) — call vs.core by name.
;; Before the fix they lowered to the kernel readers with the kernel layout's funcidx: the keyword lookup called
;; h.n1 — a module wasmtime refuses (`type mismatch`) that the link carried, WALLED here as an invalid module — and
;; an int key called h.n0 (host.construct-0); the readers were partial (count of a string 0, first of a string trap).

(defn wxc-get [req]
  (let [body (:body req)]
    (when (:poke req) (set! (.-x body) 1))
    {:body body :n (:n req) :c (count (:s req)) :g (get (:v req) 1) :f (first (:v req)) :s (seq (:v req))}))

(deftest wxc-framed-core-ops
  (is (= {:body 5 :n 7 :c 3 :g 20 :f 10 :s [10 20 30]}
         (wxc-get {:body 5 :n 7 :s "abc" :v [10 20 30]}))))
