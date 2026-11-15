(ns inert-names-test
  "L14 C13 (G13) — no inert tier names. The census half: `get-slab-census` answers the allocator's census (the 16 per-class
   rows VSv1's slabCensus gave). The absence half — `init`, `flush-to-mmap` and `set-drain-pending-page-sync` do not
   resolve — is inert_names_gate.sh beside this file: `resolve` cannot see a `vs.core/` name from a program (MEASURED
   2026-10-13: `(resolve 'vs.core/get-slab-census)` answers nil for a name that exists), so absence is read at compile.
   VSv1: src/vs/eve/core_platform.js `_initInner` and flushToMmap — a flush that wrote dirty mapped pages; here a store
   to a mapped page IS the write another process sees, so there is nothing for a verb to do and no verb."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest slab-census-shape
  (testing "get-slab-census answers the 16 per-class rows VSv1's slabCensus gave, over the kernel's census"
    (let [rows (vs.core/get-slab-census)]
      (is (= 16 (count rows)))
      (is (= (range 16) (map :cls rows)))
      (is (every? (fn [r] (and (contains? r :blockSize) (contains? r :totalBlocks) (contains? r :freeBlocks)
                               (contains? r :usedBlocks) (contains? r :pages)))
                  rows))
      (is (every? (fn [r] (= (:totalBlocks r) (+ (:freeBlocks r) (:usedBlocks r)))) rows))
      (is (pos? (reduce + (map :pages rows))) "the running program owns pages"))))
