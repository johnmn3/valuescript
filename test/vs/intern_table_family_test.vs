(ns intern-table-family-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]))

;; THE INTERN-TABLE FAMILY, one representation (program-runtime.wat "THE INTERN-TABLE
;; FAMILY"; jit_wasm.vs, the .vs rows).
;;
;; THE DESIGN this pins: a NAME is an interned slab string and an ID is its canonical
;; STRING_LEAF offset, so the fourteen intern rows are (a) a node-field read over the SHAPE
;; TABLE, (b) one id->string read that is a guard rather than a table lookup, and (c) a
;; little pure name SHAPING around them. (a) and (c) execute here, over node blocks minted
;; the way the analyzer mints them; (b) is the `$strget` / $strid pair, which needs a string
;; table this AOT runner does not install, so it is not exercised in this file.
;;
;; What this pins, by execution:
;;   1. `-u5-symref?` — getTypeName(n) == "IRSymRef" as the exact typekey at +0, and the
;;      ADMISSION ORDER: a non-node, a 'list' FORM, 0 and nil all answer false without a
;;      type-tag probe;
;;   2. the node-field half of id <-> string <-> node-field: an IRSymRef's `internId` and an
;;      IRCall's `fn` / `args`, read back through the IR-node accessors and located by the shape
;;      table (IRSymRef internId slot 0 · IRCall fn slot 0, args slot 1);
;;   3. the shaping, row by row, against the rows each one reproduces —
;;      `-u5-strip-dot` (w6NameOffBridge), `-u5-callee-off-name` (-wuCalleeOff's ONE rewrite),
;;      `-u5-irget-field-for` (wIrgetFieldBridge), `-u5-w1-text` (w1InternStrBridge's two
;;      -orStr defaults), and `w7i-tail-after-slash` (-shortName / -tailAfterSlash);
;;   4. the '' edges every row shares: a non-symref callee shapes to '' and never reaches
;;      the intern read.

(defn- mk-block [tk slots]        ;; a node / form block as the analyzer mints it
  (let [b (frame-create tk (count slots))]
    (loop [i 0]
      (when (< i (count slots))
        (let [v (nth slots i)]
          (if (vector? v) (frame-set-slot-offset b i (nth v 0)) (frame-set-slot-int b i v)))
        (recur (inc i))))
    b))

(def IRSYMREF 0x4e53594d)
(def IRCALL   0x4e43414c)
(def IRLIT    0x4e4c4954)
(def IRINTEROP 0x4e494e54)

(deftest intern-family-symref-guard
  (testing "-u5-symref? is the exact typekey at +0, and declines everything else without a probe"
    (let [sym  (mk-block IRSYMREF [70000])
          lit  (mk-block IRLIT [41 0 0])
          call (mk-block IRCALL [[70000] 0])
          lst  (mk-block 0x6c697374 [[41]])]
      (is (jw/-u5-symref? sym))
      (is (= IRSYMREF (jw/-ir-slab-type-key sym)))
      (is (not (jw/-u5-symref? lit)))
      (is (not (jw/-u5-symref? call)))
      (is (not (jw/-u5-symref? lst)))          ;; a 'list' FORM is not a node block
      (is (not (jw/-u5-symref? 0)))
      (is (not (jw/-u5-symref? nil)))))
  (testing "a non-symref callee shapes to '' and never reaches the intern read"
    (is (= "" (jw/-u5-symref-name-slab (mk-block IRLIT [41 0 0]))))
    (is (= "" (jw/-u5-symref-name-slab 0)))
    (is (= "" (jw/-u5-symref-name-slab nil)))))

(deftest intern-family-node-fields
  (testing "the SHAPE TABLE locates every field this family reads"
    (is (= 0 (jw/ir-node-field IRSYMREF "internId")))        ;; slot 0, kind i32
    (is (= 1 (jw/ir-node-field IRCALL "fn")))                ;; slot 0, kind ref
    (is (= 5 (jw/ir-node-field IRCALL "args")))              ;; slot 1, kind ref
    (is (= 0 (jw/ir-node-field IRLIT "value")))
    (is (= 4 (jw/ir-node-field IRLIT "kind")))
    (is (= 8 (jw/ir-node-field IRINTEROP "nameId")))         ;; slot 2, kind i32
    (is (= -1 (jw/ir-node-field IRSYMREF "fn"))))
  (testing "the reads themselves, over blocks minted the way the analyzer's flip mints them"
    (let [sym  (mk-block IRSYMREF [70000])
          arg0 (mk-block IRLIT [41 0 0])
          arg1 (mk-block IRLIT [99 4 0])
          args (mk-block 0x6c697374 [[arg0] [arg1]])
          call (mk-block IRCALL [[sym] [args]])]
      (is (= 70000 (jw/-ir-slab-get sym "internId")))
      (is (= sym (jw/-ir-slab-get call "fn")))
      (is (= args (jw/-ir-slab-get call "args")))
      (is (jw/-u5-symref? (jw/-ir-slab-get call "fn")))
      (is (= 2 (jw/-ir-slab-count args)))
      (is (= arg1 (jw/-ir-slab-nth args 1)))
      (is (= 4 (jw/-ir-slab-get (jw/-ir-slab-nth args 1) "kind")))
      (is (nil? (jw/-ir-slab-nth args 2)))
      ;; a computed callee: `fn` holds no node, so the family's first guard is what declines
      (let [computed (mk-block IRCALL [[arg0] [args]])]
        (is (not (jw/-u5-symref? (jw/-ir-slab-get computed "fn"))))
        (is (= "" (jw/-u5-symref-name-slab (jw/-ir-slab-get computed "fn"))))))))

(deftest intern-family-name-shaping
  (testing "-u5-strip-dot is w6NameOffBridge's strip, including the 1-char edge .startsWith decides"
    (is (= "foo" (jw/-u5-strip-dot ".-foo")))
    (is (= "foo" (jw/-u5-strip-dot ".foo")))
    (is (= "foo" (jw/-u5-strip-dot "foo")))
    (is (= "" (jw/-u5-strip-dot ".")))            ;; ".".startsWith(".-") is false, then "." strips
    (is (= "" (jw/-u5-strip-dot ".-")))
    (is (= "" (jw/-u5-strip-dot "")))
    (is (= "-foo" (jw/-u5-strip-dot "-foo")))     ;; no leading dot: untouched
    (is (= ".-a" (jw/-u5-strip-dot ".-.-a"))))
  (testing "w7i-tail-after-slash is -shortName / -tailAfterSlash"
    (is (= "vs-str" (jw/w7i-tail-after-slash "vs.core/vs-str")))
    (is (= "bare" (jw/w7i-tail-after-slash "bare")))
    (is (= "" (jw/w7i-tail-after-slash "vs.core/")))
    (is (= "b" (jw/w7i-tail-after-slash "a/x/b"))))
  (testing "-u5-callee-off-name carries -wuCalleeOff's ONE rewrite and nothing else"
    (is (= "vs.ir/vs-lookup-string" (jw/-u5-callee-off-name "vs.jit/jit-lookup-string")))
    (is (= "vs.ir/vs-lookup-string" (jw/-u5-callee-off-name "jit-lookup-string")))
    (is (= "vs.core/vs-str" (jw/-u5-callee-off-name "vs.core/vs-str")))
    (is (= "jit-lookup-string-x" (jw/-u5-callee-off-name "jit-lookup-string-x"))))
  (testing "-u5-irget-field-for is wIrgetFieldBridge's ONE surviving key"
    (is (= 24 (jw/-u5-irget-field-for "internId")))
    ;; "args" (28, IRCall's slot) was the second key until a52f9476b (2026-09-25): the fold fired on EVERY
    ;; `(ir-get x "args")`, IRInterop (@+36) and IRRecur (@+24) receivers included, so the key was
    ;; retired and such a read compiles as the typekey-dispatched member call. The cut's pair still carries
    ;; the old body (28), so this pin passed there and failed in every generation (`(= 28 -1)`).
    (is (= -1 (jw/-u5-irget-field-for "args")))
    (is (= -1 (jw/-u5-irget-field-for "fn")))
    (is (= -1 (jw/-u5-irget-field-for "")))
    (is (= -1 (jw/-u5-irget-field-for nil))))
  (testing "-u5-w1-text is w1InternStrBridge's two -orStr defaults, keyed by kind"
    (is (= ":unknown" (jw/-u5-w1-text 5 nil)))    ;; a symbol id that does not resolve
    (is (= "" (jw/-u5-w1-text 4 nil)))            ;; a string id that does not resolve
    (is (= "x" (jw/-u5-w1-text 5 "x")))
    (is (= "x" (jw/-u5-w1-text 4 "x")))
    (is (= "" (jw/-u5-w1-text 0 nil)))))
