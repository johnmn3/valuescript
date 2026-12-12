;; gaps: TS-U2.16
(ns u2-frame-def-test
  "U2 steps 2, 4 and 6, THE FRAME'S DEF (src/vs/jit_wasm.vs w5-frame-def-set!; docs/type-system/U2-unboxing.md §2.2 (c)):
   one call names the def a frame frames for THE SLOT FACTS (w5-ty-def-nid), THE ^:unboxed CLAIM (w5-unboxed-def) and THE
   INSTANCES (w5-typed-def), and a frame that names no def (nid -1: arm (1)'s record over a root, slot 49 at 0) clears all
   three, so no frame reads the def framed before it. Red until the pair carries w5-frame-def-set!: the compiler's
   namespaces a test requires are the pair's, and this tree's jit_wasm.vs reaches a pair only through a probe pair or the
   landing."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]))

(deftest a-frame-over-a-def-names-it
  (let [old (deref jw/w5-unboxed-fn)
        nid (jw/wasm-intern-str "vs.user/u2-frame-def-f")]
    (jw/w5-unboxed-install! (fn [q] (= q "vs.user/u2-frame-def-f")))
    (testing "a def whose init is not a fn literal: the claim named, no slot-facts name, no instances"
      (jw/w5-frame-def-set! nid nil)
      (is (= "vs.user/u2-frame-def-f" (deref jw/w5-unboxed-def)))
      (is (= 0 (deref jw/w5-ty-def-nid)))
      (is (nil? (deref jw/w5-typed-def))))
    (testing "a frame over no def, after it: every fact cleared"
      (jw/w5-frame-def-set! -1 nil)
      (is (nil? (deref jw/w5-unboxed-def)))
      (is (= 0 (deref jw/w5-ty-def-nid)))
      (is (nil? (deref jw/w5-typed-def))))
    (testing "a def its var does not claim: no claim"
      (jw/w5-frame-def-set! (jw/wasm-intern-str "vs.user/u2-frame-def-g") nil)
      (is (nil? (deref jw/w5-unboxed-def))))
    (jw/w5-unboxed-install! old)))

(def mb0 (atom 0))

(deftest a-frame-naming-its-def-clears-the-typed-calls
  (testing "THE TYPED CALLS' table a gapped frame left: the next frame's naming clears it (U2 step 5a)"
    (jw/w5-typed-calls-set! mb0 31 [[["long" "long"] "long"]] "vs.user/caller")
    (is (some? (jw/w5-typed-calls-of mb0)))
    (jw/w5-frame-def-set! -1 nil)
    (is (nil? (jw/w5-typed-calls-of mb0)))))
