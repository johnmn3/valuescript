;; U1.1 test-file red (2026-10-29): the smallest `try` whose thunk captures a local — the shape every clojure.test `is`
;; inside a `let` takes (macros.vs m08-guard wraps each `is` in a try; the stage-4 pre-pass's $mkthunk turns the try
;; body into an IRFn capturing the let's locals). Its meta map and closedOver vec were minted unheld; on probe pair 4
;; dea527b58ef864b5 the scoped emitter's closed-at reads freed them: 3 / 3 compiles linked an invalid module
;; (`clo-…: type mismatch: expected i32, found f64`, form 0 `V 0 453` vs the shipped builder's 455); a number capture
;; also trapped in closed-at's nth. The shipped builder 3967497266143636 prints 41. Its gate: a VALID module, then 41.
;; expect: 41
(let [m {:k 41}]
  (println (try (:k m) (catch :default e 0))))
