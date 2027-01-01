(ns js-string-test
    "The CLJS-compat collation (UP1 A1 x CLJSJ). A string method reads one view: js.String counts, slices and indexes
   BYTES (its contract, vs/src/js/String.vs), so on non-ASCII text the index one method answers is the index the next
   one reads — MEASURED before, with A1's chars in js.String's count and subs: (.split \"héllo=wörld\" \"=\") answered
   [\"héllo=\" \"örld\"]. And ClojureScript has no char type: a string's element equals the one-character string of
   its text — MEASURED before: secretary's (= \"/\" (first uri)) answered false and its dispatch! matched no route."
    (:require [clojure.test :refer [deftest is]]))

(def s "héllo=wörld")

(deftest one-view-on-non-ascii-text
         ;; splint/disable reason: this deftest's subject is JS String method interop
         ;; itself (.split/.substring/.slice/.indexOf/.charCodeAt on a JS string) —
         ;; the clojure.string equivalents are covered by other tests.
         #_{:splint/disable [style/prefer-clj-string]}
         (is (= ["héllo" "wörld"] (vec (.split s "="))))
         (is (= "wörld" (.substring s (inc (.indexOf s "=")))))
         (is (= "héllo" (.slice s 0 (.indexOf s "="))))
         (is (= "wörld" (subs s (inc (.indexOf s "=")))))
         (is (= 100 (.charCodeAt s (dec (.-length s)))))
         (is (= (.indexOf s "=") (.lastIndexOf s "=" (.-length s)))))

(deftest a-char-is-a-one-character-string
         (is (= "/" (first "/users")))
         (is (= "/" (first "/users")))
         (is (= \/ (first "/users")))
         (is (= "a" \a "a"))
         (is (not= "/" (first "users")))
         (is (not (not= "/" (first "/users")))))

;; JavaScript's replace: a string target names its first occurrence, `$&` in the replacement is the match. A program of the
;; language has Java's, every occurrence and literal (test/vs/host_interop_g3_test.vs)
(deftest replace-is-javascripts
         #_{:splint/disable [style/prefer-clj-string]}
         (is (= "cba" (.replace "aba" "a" "c")))
         (is (= "[a]ba" (.replace "aba" "a" "[$&]"))))
