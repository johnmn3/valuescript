(ns java.io.LineNumberReader
  "java.io.LineNumberReader — a BufferedReader that counts lines (UP1 A6b; JDK 21's): read() answers \\r, \\n and
   \\r\\n each as one \\n; the line number grows at each terminator and at an unterminated last line's end; mark and
   reset carry it. State: BufferedReader's keys and :ln :lslf (its own skipLF) :prev (0 none, 1 char, 2 eol, 3 eof)
   :mln :mlslf :mprev." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.BufferedReader :as br]))

(defn -state [in sz]
  (merge (br/-state in sz) {:ln 0 :lslf false :prev 0 :mln 0 :mlslf false :mprev 0}))

(defn -read1 [this]
  (let [st (r/-st this)
        c0 (br/-read1 this)
        c (if (get @st :lslf)
            (let [c (if (= c0 10) (br/-read1 this) c0)] (swap! st assoc :lslf false) c)
            c0)
        s @st
        ln (get s :ln)]
    (cond (= c 13) (do (reset! st (assoc s :lslf true :ln (inc ln) :prev 2)) 10)
          (= c 10) (do (reset! st (assoc s :ln (inc ln) :prev 2)) 10)
          (= c -1) (do (reset! st (assoc s :ln (if (= 1 (get s :prev)) (inc ln) ln) :prev 3)) -1)
          :else (do (reset! st (assoc s :prev 1)) c))))

(defn -read-chars
  "BufferedReader's block read, its lines counted (the characters are not translated)"
  [this n]
  (let [st (r/-st this)
        v (br/-read-chars this n)]
    (if (nil? v)
      (let [s @st] (reset! st (assoc s :ln (if (= 1 (get s :prev)) (inc (get s :ln)) (get s :ln)) :prev 3)) nil)
      (let [s @st
            [ln slf] (reduce (fn [[ln slf] c]
                               (cond (and slf (= c 10)) [ln false]
                                     (= c 13) [(inc ln) true]
                                     (= c 10) [(inc ln) false]
                                     :else [ln false]))
                             [(get s :ln) (get s :lslf)] v)
            last-c (peek v)]
        (reset! st (assoc s :ln ln :lslf slf :prev (if (or (= last-c 10) (= last-c 13)) 2 1)))
        v))))

(defn -read
  ([this] (-read1 this))
  ([this cbuf] (-read this cbuf 0 (count cbuf)))
  ([this cbuf off len]
   (r/-check-range off len (count cbuf))
   (if (= len 0)
     0
     (let [v (-read-chars this len)] (if (nil? v) -1 (r/-fill-array! cbuf off v))))))

(defn -read-line [this]
  (let [st (r/-st this)
        [l term] (br/-read-line this (get @st :lslf))
        s @st
        ln (get s :ln)]
    (reset! st (assoc s :lslf false
                        :ln (if (nil? l) (if (= 1 (get s :prev)) (inc ln) ln) (inc ln))
                        :prev (if (and (not (nil? l)) term) 2 3)))
    l))

(i/register-class! "java.io.LineNumberReader"
  {:super "java.io.BufferedReader" :interfaces []
   :ctor (fn ([in] (i/new-object "java.io.LineNumberReader" {:st (atom (-state in 8192))}))
             ([in sz] (i/new-object "java.io.LineNumberReader" {:st (atom (-state in sz))})))
   :methods {"-readChars"    -read-chars
             "read"          -read
             "readLine"      -read-line
             "getLineNumber" (fn [this] (get @(r/-st this) :ln))
             "setLineNumber" (fn [this n] (swap! (r/-st this) assoc :ln n) nil)
             "skip"          (fn [this n]
                               (if (< n 0) (i/throw! "java.lang.IllegalArgumentException" "skip() value is negative"))
                               (loop [left n]
                                 (if (<= left 0)
                                   n
                                   (let [v (-read-chars this (min left 8192))]
                                     (if (nil? v) (- n left) (recur (- left (count v))))))))
             "mark"          (fn [this limit]
                               (let [s @(r/-st this)]
                                 (br/-mark this (if (get s :lslf) (inc limit) limit))
                                 (reset! (r/-st this) (assoc @(r/-st this) :mln (get s :ln) :mlslf (get s :lslf)
                                                                           :mprev (get s :prev)))
                                 nil))
             "reset"         (fn [this]
                               (br/-reset this)
                               (let [s @(r/-st this)]
                                 (reset! (r/-st this) (assoc s :ln (get s :mln) :lslf (get s :mlslf) :prev (get s :mprev)))
                                 nil))}})
