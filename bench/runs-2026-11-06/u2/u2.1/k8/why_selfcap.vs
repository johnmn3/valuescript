(ns k8why)

;; WHY (U2.2-CHANGES row WHY): boot.vs e4_frames arm (1b) frames a fn def through the UNI frame with its 'WBUF' slot 49 at 0, so
;; jit_wasm.vs uni-self-name-off answers -1 and every VS_RUNG=why line names its frame `fn/<arity>`. Compiled with the dev image
;; as builder (the installed pair's why path trips: X 4 … __vs-eveHashMapRawArr, fixed in the tree's records, u1/RESULT.md):
;;   VALUESCRIPT_PATH=$PWD/.work/dev/dev-image.wasm VS_RUNG=why bash scripts/vs-wasm-leg --cli compile <this> -o <out>
;; today prints `SCOPE-OPEN fn/2 loop first-impure=call:`; with the boot patch (patches/why-e4_frames-1b.patch) it must print
;; `SCOPE-OPEN call-small/2 loop first-impure=call:`. walk-tree (a closure naming its own def) framed by the UNI frame with no
;; UNI-GAP under VS_UNI_FRAME=why on the dev image (why_selfcap.uni-why.log): the self-capture readers of slot 49 are not
;; reached by this shape.
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))
(defn walk-tree [x] (if (vector? x) (mapv (fn [y] (walk-tree y)) x) (inc x)))
(println (call-small + 100) (walk-tree [1 [2 3]]))
