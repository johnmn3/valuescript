;; gaps: CC-MISC-04 · constraints: C13
;;
;; C13: sealing is eager by default; `set-defer-seal!` and `transduce` defer it, as in VSv1. VSv1: every child pointer
;; is an ExtCID carrying the child's page CID, inner offset and SHA-256, the SHA computed when the child is written
;; (1b37d45e:src/vs/eve/vec.js:280-296 nodeSet; hamt.js:322-328; set_native.js:179-182); with the slab's defer flag
;; set the SHA field is written as zeros and a reader that needs it computes it on demand, cached per block, never
;; written back into the parent (hamt.js:157-168). `set-defer-seal!` sets the flag and answers the previous value
;; (runtime.js:4863-4872); `transduce` sets it for its body and restores it in a finally (runtime.js:4832-4860).
;; 2026-10-12: "we want to port v1 to v2. So v2 should work like v1. If things are slow, we'll address the
;; slowness, rather than ignoring the spec."
;; Observability (program_runtime.vs): (vs.core/rt-kstat-seals) -- this thread's count of child-image computations;
;; (vs.core/child-sha v i) -- child i's 32-byte image as a vector of bytes, computed on demand (counted once, then
;; cached per block) when the reference was written deferred; (vs.core/child-ref-sha v i) -- the 32 bytes the parent's
;; reference to child i holds, read as written.
;;
;; RED on the committed builder and at the integration tip: none of the three hooks exists (compile: unresolved).
(ns defer-seal-test
  (:require [clojure.test :refer [deftest testing is]]))

(defn build [n] (reduce conj [] (range n)))
(defn zeros? [bs] (and (= 32 (count bs)) (every? zero? bs)))

(deftest seal-eager-default
  (set-defer-seal! false)
  ;; every count is read right after the call it measures: an assertion between two reads is clojure.test's own atom
  ;; writes, and an atom's own seal is a computation the count includes
  (let [s0 (vs.core/rt-kstat-seals)
        v (build 1000)
        s1 (vs.core/rt-kstat-seals)
        cref (vs.core/child-ref-sha v 0)
        s2 (vs.core/rt-kstat-seals)
        h (vs.core/child-sha v 0)
        s3 (vs.core/rt-kstat-seals)]
    (is (>= (- s1 s0) 31) "every child reference written computes its child's image (31 full leaves under the root)")
    (is (not (zeros? cref)) "the reference carries the image")
    (is (= cref h))
    (is (= s2 s3) "reading an eagerly written image computes nothing")))

(deftest seal-deferred
  (is (false? (set-defer-seal! true)) "answers the previous value")
  (let [s0 (vs.core/rt-kstat-seals)
        v (build 1000)
        s1 (vs.core/rt-kstat-seals)
        cref (vs.core/child-ref-sha v 0)]
    (set-defer-seal! false)
    (let [c0 (vs.core/rt-kstat-seals)
          h (vs.core/child-sha v 0)
          c1 (vs.core/rt-kstat-seals)
          h2 (vs.core/child-sha v 0)
          c2 (vs.core/rt-kstat-seals)
          cref2 (vs.core/child-ref-sha v 0)
          eager (vs.core/child-ref-sha (build 1000) 0)]
      (is (= s0 s1) "no image computed while deferred")
      (is (zeros? cref) "the reference's SHA field is 32 zero bytes")
      (is (= 32 (count h)))
      (is (not (zeros? h)))
      (is (= (+ c0 1) c1) "computed on demand: +1")
      (is (= h h2))
      (is (= c1 c2) "cached per block: +0")
      (is (zeros? cref2) "never written back into the parent")
      (is (= h eager) "the deferred image equals the eager one"))))

(deftest transduce-defers-and-restores
  (set-defer-seal! false)
  (let [s0 (vs.core/rt-kstat-seals)
        r (transduce (map inc) conj [] (range 1000))
        s1 (vs.core/rt-kstat-seals)]
    (is (= (vec (range 1 1001)) r))
    (is (= s0 s1) "the body's seals are deferred")
    (is (false? (set-defer-seal! false)) "the flag is restored after the body"))
  (is (thrown? Exception (transduce (map (fn [x] (if (= x 5) (throw (ex-info "boom" {})) x))) conj [] (range 10))))
  (is (false? (set-defer-seal! false)) "and after a body that throws")
  (set-defer-seal! true)
  (transduce (map inc) conj [] (range 10))
  (is (true? (set-defer-seal! false)) "a flag set before transduce is kept"))
