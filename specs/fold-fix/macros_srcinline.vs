(defn f6-src-inline? [src]
  (cond
    (vs.form-runtime/isVector src) true
    (analyzer-string? src) true
    (vs.form-runtime/isList src)
    (let [h (-fnth src 0)
          n (vs.form-runtime/formCount src)]
      (cond
        (or (f6-sym-named? h "var") (f6-sym-named? h "var-get")
            (f6-sym-named? h "deref") (f6-sym-named? h "quote"))
        false
        (or (f6-sym-named? h "map") (f6-sym-named? h "filter")
            (f6-sym-named? h "remove") (f6-sym-named? h "keep")
            (f6-sym-named? h "mapcat") (f6-sym-named? h "sequence")
            (f6-sym-named? h "eduction") (f6-sym-named? h "take")
            (f6-sym-named? h "drop"))
        (f6-src-inline? (-fnth src (- n 1))) :else
        (= (inferPurity src nil) "pure")))
    :else false))
