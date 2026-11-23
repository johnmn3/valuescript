;; json-parse-reserialize — Track 2. Variant: rules-faithful.
;; Hand-rolled recursive-descent parser to an ordered DOM
;; (objects are key/value pair vectors — key order preserved;
;; numbers keep their literal text), aggregates, canonical
;; serializer — the same design as the C reference.
;;
;; Run: clojure -M json_roundtrip.clj <input.json>

(ns json-roundtrip
    (:require [clojure.string :as str]))

(defn parse-all [s]
      (let [n (count s)
            pos (atom 0)]
           (letfn [(peek-ch [] (when (< @pos n) (nth s @pos)))
                   (next-ch [] (let [c (nth s @pos)] (swap! pos inc) c))
                   (skip-ws [] (while (and (< @pos n)
                                           (contains? #{\space \tab \newline \return} (nth s @pos)))
                                      (swap! pos inc)))
                   (parse-string []
                                 (next-ch) ;; opening quote
                                 (loop [sb (StringBuilder.)]
                                       (let [c (next-ch)]
                                            (cond
                                             (= c \") (str sb)
                                             (= c \\)
                                             (let [e (next-ch)]
                                                  (case e
                                                        \n (recur (.append sb \newline))
                                                        \t (recur (.append sb \tab))
                                                        \r (recur (.append sb \return))
                                                        \b (recur (.append sb \backspace))
                                                        \f (recur (.append sb \formfeed))
                                                        \u (let [hex (subs s @pos (+ @pos 4))
                                                                 code (Integer/parseInt hex 16)]
                                                                (swap! pos + 4)
                                                                (recur (.append sb (if (< code 128) (char code) \?))))
                                                        (recur (.append sb e))))
                                             :else (recur (.append sb c))))))
                   (parse-value []
                                (skip-ws)
                                (case (peek-ch)
                                      \{ (do (next-ch) (skip-ws)
                                             (if (= (peek-ch) \})
                                                 (do (next-ch) [:obj []])
                                                 (loop [pairs []]
                                                       (skip-ws)
                                                       (let [k (parse-string)]
                                                            (skip-ws) (next-ch) ;; colon
                                                            (let [v (parse-value)
                                                                  pairs2 (conj pairs [k v])]
                                                                 (skip-ws)
                                                                 (case (next-ch)
                                                                       \, (recur pairs2)
                                                                       \} [:obj pairs2]))))))
                                      \[ (do (next-ch) (skip-ws)
                                             (if (= (peek-ch) \])
                                                 (do (next-ch) [:arr []])
                                                 (loop [items []]
                                                       (let [v (parse-value)
                                                             items2 (conj items v)]
                                                            (skip-ws)
                                                            (case (next-ch)
                                                                  \, (recur items2)
                                                                  \] [:arr items2])))))
                                      \" [:str (parse-string)]
                                      \t (do (swap! pos + 4) [:bool true])
                                      \f (do (swap! pos + 5) [:bool false])
                                      \n (do (swap! pos + 4) [:null])
                                      (let [start @pos]
                                           (while (and (< @pos n)
                                                       (contains? (set "0123456789-+.eE") (nth s @pos)))
                                                  (swap! pos inc))
                                           (let [lit (subs s start @pos)]
                                                [:num lit (Double/parseDouble lit)]))))]
                  (parse-value))))

(defn fnv-step [h b]
      (unchecked-multiply (bit-xor h b) 1099511628211))

(defn serialize [node emit]
      (let [[kind x y] node]
           (case kind
                 :null (emit "null")
                 :bool (emit (if x "true" "false"))
                 :num (emit x)
                 :str (do (emit "\"")
                          (doseq [c x]
                                 (when (or (= c \") (= c \\)) (emit "\\"))
                                 (emit (str c)))
                          (emit "\""))
                 :arr (do (emit "[")
                          (doseq [[i item] (map-indexed vector x)]
                                 (when (pos? i) (emit ","))
                                 (serialize item emit))
                          (emit "]"))
                 :obj (do (emit "{")
                          (doseq [[i [k v]] (map-indexed vector x)]
                                 (when (pos? i) (emit ","))
                                 (emit "\"") (emit k) (emit "\":")
                                 (serialize v emit))
                          (emit "}")))))

(defn obj-get [obj key]
      (second (first (filter (fn [[k _]] (= k key)) (second obj)))))

(defn -main [& args]
      (let [bytes (java.nio.file.Files/readAllBytes
                   (.toPath (java.io.File. (first args))))
            text (String. bytes java.nio.charset.StandardCharsets/UTF_8)
            input-fnv (areduce bytes i h -3750763034362895579
                               (fnv-step h (bit-and (aget bytes i) 0xFF)))
            root (parse-all text)
            records (second root)
            sum-ids (reduce (fn [acc rec]
                                (+ acc (Long/parseLong (second (obj-get rec "id")))))
                            0 records)
            sum-scores (reduce (fn [acc rec]
                                   (+ acc (nth (obj-get rec "score") 2)))
                               0.0 records)
            name-chars (reduce (fn [acc rec]
                                   (+ acc (count (second (obj-get rec "name")))))
                               0 records)
            rt (atom -3750763034362895579)
            emit (fn [text]
                     (doseq [c text]
                            (swap! rt fnv-step (int c))))]
           (serialize root emit)
           (println "count" (count records))
           (println "sum_ids" sum-ids)
           (println (format "sum_scores %.3f" sum-scores))
           (println "name_chars" name-chars)
           (println (format "roundtrip_fnv %016x" @rt))
           (println (format "input_fnv %016x" input-fnv))))

(apply -main *command-line-args*)
