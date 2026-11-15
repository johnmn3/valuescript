(ns l07-atom-contention
  "L07 C5 + C6 (mesh leg): W workers each run 5,000 (swap! a inc) on ONE atom; the atom ends at exactly W x 5,000
   (VSv1 test/thread/watch_contention_test.js@1b37d45e, 4 workers x 100 swaps -> 400; test/kernel_atom_test.js
   contention rows; the gap doc's own bullet,:184 \"Concurrent swap! silently
   loses updates\"). A read-apply-blind-write swap! loses updates with probability ~1 at these sizes.
   C6 (own-flag from the winning attempt): each worker holds 50 big strings (12,000 B, class 15: the one value kind
   the retire releases) and runs 2,000 statement swaps (conj [k s]) on a shared atom while another future alternates
   (reset! v {}) / (reset! v []). Single-threaded the flag is unobservable; this program is a detector of the
   use-after-free a stale own-flag can cause: after the joins every worker's strings are read back whole.
   argv: the worker count W as a string (\"2\" or \"4\"; the harness passes --workers W too).
   Prints `final= <n> expected= <W x 5000>` and `held-whole= true|false`.
   NOTE: replay-safe -- during worker init replay every join returns the dummy 0; the (vector? ...) guards skip the
   verification on the dummy (c4_cross_thread.vs)."
  (:require [vs.thread :refer [thread-future thread-join]]))

(def blob-size 12000)
(def base (apply str (repeat blob-size "b")))
(defn blob [i] (str base i))
(defn blob-of? [s i]
  (and (string? s)
       (= (+ blob-size (count (str i))) (count s))
       (= (str i) (subs s blob-size))))

(let [args (remove (fn [x] (= x "--")) *command-line-args*)
      w (if (= (first args) "4") 4 2)
      a (atom 0)
      futs (mapv (fn [i] (thread-future (fn [] (dotimes [k 5000] (swap! a inc)) :done))) (range w))
      rs (mapv thread-join futs)]
  (println "final=" @a "expected=" (* w 5000)))

(let [args (remove (fn [x] (= x "--")) *command-line-args*)
      w (if (= (first args) "4") 4 2)
      v (atom [])
      workers (mapv (fn [i]
                      (thread-future
                       (fn []
                         (let [hs (mapv (fn [j] (blob (+ (* i 100) j))) (range 50))]
                           (dotimes [k 2000] (swap! v conj [(mod k 7) (nth hs (mod k 50))]))
                           hs))))
                    (range w))
      resetter (thread-future (fn [] (dotimes [k 2000] (reset! v (if (even? k) {} []))) :reset-done))
      hss (mapv thread-join workers)
      r (thread-join resetter)]
  (if (and (vector? (first hss)) (= r :reset-done))
    (println "held-whole="
             (every? true?
                     (map-indexed (fn [i hs] (every? true? (map-indexed (fn [j s] (blob-of? s (+ (* i 100) j))) hs)))
                                  hss)))
    (println "held-whole= DUMMY")))
