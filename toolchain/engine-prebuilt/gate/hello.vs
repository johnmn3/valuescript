;; The file-run / compile / count / eval fixture. Packed AOT objects are keyed by this
;; module's content so a fresh `bin/vs` of this file never invokes cc.
(println (+ 1 2))
