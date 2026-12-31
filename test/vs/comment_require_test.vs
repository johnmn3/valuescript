(ns comment-require-test
  "vs.main.read/top-level-requires: a require Clojure never evaluates names no library: one in a (comment …), one behind #_.
   What it cost is test/hosts/comment-require/driver.vs."
  (:require [clojure.test :refer [deftest is]]
            [vs.main.read :as rd]))

(deftest requires-read
  (is (= ["a.b" "c.d"] (rd/top-level-requires "(require 'a.b '[c.d :as d])")))
  (is (= ["a.b"] (rd/top-level-requires "(defn f [] (when true (require 'a.b)))")))
  (is (= ["e.f"] (rd/top-level-requires "(comment (let [x (inc 1)] (require '[c.d :as d])) (use 'g.h))\n(require 'e.f)")))
  (is (= [] (rd/top-level-requires "(clojure.core/comment\n (require 'a.b))")))
  (is (= ["e.f"] (rd/top-level-requires "#_(require 'a.b) #_ (require 'c.d) (require 'e.f)")))
  (is (= ["e.f"] (rd/top-level-requires "#_[(require 'a.b)] #_ #_ (require 'c.d) (use 'g.h) (require 'e.f)")))
  (is (= ["a.b" "c.d"] (rd/top-level-requires "#_\"a note\" (require 'a.b) (f#_ 1) #_:k (require 'c.d)")))
  (is (= ["a.b"] (rd/top-level-requires "(comment \")\" \\) (use 'x.y)) (commented 1) (require 'a.b)"))))
