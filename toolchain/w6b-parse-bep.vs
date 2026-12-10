(ns vs.tool.w6b-parse-bep
  "w6b-parse-bep <bep-file> [--expect-kind building|cached|failed]
   Parse a Bazel --build_event_json_file NDJSON stream through
   vs.build-dispatch and print one EDN notification a line, then a
   summary. Exit 0 when :ok (no :failed notes) and, if --expect-kind
   is given, at least one note has that kind. Bazel is not run here."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.build-dispatch :as d]))

(defn- read-text
  [p]
  (or (try (slurp p) (catch :default _ nil))
      (let [r (try (wasi/path-read p) (catch :default _ nil))]
        (when (and r (string? r)) r))
      (throw (ex-info (str "w6b-parse-bep: cannot read " p) {:path p}))))

(defn- kind-of [s]
  (cond
    (or (= s "building") (= s ":building")) :building
    (or (= s "cached") (= s ":cached")) :cached
    (or (= s "failed") (= s ":failed")) :failed
    :else (throw (ex-info (str "w6b-parse-bep: unknown --expect-kind " s) {:kind s}))))

(defn- parse-args
  [args]
  (loop [xs (vec args) path nil expect nil]
    (cond
      (empty? xs) {:path path :expect expect}
      (= (first xs) "--expect-kind")
      (if (second xs)
        (recur (vec (drop 2 xs)) path (kind-of (second xs)))
        (throw (ex-info "w6b-parse-bep: --expect-kind needs a kind" {})))
      :else (recur (vec (rest xs)) (first xs) expect))))

(defn- note-line
  [n]
  (pr-str {:kind (:kind n)
           :label (:label n)
           :mnemonic (:mnemonic n)
           :strategy (:strategy n)
           :success (:success n)
           :log-bytes (.-length (or (:log n) ""))}))

(defn run
  [args]
  (let [opts (parse-args args)
        path (:path opts)]
    (when-not (and path (pos? (count path)))
      (println "usage: w6b-parse-bep <bep-file> [--expect-kind building|cached|failed]")
      (System/exit 2))
    (let [r (d/dispatch-plan {:bep-text (read-text path)
                              :targets ["//:mini_java_teavm"]})
          notes (:notifications r)
          kinds (vec (map (fn [n] (:kind n)) notes))
          expect (:expect opts)
          has-expect (if expect (some (fn [k] (= k expect)) kinds) true)
          ok (and (:ok r) has-expect)]
      (doseq [n notes] (println (note-line n)))
      (println (str "W6B-PARSE: notes=" (count notes)
                    " kinds=" (pr-str kinds)
                    " ok=" (:ok r)
                    " installed=" (if (:installed r) 1 0)
                    (if expect (str " expect=" expect " have-expect=" (boolean has-expect)) "")))
      (if ok 0 1))))

(System/exit (run (vec *command-line-args*)))
