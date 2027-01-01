(ns repl-classes-test
  "WHAT THE `vs -e` EVALUATOR SAYS IT CARRIES IS WHAT THE TREE HAS (vs.repl.classes, 2026-12-25). A compiled library's functions
   cannot be found by name in the program that holds it, so the evaluator has a table of the host classes' statics. A static
   added to src/java and not to the table would send its lines to a compile of minutes; one taken away would not compile here."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]))

(def text (fs/read-text "src/vs/repl/classes.vs"))
(defn- part [from to] (let [i (str/index-of text from)] (subs text i (if to (str/index-of text to) (count text)))))
(def required (set (map second (re-seq #"\[((?:java|clojure)[\w.$]+)\]" (part "(:require" "(def carried")))))
(def carried (set (map second (re-seq #"\"((?:java|clojure)[^\"\s]+)\"" (part "(def carried" "(def statics")))))
(def statics (map rest (re-seq #"\"([^\" ]+/\S+)\" ([^\s})]+)" (part "(def statics" nil))))

(defn- source [c] (fs/read-text (str "src/" (str/replace c "." "/") ".vs")))
(defn- publics [c]
  (set (for [[_ meta nm] (re-seq #"(?m)^\(defn?\s+((?:\^\S+\s+)*)([^\s()]+)" (source c))
             :let [nm (if (str/includes? nm "/") (subs nm (inc (str/last-index-of nm "/"))) nm)]
             :when (not (or (str/starts-with? nm "-") (str/includes? meta ":private")))]
         (str c "/" nm))))

(deftest the-lists-are-the-tree-s
  (is (< 100 (count required)))
  (is (= required carried))
  (is (every? (fn [[k v]] (= k v)) statics))
  (is (= (reduce into #{} (map publics required)) (set (map first statics)))))

(deftest what-a-class-requires-is-carried-and-starts-no-thread
  (doseq [c (sort required)
          r (map second (re-seq #"\[(java\.[\w.$]+)" (or (first (re-seq #"(?s)\(:require.*?\)\)" (source c))) "")))]
    (is (contains? required r) (str c " requires " r)))
  (is (not-any? (fn [c] (str/includes? (source c) "[Thread :as")) (disj required "java.util.concurrent.TimeUnit"))))
