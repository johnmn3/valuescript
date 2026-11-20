;; c-speed U2.2 LV (L-CORE pair 1) — the mesh leg of vs/test/vs/line_view_test.vs.
;; W=4 workers nth ONE split-lines view concurrently, each over its own band of
;; 500 of 2000 lines: the view's cache entry is claimed and published by CAS
;; (core.vs line-view-entry / lazy-cas!), so concurrent first reads must give
;; every worker the ONE cached string per line — each worker verifies
;; (identical? (nth v i) (nth v i)) inside its band and stashes two of its
;; strings; main then verifies those are identical? to its own reads.
;; Marked for the pair/mesh run (run.py row u22-lv-concurrent-nth): it needs the
;; pair-1 builder (L-CORE's core.vs; seq answers ride L-SEQPORT's kind 5).
(ns u22-lv-concurrent-nth
  (:require [vs.thread :refer [thread-future thread-join]]
            [clojure.string :as str]))

(def text (apply str (map (fn [i] (str "line-" i "\n")) (range 2000))))
(def v (str/split-lines text))
(def stash (atom {}))

(defn band [b]
  (fn []
    (loop [i (* b 500) ok 0]
      (if (< i (* (+ b 1) 500))
        (recur (+ i 1) (if (identical? (nth v i) (nth v i)) (+ ok 1) ok))
        (do (swap! stash assoc b [(nth v (* b 500)) (nth v (+ (* b 500) 250))])
            ok)))))

(let [fs (mapv (fn [b] (thread-future (band b))) [0 1 2 3])
      rs (mapv thread-join fs)
      m @stash
      ident (every? (fn [b]
                      (let [s (get m b)]
                        (and (identical? (nth s 0) (nth v (* b 500)))
                             (identical? (nth s 1) (nth v (+ (* b 500) 250))))))
                    [0 1 2 3])]
  (println "lv=" (if (and (= rs [500 500 500 500]) ident) "PASS" "FAIL")))
