;; The .vs framers in wasm_builder.vs and the vs.jit-wasm def-store setter, members the
;; artifact carries. The mb is `(wasm-builder/wasm-buf-new)`, the 'WBUF' slab record; byte
;; carriers are vectors; `bytes-of` reads the store back through `wasm-buffer-length` +
;; `-wasm-buffer-slab-byte-at` (`finish` would copy the bytes into one 'WBU8' block, which
;; this file does not need).
(ns def-framer-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit.wasm-builder :as wasm-builder]
            [vs.jit-wasm :as jw]))

;; The def framer entry: runtime_abi.vs `def-module-for` builds a module
;; for one top-level def, jit_wasm.vs `emit-wat-def` emits its body, and
;; program-runtime.wat's `$defmod` is the same module spelled in WAT.
;;
;; vs.jit.runtime-abi is not required here. Its def-module data is spelled
;; locally instead, as the three vectors `def-functypes` /
;; `def-name-bytes` / `def-store-bytes` stand in runtime_abi.vs: two
;; functypes (T0 ()->i32, T1 (i32,i32)->i32), the import module name
;; "d" and the import field name "s" (def_store). The end-to-end
;; `def-module-for` run is covered by the linked program's $defmod; this
;; file checks the two pieces it is built from, by execution.
;;
;; What this checks:
;;   1. the 22 bytes program-runtime.wat's $defmod spells as WAT DATA —
;;      the def module's type and import sections — are exactly what the
;;      .vs framers `type-section-many` / `import-section-begin` /
;;      `import-func` / `import-section-end` emit over `(def-functypes)` /
;;      `(def-name-bytes)` / `(def-store-bytes)`: ONE list, two spellings
;;      (the header / func / export sections $defmod takes from the pair's
;;      own members, not from data);
;;   2. the def_store funcidx is set and read back on the mb THROUGH the
;;      vs.jit-wasm setter (`set-def-store-funcidx` / `def-store-funcidx`,
;;      -1 while unset), which is what `emit-wat-def`'s `(< fidx 0)` guard
;;      reads; and the framer's code framing — `code-begin`, a def body
;;      (i32.const nameId · i32.const init · call def_store), `code-end` —
;;      puts the code section id (0x0a) first and the body's `end` (0x0b)
;;      last.
;;
;; Each `testing` block builds a fresh mb with `wasm-buf-new`, so no
;; state is shared between them; the byte checks read back only what
;; that block wrote.

(defn- bytes-of [mb]
  (let [n (wasm-builder/wasm-buffer-length mb)]
    (loop [i 0 acc []]
      (if (< i n) (recur (inc i) (conj acc (wasm-builder/-wasm-buffer-slab-byte-at mb i))) acc))))

(defn- last-n [v n]
  (loop [i (- (count v) n) acc []]
    (if (< i (count v)) (recur (inc i) (conj acc (nth v i))) acc)))

;; as runtime_abi.vs's def-functypes / def-name-bytes / def-store-bytes spell them
(defn- def-functypes [] [[[] [0x7f]] [[0x7f 0x7f] [0x7f]]])
(defn- def-name-bytes [] [0x64])
(defn- def-store-bytes [] [0x73])

;; program-runtime.wat $defmod's WAT DATA, byte for byte: type (T0 ()->i32 · T1 (i32,i32)->i32) ·
;; import ("d" "s" func T1)
(defn- wat-data []
  [0x01 0x0b 0x02 0x60 0x00 0x01 0x7f 0x60 0x02 0x7f 0x7f 0x01 0x7f
   0x02 0x07 0x01 0x01 0x64 0x01 0x73 0x00 0x01])

(deftest def-framer-sections
  (testing "the .vs framers emit, over the framer's three data vectors, exactly the bytes the WAT arm spells as data"
    (let [mb (wasm-builder/wasm-buf-new)]
      (is (= :ok (wasm-builder/type-section-many mb (def-functypes))))
      (let [ipos (wasm-builder/import-section-begin mb 1)]
        (is (= :ok (wasm-builder/import-func mb (def-name-bytes) (def-store-bytes) 1)))
        (is (= :ok (wasm-builder/import-section-end mb ipos))))
      (is (= 22 (count (wat-data))))
      (is (= (wat-data) (bytes-of mb))))))

(deftest def-framer-sets-the-store-funcidx-through-the-twin
  (testing "the vs.jit-wasm setter the framer now calls qualified sets the funcidx emit-wat-def reads back"
    (let [mb (wasm-builder/wasm-buf-new)]
      (is (= -1 (jw/def-store-funcidx mb)))
      (jw/set-def-store-funcidx mb 0)
      (is (= 0 (jw/def-store-funcidx mb)))
      (jw/set-def-store-funcidx mb 3)
      (is (= 3 (jw/def-store-funcidx mb)))))
  (testing "the framer's code framing: code-begin · emit-wat-def's body for (def x 41) · code-end, `end` last"
    (let [mb (wasm-builder/wasm-buf-new)]
      (let [positions (wasm-builder/code-begin mb 0)]
        (wasm-builder/i32-const mb 7) (wasm-builder/i32-const mb 41) (wasm-builder/wasm-buffer-call mb 0)     ;; i32.const nameId · i32.const init · call def_store
        (is (= :ok (wasm-builder/code-end mb positions))))
      (let [b (bytes-of mb)]
        (is (= 0x0a (nth b 0)))                                        ;; the code section id
        (is (= [0x41 0x07 0x41 0x29 0x10 0x00 0x0b] (last-n b 7)))))))
