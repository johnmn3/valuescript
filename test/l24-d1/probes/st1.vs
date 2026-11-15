;; U1.5 (2026-10-30): the core's staging block. A program that names a `lib` row (ex-info) links over the core+lib
;; template the launcher derives from the builder (`core drop <rx>`), not over the roster core. boot.vs core_main
;; initialised its staging block only to stg+4096, and pairlink reads THE DELTA's flag (stg+4112) and first module
;; (stg+4124) past it: on the landed pair 89df42fdfa96f875 the core+lib variant 30a0d9b53ad09ab0 read the stale text
;; "lazy" there, opened m2038063468.wasm and exited 95 (no module); pair 5 e77de69812d7b11b's derived core did the
;; same. The previous shipped builder 3967497266143636 prints boom. Its gate: a VALID module, then boom.
;; expect: boom
(println (ex-message (ex-info "boom" {})))
