(ns rvs.spec-keys
  "rvs.spec-keys — the :spec column of the key-equality harness: IMPL-PLAN §3.3 keys written from the plan text
   alone (first written 2026-11-28 while claude/bazel-w1-keys was absent). Since 2026-11-29 engine A (worker.vs)
   hashes with W1-B's REAL vs.toolchain.build-keys (@fa9ac424); this file stays as the independent spec reading,
   and supplies the vs_library input maps (vs-leg-unit-input, vs-leg-key-input) both columns hash. Its canonical
   EDN is NOT the contract (W1-B's is).

   The prep-era Q1-Q8 stand-in choices (DESIGN.md §6) are SUPERSEDED (2026-11-29, Wave 3): the VS-leg input maps
   below are converged on engine B as landed on integration @9f2bdd2a (see the block comment above vs-leg-key-input)."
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

;; ── the VS-leg key-input map, CONVERGED on what landed on integration (Wave 2, @9f2bdd2a) ───────────────────────
;; Re-derived from the tree, not from a lane report: src/vs/toolchain/repl_build.vs (W2-C, engine B's project build)
;; sets every VS-leg unit's action fields to {:rule :vs.build/vs-leg-1 :tool {:id "vs.toolchain.repl-build" :digest
;; "vs-leg-1"} :cmd ["vs-leg" <project-relative src path>] :env {} :grant nil}; src/vs/build_engine.vs (W2-B)
;; key-inputs adds :inputs <direct dep unit digests + the unit's own> :sister :vs :unit <kind>; the unit digest is
;; bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [bytes-digest <source bytes>]} (repl-build/unit-digest).
;; That answers the lane's open questions by convergence, not by choice:
;;   Q1 :unit = the unit kind keyword (:ns).          Q2 :rule = one keyword, version in its name (:vs.build/vs-leg-1).
;;   Q3 :inputs = DIRECT deps' unit digests + own (bk sorts them).
;;   Q5 :cmd = ["vs-leg" <src path relative to the project root>] (Bazel: the source's short_path).
;;   Q6 :tool = the VS-leg action definition {:id "vs.toolchain.repl-build" :digest "vs-leg-1"}, NOT the executor's
;;      digest: engine A's worker and engine B's REPL build are two executors of one action, so the executor's
;;      bytes cannot enter the key (a semantic change to the leg bumps vs-leg-1 → vs-leg-2 in both).
;;   Q8 :env {} (the declared VS_ENGINE is an executor setting, not key input), :grant nil, :sister :vs (a keyword).

(def rule :vs.build/vs-leg-1)
(def tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"})

(defn vs-leg-unit-input
  "the §3.3 unit input of a VS-leg ns unit (no records: W0-B, Q4) — repl-build/unit-digest's map"
  [unit src-digests]
  {:unit unit :sister :vs :records [] :srcs src-digests})

(defn vs-leg-key-input
  "the §3.3 action-key input of a VS-leg action — engine B's key-inputs over repl-build's action fields"
  [{:keys [unit src-path own-unit dep-units]}]
  {:rule rule
   :tool tool
   :cmd ["vs-leg" src-path]
   :env {}
   :inputs (vec (concat dep-units [own-unit]))
   :sister :vs
   :unit unit
   :grant nil})

(defn vs-leg-unit [unit src-digests] (unit-digest (vs-leg-unit-input unit src-digests)))

(defn vs-leg-key [m] (action-key (vs-leg-key-input m)))
