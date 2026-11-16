;; unary minus (op 2 at argc 1): 0 - x, checked for a long (n_neg mode 0's overflow throw on
;; Long/MIN_VALUE), f64-neg for a Double — the rung form of prog:vs.core/num-sub/1
;; (LOOPCALL lane, DIAGNOSIS.md §5 fragment 3; the checked tail is w5-emit-rung-step's own
;; (w5-emit-long-checked mb node 2 1 -1 0) for op 2, and the stack order — constant 0 first,
;; operand second — is what w5-emit-long-checked's s0/s1 pops compute as s0 - s1)
(defn w5-emit-rung-neg [mb node env]
  (let [a (call-arg node 0) c (w5-rung-mt a env)]
    (if (= c 0xF2)
      (do (w5-i64-const mb 0)
          (w5-emit-rung mb a env c)
          (if (w5-range-safe-env? node env)
            (w5-op mb 0x7d)
            (w5-emit-long-checked mb node 2 1 -1 0)))
      (do (w5-emit-rung mb a env c) (w5-op mb 0x9a)))
    c))
