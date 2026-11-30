;; fast-lines alloc probe: bytes allocated per line (2,000-line run less 1,000-line run, over 1,000; d2_stream_alloc's
;; method), by reader shape and line ending. Files written to the working directory's tmp/.
(ns lalloc (:require [clojure.java.io :as io] [clojure.string :as str] [vs.memstat :as m]))
(defn alloc-of [thunk] (m/lap!) (let [r (thunk) [a _] (m/lap-bytes (m/lap!))] [r a]))
(defn text [n eol] (let [pre (if (= eol "\n\n") "lïne-ñümber-" "line-number-") e (if (= eol "\n\n") "\n" eol)]
  (apply str (map (fn [k] (str pre k "," (* 7 k) e)) (range n)))))
(defn fname [n eol] (str "tmp/la-" n "-" (get {"\n" "lf" "\r\n" "crlf" "\n\n" "u8"} eol) ".txt"))
(defn mk! [n eol] (spit (fname n eol) (text n eol)))
(defn rl-count [r] (loop [c 0] (if (nil? (.readLine r)) c (recur (inc c)))))
(def shapes
  {"file-readLine"   (fn [p] (with-open [r (io/reader p)] (rl-count r)))
   "file-line-seq"   (fn [p] (with-open [r (io/reader p)] (count (line-seq r))))
   "stream-readLine" (fn [p] (with-open [r (io/reader (io/input-stream p))] (rl-count r)))
   "stream-line-seq" (fn [p] (with-open [r (io/reader (io/input-stream p))] (count (line-seq r))))})
(doseq [eol ["\n" "\r\n" "\n\n"] n [1000 2000]] (mk! n eol))
(doseq [eol ["\n" "\r\n" "\n\n"] [nm f] (sort shapes)]
  (f (fname 1000 eol))
  (let [[c1 a1] (alloc-of (fn [] (f (fname 1000 eol))))
        [c2 a2] (alloc-of (fn [] (f (fname 2000 eol))))]
    (println nm (get {"\n" "LF" "\r\n" "CRLF" "\n\n" "U8-LF"} eol) "lines" c1 c2 "B/line" (quot (- a2 a1) 1000))))
