(ns vs.tool.lazy-probe
  "lazy-probe <file> — lazy-seq REALIZATION timed the way THE SPEED GATE times its probe (toolchain/speed-gate: compiled
   once per pair through `vs-wasm-leg --tool lazy-probe`, the module run under wasmtime over a fixed input, the fastest of
   alternating runs compared). G1 Y5 (D1-2 item 5: 'lazy seq: realize-once is a swap on its ephemeral atom. This is the
   most numerous type, so put lazy-seq realization in the speed gate'). n = the input's byte count; three workloads,
   each realizing n carriers, each answered by a checksum with a closed form:
     1. a hand-written lazy-seq chain, `(lazy-seq (cons i (nats (inc i))))`, walked n steps by first / rest;
     2. `(reduce + (map inc (range n)))` — map's carriers over range;
     3. `(count (filter even? (map inc (range n))))` — two carrier layers.
   Prints `lazy-probe n=<n> a=<sum of 0..n-1> b=<sum of 1..n> c=<floor n/2>`; a reader checks the three against n.
   Never change the body once a baseline is recorded: two pairs' runs compare the same program." {:vs/lang true})

(defn- nats [i] (lazy-seq (cons i (nats (inc i)))))

(defn- walk [n]
  (loop [s (nats 0) i 0 acc 0]
    (if (< i n) (recur (rest s) (inc i) (+ acc (first s))) acc)))

(let [n (.-length (slurp (first *command-line-args*)))]
  (println (str "lazy-probe n=" n
                " a=" (walk n)
                " b=" (reduce + (map inc (range n)))
                " c=" (count (filter even? (map inc (range n)))))))
