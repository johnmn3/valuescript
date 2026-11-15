;; U1.2 (2026-10-30): up1_host_surface_test's smallest red, u1e — a var's name read through the Java surface. The `.sym`
;; spelling composes the Java prelude (vs/interop.vs, clojure/lang/{Symbol,Keyword,Var}.vs) in front, and on the
;; universe-scoped pair 5 e77de69812d7b11b the compile traps at prelude form 82 (clojure.lang.Keyword's `intern`), rc 134,
;; in program/strid <- vs.analyzer/vs-analyze-symbol: the string intern's hm_get reads a corrupted table node after a
;; scope toss's LOST close freed a block still in use (frees off in that one kernel function frame all 94 forms). The
;; shipped builder 3967497266143636 prints vfld. Its gate: a VALID module, then vfld.
;; expect: vfld
(def vfld 7)
(println (name (.sym (var vfld))))
