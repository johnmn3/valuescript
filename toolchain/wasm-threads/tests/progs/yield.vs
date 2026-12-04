(ns yield
  "L05 C10 (T11): `yield` delivers the result of the spawn or future it runs in: the joined value is the first value
   given to yield, or the body's value when yield is never called; a nested future has its own scope; outside any body
   (the main thread) `yield` answers its argument. One semantics across eve, VS and cljs-thread
   (2026-10-12). VSv1: thread.js:1913-1930, runtime.js:6185; test/cljs-thread-originals/eve_batch5_validation_test.cljs
   :95-103. Expected: y1= 42, y2= 1, y3= 5, y0= 3, y4= 7.")
(println "y1=" @(spawn (yield (+ 40 2))))
(println "y2=" @(future (yield 1) (yield 2) 3))
(println "y3=" @(future @(future (yield 5))))
(println "y0=" @(future 3))
(println "y4=" (yield 7))
