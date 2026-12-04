;; GENERATED from vs/test/eve-kernel/arrays.cases by vs/test/eve-kernel/gen-probes — do not edit: edit the cases.
(ns eve-kernel-test.arrays
    "KE-1's arrays cases — test code, not eve's (the arrays eve's resident code calls (KE-0 §10.1.4): byte-array, aset, aget, alength): each case of vs/test/eve-kernel/arrays.cases a thunk here, so
   that the same thunk runs on the JVM and, compiled into the codec test kernel by toolchain/eve-kernel (`--set codec`),
   inside it — where eve.net.codec/encode images what it answers. (run i) is case i's value.")

(def cases
  ;; Case rows are test data. The per-row unresolved-symbol ignores in the .cases
  ;; source (carried into every row below) cover byte-array: clojure.core on the JVM
  ;; leg and Eve's kernel core on the compiled leg — cljs.core has no byte-array, so
  ;; kondo's cljs analysis of this portable file cannot resolve it.
     [(fn [] #_{:clj-kondo/ignore [:unresolved-symbol]} [(alength (byte-array 4)) (vec (byte-array 3))])
      (fn [] #_{:clj-kondo/ignore [:unresolved-symbol]} [(let [^bytes b (byte-array 4)] (aset b 1 (unchecked-byte 200)) (aset b 3 (unchecked-byte 7)) (vec b))])
      (fn [] #_{:clj-kondo/ignore [:unresolved-symbol]} [(let [^bytes b (byte-array 2)] (aget b 0)) (let [^bytes b (byte-array 2)] (aset b 0 (unchecked-byte 5)))])
      (fn [] #_{:clj-kondo/ignore [:unresolved-symbol]} [(vec (byte-array [1 2 3])) (alength (byte-array [1 2 3 4 5])) (vec (byte-array [127 -128 0]))])])

(defn run [i] ((nth cases i)))
