;; vsfread — eve's own JVM reader over the chunk a VS program wrote (race-nk VSF cross-host check, 2026-11-17).
;; Opens it with fc/open-checked (the untrusted door), prints the 1BRC answer from the eve handle, and checks
;; get / count / = against a persistent map built from the same handle.
(ns vsfread (:require [eve.flat.chunk :as fc] [clojure.string :as str]))
(defn fmt [v] (let [neg (neg? v) a (if neg (- v) v)] (str (if neg "-" "") (quot a 10) "." (rem a 10))))
(defn rdiv [a b] (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)] (if neg (- q) q)))
(let [bs (java.nio.file.Files/readAllBytes (java.io.File/.toPath (java.io.File. ^String (first *command-line-args*))))
      h (fc/open-checked bs)
      m (into {} (map (fn [[k v]] [k (vec v)]) h))
      es (sort (map (fn [[name s]] (str name "=" (fmt (nth s 0)) "/" (fmt (rdiv (nth s 1) (nth s 3))) "/" (fmt (nth s 2)))) h))]
     (println (str "{" (str/join ", " es) "}"))
     (println (str "stations=" (count es)))
     (binding [*out* *err*]
              (println "VSFREAD bytes" (alength bs) "count" (count h) "map?" (map? h) "equal-to-copy" (= h m)
                       "get-all" (every? (fn [[k v]] (= (vec (get h k)) v)) m)
                       "first-keys" (take 4 (keys h)))))
