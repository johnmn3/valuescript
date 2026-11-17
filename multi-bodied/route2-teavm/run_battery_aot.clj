;; Invoke the case classes gen_battery_aot wrote, in order.
;; The source text is not read. Compiler/eval is not called.
(ns run-battery-aot
  (:require [cohost.hosts.jvm]
            [cohost.boot :as boot]))

(def ^:private out-dir "multi-bodied/route2-teavm/battery-aot")

(defn -main [& _]
  (let [w (java.io.PrintWriter. "/tmp/boot-log.txt")]
    (binding [*out* w] (boot/boot! {:root "/tmp/clj-src"}))
    (.close w))
  (boot/make-user-ns!)
  (let [rows (read-string (slurp (str out-dir "/registry.edn")))
        results
        (mapv (fn [{:keys [label class expected]}]
                (let [[ok v] (try [true (BatteryCall/call class)]
                                  (catch Throwable e
                                    [false (str "ERR " (.getClass (or (.getCause e) e)) " " (.getMessage (or (.getCause e) e)))]))]
                  {:label label :pass (and ok (= v expected)) :got v :expected expected}))
              rows)
        passed (count (filter :pass results))]
    (println (str "battery: " passed "/" (count results) " from AOT classes"))
    (doseq [r (remove :pass results)]
      (println (str "   FAIL " (:label r)
                    "\n        got      " (pr-str (:got r))
                    "\n        expected " (pr-str (:expected r)))))))

(-main)
