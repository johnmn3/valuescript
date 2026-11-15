;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p8 is named in no line of the ledger (p1–p7, p9 are); reconstructed wholly as a defmulti/defmethod probe,
;; the remaining top-level definer family the p-set does not cover.
;; expect: 9
(ns p8)
(defmulti area :shape)
(defmethod area :sq [m] (* (:s m) (:s m)))
(println (area {:shape :sq :s 3}))
