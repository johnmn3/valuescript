(ns vs.tool.w6b-bep-notify
  "w6b-bep-notify <bep.json> --label <L> --expect building|cached|failed [--out <notes.edn>] — JOB W6B-1's driver
   (IMPL-PLAN §5 W6-B; ds-lanes box rehearsal, Coordinator 11:02 PM ET 2026-11-29). Feeds a real
   --build_event_json_file stream through vs.build-dispatch/dispatch-plan exactly as the host route does (session
   channel + recording Installer, the W6-A hand-off) and prints one line per session notification
   (W6B-NOTE <kind> <label> <mnemonic> <strategy>), the install spec (W6B-INSTALL …) and a verdict:
   PASS when a notification of the expected kind names <L> and — for building / cached — the plan is :ok and the
   Installer received <L>'s outputs; for failed — the plan is not :ok and nothing was installed. With --out, writes
   the notifications (minus the raw events) and the install spec as EDN. The same stream also goes the REPL way —
   engine-routes → dispatch-action (route-of → :host) → install! (W6B-ROUTE) — and the verdict requires it to agree:
   :built + one install for building / cached, a thrown host-dispatch failure + no install for failed. Paths are cwd-relative (the guest root).
   Exit 0 on PASS, 1 otherwise."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.build-dispatch :as d]
            [vs.toolchain.build-starlark :as sl]))

(defn- flag [flags k] (second (drop-while #(not= % k) flags)))

(defn verdict
  "the W6B-1 check over a dispatch-plan result"
  [r label expect]
  (let [hit (some (fn [n] (and (= expect (:kind n)) (= label (:label n)))) (:notifications r))]
    (boolean
     (and hit
          (if (= expect :failed)
            (and (not (:ok r)) (nil? (:installed r)))
            (and (:ok r) (= label (:label (:installed r))) (seq (:outputs (:installed r)))))))))

(defn run [[bep & flags]]
  (try
    (let [label (or (flag flags "--label") (throw (ex-info "--label is required" {})))
          expect (keyword (or (flag flags "--expect") (throw (ex-info "--expect is required" {}))))
          out (flag flags "--out")
          text (or (slurp bep) (throw (ex-info (str "cannot read " bep) {})))
          ch (d/atom-channel)
          inst (d/recording-installer)
          r (d/dispatch-plan {:targets [label] :events (d/parse-bep text) :session ch :installer inst})
          notes (mapv (fn [n] (dissoc n :event)) (d/channel-notes ch))
          ;; the REPL path: the same stream through engine-routes → dispatch-action (route-of → :host) → install!
          inst2 (d/recording-installer)
          routes (d/engine-routes {:bep-for (fn [_] text) :session (d/atom-channel) :installer inst2})
          entry {:label label :unit label :key "w6b-1"}
          res (try ((:execute routes) entry)
                   (catch Exception e {:outcome :failed :route :host :error (ex-message e)}))
          _ (when (= :built (:outcome res)) ((:install! routes) entry (:outputs res) (:tier res)))
          route-ok (if (= expect :failed)
                     (and (= :failed (:outcome res)) (= 0 (count (d/installer-log inst2))))
                     (and (= :built (:outcome res)) (= 1 (count (d/installer-log inst2)))))
          ok (and (verdict r label expect) route-ok)]
      (doseq [n notes]
        (println (str "W6B-NOTE " (:kind n) " " (:label n) " " (or (:mnemonic n) "-") " " (pr-str (or (:strategy n) "")))))
      (println (str "W6B-ARGV " (str/join " " (d/bazel-command {:targets [label] :bep-file bep}))))
      (println (str "W6B-ROUTE " (:route res) " outcome " (:outcome res) " outputs " (count (:outputs res))
                    " installer-calls " (count (d/installer-log inst2)) (if (:error res) (str " · " (:error res)) "")))
      (println (str "W6B-INSTALL " (pr-str (:installed r)) " installer-calls " (count (d/installer-log inst))))
      (when out
        (sl/write-tree! "." [[out (str (pr-str {:bep bep :label label :expect expect :ok (:ok r)
                                                 :notifications notes :installed (:installed r)}) "\n")]]))
      (println (str "w6b-bep-notify: " (if ok "PASS" "FAIL") " " label " expect " expect " · "
                    (count notes) " notifications · ok " (:ok r)))
      (if ok 0 1))
    (catch Exception e
      (println (str "w6b-bep-notify: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
