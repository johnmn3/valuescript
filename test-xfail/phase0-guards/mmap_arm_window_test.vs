;; gaps: P0-D9-mmap-atomic-arms · constraints: BUILD 2's cut (program_runtime.vs mm_aa, a cut-leg port module, b2419818bc) — that landing moves this file into vs/test/ (check-suite-hygiene C1)
(ns mmap-arm-window-test
  "D9 (model-migration scope §7): the prog:mmap atomic ARMS (program_runtime.vs, the nine of load / store / cas / add
   i32, load / store / cas i64, wait-i32, notify!) took any address — the header band's locks and cells, value blocks.
   $mm_aa holds them to a window: a region of a foreign run ((mmap/reserve! n)) or a page past the slab's last region.
   A Double address fails the compiler's inline fast test, so these calls reach the arm itself (the inline arms are the
   third producer: mmap_inline_window_test.vs).

   RED on the shipped pair 84f500c18547ac32 (MEASURED 2026-10-30 3:49-3:50 PM ET, STATUS receipt 1): load-i32 0 answered
   45, add-i32! / cas-i32! 516 answered. On the port module itself (prog_guards.py, 5:22 PM ET): base RED 9/9 arms
   answered, fixed GREEN 0/9 with the window control answering. GREEN once a cut carries $mm_aa."
  (:require [clojure.test :refer [deftest is]]))

(def w (mmap/reserve! 4096))

(deftest the-atomic-arms-refuse-the-slab
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (mmap/load-i32 (double 64))))
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (mmap/add-i32! (double 516) 0)))
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (mmap/cas-i32! (double 516) 0 1)))
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (mmap/store-i32! (double 516) 0)))
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (mmap/load-i64 (double 25600)))))

(deftest a-window-still-answers
  (mmap/store-i32! (double w) 7)
  (is (= 7 (mmap/load-i32 (double w))))
  (is (= 7 (mmap/cas-i32! (double w) 7 9)))
  (is (= 9 (mmap/add-i32! (double w) 1)))
  (is (= 10 (mmap/load-i32 w))))
