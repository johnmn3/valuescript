(ns l04-c06-deref-pin-mesh
  "L04 C6 (mesh leg): deref pins through its mark.
   Worker A loops @a and checksums the value it got; worker B loops statement
   swaps. Every A iteration must see a whole version -- its checksum must be one
   of the 201 checksums the writer's own sequence of versions produces (the
   initial map and the map after each of the 200 writes, computed up front by a
   pure reduce) -- and no trap may occur. A reader that gets a freed or
   half-overwritten block sums to something else with overwhelming probability,
   is counted, and the program prints FAIL (round-3 audit M2: the first round
   compared every sample to the INITIAL map's checksum, which the writer
   changes, and printed PASS whenever both joins returned). The pin in kderef spans the
   mark store (program_runtime.vs: kderef = begin_read, katom_now, amark_keep,
   end_read), so a version A holds is never freed under it.
   Runs under L05's harness (python3 vs/wasm-threads/tests/run.py) once a
   worker-side atom read is constructible; cannot run on the single-thread legs.
   NOTE: replay-safe -- during worker init replay all joins return the dummy 0;
   the (map? v) guard skips verification on the dummy."
  (:require [vs.thread :refer [thread-future thread-join]]))

(def a (atom (zipmap (range 50) (range 50))))

(defn checksum [m]
  (reduce + 0 (map (fn [[k v]] (+ (* 31 k) v)) m)))

;; every version the writer can publish: the initial map, then one per write
;; (the writer's swap is (assoc m (mod i 50) i) for i = 0..199, in order)
(def valid-sums
  (let [init (zipmap (range 50) (range 50))]
    (loop [i 0 m init acc (conj (hash-set) (checksum init))]
      (if (< i 200)
        (let [m2 (assoc m (mod i 50) i)]
          (recur (inc i) m2 (conj acc (checksum m2))))
        acc))))

(let [reader (thread-future
              (fn []
                (loop [i 0 bad 0]
                  (if (< i 200)
                    (let [v @a]
                      (recur (inc i)
                             (if (and (map? v) (not (contains? valid-sums (checksum v))))
                               (inc bad)
                               bad)))
                    bad))))
      writer (thread-future
              (fn []
                (dotimes [i 200] (swap! a assoc (mod i 50) i))
                :writer-done))
      r (thread-join reader)
      w (thread-join writer)]
  (cond
    (not= w :writer-done) (println "deref-pin-mesh: DUMMY")
    (and (number? r) (zero? r)) (println "deref-pin-mesh: PASS")
    :else (println "deref-pin-mesh: FAIL" r "of 200 samples were not a version the writer published")))
