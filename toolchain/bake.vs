(ns vs.tool.bake
  "bake — THE LINK STEP's template builder's tool, run by vs/toolchain/bake-cut every link (U4.4 (i)): `assemble <wat-dir>
   <out.wasm>` the template in one process, the module and its .names. Paths are relative to vs/, preopened as `/`." {:vs/lang true}
  (:require [vs.toolchain.bake :as bake]
            [vs.file :as file]))

(let [args (vec *command-line-args*)]
  (cond
    ;; THE TEMPLATE in one process (bake/assemble), written to <out.wasm> and its .names — what byform-link links over,
    ;; built every link (U4.4 (i)); the two-process bodies / emit verbs and the cut's seal were deleted (D9-23)
    (and (= (first args) "assemble") (= (count args) 3))
    (let [r (bake/assemble (nth args 1))]
      (file/write-file (nth args 2) (:module r))
      (file/write-file (str (subs (nth args 2) 0 (- (count (nth args 2)) 5)) ".names") (:names r))
      (println (str "BAKE assemble: " (nth args 2) " " (.-length (:module r)) " B")))
    :else (bake/fail "usage: assemble <wat-dir> <out.wasm>")))
