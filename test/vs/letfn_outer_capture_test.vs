(ns vs.jit-backend-letfn-outer-capture-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]))

;; A letfn fn that reads a local of its enclosing scope — the enclosing fn's argument, a let binding, a deftype
;; method's argument or a field of the type — answers that local's value, recursive or not, as Clojure's letfn does.
;;
;; JVM Clojure 1.12.0 (measured 2026-10-17 ET, these forms in a .clj under `clojure -M`): every assertion below holds.
;;
;; MEASURED on the landed builder (main a4d410914, 2026-10-17 ET), each shape compiled alone (`vs compile`): the
;; module does not validate — `(letfn [(w [i] a)] (w 0))` over a fn argument `a`: `type mismatch: expected i32, found
;; f64`; over a deftype field: `unknown local 4` — or, when the slot index exists, it reads the wrong local:
;; `(let [b [a a]] (letfn [(w [i] b)] (w 0)))` answers 0 (w's own argument), not [:x :x]. A letfn that reads no outer
;; local is right. The producer: the kernel's LETFN HOISTING (program_runtime.vs, `$lf_ok`, "every binding init … whose
;; closedOver slots are all the letfn's own binding slots") checks the captured slots only when the closedOver value is
;; a kernel vector (`(wasm/when (k7_kncrootp co) …)`); `$w4co` also answers it as a FORM, and a FORM's captures go
;; unchecked, so a capturing fn is hoisted out of the frame that holds its local. Found running eve's CLJC on VS
;;: eve's allocator (`-sio-alloc!`'s try-alloc) and HAMT walks (`collect-tree-diff-offsets`)
;; are such letfns.

(defn reads-arg [a] (letfn [(w [i] a)] (w 0)))
(defn reads-let [a] (let [b [a a]] (letfn [(w [i] b)] (w 0))))
(defn recur-reads-arg [a] (letfn [(w [i] (if (< i 1) (w (inc i)) a))] (w 0)))
(defn mutual-reads-arg [a] (letfn [(u [i] [i a]) (w [i] (u (inc i)))] (w 0)))
(defn no-capture [a] (letfn [(w [i] (if (< i 1) (w (inc i)) :done))] [a (w 0)]))

(defprotocol P (m [x i]))
(deftype T [a] P (m [_ i] (letfn [(f [j] [a i j])] (f 0))))

(deftest a-letfn-reads-an-enclosing-fns-argument
  (is (= :x (reads-arg :x)))
  (is (= :x (recur-reads-arg :x)))
  (is (= [1 :x] (mutual-reads-arg :x))))

(deftest a-letfn-reads-an-enclosing-let-binding
  (is (= [:x :x] (reads-let :x))))

(deftest a-letfn-in-a-method-reads-the-fields-and-arguments
  (is (= [:field :arg 0] (m (T. :field) :arg))))

(deftest a-letfn-that-reads-no-outer-local-is-unchanged
  (is (= [:x :done] (no-capture :x))))
