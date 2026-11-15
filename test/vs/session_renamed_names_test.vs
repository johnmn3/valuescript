(ns session-renamed-names-test
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [clojure.set]
            [clojure.walk]))

;; model-migration U2.4: a call the analyzer writes under a QUALIFIED name whose body is a core.vs arity member reaches it —
;; in a linked program and in THE SESSION alike. Two families: the analyzer's renames in a user namespace (analyzer.vs
;; num-core-name / text-core-name: `read-string` -> vs.core/num-read-string, `subs` -> vs.core/char-subs, `+` at three
;; args -> vs.core/num-add, member vs.core/prog--vs-core--num-add--3 …) and the clojure.* names the core carries
;; (vs.core/prog--clojure-set--union--& …). THE LINK resolves them at step (0b) of $st_resolve, the member under the
;; mangled name. MEASURED 2026-10-31 on the :redef image a63ab7aa: THE SESSION's by-name route (program-runtime $fn_fi) took
;; (0b) for a bare name only and threw the name itself — 12 of the 83 renamed names at the arity called, and 51 of 51
;; clojure.* names (`(read-string "1")` -> `text=vs.core/num-read-string`). Every call here stays at three args or fewer
;; (four and more is Lane F's u.d4-u.d8 route). This file is a `vs test` file and is also sent through THE SESSION form by
;; form (vs/toolchain/fast-loop's request seam).

(deftest the-renamed-core-names-answer
  (is (= 12 (read-string "12")))
  (is (= "bc" (subs "abc" 1)))
  (is (= 6 (+ 1 2 3)))
  (is (= 24 (* 2 3 4)))
  (is (= 6 (+' 1 2 3)))
  (is (= 24 (*' 2 3 4)))
  (is (= 5 (max 1 5 3)))
  (is (= 2 (min 4 2 9)))
  (is (= 1 (bit-and 7 3 1)))
  (is (= 7 (bit-or 1 2 4)))
  (is (= 7 (bit-xor 1 2 4)))
  (is (= 4 (bit-and-not 7 1 2))))

(deftest the-core-carried-clojure-names-answer
  (is (= 3 (count (clojure.set/union #{1 2} #{3}))))
  (is (= "{:a 1}" (str (clojure.walk/keywordize-keys {"a" 1}))))
  (is (= "ab" (str/join ["a" "b"])))
  (is (= "Abc" (str/capitalize "abc"))))
