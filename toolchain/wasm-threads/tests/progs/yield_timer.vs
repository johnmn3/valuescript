(ns yield-timer
  "L05 C10 (T11), the callback half: a body that schedules a timer which yields keeps its spawn open until the yield,
   and the joined value is the yielded one (VSv1: @(spawn (js/setTimeout #(yield 99) 50)) is 99,
   1b37d45e:test/cljs-thread-originals/eve_batch5_validation_test.cljs:95-103). Timers on the mesh need L15 G6's
   set-timer!; until a builder carries it the timer call trips. Expected: `y-timer= 99`.")
(println "y-timer=" @(spawn (js/setTimeout #(yield 99) 50)))
