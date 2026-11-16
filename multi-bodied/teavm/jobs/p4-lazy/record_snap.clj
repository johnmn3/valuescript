;; Lane P, Phase 4 L-3a step 1: record the sister's boot through the
;; REAL adapter (cohost.hosts.teavm) on the JVM seat — the same
;; adapter code the sister runs in-body (Lane A Phase 1 proved this
;; exact shape: battery 221/221 through it). Modeled on Lane A's
;; stage/mini2.clj, plus {:record? true} and the events dump.
;; The root is the JVM seat's filesystem path to the same stock tree
;; the body reads as "/cohost-res/clojure-1.12.0" in-image (measured:
;; the adapter's JVM-seat byte-streams read a root as a file path;
;; the resource route exists only in-body, where the fork's File is
;; resource-backed). boot-from-snapshot! re-associates :root from
;; its caller argument at replay, so the recorded root string does
;; not govern the replayed boot. The second CLI arg overrides the
;; root (the caller passes the tree it staged).
;; Output: events.edn (the snapshot event vector, pr-str) beside a
;; one-line summary. Usage: clojure.main record_snap.clj <out.edn> <root>
;; Require order matters, measured: requiring cohost.boot pulls the
;; JVM host in behind it (host-name flips :teavm -> :clj), so the
;; host file loads LAST and its install! is the one in force for
;; boot!. (In-body this never arises: hosts/jvm.clj is not in the
;; image.) Lane A's mini2 printed ADAPTER= :clj for the same reason;
;; this record is taken with :teavm actually installed, asserted
;; before boot! runs.
(require 'cohost.boot 'cohost.adapter)
(require 'cohost.hosts.teavm)
(println "ADAPTER=" (cohost.adapter/host-name))
(assert (= :teavm (cohost.adapter/host-name)) "teavm adapter not installed")
(let [root (second *command-line-args*)
      t (System/nanoTime)
      report (cohost.boot/boot! {:root root :record? true})
      ms (quot (- (System/nanoTime) t) 1000000)
      ev (cohost.boot/snapshot-events)]
  (println "RECORD-BOOT-MS=" ms)
  (println "REPORT-KEYS=" (pr-str (sort (keys report))))
  (println "EVENTS=" (count ev))
  (println "EVENT-OPS=" (pr-str (frequencies (map :op ev))))
  (spit (first *command-line-args*) (pr-str ev))
  (println "EVENTS-WRITTEN=" (first *command-line-args*)))
(println "RECORD DONE")
(System/exit 0)
