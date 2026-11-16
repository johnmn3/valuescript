;; afn_probe.vs — F0 (b) of the Unit 2 brief (U2.0 item 2b): can a row mint an 'afn ' (the multi-arity fn value the kernel
;; dispatches through afn_pick WITHOUT an argument pack) from fixed-arity closures, callable at 0, 1 and 2 arguments,
;; answering 0, the argument and the sum? program_runtime.vs f940 exports `prog:make-arity-fn/1` over a list
;; (count fn count fn …) — the row `defn` with several arities already calls ($sv_alam). This probe calls it from a program
;; and times the three call shapes the step protocol would use (a local fn value, the minted 'afn ', a multi-arity defn).
(ns afnprobe)

;; `make-arity-fn` is not a name a program or a core row can call: the analyzer resolves it only as the lowering of a
;; multi-arity defn passed as a value (analyzer.vs:8063) — MEASURED in THE SESSION over the dev image 5402ddae60e45ed8
;; (u2/f0/afn_session.out: `E … Unable to resolve symbol: make-arity-fn in this context` for a vs.core defn) and as a program
;; (afn_probe.compile.log, X 2). So the 'afn ' under test is `multi` passed as a value, which IS that lowering.
(defn multi ([] 0) ([x] x) ([x y] (+ x y)))
(def local-f (fn [x y] (+ x y)))

(println "ANSWERS multi" (multi) (multi 7) (multi 2 3) "as-a-value" (let [a multi] (str (a) " " (a 7) " " (a 2 3))) "fn?" (fn? multi))

(defn time-calls [label f n]
  (let [t0 (System/nanoTime)
        r (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc 1)) acc))
        ns (quot (- (System/nanoTime) t0) n)]
    (println (str "ROW " label " n=" n " result=" r " ns/call=" ns))))

(time-calls "local-fn-value" local-f 1000000)
(time-calls "multi-arity-defn" multi 1000000)
(time-calls "plus" + 1000000)
(println "DONE")
