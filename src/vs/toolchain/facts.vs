(ns vs.toolchain.facts
  "vs.toolchain.facts — a module's facts, the toolchain's stable text form, one fact a line (vs/toolchain/README.md,
   \"The facts\"): what vs.toolchain.wasm reads and vs.toolchain.callgraph derives, as `wasm-facts` writes it and the
   reader's fixtures hold it. Solution code (rule 16): no host interop."
  (:require [clojure.string :as str]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.callgraph :as graph]))

;; ── the facts: the stable text form (vs/toolchain/README.md, "The facts") ───────────────────────────────

(defn hex
  "the bytes [a, b) of s in lowercase hex"
  [s a b]
  (let [out (vs.core/make-array (- b a))]
    (loop [i a] (when (< i b) (vs.core/aset out (- i a) (wasm/hex2 (.charCodeAt s i))) (recur (+ i 1))))
    (str/join "" out)))

(defn esc
  "the bytes [a, b) of s as one field: a byte in 0x21-0x7e other than `\"` and `\\` as itself, any other as `\\` and
   two hex digits; the empty string as `\"\"`"
  [s a b]
  (if (>= a b)
    "\"\""
    (loop [i a run a out ""]
      (if (< i b)
        (let [c (.charCodeAt s i)]
          (if (and (>= c 0x21) (<= c 0x7e) (not= c 0x22) (not= c 0x5c))
            (recur (+ i 1) run out)
            (recur (+ i 1) (+ i 1) (str out (.slice s run i) "\\" (wasm/hex2 c)))))
        (if (= run a) (.slice s a b) (str out (.slice s run b)))))))

(defn- esc-str [x] (esc x 0 (.-length x)))

(defn- edge-text
  "\" <op>:<target>\" for each edge of arr [a, b), or \"\""
  [arr a b]
  (if (>= a b)
    ""
    (let [out (vs.core/make-array (- b a))]
      (loop [i a] (when (< i b) (let [e (vs.core/aget arr i)] (vs.core/aset out (- i a) (str " " (wasm/hex2 (wasm/edge-op e)) ":" (wasm/edge-target e))))
                    (recur (+ i 1))))
      (str/join "" out))))

(defn- pairs-text [xs] (str/join "" (map (fn [[op x]] (str " " (wasm/hex2 op) ":" x)) xs)))

(defn- ints-text [xs] (str/join "" (map (fn [x] (str " " x)) xs)))

(defn- block
  "lines i in [a, b) of (line i), nil lines left out, joined -> the block's text or nil when it is empty"
  [a b line]
  (when (< a b)
    (let [out (vs.core/make-array (- b a))
          k (loop [i a k 0] (if (< i b) (let [l (line i)] (if (nil? l) (recur (+ i 1) k) (do (vs.core/aset out k l) (recur (+ i 1) (+ k 1))))) k))]
      (when (> k 0) (str/join "\n" (if (= k (- b a)) out (take k out)))))))

(defn- import-desc [x]
  (condp = (:kind x)                                     ; condp, as in read-imports
    0 (str "func " (:type x))
    1 (str "table " (wasm/hex2 (:reftype x)) " " (:flags x) " " (:min x) " " (if (nil? (:max x)) "-" (:max x)))
    2 (str "memory " (:flags x) " " (:min x) " " (if (nil? (:max x)) "-" (:max x)))
    3 (str "global " (wasm/hex2 (:valtype x)) " " (:mut x))
    4 (str "tag " (:attribute x) " " (:type x))))

(defn facts
  "module m's facts, the toolchain's stable text form, one fact a line (vs/toolchain/README.md). tramps as for
   `call-graph`"
  [m tramps]
  (let [s (:bytes m) nimp (:nimp m) nf (wasm/func-count m) secs (:sections m) nsec (count secs)
        g (graph/call-graph m tramps) edges (:edges g) offs (:offsets g)
        tset (graph/trampolines m tramps)
        names (wasm/func-names m)
        rs (graph/roots m)
        par (graph/reach g rs)
        tramp-lines (fn [f]
                      (let [t (graph/trampoline m f) groups (:groups t)
                            [nl ns] (reduce (fn [[a b] grp] (let [[lv sh] (graph/live-arms grp)] [(+ a (count lv)) (+ b sh)]))
                                            [0 0] groups)
                            head (str "tramp " f " " (name (:layout t)) " groups " (count groups)
                                      " arms " (reduce + 0 (map count groups)) " live " nl " shadowed " ns
                                      " tail " (:tail t) " pre" (pairs-text (:pre t)))
                            arm-lines (for [[gi grp] (map-indexed vector groups) [ai a] (map-indexed vector grp)]
                                        (str "arm " f " " gi " " ai " " (name (first (:operand a))) " "
                                             (second (:operand a)) " " (name (:kind a)) " "
                                             (if (nil? (:target a)) "-" (:target a)) (pairs-text (:calls a))))]
                        (str/join "\n" (concat [head] arm-lines
                                               [(str "graph " f (edge-text edges (vs.core/aget offs f) (vs.core/aget offs (+ f 1))))]))))
        blocks [(str "wasm-facts 1\nbytes " (.-length s))
                (block 0 nsec (fn [i] (let [[id st e h] (nth secs i)] (str "section " i " " id " " h " " st " " e))))
                (block 0 nsec (fn [i]
                                (let [[id st] (nth secs i)]
                                  (when (= id 0)
                                    (let [nl (wasm/uleb s st) q (wasm/leb-end s st) [ps pe ci] (get (:customs m) (.slice s q (+ q nl)))]
                                      (when (= ci i) (str "custom " i " " ps " " pe " " (esc s q (+ q nl)))))))))
                (block 0 (:ntypes m) (fn [t] (let [[a b] (wasm/type-range m t)] (str "type " t " " (hex s a b)))))
                (block 0 (count (:imports m))
                       (fn [i] (let [x (nth (:imports m) i) [ma mb] (:module x) [na nb] (:name x)]
                                 (str "import " i " " (esc s ma mb) " " (esc s na nb) " " (import-desc x)))))
                (block 0 nf (fn [f] (if (< f nimp)
                                      (str "func " f " import " (wasm/func-type m f) " " (wasm/nparams m f))
                                      (let [[st b e] (wasm/body m f)]
                                        (str "func " f " def " (wasm/func-type m f) " " (wasm/nparams m f) " " st " " b " " e " "
                                             (wasm/code-start m f))))))
                (block 0 (:nexports m)
                       (fn [i] (let [x (wasm/export m i) [a b] (:name x)]
                                 (str "export " i " " (esc s a b) " " (:kind x) " " (:index x) " " (:start x) " " (:end x)))))
                (str "start " (if (nil? (:start m)) "none" (:start m)))
                (block 0 (:nglobals m) (fn [i] (let [[a b] (wasm/global-range m i)] (str "global " i " " a " " b " " (hex s a b)))))
                (str "global-funcs" (ints-text (:global-funcs m)))
                (str "elem-funcs" (ints-text (:elem-funcs m)))
                (block 0 nf (fn [f] (let [nm (vs.core/aget names f)] (when (some? nm) (str "name " f " " (esc-str nm))))))
                (let [rows (wasm/vs-calls m)]
                  (block 0 (count rows) (fn [i] (let [[t ar nm x st e] (nth rows i)]
                                                  (str "vs-call " i " " t " " ar " " x " " st " " e " " (esc-str nm))))))
                (block nimp nf (fn [f]                   ; four captures at most: a fifth is packed into a
                                 (if (contains? tset f)       ; mistyped local (the status file)
                                   (let [[cs ok] (wasm/walk m f)] (str "walk " f " " (if ok "ok" "bad") (pairs-text cs)))
                                   (str "walk " f " " (if (= 1 (vs.core/aget (:ok g) f)) "ok" "bad")
                                        (edge-text (:edges g) (vs.core/aget (:offsets g) f) (vs.core/aget (:offsets g) (+ f 1)))))))
                (block nimp nf (fn [f] (when (contains? tset f) (tramp-lines f))))
                (str "graph-bad" (ints-text (:bad g)))
                (str "discount shadowed " (:shadowed g) " tramps " (:tramps g) " bucketed " (:bucketed g))
                (block 0 (count rs) (fn [i] (let [[f why] (nth rs i)]
                                              (str "root " f " " (if (= (first why) :export)
                                                                   (let [[a b] (:name (wasm/export m (second why)))] (str "export " (esc s a b)))
                                                                   (name (first why)))))))
                (block 0 nf (fn [f] (let [x (vs.core/aget par f)] (when (not= x -2) (str "reach " f " " (if (= x -1) "-" x))))))
                (str "reached " (graph/reached-count par) " of " nf)]]
    (str (str/join "\n" (remove nil? blocks)) "\n")))
