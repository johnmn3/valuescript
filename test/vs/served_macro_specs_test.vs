(ns served-macro-specs-test
  "A file that calls a macro of a precompiled library is told from one that does not (vs.toolchain.served calls-macro),
   however its require names the library: a missed one would be compiled with the macro's call as a function's."
  (:require [clojure.test :refer [deftest are]]
            [vs.main.fs :as fs]
            [vs.toolchain.served :as served]))

(def d "/build/served-macro-specs-test")

(defn calls? [text]
  (fs/mkdirs d)
  (fs/write-file (str d "/macros") "p.lib/mac\n")
  (fs/write-file (str d "/m.clj") text)
  (let [r (atom nil)] (with-out-str (reset! r (served/calls-macro d [[(str d "/m.clj") "m"]]))) (= 0 @r)))

(deftest a-macro-of-the-library-is-called
  (are [text] (calls? text)
    "(ns m (:require [p.lib :as l]))\n(l/mac 1)"
    "(ns m (:require [p.lib :refer [f mac]]))\n(mac 1)"
    "(ns m (:require [p.lib :refer :all]))\n(mac 1)"
    "(ns m (:require p.lib))\n(p.lib/mac 1)"
    "(ns m (:require #?(:clj [p.lib :as l] :cljs [q :as l])))\n(l/mac 1)"
    "(ns m (:require [p.lib #?@(:vs [:as l])]))\n(l/mac 1)"
    "(ns m (:require [p x [lib :as l]]))\n(l/mac 1)"
    "(ns m (:require (p [lib :refer [mac]])))\n(mac 1)"
    "(ns m (:require [p lib]))\n(p.lib/mac 1)"
    "(require '[p [lib :as l]])\n(l/mac 1)"
    "(require '(p [lib :as l]))\n(l/mac 1)"))

(deftest none-is
  (are [text] (not (calls? text))
    "(ns m (:require [p.lib :as l]))\n(l/f 1) (mac 1)"
    "(ns m (:require [p.lib :refer [f]]))\n(mac 1)"
    "(ns m (:require [p x [y :as l]]))\n(l/mac 1)"
    "(ns m (:require [q [lib :as l]]))\n(l/mac 1)"))
