;; vs-test-timeout: 120
(ns l10.string-units-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; L10 C6 (numstr-03) — the string-unit hazard: the pairing rule of vs/docs/semantics.md "## Strings: three index units".
;;
;; Contract: Clojure answers ONE unit for a string (UTF-16 chars, B1). In a user namespace the CHAR view is count, nth,
;; subs, clojure.string/index-of AND the JDK String methods .substring .indexOf .lastIndexOf .charAt — the analyzer
;; lowers those dot forms to vs.core's char helpers (analyzer.vs: .substring → vs.core/char-subs, c6283; 2-arg .indexOf /
;; .lastIndexOf → vs.core/prog-h-jindex-of / prog-h-jlast-index-of, D69; 3-arg, c6244). The BYTE view is the host
;; methods Java's String does not have (.-length .charCodeAt .slice, UTF-8 bytes: vs/docs/abi.md §Bytes). An index pairs
;; with its OWN view. Both pairings below are Clojure's answer to
;;   (let [s "héllo"] (subs s (.indexOf s "l")))  =>  "llo"    (oracle: babashka 1.13.225)
;;
;; 2026-12-06: c6-dot-forms-compose pinned [6 3 "é"] — .indexOf and .substring in bytes — from before c6283 / D69 moved
;; them to the char view; the shipped pair answers [6 2 "él"] (red since, re-derived on kold and kland, 2026-12-05).
;; Re-pinned to the char view the analyzer lowers to and up1_host_surface_test / pkt_a1_values_test pin; .-length stays
;; the byte count.

(deftest c6-char-view-composes
  (testing "subs with clojure.string/index-of: one unit (chars)"
    (is (= "llo" (let [s "héllo"] (subs s (str/index-of s "l")))))
    (is (= [5 2 "él"] (let [s "héllo"] [(count s) (str/index-of s "l") (subs s 1 3)])))))

(deftest c6-dot-forms-compose
  (testing ".substring with .indexOf: one unit (chars, the JDK's — c6283, D69); .-length is the byte count"
    (is (= "llo" (let [s "héllo"] (.substring s (.indexOf s "l")))))
    (is (= [6 2 "él"] (let [s "héllo"] [(.-length s) (.indexOf s "l") (.substring s 1 3)])))))
