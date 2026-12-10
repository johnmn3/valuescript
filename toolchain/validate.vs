(ns vs.tool.validate
  "validate <module.wasm>… — each module's verdict, one line each: `<path> 0` when it is valid, `<path> 1 <the
   reason>` when it is not (or cannot be read), by vs.toolchain.validate: `wasm-validate --enable-all`'s verdict over
   the features the toolchain's modules are built from. Exit 0 every module valid · 1 one is not · 2 usage. Run
   compiled, with a directory holding the modules preopened as `/`." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.validate :as v]))

(let [args (vec *command-line-args*)]
  (when (empty? args)
    (println "usage: validate <module.wasm>…")
    (System/exit 2))
  (let [bad (reduce (fn [n path]
                      (let [why (try (v/check (slurp path)) (catch Exception e "cannot be read"))]
                        (println (if (nil? why) (str path " 0") (str path " 1 " why)))
                        (if (nil? why) n (+ n 1))))
                    0 args)]
    (when (> bad 0) (System/exit 1))))
