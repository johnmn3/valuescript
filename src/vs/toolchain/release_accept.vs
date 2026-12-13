(ns vs.toolchain.release-accept
  "release-accept's pure logic: the table, the verdicts, the per-run nonce expression, the no-cc PATH filter and the
   argument parser (the tool is toolchain/release-accept.vs)."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn fmt-ms
  "Milliseconds as text: under a second in ms, else seconds with one decimal."
  [ms]
  (if (< ms 1000)
    (str ms " ms")
    (let [t (quot (+ ms 50) 100)]
      (str (quot t 10) "." (rem t 10) " s"))))

(defn verdict
  "PASS when the step held and (it has no target or took at most the target); else FAIL."
  [row]
  (let [t (:target-ms row)]
    (if (and (:ok row) (or (nil? t) (<= (:ms row) t))) "PASS" "FAIL")))

(defn target-text [row]
  (let [t (:target-ms row)]
    (if (nil? t) "no target found" (str "<= " (fmt-ms t)))))

(defn all-pass?
  "True when there is at least one row and every row PASSes."
  [rows]
  (boolean (and (seq rows) (every? (fn [r] (= "PASS" (verdict r))) rows))))

(defn- pad [s w] (str s (apply str (repeat (- w (count s)) " "))))

(defn table
  "One table: header, rule, a row a step (step, time, target, verdict), then the count."
  [rows]
  (let [cells (mapv (fn [r] [(str (:step r)) (fmt-ms (:ms r)) (target-text r) (verdict r)]) rows)
        head ["step" "time" "target" "verdict"]
        all (cons head cells)
        ws (mapv (fn [i] (apply max (map (fn [c] (count (nth c i))) all))) [0 1 2 3])
        line (fn [c] (str "| " (str/join " | " (map-indexed (fn [i s] (pad s (nth ws i))) c)) " |"))
        rule (str "|-" (str/join "-|-" (map (fn [w] (apply str (repeat w "-"))) ws)) "-|")
        n (count (filter (fn [r] (= "PASS" (verdict r))) rows))]
    (str/join "\n" (concat [(line head) rule] (map line cells) [(str "ACCEPT: " n "/" (count rows) " PASS")]))))

(defn nonce-expr
  "A never-seen expression for this run: {:form text :expect answer-text}."
  [nonce]
  {:form (str "(+ " nonce " (* " nonce " 2))")
   :expect (str (+ nonce (* nonce 2)))})

(def ^:private cc-bases #{"cc" "gcc" "c99" "c89" "clang" "tcc" "c++" "g++" "cpp" "cc1" "clang++"})

(defn- version? [s] (and (seq s) (every? (fn [c] (contains? #{"0" "1" "2" "3" "4" "5" "6" "7" "8" "9" "."} (str c))) s)))

(defn cc-name?
  "True for a C compiler executable name: a base name, base-VERSION, TRIPLE-base or TRIPLE-base-VERSION."
  [n]
  (let [i (str/last-index-of n "-")
        m (if (and i (version? (subs n (inc i)))) (subs n 0 i) n)]
    (boolean (some (fn [b] (or (= m b) (str/ends-with? m (str "-" b)))) cc-bases))))

(def step-ids-order ["1" "2" "3" "4" "5a" "5b"])
(def step-ids (set step-ids-order))

(defn plan
  "The steps to run, in order: all of them, or the --steps chosen (5b brings 5a: it needs an installer, built or given).
   Without \"1\" in the plan there is no hydrate."
  [o]
  (let [want (:steps o)]
    (if (nil? want)
      step-ids-order
      (let [want (if (contains? want "5b") (conj want "5a") want)]
        (vec (filter want step-ids-order))))))

(def default-lib-url "https://github.com/johnmn3/vs-lib-demo.git")
(def default-lib-sha "03f646b77a256f8a4259f891eee92835f0e33968")

(defn parse-args
  "[tree & opts] -> {:root :keep :installer :lib-url :lib-sha :cap} or {:error text}."
  [args]
  (loop [as (seq args)
         o {:root nil :keep false :installer nil :lib-url default-lib-url :lib-sha default-lib-sha :cap 180 :warmup-cap 900 :steps nil}]
    (cond
      (nil? as) (if (:root o) o {:error "usage: release-accept <tree> [--keep] [--installer UNPACKED-INSTALLER-DIR] [--cap SECONDS] [--warmup-cap SECONDS] [--steps 2,5b]"})
      (= "--keep" (first as)) (recur (next as) (assoc o :keep true))
      (and (= "--installer" (first as)) (next as)) (recur (nnext as) (assoc o :installer (second as)))
      (and (= "--steps" (first as)) (next as))
      (let [ids (str/split (second as) #",")]
        (if (and (seq ids) (every? (fn [i] (contains? step-ids i)) ids))
          (recur (nnext as) (assoc o :steps (set ids)))
          {:error (str "unknown step in --steps " (second as) " (steps: " (str/join " " step-ids-order) ")")}))
      (and (= "--cap" (first as)) (next as)) (recur (nnext as) (assoc o :cap (parse-long (second as))))
      (and (= "--warmup-cap" (first as)) (next as)) (recur (nnext as) (assoc o :warmup-cap (parse-long (second as))))
      (str/starts-with? (first as) "--") {:error (str "unknown option " (first as))}
      (:root o) {:error (str "unexpected argument " (first as))}
      :else (recur (next as) (assoc o :root (first as))))))

(defn cap-for
  "The timeout, in seconds, of step k: the warm-up cap for the hydrate step (the one cold, once-per-machine step), the
   plain cap for every other."
  [o k]
  (if (= k :hydrate) (:warmup-cap o) (:cap o)))
