(ns vs.tool.check-action-key-determinism
  "check-action-key-determinism <root> — the action-key determinism gate
   (Bazel build-out W1-B; IMPL-PLAN §4.3): runs the key-table emitter
   twice in two fresh processes (`bin/vs run` of this same tool, mode
   `emit`) and diffs the emitted key tables. PASS when both processes
   exit 0 and the tables are byte-identical; the table's sha256 from
   each process is printed either way, so a FAIL names both hashes.
   Exit 0 PASS, 1 FAIL. Run under a host that serves vs.host's :proc
   family (the native host, vs-aot --host).

   check-action-key-determinism emit — print the key table for the
   fixture corpus below (units and actions keyed by
   vs.toolchain.build-keys) and exit 0. This is the mode the two fresh
   processes run; it needs no host services and is runnable directly."
  {:vs/lang true}
  (:require [System :as System] [vs.host :as host]
            [vs.toolchain.build-keys :as keys]
            [vs.toolchain.sha256 :as sha256]))

;; ── the fixture corpus: one corpus, keyed identically by every process ──

(def fixture-units
  "label -> unit input for keys/unit-digest. Record digests are the opaque
   native digests of §3.3 (a VS record's own digest; a sister's bytes
   digest) — unit-digest treats them as data."
  {"mini.core@vs" {:unit :ns :sister :vs
                   :records ["9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
                             "2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e1fca7e58"]
                   :srcs ["src/mini/core.vs"]}
   "mini.core@teavm" {:unit :lib :sister :teavm
                      :records ["fcde2b2edba56bf408601fb721fe9b5a329d273e"]
                      :srcs ["src/mini/core.vs"]}
   "mini.util@lpy" {:unit :record :sister :lpy
                    :records ["ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"]
                    :srcs ["src/mini/util.vs"]}})

(def fixture-actions
  "label -> action input for keys/action-key. The link action's :inputs are
   the fixture units' digests, computed at emit time — the table is one
   connected graph, not three independent hashes."
  {"compile mini.core@vs"
   {:rule {:name :vs/compile :version 1}
    :tool {:id :vs/session :digest "f7a16406d0478f27"}
    :cmd ["vs" "compile" "src/mini/core.vs"]
    :env {"VS_ENGINE" "wasmtime"}
    :inputs []
    :sister :vs
    :unit {:unit :ns :sister :vs :name 'mini.core}
    :grant {:caps #{"wasi:cli/environment" "wasi:filesystem/types"}
            :facets {"wasi:filesystem/types" {:access :read}}}}
   "fetch deps@vs"
   {:rule {:name :vs/fetch :version 1}
    :tool {:id :vs/fetch :digest "0d3f6ae3225859df42"}
    :cmd ["vs" "fetch" "https://example.invalid/deps.edn"]
    :env {}
    :inputs []
    :sister :vs
    :unit {:unit :lib :sister :vs :name 'deps}
    :grant {:caps #{"wasi:http/outgoing-handler" "wasi:sockets/network"}
            :facets {"wasi:http/outgoing-handler" {:methods ["GET"]}}}}
   "escape probe@vs"
   {:rule {:name :vs/compile :version 1}
    :tool {:id :vs/session :digest "f7a16406d0478f27"}
    :cmd ["vs" "compile" "src/mini/we\"ird.vs"]
    :env {"QUOTED" "a\"b\\c" "NEWLINE" "x\ny"}
    :inputs []
    :sister :vs
    :unit {:unit :ns :sister :vs :name 'mini.weird}
    :grant {:caps #{} :facets {}}}})

(defn table-lines
  "the key table as text lines, sorted by label: `unit <label> <digest>`
   and `action <label> <key>`"
  []
  (let [unit-digests (into {} (map (fn [[label u]] [label (keys/unit-digest u)]) fixture-units))
        link {:rule {:name :vs/link :version 1}
              :tool {:id :vs/session :digest "f7a16406d0478f27"}
              :cmd ["vs" "link" "mini.core" "mini.util"]
              :env {"VS_ENGINE" "wasmtime"}
              :inputs (vals unit-digests)
              :sister :vs
              :unit {:unit :lib :sister :vs :name 'mini.app}
              :grant {:caps #{"wasi:cli/environment"}
                      :facets {}}}
        actions (assoc fixture-actions "link mini.app@vs" link)]
    (vec (concat (map (fn [[label d]] (str "unit " label " " d))
                      (sort-by key unit-digests))
                 (map (fn [[label a]] (str "action " label " " (keys/action-key a)))
                      (sort-by key actions))))))

(defn- emit
  "mode `emit`: print the key table, one line per unit and action"
  []
  (doseq [line (table-lines)]
    (println line))
  0)

(defn- run-emitter
  "one fresh emitter process at <root>: {:exit :out :err}"
  [root]
  (host/proc-run [(str root "/bin/vs") "run" "toolchain/check-action-key-determinism.vs" "emit"]
                 {:cwd root :out :capture :err :capture}))

(defn- check
  "mode <root>: two fresh emitter processes; PASS iff both exit 0 and
   their tables are byte-identical"
  [root]
  (try
    (let [a (run-emitter root)
          b (run-emitter root)
          ha (sha256/hex (:out a))
          hb (sha256/hex (:out b))]
      (println (str "check-action-key-determinism: process 1 exit " (:exit a) " table-sha256 " ha))
      (println (str "check-action-key-determinism: process 2 exit " (:exit b) " table-sha256 " hb))
      (if (and (= 0 (:exit a)) (= 0 (:exit b)) (= (:out a) (:out b)) (not= "" (:out a)))
        (do (println "check-action-key-determinism: PASS key tables byte-identical across two fresh processes") 0)
        (do (when (not= 0 (:exit a)) (println (str "check-action-key-determinism: process 1 stderr: " (:err a))))
            (when (not= 0 (:exit b)) (println (str "check-action-key-determinism: process 2 stderr: " (:err b))))
            (println "check-action-key-determinism: FAIL key tables differ across processes")
            1)))
    (catch Exception e
      (println (str "check-action-key-determinism: FAIL " (ex-message e)))
      1)))

(defn run
  "check-action-key-determinism emit | <root> -> exit code"
  [[mode-or-root]]
  (if (= "emit" mode-or-root)
    (emit)
    (check (or mode-or-root "."))))

(System/exit (run (vec *command-line-args*)))
