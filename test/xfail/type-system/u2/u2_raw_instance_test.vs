;; gaps: TS-U2.17
(ns u2-raw-instance-test
  "U2 step 4, THE RAW INSTANCE (src/vs/jit_wasm.vs w5-typed-raw-slots, w5-typed-raw-slots-of and the watch above windex;
   src/vs/wasm/backend.vs d-typed-raw; the byte route's jit_wasm.vs w5-emit-raw-instance and
   src/vs/jit/wasm_builder.vs wasm-buffer-rewind; docs/type-system/U2-unboxing.md §2.2 (c)): which signatures of a guarded
   uni frame may enter the rung body at once with their long params raw, the watch that keeps an instance the boxing
   adapter when the rung body reads a guarded long as its boxed argument, and the rewind that drops the byte route's
   noted walk. Red until the pair carries them: the compiler's namespaces a test requires are the pair's, and this tree's
   jit_wasm.vs reaches a pair only through a probe pair or the landing."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]
            [vs.jit.wasm-builder :as wb]))

(defn- env-with [k mask]   ;; a frame env carrying one guard mask under key k, as the env stores it: -2 - mask
  (jw/w5-env-put (jw/w5-env-empty) k (- -2 mask)))

(def ll [["long" "long"] "long"])
(def la [["long" "any"] "long"])
(def al [["any" "long"] "any"])
(def ld [["long" "double"] "double"])

(deftest the-qualifying-signatures
  (testing "a sig's long params exactly the frame's guarded longs: their slots"
    (is (= #{0 1} (jw/w5-typed-raw-slots (env-with (jw/w5-guard-mask-key) 3) ll)))
    (is (= #{0} (jw/w5-typed-raw-slots (env-with (jw/w5-guard-mask-key) 1) la))))
  (testing "a guarded param the sig calls any, a long param the frame does not guard, a double param: none"
    (is (nil? (jw/w5-typed-raw-slots (env-with (jw/w5-guard-mask-key) 3) la)))
    (is (nil? (jw/w5-typed-raw-slots (env-with (jw/w5-guard-mask-key) 1) al)))
    (is (nil? (jw/w5-typed-raw-slots (env-with (jw/w5-guard-mask-key) 1) ld))))
  (testing "a frame that guards nothing, or tests a string parameter: none"
    (is (nil? (jw/w5-typed-raw-slots (jw/w5-env-empty) ll)))
    (is (nil? (jw/w5-typed-raw-slots (jw/w5-env-put (env-with (jw/w5-guard-mask-key) 3) (jw/w5-guard-smask-key) -3) ll)))))

(deftest the-watch
  (testing "a read of a watched slot is noted; another slot's is not; no watch notes nothing"
    (jw/w5-typed-raw-watch! #{0})
    (jw/w5-typed-raw-note! 1)
    (is (false? (jw/w5-typed-raw-noted?)))
    (jw/w5-typed-raw-note! 0)
    (is (true? (jw/w5-typed-raw-noted?)))
    (jw/w5-typed-raw-watch! nil)
    (jw/w5-typed-raw-note! 0)
    (is (false? (jw/w5-typed-raw-noted?)))))

(deftest the-slots-of-a-frame
  (testing "the first qualifying sig's slots; none qualifying, or no sig: none"
    (is (= #{0 1} (jw/w5-typed-raw-slots-of (env-with (jw/w5-guard-mask-key) 3) [la ll])))
    (is (nil? (jw/w5-typed-raw-slots-of (env-with (jw/w5-guard-mask-key) 3) [la al])))
    (is (nil? (jw/w5-typed-raw-slots-of (env-with (jw/w5-guard-mask-key) 3) [])))))

(deftest a-rewind-drops-the-tail
  (testing "the length set back, and the next byte written where the dropped one was"
    (let [mb (wb/wasm-buf-new)]
      (wb/wasm-buffer-byte mb 1)
      (wb/wasm-buffer-byte mb 2)
      (wb/wasm-buffer-byte mb 3)
      (wb/wasm-buffer-rewind mb 1)
      (is (= 1 (wb/wasm-buffer-length mb)))
      (wb/wasm-buffer-byte mb 9)
      (is (= 2 (wb/wasm-buffer-length mb)))
      (is (= 1 (wb/-wasm-buffer-slab-byte-at mb 0)))
      (is (= 9 (wb/-wasm-buffer-slab-byte-at mb 1))))))
