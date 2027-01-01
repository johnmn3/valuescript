(ns shim-trees-test
  "vs.main.java/shim-trees: the trees a program with a Java class is searched for the files that register its methods.
   MEASURED (2027-01-01): src/engine was searched too, the folder an installed engine pack is unpacked in; with a pack of
   10,411 objects and 16,982 files of a stream `vs run` of a small program with a HashMap took 6,859 ms, and 4,891 with
   those two folders away. The engine holds no class file."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.java :as j]))

(def root "/.vs-src-test/shim-trees")
(def src (str root "/src"))

(defn- put! [p text] (fs/mkdirs (fs/dirname (str src "/" p))) (fs/write-file (str src "/" p) text))

(defn- fresh! []
  (fs/rm-rf root)
  (put! "java/util/A.vs" "(ns java.util.A)\n(register-class! \"java.util.A\" {\"go\" (fn [x] x)})\n")
  (put! "clojure/lang/B.vs" "(ns clojure.lang.B)\n(register-class! \"clojure.lang.B\" {\"go\" (fn [x] x)})\n")
  (put! "edit/c.vs" "(ns edit.c)\n(def handlers {\"go\" 1})\n")
  (put! "vs/interop.vs" "(ns vs.interop)\n(register-class! \"x.Y\" {})\n")
  (put! "engine/aot/prebuilt/objects/linux/1.o" "o")
  (put! "engine/aot/prebuilt/vs-hosts/eve-stream/k/r.vs" "(register-class! \"x.Z\" {\"go\" 1})\n"))

(deftest the-engine-is-not-searched
  (fresh!)
  (let [x (c/context root "/" {})
        trees (#'vs.main.java/shim-trees x src)]
    (is (= ["clojure" "java"] (mapv fs/basename trees)) "the trees that register a class, without vs/ and the engine")
    (is (= [] (vec (filter (fn [k] (str/includes? (pr-str k) "/engine")) (keys @(:memo x)))))
        "nothing under the engine was listed or read"))
  (fs/rm-rf root))
