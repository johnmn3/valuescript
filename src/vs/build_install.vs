(ns vs.build-install
  "vs.build-install — engine B's install + reload (IMPL-PLAN §2.1, §3.4; Wave 6 lane W6-A, PREP on
   claude/bazel-w6-reload, close-out item 11). The VS leg on the fast loop: an edit's changed records are installed into
   the RUNNING image (THE SESSION compiles them, the embedder installs them record by record — no mint, no link: item 10's
   path), and the dependents of the edited units are RELOADED: their namespaces re-evaluated in place, so a value a
   dependent captured at load time (a def computed from the edited namespace) is recomputed. A fn caller needs no
   reload (it reaches the new body through the Var); a captured value does.

   WHICH UNITS. The dependents are vs.build-engine's: the edit's dirty set (the reverse-transitive closure over the unit
   graph, change-pruned) minus the edited units, in dependency-first order. A namespace outside that cone is never
   touched — the action log is the proof (every install and reload is a row; an unrelated namespace has none).

   THE :reload POLICY (§3.4) — DP-3, John's call (IMPL-PLAN §7), so it is a SWITCH here, both behaviours implemented:
     :wait-crossing   an eval that crosses into a namespace with a pending reload waits for it: the reload runs first
                      (in the same request on the fast loop), so the eval answers the NEW value. Unrelated evals proceed.
     :proceed-stale   the eval proceeds against the old values, its result carrying a pending-reload note; the reload
                      runs after the answer (drain), so the NEXT crossing eval answers the new value.
   The default is the plan's working assumption, :wait-crossing (§3.4: 'flagged for John's confirmation at Wave 6, not
   silently settled'). Resolution, highest first:
     1. the operator's switch (a tool flag such as --reload, or VS_RELOAD_DEFAULT, passed in as `switch`) — the default
        for every namespace without its own entry;
     2. the project's bazel.vs.edn :reload map: {:default <policy> <ns-symbol> <policy> …} — a namespace's own entry
        always wins over any default;
     3. default-policy.
   A policy is a keyword (:wait-crossing) or its name as text (\"wait-crossing\", \":wait-crossing\"); anything else
   refuses with ex-info naming the allowed set.

   Pure: no host call, no session. The session driver (vs.toolchain.link-latency-run's reload mode) sends the requests
   this namespace plans. New namespace: no records (W0-B)." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.build-engine :as eng]))

(def policies #{:wait-crossing :proceed-stale})

(def default-policy
  "IMPL-PLAN §3.4's working assumption, CONFIRMED by John 2026-11-29 8:56 PM ET (DP-3): :wait-crossing"
  :wait-crossing)

(defn policy-kw
  "x as a policy keyword: a keyword or its name as text (a leading : allowed); nil for nil; ex-info for anything else"
  [x]
  (cond
    (nil? x) nil
    (and (keyword? x) (contains? policies x)) x
    (string? x) (let [t (str/trim x) t (if (str/starts-with? t ":") (subs t 1) t) k (keyword t)]
                  (if (contains? policies k) k
                      (throw (ex-info (str "build-install: unknown :reload policy " (pr-str x) " (one of :wait-crossing :proceed-stale)")
                                      {:policy x}))))
    :else (throw (ex-info (str "build-install: unknown :reload policy " (pr-str x) " (one of :wait-crossing :proceed-stale)")
                          {:policy x}))))

(defn config
  "the reload configuration from the project's :reload map (bazel.vs.edn; nil for none) and the operator's switch (nil
   for none) -> {:default <policy> :source :switch|:project|:plan :ns {ns-symbol policy}}"
  [project-reload switch]
  (let [m (or project-reload {})
        sw (policy-kw switch)
        pd (policy-kw (get m :default))
        per (reduce (fn [acc [k v]] (if (= k :default) acc (assoc acc (symbol (str k)) (policy-kw v)))) {} m)]
    {:default (or sw pd default-policy)
     :source (cond sw :switch pd :project :else :plan)
     :ns per}))

(defn policy-for
  "the policy namespace ns (a symbol) reloads under"
  [cfg ns]
  (or (get (:ns cfg) ns) (:default cfg)))

;; ── the pending set ──────────────────────────────────────────────────────────────────────────────────────────────
(defn empty-state [] {:pending {} :edits 0 :log []})

(defn- log-row [state row] (update state :log conj row))

(defn install
  "one edit: the units seeds (namespace symbols) were edited, their new unit digests new-digests ({ns digest}, may be
   empty). Runs engine B's edit on g -> {:state (the reload-pending dependents added, an :install row each edited unit)
   :graph (g after the edit) :install [seeds, dependency-first] :reload [the dependents, dependency-first]}"
  [state g seeds new-digests]
  (let [{g2 :graph dirty :dirty} (eng/edit g (set seeds) {} (or new-digests {}))
        n (inc (:edits state))
        deps (eng/topo-units g2 (remove (set seeds) dirty))
        ins (eng/topo-units g2 seeds)
        st (reduce (fn [st u] (assoc-in st [:pending u] {:since n :via (vec ins)}))
                   (assoc state :edits n) deps)
        st (reduce (fn [st u] (log-row st {:ns u :action :install :edit n})) st ins)]
    {:state st :graph g2 :install ins :reload deps}))

(defn crossed
  "the namespaces of nss (symbols) that text crosses into: those it names as <ns>/<name>"
  [text nss]
  (set (filter (fn [ns] (str/includes? text (str ns "/"))) nss)))

(defn- pending-closure
  "the pending namespaces a crossing into nss needs reloaded first: nss's pending members and every pending namespace
   they depend on (transitively), dependency-first"
  [state g nss]
  (let [pend (set (keys (:pending state)))
        want (reduce (fn [acc ns] (into acc (filter pend (eng/trans-close (:deps g) #{ns})))) #{} (filter pend nss))]
    (eng/topo-units g want)))

(defn note
  "the pending-reload note an eval carries under :proceed-stale"
  [state ns]
  (let [p (get-in state [:pending ns])]
    (str "pending-reload: " ns " (stale since edit " (:since p) ", after " (str/join " " (:via p)) "; policy :proceed-stale)")))

(defn on-eval
  "an eval crossing into the namespaces crossed-nss: {:reload-first [ns …] (to reload, dependency-first, BEFORE the
   eval — the :wait-crossing ones) :notes [text …] (the :proceed-stale ones' pending-reload notes) :stale [ns …]}"
  [state cfg g crossed-nss]
  (let [need (pending-closure state g crossed-nss)
        wait (filterv (fn [ns] (= :wait-crossing (policy-for cfg ns))) need)
        stale (filterv (fn [ns] (= :proceed-stale (policy-for cfg ns))) need)
        ;; a :wait-crossing namespace needs its own pending dependencies reloaded too, whatever their policy
        wait* (pending-closure state g wait)
        stale* (filterv (fn [ns] (not (some #{ns} wait*))) stale)]
    {:reload-first wait* :notes (mapv (fn [ns] (note state ns)) stale*) :stale stale*}))

(defn reloaded
  "state after the namespaces nss were reloaded (each a :reload row naming its policy) — cleared from pending"
  [state cfg nss]
  (reduce (fn [st ns]
            (-> st (update :pending dissoc ns)
                (log-row {:ns ns :action :reload :policy (policy-for cfg ns) :edit (get-in st [:pending ns :since])})))
          state nss))

(defn drain
  "the namespaces still pending (the :proceed-stale reloads due after an answer), dependency-first"
  [state g]
  (eng/topo-units g (keys (:pending state))))

(defn touched
  "every namespace the action log names (installed or reloaded)"
  [state]
  (set (map :ns (:log state))))

;; ── the request text the driver sends ─────────────────────────────────────────────────────────────────────────────
(defn reload-text
  "the reload of a namespace whose source text is src: (in-ns '<ns>) and every top-level form after its ns form,
   re-evaluated in place (the namespace's requires are already loaded; the ns form is not re-sent). split: a
   source text -> its top-level forms (vs.toolchain.session/split-forms-text)"
  [ns src split]
  (let [forms (split src)
        body (drop-while (fn [f] (str/starts-with? (str/triml f) "(ns ")) forms)]
    (str "(in-ns '" ns ")\n" (str/join "\n" body))))

;; ── reload scope: the whole namespace, or only its captures ──────────────────────────────────────────────────────
(def scopes #{:namespace :captures})

(defn- tokens [f] (set (remove (fn [t] (= t "")) (str/split f #"[\s()\[\]{},'`~@^]+"))))

(defn- head-of [f] (let [t (str/split (str/triml f) #"[\s()\[\]{}]+")] (when (> (count t) 1) (nth t 1))))

(defn- var-form?
  "f a fn or macro definition: its callers, and the namespace's own uses, reach the new value through the Var, so a
   reload never needs to re-evaluate it"
  [f]
  (contains? #{"defn" "defn-" "defmacro"} (head-of f)))

(defn- def-name [f] (when (contains? #{"def" "defonce"} (head-of f)) (let [t (str/split (str/triml f) #"[\s()\[\]{}]+")] (when (> (count t) 2) (nth t 2)))))

(defn aliases
  "the names src's ns form gives the namespaces of nss (symbols): each ns itself and its :as alias -> {name ns}"
  [ns-form nss]
  (let [t (vec (remove (fn [x] (= x "")) (str/split ns-form #"[\s()\[\]{}]+")))]
    (reduce (fn [acc i]
              (let [x (nth t i)]
                (if (and (some (fn [n] (= x (str n))) nss) (< (+ i 2) (count t)) (= ":as" (nth t (inc i))))
                  (assoc acc (nth t (+ i 2)) (symbol x))
                  acc)))
            (into {} (map (fn [n] [(str n) n]) nss))
            (range (count t)))))

(defn capture-forms
  "the top-level forms of a dependent's source text src a reload must re-evaluate after nss (symbols) changed: in order,
   every form that is not a fn or macro definition and names a changed value — <ns-or-alias>/<name> of an edited
   namespace, or a def of this namespace already re-evaluated (so (def b (inc a)) follows (def a (* 10 base/x))). A
   defn is never re-sent: it reaches the new value through its Var. split: text -> forms"
  [src nss split]
  (let [forms (split src)
        nsf (first (filter (fn [f] (str/starts-with? (str/triml f) "(ns ")) forms))
        quals (set (keys (aliases (or nsf "") nss)))
        body (remove (fn [f] (str/starts-with? (str/triml f) "(ns ")) forms)]
    (loop [fs body changed #{} out []]
      (if (empty? fs)
        out
        (let [f (first fs) ts (tokens f)
              hit (and (not (var-form? f))
                       (or (some (fn [t] (let [i (str/index-of t "/")] (and (some? i) (pos? i) (contains? quals (subs t 0 i))))) ts)
                           (some (fn [t] (contains? changed t)) ts)))
              nm (when hit (def-name f))]
          (recur (rest fs) (if nm (conj changed nm) changed) (if hit (conj out f) out)))))))

(defn reload-payload
  "the reload request text of namespace ns (source text src) after nss changed, under scope (:namespace — every form
   after the ns form, reload-text; :captures — capture-forms only, nil when there is none)"
  [scope ns src nss split]
  (if (= scope :captures)
    (let [fs (capture-forms src nss split)]
      (when (seq fs) (str "(in-ns '" ns ")\n" (str/join "\n" fs))))
    (reload-text ns src split)))
