(ns k6-macro-resolve-fn-test
  (:require [clojure.test :refer [deftest is]]))

;; A macro that reads a fn through its Var by name while it expands — `(resolve 'ns/f)` then a call of what it found —
;; as camel-snake-kebab's defconversion reads camel-snake-kebab.internals.misc/capitalize-http-header. THE SESSION
;; follows a top-level defn with the store of its fn in its Var (vs.analyzer ses-defn-store), so the Var holds the fn, as
;; Clojure's compiler has it; a defn links by name and the lazy install alone never set the Var. MEASURED before (dev image d73a1de7f5f302a5-01674f860ea346b1,
;; `session lazy macros`): the resolve answered a Var with no root and the call stopped `E … NullPointerException`;
;; usermanager's `vs run` stopped so at form 2558.

(declare suffix)
(defn cap-h [s] (str "<" (suffix s) ">"))
(defn suffix [s] (str s "!"))
(defn conv [f s] (f s))

(defn name-of [sym] (conv (resolve sym) "x"))
(defmacro resolved-name [sym] (name-of sym))
(defmacro through-var [] (@#'k6-macro-resolve-fn-test/cap-h "v"))

(deftest a-macro-calls-a-fn-it-resolves-by-name
  (is (= "<x!>" (resolved-name k6-macro-resolve-fn-test/cap-h)))
  (is (= "x!" (resolved-name suffix)))
  (is (= "<v!>" (through-var))))

(deftest the-fns-at-run-time
  (is (= "<y!>" (cap-h "y")))
  (is (= "<z!>" (conv (resolve 'k6-macro-resolve-fn-test/cap-h) "z"))))

;; A record or type a macro constructs while it expands: the defrecord / deftype loads before the next form
;; (vs.analyzer ses-load-now?), as clout's route-compile builds a CompiledRoute while compojure's GET expands. MEASURED
;; before (same image): (->CR "/" 7) in a macro trapped the image (`unreachable`); usermanager trapped at its routes.
(defrecord Route [source n])
(deftype Box [v])
(defn route-source [] (:source (->Route "/user" 7)))
(defmacro record-at-expansion [] (route-source))
(defmacro type-at-expansion [] (.-v (->Box 41)))
(defmacro record-literal [] (->Route "/x" 2))

(deftest a-macro-constructs-a-record-or-type
  (is (= "/user" (record-at-expansion)))
  (is (= 41 (type-at-expansion)))
  (is (= "/x" (:source (record-literal))))
  (is (instance? Route (record-literal))))
