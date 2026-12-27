(ns launch-dirs-test
  "The folders a kept launch checks (vs.main.run found-dirs): a file that would now be found before the one the launch
   read is in one of them, whether its folder stood before or not."
  (:require [clojure.test :refer [deftest is]]
            [vs.main.fs :as fs]
            [vs.main.run :as run]))

(def dir "build/launch-dirs-test")
(defn- at [& xs] (apply str dir xs))

(deftest every-earlier-place-is-watched
  (fs/rm-rf dir)
  (doseq [d ["/p/lx" "/q/src" "/r/lx/deep" "/z"]] (fs/mkdirs (at d)))
  (let [roots [(at "/p") (at "/q/src") (at "/gone") (at "/r") (at "/z")]
        ds (set (run/found-dirs roots [(at "/p/m.vs") (at "/r/lx/a.vs") (at "/r/lx/deep/b.vs") "/else/c.vs"]))]
    (is (contains? ds (at "/p")) "beside the program")
    (is (contains? ds (at "/p/lx")) "an earlier root that has the folder")
    (is (contains? ds (at "/q/src")) "one that has not: the nearest folder above it")
    (is (contains? ds (at "/gone")) "a root that is not there")
    (is (contains? ds (at "/r/lx/deep")) "the source's own")
    (is (not (contains? ds (at "/z"))) "no root after the source's own")
    (is (contains? ds "/else") "a source under no root"))
  (fs/rm-rf dir))
