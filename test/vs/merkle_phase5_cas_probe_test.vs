(ns merkle-phase5-cas-probe-test
  "merkle-phase5, plan §8.2 CAS row, as it stands since D75 (E12): compare-and-set! compares by IDENTITY, inside the
   kernel CAS (core.vs prog-h-state-cas-once, rt-atom-cas-id!), as Clojure's does — so an equal-but-rebuilt expected
   value over a large map root answers false and writes nothing, and the root itself answers true. Neither walks.

   The digest the plan's CAS row used still answers program `=`: `=` asks the kernel's eve_seal_eq before walking
   (MD-1, program_runtime.vs $eqv_m). The probe below pins that path where it lives now — 10,000 `=` of the installed
   root against an equal-but-rebuilt one, every one true, inside 120 s. A structural `=` over a 100k-entry map is
   banked at 2,444 ms (the $eqv_m comment), so a walk per compare is minutes at any size near this one — the bound
   cannot be met by walking.

   Until 2026-12-04 this file asserted that the CAS itself answered true for the rebuilt value (the pre-D75 content
   compare); the suite read 0 of 10,000 true against the shipped identity compare.

   The list control documents the residual: list seals are not canonical (MD-1 refuses them), so a list root's `=`
   still walks. Wiring list equality to digests is Phase 4 (§2a); this control just keeps the boundary measured."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- now-ms [] (System/currentTimeMillis))

(deftest equal-rebuilt-large-map-by-digest
  (testing "10k `=` of a large map root against an equal-but-rebuilt one, answered by the digest"
    (let [n 20000
          build (fn [] (loop [i 0 m {}]
                         (if (< i n) (recur (+ i 1) (assoc m i i)) m)))
          installed (build)
          rebuilt (build)
          alloc0 (vs.core/rt-kstat-alloc-bytes)
          t0 (now-ms)
          oks (loop [i 0 ok 0]
                (if (< i 10000)
                  (recur (+ i 1) (if (= rebuilt installed) (+ ok 1) ok))
                  ok))
          dt (- (now-ms) t0)
          alloc1 (vs.core/rt-kstat-alloc-bytes)]
      (println "merkle-phase5 = probe: 10000 compares over" n
               "entries in" dt "ms; answers true:" oks
               "; alloc-bytes delta:" (- alloc1 alloc0))
      (is (= 10000 oks))
      (is (< dt 120000)))))

(deftest cas-large-map-root-is-identity
  (testing "compare-and-set! over a large map root: the rebuilt value loses and writes nothing; the root itself wins"
    (let [n 20000
          build (fn [] (loop [i 0 m {}]
                         (if (< i n) (recur (+ i 1) (assoc m i i)) m)))
          installed (build)
          rebuilt (build)
          a (atom installed)
          t0 (now-ms)
          lost (loop [i 0 k 0]
                 (if (< i 10000)
                   (recur (+ i 1) (if (compare-and-set! a rebuilt rebuilt) k (+ k 1)))
                   k))
          won (loop [i 0 k 0]
                (if (< i 10000)
                  (recur (+ i 1) (if (compare-and-set! a installed installed) (+ k 1) k))
                  k))
          dt (- (now-ms) t0)]
      (println "merkle-phase5 CAS probe: 20000 attempts over" n "entries in" dt "ms; rebuilt lost:" lost
               "; identical won:" won)
      (is (= 10000 lost))
      (is (= 10000 won))
      (is (identical? installed @a))
      (is (= n (count @a)))
      (is (< dt 120000)))))

(deftest equal-rebuilt-list-control
  (testing "control: list root — seals do not decide, `=` walks (Phase 4 row)"
    (let [build (fn [] (loop [i 0 xs ()]
                         (if (< i 2000) (recur (+ i 1) (conj xs i)) xs)))
          installed (build)
          rebuilt (build)
          t0 (now-ms)
          oks (loop [i 0 ok 0]
                (if (< i 200)
                  (recur (+ i 1) (if (= rebuilt installed) (+ ok 1) ok))
                  ok))
          dt (- (now-ms) t0)]
      (println "merkle-phase5 = list control: 200 compares over 2000 elements in"
               dt "ms; answers true:" oks)
      (is (= 200 oks))
      (is (= 2000 (count installed))))))
