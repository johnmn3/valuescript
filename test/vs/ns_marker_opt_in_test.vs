;; vs-test-timeout: 120
(ns l10.marker-opt-in-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L10 C3 (numstr-01) — a namespace whose `ns` form carries {:vs/lang true} compiles under the LANGUAGE model whatever its
;; name: `count` in bytes (vs/docs/abi.md §Bytes), the 32-bit bit rows (vs/docs/semantics.md "Bit operations"), the
;; language's own `=` (a number equals a number). The key is the marker, not the name (evidence-ten-readers.md:39,
;; remedy (a)); without this file C1/C2 could be met by deleting the model split outright.
;; Fails on a builder whose analyzer keys the model on the prefix (R4: `(ns my.lib {:vs/lang true}) (count "héllo")` => 5:
;; the marker parses and is ignored); passes on one whose analyzer reads the marker.

(deftest c3-marked-ns-counts-bytes
  (is (= 6 (count "héllo"))))

(deftest c3-marked-ns-bit-ops-are-32-bit
  (is (= 256 (bit-shift-left 1 40))))

(deftest c3-marked-ns-equality-is-the-languages
  (is (true? (= 1 1.0))))
