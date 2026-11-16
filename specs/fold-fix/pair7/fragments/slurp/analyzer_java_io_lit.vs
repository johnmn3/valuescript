(defn java-io-call? [head form scope ns]
  ;; LITERAL (rides after the required SLURP splice): a plain (slurp "path")
  ;; lowers through java-io-form, whose string branch is the deferred arm.
  ;; spit of a literal path keeps the exclusion.
  (if (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (java-lowering? ns))
    (let [nm (reader-symbol-name head)
          n  (form-count form)]
      (if (and (or (and (= nm "slurp") (>= n 2)) (and (= nm "spit") (>= n 3)))
               (nil? (scope-local scope nm))
               (nil? (vs.analyzer-scope/nsc-resolve ns nm))
               (not (vs.analyzer-scope/nsc-defs-has? ns nm)))
        (let [src   (form-nth form 1)
              plain (if (= nm "slurp") (= n 2) (= n 3))]
          (if (reader-symbol? src)                         ;; a symbol is a tagged string: asked first
            (not (and (nil? (reader-symbol-ns src)) (= (reader-symbol-name src) "java-io-f__")))
            (if (= nm "slurp") true (not (and plain (string-form? src))))))
        false))
    false))
