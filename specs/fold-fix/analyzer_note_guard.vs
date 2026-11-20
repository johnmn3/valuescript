                  ;; THE WALK'S OWN REWRITE IS NOT A SECOND DEFINITION (2026-11-14; f1-note-def!'s rule, f1-walk-q): the
                  ;; rewritten form of the def the walk is rewriting — and that form's def expansion — is analyzed again
                  ;; while the walk is busy and reaches here as a root-scope form with another text than its source's.
                  ;; Noted, it marked the name :twice-defined and dropped its form: MEASURED on dev image
                  ;; 9fe98806b43f3304, the entry of a unit defn holding a recognised P1 site (vanilla's fold-chunk shape)
                  ;; read `form-nil flags [:twice-defined]` once its own lowering was analyzed, so every later reader of
                  ;; that def — the seed gate's proof (b) (macros.vs -agg-def-fold-p1?), the direct fold walk's chunk fn —
                  ;; refused the very defn the aggregation walk had just lowered. The entry keeps the source form.
                  (if (deref auto-walk-busy) (= (deref f1-walk-q) q) false) nil
