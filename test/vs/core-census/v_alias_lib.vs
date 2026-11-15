;; C15 fixture (not a test): the namespace v_alias_test.vs requires as `v`. It defines names the analyzer's v/
;; rewrite would otherwise take (int-array) and one it would not (upper-case).
(ns v-alias-lib)
(defn int-array [n] [:lib n])
(defn upper-case [s] :lib-upper)
