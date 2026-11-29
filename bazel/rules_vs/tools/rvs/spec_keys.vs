(ns rvs.spec-keys
  "rvs.spec-keys — the :spec column of the key-equality harness: IMPL-PLAN §3.3 keys written from the plan text
   alone (first written 2026-11-28 while claude/bazel-w1-keys was absent). Since 2026-11-29 engine A (worker.vs)
   hashes with W1-B's REAL vs.toolchain.build-keys (@fa9ac424); this file stays as the independent spec reading,
   and supplies the vs_library input maps (vs-leg-unit-input, vs-leg-key-input) both columns hash. Its canonical
   EDN is NOT the contract (W1-B's is).

   Choices this stand-in makes where §3.3's text leaves a gap (each is a QUESTION for W1-B, see DESIGN.md §6):
     Q1 :unit in the action key has no value in §3.3 (`:sister <configuration> :unit :grant ...`): taken as
        :unit <unit kind keyword>.
     Q2 :rule <kw+version> taken as a vector [rule-kw version-string].
     Q3 :inputs <sorted unit digests> taken as the target's own unit digest + its DIRECT deps' unit digests.
     Q4 a namespace with no records (W0-B: new namespaces carry none) digests with :records [].
     Q5 :cmd is the LOGICAL argv (path-free), :grant facets are symbolic (:inputs/:outputs), so engine A's
        bazel-out paths and engine B's session paths cannot split the key."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.sha256 :as h]))

(declare canon)

(defn- esc [s]
  (-> s
      (str/replace "\\" "\\\\")
      (str/replace "\"" "\\\"")
      (str/replace "\n" "\\n")
      (str/replace "\r" "\\r")
      (str/replace "\t" "\\t")))

(defn- canon-sorted [xs]
  (sort (map canon xs)))

(defn canon
  "canonical EDN text of x: map entries sorted by their keys' canonical text, set members sorted by canonical
   text, one space between elements, strings escaped (\\ \" \\n \\r \\t), integers only (a double throws)."
  [x]
  (cond
    (nil? x) "nil"
    (true? x) "true"
    (false? x) "false"
    (string? x) (str "\"" (esc x) "\"")
    (keyword? x) (str x)
    (symbol? x) (str x)
    (integer? x) (str x)
    (number? x) (throw (ex-info "canon: non-integer number" {:x x}))
    (map? x) (str "{"
                  (str/join " " (map (fn [[k v]] (str k " " v))
                                     (sort-by first (map (fn [[k v]] [(canon k) (canon v)]) x))))
                  "}")
    (set? x) (str "#{" (str/join " " (canon-sorted x)) "}")
    (sequential? x) (str "[" (str/join " " (map canon x)) "]")
    :else (throw (ex-info "canon: unsupported value" {:x (str x)}))))

(defn sha [s] (h/hex s))

(defn unit-digest
  "§3.3: sha256(canonical-edn {:unit :ns|:record|:lib :sister <kw> :records <sorted native digests>
   :srcs <sorted source digests>})"
  [{:keys [unit sister records srcs]}]
  (sha (canon {:unit unit :sister sister :records (vec (sort records)) :srcs (vec (sort srcs))})))

(defn action-key
  "§3.3: sha256(canonical-edn {:rule :tool {:id :digest} :cmd :env :inputs <sorted unit digests> :sister :unit
   :grant})"
  [{:keys [rule tool cmd env inputs sister unit grant]}]
  (sha (canon {:rule rule :tool tool :cmd (vec cmd) :env env :inputs (vec (sort inputs))
               :sister sister :unit unit :grant grant})))

;; ---- the vs_library VS-leg action, as both the worker (engine A prototype) and the harness key it ----

(def rule-id [:vs_library "0.0.1-prep"])
(def tool-id "@rules_vs//tools:worker.vs")
(def leg-sister {:id :vs :platform :wasm32-wasi})
(def declared-env {"VS_ENGINE" "wasmtime"})
(def compile-grant {:caps #{} :facets {:fs {:read :inputs :write :outputs}}})

(defn logical-cmd [label ns unit]
  ["vs_library" "--leg" "vs" "--label" label "--ns" (str ns) "--unit" (name unit)])

(defn vs-leg-unit-input
  "the §3.3 unit input of a VS-leg ns unit (no records: W0-B, Q4)"
  [unit src-digests]
  {:unit unit :sister :vs :records [] :srcs src-digests})

(defn vs-leg-key-input
  "the §3.3 action-key input of a vs_library VS-leg action (the stand-in's Q1-Q8 choices). The SAME map is
   hashed by this file's spec functions (the :spec column) and by vs.toolchain.build-keys (engine A, worker.vs)."
  [{:keys [label ns unit tool-digest own-unit dep-units]}]
  {:rule rule-id
               :tool {:id tool-id :digest tool-digest}
               :cmd (logical-cmd label ns unit)
               :env declared-env
               :inputs (vec (cons own-unit dep-units))
               :sister leg-sister
               :unit unit
               :grant compile-grant})

(defn vs-leg-unit [unit src-digests] (unit-digest (vs-leg-unit-input unit src-digests)))

(defn vs-leg-key [m] (action-key (vs-leg-key-input m)))
