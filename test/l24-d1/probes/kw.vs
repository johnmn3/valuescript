;; l24-d1 (U1.1 var?): kw — `(println :a)` → :a. On builder 15cdd5f897af8d8e (a universe minted by the shipped builder,
;; whose analyzer's var-member guard put a by-name `var?` into the compiler's own keyword reads) it stopped at analysis,
;; `X 2 0 1377 var?` (crc 75); on the shipped pair 3967497266143636 `(println {:a 1})` → {:a 1}.
;; expect: :a
(ns kw)
(println :a)
