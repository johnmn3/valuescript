(ns vs.toolchain.check-lpy-determinism
  "W4-B determinism gate for the lpy compile product (IMPL-PLAN §4.1 / gate (d)).
   Compares two digest tables (or a proof map) produced by the sister compile
   payload (lpy_compile.py inside python.wasm). Hashing and equality live here
   in VS; the payload itself is Python because Basilisp is a Python compiler.
   New namespace: no records."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn parse-digest-line
  "one UNIT/FILE line -> a map, or nil for a blank/comment"
  [line]
  (let [s (str/trim line)]
    (cond
      (or (empty? s) (str/starts-with? s ";") (str/starts-with? s "#")) nil
      (str/starts-with? s "UNIT ") {:kind :unit :digest (str/trim (subs s 5))}
      (str/starts-with? s "FILE ")
      (let [rest (subs s 5)
            ;; last two tokens are digest and size; the path may contain spaces
            parts (str/split rest #" ")]
        (when (>= (count parts) 3)
          {:kind :file
           :path (str/join " " (drop-last 2 parts))
           :digest (nth parts (- (count parts) 2))
           :size (let [v (js/parseInt (last parts))] (if (== v v) (long v) v))}))
      :else {:kind :other :line s})))

(defn parse-digest-table
  "digest-table text (or a vector of UNIT/FILE lines) -> {:unit <hex> :files {path {:digest :size}}}"
  [text]
  (let [src (cond (vector? text) (str/join "\n" text)
                  (string? text) text
                  :else "")
        rows (keep parse-digest-line (str/split-lines src))
        unit (:digest (first (filter (fn [r] (= :unit (:kind r))) rows)))
        files (into {} (map (fn [r] [(:path r) {:digest (:digest r) :size (:size r)}])
                            (filter (fn [r] (= :file (:kind r))) rows)))]
    {:unit unit :files files}))

(defn digest-tables-equal?
  "true when both tables have the same unit digest and the same per-file digests"
  [a b]
  (and (string? (:unit a))
       (string? (:unit b))
       (= (:unit a) (:unit b))
       (= (into {} (map (fn [e] [(key e) (:digest (val e))]) (:files a)))
          (into {} (map (fn [e] [(key e) (:digest (val e))]) (:files b))))))

(defn proof-ok?
  "a determinism proof map is ok when :equal is true and the two unit digests match"
  [p]
  (and (true? (:equal p))
       (string? (:unit-digest-a p))
       (string? (:unit-digest-b p))
       (= (:unit-digest-a p) (:unit-digest-b p))))
