;; 2026-09-25 — the closure-CID unit (program-runtime.wat $afnfin / leg:k.fnm; cut31): a fn's self slot is the minted
;; slot NUMBER, never a slab address. MEASURED (gen/probe27): an anonymous fn's `nil`
;; self-slot reached $afnfin as a NIL box — non-zero, and $uzp answers a NIL box as itself — so the AFN's slot 6 held
;; the box's ADDRESS; $irfnmeta boxed it, $irfncreate unboxed it into IRFn.selfSlot, and -u37-hash-flat-node hashed it
;; as an i32: every closure's CID carried the emitting process's allocation history (the same closure hashed under
;; gen-1 and gen-2 differed in exactly that i32; gen-3 ≠ gen-2 by 12 closure records). This pins the producer: the
;; slot reads back as none for an anonymous fn and as a small NEGATIVE number for a named one (single- and
;; multi-arity), and the same closure hashes the same twice in one process (each analysis minted its own NIL box
;; before the fix, so the two CIDs differed). 2026-09-26: the name is jit_wasm.vs's streaming FNV-1a-64 now (the
;; hash no longer takes a byte-string buffer), read through its entry `-u37-intern-cid-slab`.
(ns fn-self-slot-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.ir :as ir]))

(defn- top-def [node]                ;; a program namespace's def is (do <def> (vs.core/prog-h-def-meta! (var name) <meta>))
  (if (= 0x4e444f20 (jw/-ir-slab-type-key node))   ;; (UP1 A5: the def answers its var) — its IRDef is the do's first form
    (jw/ir-nth (jw/ir-get node "forms") 0)
    node))

(defn- ir-of [src]                   ;; the IR of the first form of src, as `compile` analyzes and emits it — its def
  (let [fv (an/form-vec (rd/read-string-all src nil))]
    (top-def (ir/vs-emit-ir-inner (an/vs-analyze (jw/ir-nth fv 0) (sc/sc-new) (sc/nsc-new nil) nil)))))

(defn- slot-number? [ss]             ;; $ass mints -1, -2, …; a slab address is >= 65536 (the slab-meta header)
  (if (nil? ss) false (and (< ss 0) (> ss -65536))))

(defn- cid-of [fn-node]                ;; the closure's name as every mint site takes it: "clo-" + 16 hex, interned
  (jw/-u37-intern-cid-slab fn-node))

(deftest anonymous-fn-has-no-self-slot
  (let [outer (jw/def-init (ir-of "(defn t2 [x] (fn [y] (+ x y)))"))
        inner (jw/ir-body outer)
        ss (jw/ir-get inner "selfSlot")]
    (testing "the inner fn is an IRFn"
      (is (= 0x4e464e20 (jw/-ir-slab-type-key inner))))
    (testing "its self slot is none — never the address of the nil that named none"
      (is (or (nil? ss) (= 0 ss)) (str "inner selfSlot " ss)))
    (testing "the named defn's own self slot is the minted number"
      (is (slot-number? (jw/ir-get outer "selfSlot")) (str "outer selfSlot " (jw/ir-get outer "selfSlot"))))))

(deftest named-multi-arity-self-slot-is-the-number
  (let [f (jw/def-init (ir-of "(def g (fn g ([x] x) ([x y] (g y))))"))
        ss (jw/ir-get f "selfSlot")]
    (is (= 0x4e464e20 (jw/-ir-slab-type-key f)))
    (is (slot-number? ss) (str "multi-arity selfSlot " ss))))

(deftest a-closure-hashes-the-same-twice
  (let [src "(defn t1 [x] (fn [y] (str \"abc\" :kw 1.5 {:a 1} '(q r) x y)))"
        a (jw/ir-body (jw/def-init (ir-of src)))
        b (jw/ir-body (jw/def-init (ir-of src)))]
    (is (= (cid-of a) (cid-of b)))))
