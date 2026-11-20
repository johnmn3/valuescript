(defn d-rung-neg
  "w5-emit-rung-neg: unary minus (op 2 at argc 1) — 0 - x, checked for a long (the d-long-checked
   form of d-rung-step's dec arm, operands (0, x)), f64-neg for a Double. LOOPCALL DIAGNOSIS §5
   fragment 4, spellings cut against the pair-6 tree (d-rung-step / backend.vs:3087)."
  [cx node env]
  (let [a (jw/call-arg node 0) c (jw/w5-rung-mt a env) x (d-emit-rung cx a env c)]
    (if (= c 0xF2)
      (if (jw/w5-range-safe-env? node env)                             ;; F3r': overflow ruled out — the bare i64 sub
        (cu/dsl-list3 'wasm/- 0 x)
        (d-long-checked cx node 2 0 x 1 -1 0))
      (cu/dsl-list2 'wasm/f64-neg x))))
