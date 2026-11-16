;; Probe: print wasi/file-size (kernel i64-load of fd_filestat size @32) for a path.
;; Used by specs/fold-fix/mac/check-file-size64.sh against a file larger than 4 GiB.
;; vs.core/file-range-of and vs.core/file-range-size are not in the minimal core a
;; program is linked over (they are internal to slurp / split-lines).
(ns file-size64-probe)

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))

(def fd (wasi/open file))
(println "path" file)
(println "wasi/file-size" (if (nil? fd) nil (wasi/file-size fd)))
(when fd (wasi/close fd))
