;; gaps: EVM-9 · constraints: EM1/C3
(ns eve-migration.calls.silent-gap-test
  "EM1 C3 (EVM-9) — a declared unresolved callee's stub raises its own trip, never the frame's gap.

   THE LINK binds a call of a name no module defines to its DIRECT/throw-<n> adapter: the callee's name thrown on the
   boot's tag. The frame bundle (boot.vs $e4_emit) catches that tag around each frame, and before EM1 it read every
   payload as the frame's gap — so a compiler member that reached a stub (L20 units 5-7: a five-capture closure in the
   backend reached the retired vs.core/__vs-eveVectorRaw) made the UNI frame gap silently, the root fell to the next
   frame, and the chain's unresolved check read CLEAN. Now only the GAP class's trip (vs.jit-wasm/emit-gap: the
   emitter's sites, the backend's gap!, the encoder's refuse!) is a gap; any other named trip in a frame stops the
   compile, `X 4 0 <pages> <name>`, exit 75, and toolchain/chain names the window FATAL (`a member reached a stub`).

   This file holds the program-observable half: a call of a name vs/.unresolved-callees lists trips with THE CALLEE'S
   name — through any `try` (a trip is not an exception), and as rt-try-any's trip marker naming it — while the GAP
   class's own trip names emit-gap. The compile-time half (a frame meeting such a trip) has no program-level probe: it is
   the chain's, read in the work's report (the census over the
   suite and the corpus with the rule in force).

   Expected on the committed builder too: these are the stub's own semantics, which EVM-9 keeps."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- trip-name
  "the name a thunk's trip carries, or :no-trip"
  [f]
  (let [r (vs.core/rt-try-any f)]
    (if (vs.core/rt-trip? r) (str (vs.core/rt-thrown-value r)) :no-trip)))

(deftest a-declared-stub-trips-with-its-own-name
  (testing "HOST class: a retired host primitive"
    (is (= "vs.core/host-chunk" (trip-name (fn [] (vs.core/host-chunk 1))))))
  (testing "HOST class, two arguments"
    (is (= "vs.core/slab-struct-get" (trip-name (fn [] (vs.core/slab-struct-get 1 2)))))))

(deftest a-stub-trip-passes-every-catch
  (is (= "vs.core/host-chunk"
         (trip-name (fn [] (try (vs.core/host-chunk 1) (catch :default e :caught))))))
  (is (= "vs.core/host-chunk"
         (trip-name (fn [] (try (vs.core/host-chunk 1) (catch Exception e :caught) (catch Throwable e :caught2)))))))

(deftest the-gap-class-trip-is-named-for-the-gap
  (is (= "vs.jit-wasm/emit-gap" (trip-name (fn [] (vs.jit-wasm/emit-gap))))))
