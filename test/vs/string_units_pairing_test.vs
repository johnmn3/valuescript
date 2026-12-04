;; vs-test-timeout: 120
(ns l10.string-units-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; L10 C6 (numstr-03) — the string-unit hazard: the pairing rule of vs/docs/semantics.md "## Strings: three index units".
;;
;; Contract: Clojure answers ONE unit for a string (UTF-16 chars on the JVM; code points here, UP1 A1). VSv2 keeps two
;; views side by side in a user namespace — the CHAR view (count, nth, subs, clojure.string/index-of) and the BYTE
;; view of the host methods (.-length .charCodeAt .slice, UTF-8 bytes: vs/docs/abi.md §Bytes; .indexOf .lastIndexOf
;; .substring are the JDK's chars in a user namespace since c6283 and D69). An index pairs with its OWN view. Both
;; pairings below are Clojure's answer to
;;   (let [s "héllo"] (subs s (.indexOf s "l")))  =>  "llo"    (oracle: babashka 1.13.225)
;; and both pass on the committed builder; the section tells a program to use them.

(deftest c6-char-view-composes
  (testing "subs with clojure.string/index-of: one unit (code points)"
    (is (= "llo" (let [s "héllo"] (subs s (str/index-of s "l")))))
    (is (= [5 2 "él"] (let [s "héllo"] [(count s) (str/index-of s "l") (subs s 1 3)])))))

(deftest c6-byte-view-composes
  (testing ".substring with .indexOf: one unit, chars in a user namespace (the JDK's, c6283 and D69)"
    ;; until 2026-12-04 this case pinned the host leg's bytes, [6 3 "é"]: a user namespace's .indexOf (D69) and
    ;; .substring (c6283) are the JDK's since, and pair with each other in chars; .-length and .charCodeAt read bytes
    (is (= "llo" (let [s "héllo"] (.substring s (.indexOf s "l")))))
    (is (= [6 2 "él" 195] (let [s "héllo"] [(.-length s) (.indexOf s "l") (.substring s 1 3) (.charCodeAt s 1)])))))
