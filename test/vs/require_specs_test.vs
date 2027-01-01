(ns require-specs-test
  "What the front reads a require or use to name (vs.main.read libspecs): Clojure's rule, a vector is a library's spec when
   its second item is absent, nil or a keyword; every other vector, and a list, is a prefix list. The expected names are
   those Clojure 1.12's own load-libs hands to load-lib for the same specs (2026-12-28, on the JVM)."
  (:require [clojure.test :refer [deftest is are]]
            [vs.main.read :as rd]))

(deftest the-ns-form
  (are [names clauses] (= names (rd/requires (str "(ns m \"doc\" " clauses ")") "clj"))
    ["ring.middleware.params" "ring.middleware.flash"] "(:use [ring.middleware params flash])"
    ["ring.middleware.params" "ring.middleware.flash"] "(:use (ring.middleware params flash))"
    ["p.a" "p.b" "p.c" "q"] "(:require [p a [b :as x :refer [f g]] [c :refer (h)]] [q :as r])"
    ["p.b"] "(:require [p [b :as x]])"
    ["p.b"] "(:use [p [b :only [f] :rename {f g}]])"
    ["p" "q" "r" "s"] "(:require p [q] [r nil] [s :as t] :reload)"
    ["p.a"] "(:require [p #?(:clj a :cljs b)])"
    ["p"] "(:require [p #?@(:clj [:as x])])"
    ["q"] "(:require [p :as-alias a] [q :as-alias b :as c])"
    ["p.a" "p.b"] "(:require ^:x [p ^:y a ^{:z 1} [b :as c]])"))

(deftest a-require-form
  (are [names text] (= names (rd/top-level-requires text))
    ["p.a" "p.b"] "(require '[p a [b :as x]])"
    ["p.a" "p.b"] "(require '(p a [b :only (f)]) :reload)"
    ["p.a" "q" "r"] "(use '[p [a :only [f]]] 'q '[r :only (g)])"
    ["p.a" "p.b" "q"] "(clojure.core/require (quote (p a (b :as c))) (quote [q :as r]))"
    ["p" "q"] "(require '[p :as x] '[q])"
    [] "(require (symbol (str \"p\" x)))"))

(deftest a-probe-in-a-try
  (is (= ["p.a" "p.b"] (rd/guarded "(ns m)\n(try (require '[p a [b :as x]]) (catch Exception e nil))" "clj")))
  (is (= ["p.b"] (rd/guarded "(ns m (:require [p a]))\n(try (require '[p a b]) (catch Exception e nil))" "clj"))))

(deftest the-names-a-file-keeps
  (is (= #{"f" "map"} (:own (rd/own-names "(ns m (:require [p [a :refer [map]]] [q :refer [f]]))"))))
  (is (= [["io.github.u.r" "https://github.com/u/r" "abc"]]
         (map vec (rd/git-deps "(ns m (:require [p a b] [io.github.u.r :sha \"abc\"]))" "clj")))))
