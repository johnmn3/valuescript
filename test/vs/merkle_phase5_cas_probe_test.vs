(ns merkle-phase5-cas-probe-test
  "merkle-phase5, plan §8.2 CAS row: compare-and-set! whose expected
   value is equal-but-rebuilt over a large map root is answered by
   the root digest, not a structural walk. Program `=` asks the
   kernel's eve_seal_eq before walking (MD-1, program_runtime.vs
   $eqv_m), and cas-once's compare is that `=`.

   Bar: 10,000 attempts, every one answering true, inside 120 s.
   A structural `=` over a 100k-entry map is banked at 2,444 ms
   (the $eqv_m comment), so a walk per attempt is minutes at any
   size near this one — the bound cannot be met by walking.

   Per attempt the installed value is re-installed (new = the
   installed object itself), so the retire diff is the self-diff and
   the only variable cost is the compare: expected (a different
   object, equal content) vs installed — the digest path, every
   attempt, never the identity fast path.

   The list control documents the residual: list seals are not
   canonical (MD-1 refuses them), so a list root's CAS compare
   still walks. Wiring list equality to digests is Phase 4 (§2a);
   this control just keeps the boundary measured."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- now-ms [] (System/currentTimeMillis))

(deftest cas-equal-rebuilt-large-map-by-digest
  (testing "10k CAS attempts, equal-but-rebuilt expected, large map root"
    (let [n 20000
          build (fn [] (loop [i 0 m {}]
                         (if (< i n) (recur (+ i 1) (assoc m i i)) m)))
          installed (build)
          rebuilt (build)
          a (atom installed)
          alloc0 (vs.core/rt-kstat-alloc-bytes)
          t0 (now-ms)
          oks (loop [i 0 ok 0]
                (if (< i 10000)
                  (recur (+ i 1) (if (compare-and-set! a rebuilt installed) (+ ok 1) ok))
                  ok))
          dt (- (now-ms) t0)
          alloc1 (vs.core/rt-kstat-alloc-bytes)]
      (println "merkle-phase5 CAS probe: 10000 attempts over" n
               "entries in" dt "ms; answers true:" oks
               "; alloc-bytes delta:" (- alloc1 alloc0))
      (is (= 10000 oks))
      (is (= n (count @a)))
      (is (< dt 120000)))))

(deftest cas-equal-rebuilt-list-control
  (testing "control: list root — seals do not decide, the compare walks (Phase 4 row)"
    (let [build (fn [] (loop [i 0 xs ()]
                         (if (< i 2000) (recur (+ i 1) (conj xs i)) xs)))
          installed (build)
          rebuilt (build)
          a (atom installed)
          t0 (now-ms)
          oks (loop [i 0 ok 0]
                (if (< i 200)
                  (recur (+ i 1) (if (compare-and-set! a rebuilt installed) (+ ok 1) ok))
                  ok))
          dt (- (now-ms) t0)]
      (println "merkle-phase5 CAS list control: 200 attempts over 2000 elements in"
               dt "ms; answers true:" oks)
      (is (= 200 oks))
      (is (= 2000 (count @a))))))
