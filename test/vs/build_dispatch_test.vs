(ns build-dispatch-test
  ;; vs-test-timeout: 180
  "Wave 6 PREP, second track — W6-B BEP parser, session notifications,
   and the pure bazel CLI command builder. Fixtures under
   test/vs/fixtures/bep/ cover cache-miss, cache-hit, and failure."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.build-dispatch :as d]))

(defn- slurp-fixture [name]
  (let [paths [(str "test/vs/fixtures/bep/" name)
               (str "vs/fixtures/bep/" name)]
        s (loop [ps paths]
            (if (empty? ps)
              nil
              (let [t (try (slurp (first ps)) (catch :default _ nil))]
                (if t t (recur (rest ps))))))]
    (when (nil? s)
      (throw (ex-info (str "bep fixture not found: " name) {:name name})))
    s))

(defn- kinds [notes] (mapv :kind notes))

(deftest parse-bep-reads-ndjson
  (let [evs (d/parse-bep (slurp-fixture "cache-miss.jsonl"))]
    (is (= 5 (count evs)))
    (is (map? (get evs 0)))
    (is (map? (get (get evs 0) "started")))
    (is (= "build" (get (get (get evs 0) "started") "command")))
    (is (map? (get (get evs 2) "action")))
    (is (= "//:mini_java_teavm" (get (get (get evs 2) "action") "label")))))

(deftest parse-bep-skips-blank-and-comment
  (let [evs (d/parse-bep "\n# ignore\n{\"id\":{\"started\":{}}}\n\n")]
    (is (= 1 (count evs)))
    (is (map? (get (get evs 0) "id")))))

(deftest cache-miss-fixture-is-building
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "cache-miss.jsonl")))]
    (is (some (fn [k] (= k :building)) (kinds notes)))
    (is (not (some (fn [k] (= k :cached)) (kinds notes))))
    (is (not (some (fn [k] (= k :failed)) (kinds notes))))
    (let [b (first (filter (fn [n] (= :building (:kind n))) notes))]
      (is (= "//:mini_java_teavm" (:label b)))
      (is (= "TeavmCompile" (:mnemonic b)))
      (is (= "local" (:strategy b)))
      (is (true? (:success b))))))

(deftest cache-hit-fixture-is-cached
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "cache-hit.jsonl")))]
    (is (some (fn [k] (= k :cached)) (kinds notes)))
    (is (not (some (fn [k] (= k :failed)) (kinds notes))))
    (let [c (first (filter (fn [n] (= :cached (:kind n))) notes))]
      (is (= "//:mini_java_teavm" (:label c)))
      (is (= "TeavmCompile" (:mnemonic c)))
      (is (str/includes? (or (:strategy c) "") "cache hit"))
      (is (true? (:success c))))))

(deftest failure-fixture-is-failed-with-log
  (let [notes (d/notifications (d/parse-bep (slurp-fixture "failure.jsonl")))]
    (is (some (fn [k] (= k :failed)) (kinds notes)))
    (is (not (some (fn [k] (= k :cached)) (kinds notes))))
    (let [f (first (filter (fn [n] (= :failed (:kind n))) notes))]
      (is (= "//:mini_java_teavm" (:label f)))
      (is (= "TeavmCompile" (:mnemonic f)))
      (is (false? (:success f)))
      (is (string? (:log f)))
      (is (pos? (count (:log f))))
      (is (or (str/includes? (:log f) "cannot find symbol")
              (str/includes? (:log f) "TeavmCompile")
              (str/includes? (:log f) "failed"))))))

(deftest bazel-command-is-pure-and-includes-bep-flag
  (let [cmd (d/bazel-command {:targets ["//:mini_java_teavm"]
                              :bep-file "/tmp/bep.json"
                              :output-base "/tmp/ob"
                              :extra-args ["--keep_going"]})]
    (is (= "bazel" (first cmd)))
    (is (some (fn [a] (= a "--output_base=/tmp/ob")) cmd))
    (is (some (fn [a] (= a "build")) cmd))
    (is (some (fn [a] (= a "--build_event_json_file=/tmp/bep.json")) cmd))
    (is (some (fn [a] (= a "--color=no")) cmd))
    (is (some (fn [a] (= a "--keep_going")) cmd))
    (is (= "//:mini_java_teavm" (last cmd))))
  (testing "startup args sit before the subcommand"
    (let [cmd (d/bazel-command {:startup-args ["--host_jvm_args=-Xmx1g"]
                                :targets ["//:x"]
                                :bep-file "bep.json"})]
      (is (= "bazel" (first cmd)))
      (is (= "--host_jvm_args=-Xmx1g" (second cmd)))
      (is (= "build" (nth cmd 2))))))

(deftest dispatch-plan-cache-miss-emits-and-installs
  (let [ch (d/atom-channel)
        inst (d/recording-installer)
        r (d/dispatch-plan {:targets ["//:mini_java_teavm"]
                            :bep-file "bep.json"
                            :bep-text (slurp-fixture "cache-miss.jsonl")
                            :session ch
                            :installer inst
                            :key "test-key"})]
    (is (true? (:ok r)))
    (is (some (fn [a] (str/starts-with? a "--build_event_json_file=")) (:command r)))
    (is (some (fn [n] (= :building (:kind n))) (:notifications r)))
    (is (= (d/channel-notes ch) (:notifications r)))
    (is (map? (:installed r)))
    (is (= "test-key" (:key (:installed r))))
    (is (pos? (count (:outputs (:installed r)))))
    (is (= 1 (count (d/installer-log inst))))))

(deftest dispatch-plan-cache-hit-does-not-fail
  (let [r (d/dispatch-plan {:targets ["//:mini_java_teavm"]
                            :bep-text (slurp-fixture "cache-hit.jsonl")})]
    (is (true? (:ok r)))
    (is (some (fn [n] (= :cached (:kind n))) (:notifications r)))
    (is (map? (:installed r)))))

(deftest dispatch-plan-failure-skips-install
  (let [inst (d/recording-installer)
        r (d/dispatch-plan {:targets ["//:mini_java_teavm"]
                            :bep-text (slurp-fixture "failure.jsonl")
                            :installer inst})]
    (is (false? (:ok r)))
    (is (some (fn [n] (= :failed (:kind n))) (:notifications r)))
    (is (nil? (:installed r)))
    (is (= 0 (count (d/installer-log inst))))
    (let [f (first (filter (fn [n] (= :failed (:kind n))) (:notifications r)))]
      (is (pos? (count (:log f)))))))
