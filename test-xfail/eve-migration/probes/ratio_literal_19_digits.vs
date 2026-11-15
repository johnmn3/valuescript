;; ratio_literal_19_digits.vs — EM4's seed (2026-10-19 ET): a ratio LITERAL whose numerator or denominator has 19 or
;; more digits traps the reader of this base's builder — `wasm unreachable` under vs.reader/vs-read-number →
;; vs-number-finish → program/ratl, before any form is emitted (the compile dies, no V rows). 18 digits read
;; (1/999999999999999999); so do a bigint literal of any size (340282366920938463463374607431768211456N), a decimal
;; (1.50M) and the same ratio computed: (/ 1 1000000000000000000N). Clojure 1.12 reads all of them.
;;   vs compile ratio_literal_19_digits.vs -o r.wasm   → "failed to run main module …valuescript.wasm", wasm trap
;; Found as EM5's eve.numeric-tags-test (ratios-round-trip: -1/340282366920938463463374607431768211456) not compiling
;; on VS; EM4's vehicle (tools/mktree.sh) writes that one literal as its computed value to read the rest.
(ns em4.ratio-literal-19-digits)

(prn 1/1000000000000000000)
