;; gaps: RAM-08 · constraints: C22
(ns deflayout-alias-test
  "RAM-08, C22 — `(w/deflayout L [...])` defines the layout `L` when `w`
   is not an alias of another namespace, exactly as `(wasm/deflayout L [...])` does.

   VSv1 contract: `src/vs/macros.js:2245@1b37d45e` (`['w/deflayout', w_deflayout_]`), `analyzer.js:318-330` (the qualified
   macro check keyed by `w/deflayout`), `test/vs/w8_macro_test.mjs` (every case spells `w/deflayout`). VSv2's `vs-wasm-op`
   accepted `vs.wasm`, an alias of it, or bare `wasm` — no `w`.

   A layout `L` defines `L-size`, `L-fields`, `L-read`, `L-read-field` and `L-write!` (analyzer.vs vs-deflayout-form); the two
   spellings are compared through the descriptors they define."
  (:require [clojure.test :refer [deftest is]]))

(w/deflayout L2 [:a :u32 :b :u8])
(wasm/deflayout L1 [:a :u32 :b :u8])

(deftest w-deflayout-defines-the-layout
  (is (= 8 L2-size))
  (is (= L1-size L2-size))
  (is (= L1-fields L2-fields))
  (is (= [:a :b] (mapv :name L2-fields))))
