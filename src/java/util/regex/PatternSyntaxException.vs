(ns java.util.regex.PatternSyntaxException
  "java.util.regex.PatternSyntaxException — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). An IllegalArgumentException
   carrying the description, the pattern and the index (-1 when unknown); its message is the JDK's: the description,
   \" near index N\" when there is one, then the pattern on its own line, then a caret under the index.

   The instance is {:vs-type \"java.util.regex.PatternSyntaxException\" :message <the JDK's text> :cause nil
   :desc <description> :pattern <regex> :index <n>} — a producer outside this file (clojure.core/re-pattern's
   validation, packet C4) builds the same map with -message's text so getDescription / getIndex / getPattern work." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -message
  "PatternSyntaxException.getMessage: desc[ near index N]\\npattern[\\n<spaces>^] (a tab in the pattern stays a tab
   under it)"
  [desc regex index]
  (let [head (str desc (if (>= index 0) (str " near index " index) "") "\n" regex)]
    (if (and (>= index 0) (string? regex) (< index (count regex)))
      (str head "\n"
           (clojure.string/join "" (map (fn [k] (if (= (subs regex k (+ k 1)) "\t") "\t" " ")) (range index)))
           "^")
      head)))

(defn -new [desc regex index]
  (assoc (i/throwable "java.util.regex.PatternSyntaxException" (-message desc regex index) nil)
         :desc desc :pattern regex :index index))

(i/register-class! "java.util.regex.PatternSyntaxException"
  {:super "java.lang.IllegalArgumentException"
   :interfaces []
   :ctor (fn [desc regex index] (-new desc regex index))
   :methods {"getDescription" (fn [this] (get this :desc))
             "getIndex"       (fn [this] (get this :index))
             "getPattern"     (fn [this] (get this :pattern))
             "getMessage"     (fn [this] (get this :message))}})
