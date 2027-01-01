(ns modc-seed-test
  "src/engine/aot/vs-modc-seed.c, the module translator's C, is made from src/engine/emit-c/modc-vs by toolchain/modc-seed.vs.
   Remaking it takes a compile of every function, so here only the digest it was made under is compared, with the tree's
   sources; the tool's `check` compares the C itself, before a pack."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.toolchain.modc-sources :as src]
            [vs.toolchain.modc-surface :as sf]
            [vs.toolchain.sha256 :as sha256]))

(def seed (slurp "src/engine/aot/vs-modc-seed.c"))
(def line-1 (subs seed 0 (str/index-of seed "\n")))
(def line-2 (let [r (subs seed (inc (count line-1)))] (subs r 0 (str/index-of r "\n"))))

(deftest the-c-was-made-from-these-sources
  (is (str/ends-with? line-1 (str "Their sha256: " (src/digest) " */"))
      "a source changed: toolchain/modc-seed.vs make, build the engine, toolchain/modc-seed.vs check"))

(deftest the-translators-id-is-its-cs
  (is (= line-2 (str "#define VS_MODC_ID \"" (sha256/hex (subs seed (+ (count line-1) (count line-2) 2))) "\""))))

;; ── a text is its UTF-8 bytes ─────────────────────────────────────────────────────────────────────────────────────────

(deftest a-text-is-its-bytes-once
  ;; `—` is e2 80 94: a string's `.charCodeAt` answers its bytes, not code points to encode (each was, so 3 bytes were 6)
  (is (= '(wasm/data {:offset 1024} "\\09\\00\\00\\00a \\e2\\80\\94 \\22\\5c\\0a\\00\\00\\00")
         (:data (sf/expand (sf/read-forms "(text T \"a — \\\"\\\\\")"))))))

;; ── how the translator's spelling writes two lets: the seed's bytes are made of this text ─────────────────────────────
;; vs.wasm.transpile got both wrong until 2026-12-26 (test/vs/wasm/transpile_let_test.vs), so the spelling hands it neither.

(defn- expanded [d] (first (:defns (sf/expand [d]))))

(deftest a-let-in-a-value-is-moved-out-of-it
  (is (= (expanded '(defn f [a] (let [b (let [c a] (+ c 1))] b)))
         '(wasm/defn- f {:return :i32} [a :- :i32] (wasm/let [c :- :i32 a b :- :i32 (wasm/+ c 1)] b))))
  (is (= (expanded '(defn f [a] (let [b (+ 1 (let [c a] c)) d 0] (+ b d))))
         '(wasm/defn- f {:return :i32} [a :- :i32]
            (wasm/let [b :- :i32 0]
              (wasm/set! b (wasm/+ 1 (wasm/let [c :- :i32 a] c)))
              (wasm/let [d :- :i32 0] (wasm/+ b d)))))))

(deftest a-zero-in-a-loop-is-set-at-every-turn
  (is (= (expanded '(defn f :none [n] (while n (let [k 0] (inc! k)))))
         '(wasm/defn- f {:return :none} [n :- :i32]
            (wasm/block brk2
              (wasm/loop top1
                (wasm/br-if brk2 (wasm/not n))
                (wasm/let [k :- :i32 0] (wasm/set! k 0) (wasm/set! k (wasm/+ k 1)))
                (wasm/br top1)))))))
