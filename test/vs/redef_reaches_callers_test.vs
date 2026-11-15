(ns redef-reaches-callers-test
  "THE REDEFINITION REACHES ITS CALLERS (model-migration U2.3, Act 4 G3's gate (a) in the language's own form): a defn,
   a caller of it, the defn redefined, the caller called again — the caller answers with the new body. Under `vs test`
   the unit is compiled and linked whole, and a name defined twice in a unit is called through its Var (the analyzer's
   redefinition channel), so this file pins the language's meaning. Under THE SESSION (`session exec`, the dev image
   linked `:redef`) each top-level form is one request: the defn's record is loaded and published through its Var
   (`vs.core/rt-var-of-fn`, reached by producer 5's member), the caller's record calls the callee through the u.d1
   member (`DIRECT/redef-1`: `redef-var`, then the Var's value), and the redefinition's publication is what the second
   call reaches. The image's own compiled callers of a redefined corpus fn are gate (a) on the corpus
   (vs.analyzer/vs-prim-size, the U2.2 driver), not this file."
  (:require [clojure.test :refer [deftest is]]))

(defn rrc-callee [x] (+ x 1))
(defn rrc-caller [x] (rrc-callee x))
(def rrc-before (rrc-caller 1))
(defn rrc-callee [x] (+ x 10))

(deftest redef-reaches-callers
  (is (= 2 rrc-before))
  (is (= 11 (rrc-caller 1))))
