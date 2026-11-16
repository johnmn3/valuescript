;; the lowered form: (let [java-io-f__ f] (if (string? java-io-f__) (vs.core/prog--slurp--1 java-io-f__)
;; (vs.interop/-slurp java-io-f__))) for slurp — SLURP LANE 2026-11-14: the string branch calls core's
;; prog--slurp--1, NOT the bare (slurp java-io-f__): a linked program's bare slurp is served by the kernel
;; row prog:slurp/1 (program_runtime.vs $f899, slurp0), the eager whole-file WASI read, so W7's deferred
;; arm (core.vs prog--slurp--1 -> deferred-text-of -> file-range-of) was unreachable from any program whose
;; source was not a literal. prog--slurp--1 itself is the exact fallback discipline: a regular file answers
;; its deferred text (open + stamp, no read); anything the file-range machinery cannot serve (open fails,
;; filetype not 4, no wasi/fd-filestat row) falls through inside it to wasi/path-read's eager text with
;; file-bytes' error contract. spit keeps the bare head: there is no deferred spit, prog:spit/2 is its arm.
;; the same for spit with java-io-c__ the content; with options, (vs.interop/-slurp f (hash-map opt …))
(defn java-io-form [head form]
  (let [nm     (reader-symbol-name head)
        n      (form-count form)
        f      (reader-symbol "java-io-f__")
        c      (reader-symbol "java-io-c__")
        target (vs.reader-host/sym (if (= nm "slurp") "-slurp" "-spit") "vs.interop")
        defer  (vs.reader-host/sym "prog--slurp--1" "vs.core")
        lead   (if (= nm "slurp") 2 3)]
    (if (= n lead)
      (make-list (accumulator-3 (reader-symbol "let")
                                (make-vector (if (= nm "slurp")
                                               (accumulator-2 f (form-nth form 1))
                                               (accumulator-4 f (form-nth form 1) c (form-nth form 2))))
                                (make-list (accumulator-4 (reader-symbol "if")
                                                          (make-list (accumulator-2 (reader-symbol "string?") f))
                                                          (make-list (if (= nm "slurp") (accumulator-2 defer f) (accumulator-3 head f c)))
                                                          (make-list (if (= nm "slurp") (accumulator-2 target f) (accumulator-3 target f c)))))))
      (make-list (__vs-jsConcat (if (= nm "slurp")
                                  (accumulator-2 target (form-nth form 1))
                                  (accumulator-3 target (form-nth form 1) (form-nth form 2)))
                                (accumulator-1 (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "hash-map"))
                                                                         (form-slice form lead)))))))))

