(ns vs.tool.wasm-facts
  "wasm-facts <module.wasm> <facts.txt> [<trampolines.txt>] — a module's facts in the toolchain's stable text form
   (vs/toolchain/README.md, \"The facts\"): its sections, functions, call graph and reachable set, read by
   vs.toolchain.wasm and vs.toolchain.callgraph and written by vs.toolchain.facts. The trampolines file names the
   by-name trampolines by function index, one a line (`#` starts a comment) — the module's own table's facts; without
   it the module's name section names them. Exit 0 · 1 the module is refused (the reason on stdout) · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.facts :as facts]))

(defn- read-indices
  "the integers of s, one a line, `#` to the end of a line a comment"
  [s]
  (let [n (.-length s)]
    (loop [i 0 v 0 neg false digits false skip false out #{}]
      (if (< i n)
        (let [c (.charCodeAt s i)]
          (cond (= c 10) (recur (+ i 1) 0 false false false (if digits (conj out (if neg (- 0 v) v)) out))
                skip (recur (+ i 1) v neg digits true out)
                (= c 35) (recur (+ i 1) v neg digits true out)
                (and (= c 45) (not digits)) (recur (+ i 1) v true digits false out)
                (and (>= c 48) (<= c 57)) (recur (+ i 1) (+ (* v 10) (- c 48)) neg true false out)
                :else (recur (+ i 1) v neg digits false out)))
        (if digits (conj out (if neg (- 0 v) v)) out)))))

(let [args (vec *command-line-args*)
      in (get args 0) out (get args 1) tr (get args 2)]
  (when (or (nil? in) (nil? out) (> (count args) 3))
    (println "usage: wasm-facts <module.wasm> <facts.txt> [<trampolines.txt>]")
    (System/exit 2))
  (let [m (try (wasm/parse (slurp in))
               (catch Exception e
                 (println (str "WASM-FACTS: " in " refused: " (ex-message e)))
                 (System/exit 1)))
        text (facts/facts m (if (nil? tr) nil (read-indices (slurp tr))))]
    (spit out text)
    (println (str "WASM-FACTS: " in " -> " out " · " (+ (:nimp m) (:ndef m)) " functions · " (.-length text) " bytes"))))
