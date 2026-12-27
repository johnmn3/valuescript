(ns run-edit-reuse-test
  "What a second `vs run` of an edited file may reuse (src/vs/main/run.vs, THE INCREMENTAL RUN), by the rules alone, on
   records written here: a stamp says what a definition was compiled against, and a name defined twice or redefined is
   compiled again with everything that names it. The whole path, edited files run and compared with first runs, is
   test/hosts/run-edit/driver.vs."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]
            [vs.toolchain.records :as records]
            [vs.toolchain.session :as ses]))

(def dir "build/run-edit-reuse-test")
(def root (str dir "/records"))
(def lay (str dir "/src"))

(defn- rec! [n form deps leaf]
  (let [d (str root "/p/" n)]
    (fs/mkdirs d)
    (fs/write-file (str d "/record")
                   (str "vs-record 1\nname p/" n "\nsource p.vs\nspan sha256:" (ses/sha form) " " (count form) "\n"
                        (if leaf (str "leaf fn 0 \"p/" leaf "\"\n") "") "layout value\n"))
    (when deps (fs/write-file (str d "/deps") (str/join "" (map (fn [x] (str "p/" x "\n")) deps))))))

(def forms ["(defn f [] 1)" "(defn c [] (f))" "(defn d [] (c))" "(defn g [] (f))" "(defn u [] 0)"])

(defn- tree! []
  (fs/rm-rf dir)
  (fs/mkdirs lay)
  (fs/write-file (str lay "/p.vs") (str "(ns p)\n" (str/join "\n" forms) "\n"))
  (rec! "f" (nth forms 0) nil nil)
  (rec! "c" (nth forms 1) ["f"] nil)        ; f's body inlined in it
  (rec! "d" (nth forms 2) ["c"] nil)
  (rec! "g" (nth forms 3) nil "f")          ; a direct call of f, no dependency
  (rec! "u" (nth forms 4) nil nil)
  (with-out-str (records/stamps lay root)))

(defn- stale [more] (:stale (ses/partition-set root lay ["p"] dir true "wrap" more)))

(deftest a-stamp-moves-only-with-a-compile
  (tree!)
  (is (= [] (stale {})))
  (testing "f's record replaced, its form still in the file, and nothing else compiled: its callers are stale"
    (fs/write-file (str root "/p/f/record") (str (fs/read-text (str root "/p/f/record")) "cost 1\n"))
    (with-out-str (records/stamps lay root #{"p/f"}))
    (is (= ["p/c" "p/d"] (stale {}))))
  (testing "c compiled against it, its record the same: c is fresh, and d with it"
    (with-out-str (records/stamps lay root #{"p/c"}))
    (is (= [] (stale {}))))
  (testing "a dependency that had no record when its caller was compiled"
    (rec! "u" (nth forms 4) ["g"] nil)
    (with-out-str (records/stamps lay root #{"p/f"}))
    (is (= ["p/u"] (stale {}))))
  (fs/rm-rf dir))

(deftest a-changed-mark-recompiles-what-names-it
  (tree!)
  (is (= ["p/c" "p/d" "p/f" "p/g"] (stale {"p/f" "redefined"})))
  (is (= ["p/u"] (stale {"p/u" "redefined"})))
  (fs/rm-rf dir))

(defn- marks [& fs] (ses/name-marks [["p" fs]]))

(deftest the-marks-of-a-form
  (is (= [[:def "f"]] (ses/form-marks "(defn ^:private ^{:a (x)} f [] \")\" \\( 1)")))
  (is (= [[:redef "f"] [:redef "g"] [:redef "h"]]
         (ses/form-marks "(t \"x\" (with-redefs [f (fn [] :r) ^:x g #\"a)\" #_z h 'q] (c)))")))
  (is (= [[:redef "f"] [:redef "g"]] (ses/form-marks "(deftest a (with-redefs-fn {#'f 1 (var g) 2} (fn [] 1)))")))
  (is (= [[:redef "f"] [:def "g"] [:def "h"]]
         (ses/form-marks "(do (clojure.core/alter-var-root (var f) inc) (when x (defn g [] 1)) (def h 2))")))
  (is (= [[:redef "a"] [:def "b"]] (ses/form-marks "#?(:clj (with-redefs [a 1] 2) :default (def b 1))")))
  (is (= [] (ses/form-marks "(println \"(defn no [] (with-redefs [f 1] 1))\")")))
  (is (= [] (ses/form-marks "(println 1)"))))

(deftest what-changes-a-mark
  (let [base ["(defn f [] 1)" "(defn c [] (f))"]
        changed (fn [a b] (vec (sort (keys (ses/marks-changed (ses/marks-text (apply marks a)) (apply marks b))))))]
    (testing "an ordinary edit marks nothing"
      (is (= [] (changed base ["(defn f [] 2)" "(defn c [] (f))" "(defn n [] 1)" "(println (c))"]))))
    (testing "a second definition, added, reordered, removed"
      (is (= ["p/f"] (changed base (conj base "(defn f [] 2)"))))
      (is (= ["p/f"] (changed (conj base "(defn f [] 2)") ["(defn f [] 2)" "(defn c [] (f))" "(defn f [] 1)"])))
      (is (= ["p/f"] (changed (conj base "(when true (def f 2))") base)))
      (is (= [] (changed (conj base "(defn f [] 2)") (conj base "(defn f [] 2)" "(println 1)")))))
    (testing "a redefinition, added and removed; another one of the same name changes nothing"
      (is (= ["p/f"] (changed base (conj base "(with-redefs [f 1] (c))"))))
      (is (= ["p/f"] (changed (conj base "(alter-var-root #'f inc)") base)))
      (is (= [] (changed (conj base "(with-redefs [f 1] (c))") (conj base "(with-redefs [f 2] (c))")))))
    (testing "a definition made from another namespace"
      (is (= ["q/h"] (vec (keys (ses/name-marks [["p" ["(ns q)" "(defn h [] 1)" "(in-ns 'q)" "(clojure.core/defn h [] 2)"]]]))))))))
