;; json-parse-reserialize — Track 2. Variant: rules-faithful.
;; Hand-rolled recursive-descent parser to an ordered DOM
;; (objects are key/value pair vectors — key order preserved;
;; numbers keep their literal text), aggregates, canonical
;; serializer — the same design as the C reference.
;;
;; Input vehicle: the input file path comes from argv (compiled
;; VS programs slurp files, not stdin).
(ns json-roundtrip)

;; Hoisted constant sets: a set literal inside the per-character
;; loops is rebuilt on every call in a compiled program (the
;; N=10000 run died "building a set" in the slab); built once
;; here, the per-character cost is the contains? lookup alone.
(def ws-chars #{" " "\t" "\n" "\r"})
(def num-chars #{"0" "1" "2" "3" "4" "5" "6" "7" "8" "9" "-" "+" "." "e" "E"})

(defn parse-all [s]
  (let [n (count s)
        pos (atom 0)]
    (letfn [(peek-ch [] (when (< @pos n) (str (nth s @pos))))
            (next-ch [] (let [c (str (nth s @pos))] (swap! pos inc) c))
            (skip-ws [] (loop []
                          (when (and (< @pos n)
                                     (contains? ws-chars (str (nth s @pos))))
                            (swap! pos inc)
                            (recur))))
            (parse-string []
              (next-ch)
              (loop [sb ""]
                (let [c (next-ch)]
                  (cond
                    (= c "\"") sb
                    (= c "\\")
                    (let [e (next-ch)]
                      (case e
                        "n" (recur (str sb "\n"))
                        "t" (recur (str sb "\t"))
                        "r" (recur (str sb "\r"))
                        "b" (recur (str sb "\b"))
                        "f" (recur (str sb "\f"))
                        "u" (let [hex (subs s @pos (+ @pos 4))
                                  code (Integer/parseInt hex 16)]
                              (swap! pos + 4)
                              (recur (str sb (if (< code 128) (char code) "?"))))
                        (recur (str sb e))))
                    :else (recur (str sb c))))))
            (parse-value []
              (skip-ws)
              (case (peek-ch)
                "{" (do (next-ch) (skip-ws)
                        (if (= (peek-ch) "}")
                          (do (next-ch) [:obj []])
                          (loop [pairs []]
                            (skip-ws)
                            (let [k (parse-string)]
                              (skip-ws) (next-ch)
                              (let [v (parse-value)
                                    pairs2 (conj pairs [k v])]
                                (skip-ws)
                                (case (next-ch)
                                  "," (recur pairs2)
                                  "}" [:obj pairs2]))))))
                "[" (do (next-ch) (skip-ws)
                        (if (= (peek-ch) "]")
                          (do (next-ch) [:arr []])
                          (loop [items []]
                            (let [v (parse-value)
                                  items2 (conj items v)]
                              (skip-ws)
                              (case (next-ch)
                                "," (recur items2)
                                "]" [:arr items2])))))
                "\"" [:str (parse-string)]
                "t" (do (swap! pos + 4) [:bool true])
                "f" (do (swap! pos + 5) [:bool false])
                "n" (do (swap! pos + 4) [:null])
                (let [start @pos]
                  (loop []
                    (when (and (< @pos n)
                               ;; NOTE: (set "012...") would hold
                               ;; Character objects while the probe
                               ;; is a String — never contains?. A
                               ;; set of string literals is required
                               ;; (compiled-vehicle semantics, probed
                               ;; 2026-10-25).
                               (contains? num-chars (str (nth s @pos))))
                      (swap! pos inc)
                      (recur)))
                  (let [lit (subs s start @pos)]
                    [:num lit (parse-double lit)]))))]
      (parse-value))))

(def fnv-offset -3750763034362895579)

(defn fnv-step [h b]
  (unchecked-multiply (bit-xor h b) 1099511628211))

(defn serialize [node emit]
  (let [kind (first node) x (second node)]
    (case kind
      :null (emit "null")
      :bool (emit (if x "true" "false"))
      :num (emit x)
      :str (do (emit "\"")
               (loop [i 0]
                 (when (< i (count x))
                   (let [c (str (nth x i))]
                     (when (or (= c "\"") (= c "\\")) (emit "\\"))
                     (emit c)
                     (recur (inc i)))))
               (emit "\""))
      :arr (do (emit "[")
               (loop [i 0]
                 (when (< i (count x))
                   (when (pos? i) (emit ","))
                   (serialize (nth x i) emit)
                   (recur (inc i))))
               (emit "]"))
      :obj (do (emit "{")
               (loop [i 0]
                 (when (< i (count x))
                   (let [pair (nth x i)]
                     (when (pos? i) (emit ","))
                     (emit "\"") (emit (first pair)) (emit "\":")
                     (serialize (second pair) emit)
                     (recur (inc i)))))
               (emit "}")))))

(defn obj-get [obj key]
  (second (first (filter (fn [pair] (= (first pair) key)) (second obj)))))

(defn hex16 [h]
  (let [hex1 (fn [v width]
               (let [s (loop [v v out ""]
                         (if (or (pos? v) (= 0 (count out)))
                           (recur (quot v 16) (str (nth "0123456789abcdef" (rem v 16)) out))
                           out))]
                 (str (apply str (repeat (- width (count s)) "0")) s)))]
    (str (hex1 (unsigned-bit-shift-right h 32) 8)
         (hex1 (bit-and h 4294967295) 8))))

(defn run [path]
  (let [text (slurp path)
        input-fnv (loop [i 0 h fnv-offset]
                    (if (< i (count text))
                      (recur (inc i) (fnv-step h (int (nth text i))))
                      h))
        root (parse-all text)
        records (second root)
        sum-ids (loop [i 0 acc 0]
                  (if (< i (count records))
                    (recur (inc i) (+ acc (parse-long (second (obj-get (nth records i) "id")))))
                    acc))
        sum-scores (loop [i 0 acc 0.0]
                     (if (< i (count records))
                       (recur (inc i) (+ acc (nth (obj-get (nth records i) "score") 2)))
                       acc))
        name-chars (loop [i 0 acc 0]
                     (if (< i (count records))
                       (recur (inc i) (+ acc (count (second (obj-get (nth records i) "name")))))
                       acc))
        rt (atom fnv-offset)
        emit (fn [t]
               (loop [i 0]
                 (when (< i (count t))
                   (swap! rt fnv-step (int (nth t i)))
                   (recur (inc i)))))]
    (serialize root emit)
    (println "count" (count records))
    (println "sum_ids" sum-ids)
    (println (format "sum_scores %.3f" sum-scores))
    (println "name_chars" name-chars)
    (println "roundtrip_fnv" (hex16 @rt))
    (println "input_fnv" (hex16 input-fnv))))

(def result (run (first (filter #(not= "--" %) *command-line-args*))))
