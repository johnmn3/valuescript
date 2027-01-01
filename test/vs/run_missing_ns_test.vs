(ns run-missing-ns-test
  "A required file that is not there is named before the run compiles anything (vs.main.run run-program, located;
   vs.main.build missing-ns), and a namespace that needs no file of its own is not called missing. The runs themselves:
   test/hosts/missing-file/driver.vs.
   MEASURED before (2026-12-28): `vs run` of (ns m (:require [k.c :as c])) (println (c/u 1)), k/c nowhere, exited 1,
   \"Attempting to call unbound fn: #'k.c/u\"."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.main.build :as b]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]))

(def runs (atom 0))
(defn- missing
  "what is missing of m.vs, or of the file named :main, over the files {path text}"
  [files]
  (let [dir (str "/build/run-missing-ns-test-" (swap! runs inc))]
  (fs/rm-rf dir)
  (doseq [[f t] files :when (string? f)] (fs/mkdirs (fs/dirname (str dir "/" f))) (fs/write-file (str dir "/" f) t))
  (let [ctx (c/context "" "/" {"VS_SOURCE_DIR" dir})
        r (b/missing-ns ctx (str dir "/" (get files :main "m.vs")) (fn [p] (str/starts-with? p "/src/")))]
    (fs/rm-rf dir)
    r)))
(def m "(ns m (:require [k.c :as c]))\n(println (c/u 1))\n")

(deftest a-missing-file-is-named
  (is (= ["k.c" "m.vs"] (missing {"m.vs" m})) "the program's own")
  (is (nil? (missing {"m.vs" m "k/c.clj" "(ns k.c)\n(defn u [x] x)\n"})) "it is there")
  (is (= ["k.c" "m.clj"] (missing {:main "m.clj" "m.clj" m})) "a .clj program")
  (is (= ["k.d" "c.clj"] (missing {"m.vs" m "k/c.clj" "(ns k.c (:require [k.d]))\n(defn u [x] x)\n"})) "a required file's")
  (is (= ["k.d" "m.vs"] (missing {"m.vs" "(ns m (:use [k c [d :only [v]]]))\n" "k/c.clj" "(ns k.c)\n"})) "one of a prefix list's")
  (is (nil? (missing {"m.vs" "(ns m (:use [k c d]) (:require (k [e :as-alias e])))\n" "k/c.clj" "(ns k.c)\n" "k/d.clj" "(ns k.d)\n"})) "all of it there, and an alias")
  (is (= ["k.c" "m.vs"] (missing {"m.vs" "(ns m)\n(require '[k.c :as c])\n"})) "a require form's"))

(deftest a-namespace-without-a-file-is-not-missing
  (is (nil? (missing {"m.vs" "(ns m (:require [k.a] [k.c :as c]))\n(c/u 1)\n" "k/a.clj" "(ns k.a)\n(in-ns 'k.c)\n(clojure.core/defn u [x] x)\n"})) "in-ns")
  (is (nil? (missing {"m.vs" "(ns m (:require [k.a] [k.c :as c]))\n(c/u 1)\n" "k/a.clj" "(ns k.a)\n(ns ^{:doc \"made here\"} k.c)\n(defn u [x] x)\n"})) "a second ns form")
  (is (= ["k.c" "m.vs"] (missing {"m.vs" "(ns m (:require [k.a] [k.c :as c]))\n(c/u 1)\n" "k/a.clj" "(ns k.a)\n;; (in-ns 'k.c)\n(def s \"(in-ns 'k.c)\")\n"})) "only spoken of")
  (is (nil? (missing {"m.vs" "(ns m)\n(try (require 'k.c) (catch Exception e nil))\n"})) "asked for in a try")
  (is (nil? (missing {"m.vs" "(ns m (:require [k.c :as-alias c]))\n(println ::c/u)\n"})) "an alias alone loads nothing")
  (is (= ["k.c" "m.vs"] (missing {"m.vs" "(ns m (:require [k.d :as-alias d] [k.c :as c]))\n"})) "beside one that loads"))
