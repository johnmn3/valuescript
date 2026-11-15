;; Minimal thread-future test
;; Test 1: single future returning a value
(println "--- Test 1: single future ---")
(def f1 (thread-future (fn [] 42)))
(println "f1 created")
(println "f1 =" @f1)

;; Test 2: single future with closure capture
(println "--- Test 2: future with capture ---")
(let [x 100]
  (def f2 (thread-future (fn [] (+ x 1)))))
(println "f2 =" @f2)

;; Test 3: two futures sequentially
(println "--- Test 3: two futures sequential deref ---")
(def f3 (thread-future (fn [] "hello")))
(def f4 (thread-future (fn [] "world")))
(println "f3 =" @f3)
(println "f4 =" @f4)

;; Test 4: two futures with closure captures
(println "--- Test 4: two futures with captures ---")
(let [a 10 b 20]
  (def f5 (thread-future (fn [] (+ a 1))))
  (def f6 (thread-future (fn [] (+ b 2)))))
(println "f5 =" @f5)
(println "f6 =" @f6)

(println "--- Done ---")
