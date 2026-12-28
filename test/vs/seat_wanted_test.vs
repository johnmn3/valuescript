(ns seat-wanted-test
  "Which classes a program's Java seat is asked for (vs.main.seat wanted): Java classes on the class path, never a type
   that Clojure source of the program makes, though a jar holds its class file beside the source (selmer's does). The
   class files here are empty: wanted asks only whether one is there."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]
            [vs.main.seat :as seat]))

(def root (or (fs/read-text "build/source-scans-root") ""))
(def dir (str (or (System/getenv "PWD") "") "/build/seat-wanted-" (System/currentTimeMillis)))

(defn- lay! "files (path text) under the test's folder" [m]
  (doseq [[p t] m]
    (let [f (str dir "/" p)] (fs/mkdirs (fs/dirname f)) (fs/write-file f t))))

(defn- asked "the classes wanted for the files fs, the class path being lib" [fs]
  (mapv first (:classes (seat/wanted {:vsroot root :pwd "/" :env {"VS_CLJ_ROOTS" (str dir "/lib")} :memo (atom {})}
                                     (mapv (fn [f] (str dir "/" f)) fs)))))

(lay! {"lib/rt/node.clj" "(ns rt.node (:gen-class))\n(defprotocol INode (render [this m]))\n(deftype TextNode [text] INode (render [_ m] text))\n(deftype ^{:doc \"d\"} ^:private Marked [a])\n(defrecord RecNode [a])\n(definterface Sized (size []))\n(def-node MacroNode [a])\n"
       "lib/rt/node.class" "" "lib/rt/node/INode.class" "" "lib/rt/node/TextNode.class" "" "lib/rt/node/Marked.class" ""
       "lib/rt/node/RecNode.class" "" "lib/rt/node/Sized.class" "" "lib/rt/node/MacroNode.class" ""
       "lib/rt/dash_ed/parts.cljc" "(ns rt.dash-ed.parts)\n(deftype PartOne [n])\n"
       "lib/rt/dash_ed/parts/PartOne.class" ""
       "lib/rt/made.clj" "(ns rt.made)\n(gen-class :name rt.out.Main :prefix \"m-\")\n(gen-interface :name rt.out.Face :methods [[f [] int]])\n"
       "lib/rt/out/Main.class" "" "lib/rt/out/Face.class" ""
       ;; Java's own: one alone, one in a package that is called as a namespace is, and does not say it
       "lib/acme/Money.class" "" "lib/rt/node/Gear.class" ""})

(defn- user "a file that imports the classes named" [n imports]
  (lay! {n (str "(ns app.use (:import " imports "))\n(defn f [] 1)\n")}))

(deftest a-java-class-is-asked-for
  (user "app/a.clj" "[acme Money]")
  (is (= ["acme.Money"] (asked ["app/a.clj"]))))

(deftest a-type-of-clojure-source-is-not
  (doseq [t ["TextNode" "Marked" "RecNode" "INode" "Sized" "MacroNode"]]
    (testing t
      (user (str "app/" t ".clj") (str "[acme Money] [rt.node " t "]"))
      (is (= ["acme.Money"] (asked ["lib/rt/node.clj" (str "app/" t ".clj")])) "its namespace is loaded")
      (is (= ["acme.Money"] (asked [(str "app/" t ".clj")])) "its namespace is only on the class path"))))

(deftest a-namespace-with-a-dash
  (user "app/d.clj" "[acme Money] [rt.dash_ed.parts PartOne]")
  (is (= ["acme.Money"] (asked ["lib/rt/dash_ed/parts.cljc" "app/d.clj"]))))

(deftest what-gen-class-names
  (user "app/g.clj" "[acme Money] [rt.out Main Face]")
  (is (= ["acme.Money"] (asked ["lib/rt/made.clj" "app/g.clj"]))))

(deftest a-java-class-beside-a-namespace-stays
  (user "app/b.clj" "[rt.node Gear TextNode]")
  (is (= ["rt.node.Gear"] (asked ["lib/rt/node.clj" "app/b.clj"]))))
