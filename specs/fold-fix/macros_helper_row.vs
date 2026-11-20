;; the generated tier-1 helper's row: nf stage! calls then add! (2026-11-14: restored from the form pair c0ed2a39 was
;; built with). SPEED-UNIT-2 item E had replaced it by ONE fused call, (add-row! tab name v0 … v6), on an ESTIMATE of
;; -0.5 … -0.7 us a row. MEASURED on pair f6f77930 (probes/pscr_cost.vs, one thread, 250,000 rows over 407 stations, the
;; same table both ways): add-row! 1,833 ms, stage! x4 + add! 837 ms, the loop alone 594 ms — 4.96 us a row against
;; 0.97. A call of nine operands is past this compiler's fixed-operand limit (the rule -agg-extract-3 states for
;; params) and takes the many-operand path on every row; five calls of two to four operands do not. It is the whole of
;; the composed tree's loss on vanilla_1brc against the stock pair (the lowered loop 2,792 ms against 1,894 per
;; 250,000 rows with every primitive as fast or faster; probes/cost_min.vs).
(defn- -agg-helper-row [ops n tab t]
  (loop [i (- n 1)
         acc (-list3 (-agg-pscr "add!") tab (-sym "name"))]
    (if (< i 0)
      acc
      (let [o (-fnth (-fnth ops i) 1)]
        (recur (- i 1)
               (-list3 (-sym "do")
                       (-list4 (-agg-pscr "stage!") tab i (if (reader-keyword? o) t o))
                       acc))))))
