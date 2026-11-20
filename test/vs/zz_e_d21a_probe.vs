;; Landing E D21 probe A — (par-xf-apply (map inc) [1 2 3]) must answer [2 3 4].
;; On the pre-fix pair the fold engine's slice-count path (prog-h-fold-k)
;; names a bare `quot` in a core member body (D21).
(ns e-d21a-probe)
(println "D21A" (par-xf-apply (map inc) [1 2 3]))
