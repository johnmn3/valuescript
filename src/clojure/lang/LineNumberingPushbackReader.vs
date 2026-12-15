(ns clojure.lang.LineNumberingPushbackReader
  "clojure.lang.LineNumberingPushbackReader — Clojure's reader for *in* and the REPL (UP1 A6b; Clojure 1.12's): a
   PushbackReader (pushback size 1) over a java.io.LineNumberReader, tracking the line (1-based), the column and
   whether the next character starts a line. State: PushbackReader's keys and :at-start :prev :col." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.PushbackReader :as pr]
            [java.io.LineNumberReader]))

(defn- lnr [this] (get @(r/-st this) :in))

(defn -read
  ([this]
   (let [c (pr/-read this)
         s @(r/-st this)
         start (or (= c 10) (= c -1))]
     (reset! (r/-st this) (assoc s :prev (get s :at-start) :at-start start
                                    :col (if start 1 (inc (get s :col)))))
     c))
  ([this cbuf] (pr/-read this cbuf))
  ([this cbuf off len] (pr/-read this cbuf off len)))

(defn- state [in size]
  (merge (pr/-state (i/construct "java.io.LineNumberReader" in size) 1) {:at-start true :prev false :col 1}))

(i/register-class! "clojure.lang.LineNumberingPushbackReader"
  {:super "java.io.PushbackReader" :interfaces []
   :ctor (fn ([in] (i/new-object "clojure.lang.LineNumberingPushbackReader" {:st (atom (state in 8192))}))
             ([in size] (i/new-object "clojure.lang.LineNumberingPushbackReader" {:st (atom (state in size))})))
   :methods {"read"            -read
             "unread"          (fn ([this c]
                                    (pr/-unread this c)
                                    (let [s @(r/-st this)]
                                      (reset! (r/-st this) (assoc s :at-start (get s :prev) :col (dec (get s :col)))))
                                    nil)
                                   ([this cbuf off len] (pr/-unread this cbuf off len)))
             "readLine"        (fn [this]
                                 (let [c (-read this)]
                                   (cond (= c -1) nil
                                         (= c 10) ""
                                         :else (let [tail (i/invoke (lnr this) "readLine")
                                                     line (if (nil? tail) (str (char c)) (str (char c) tail))]
                                                 (reset! (r/-st this) (assoc @(r/-st this) :prev false :at-start true :col 1))
                                                 line))))
             "getLineNumber"   (fn [this] (inc (i/invoke (lnr this) "getLineNumber")))
             "setLineNumber"   (fn [this n] (i/invoke (lnr this) "setLineNumber" (dec n)))
             "getColumnNumber" (fn [this] (get @(r/-st this) :col))
             "atLineStart"     (fn [this] (get @(r/-st this) :at-start))}})
