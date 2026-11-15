;; Minimal thread-future test — wasm-leg port of test_future.vs.
;; Uses vs.thread/thread-future + thread-join (no @ deref on this leg).
(ns test-future-wasm (:require [vs.thread :as th]))

;; Test 1: single future returning a value
(println "--- Test 1: single future ---")
(def f1 (th/thread-future (fn [] 42)))
(println "f1 created")
(println "f1 =" (th/thread-join f1))

;; Test 2: single future with closure capture
(println "--- Test 2: future with capture ---")
(let [x 100]
  (def f2 (th/thread-future (fn [] (+ x 1)))))
(println "f2 =" (th/thread-join f2))

;; Test 3: two futures sequentially
(println "--- Test 3: two futures sequential deref ---")
(def f3 (th/thread-future (fn [] "hello")))
(def f4 (th/thread-future (fn [] "world")))
(println "f3 =" (th/thread-join f3))
(println "f4 =" (th/thread-join f4))

;; Test 4: two futures with closure captures
(println "--- Test 4: two futures with captures ---")
(let [a 10 b 20]
  (def f5 (th/thread-future (fn [] (+ a 1))))
  (def f6 (th/thread-future (fn [] (+ b 2)))))
(println "f5 =" (th/thread-join f5))
(println "f6 =" (th/thread-join f6))

(println "--- Done ---")
