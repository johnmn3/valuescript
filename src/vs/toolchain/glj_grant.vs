(ns vs.toolchain.glj-grant
  "Grant-restricted instantiation for the glj (Go / glojure) sister leg.
   Sources: W4 runtime-grant, Coordinator 6:25 PM ET NEW WORK, scoped to glj only by the 7:15 PM ET re-prioritize,
   shaped by John's 6:24 PM ET ruling.

   Ruling: a sister runtime's FULL reach is mapped as its ceiling and is never narrowed. What must fit the library's
   budget is the grant the harness gives the thread at spawn:
     runtime reach ∩ spawn grant ⊆ the library's declared needs.
   A glj unit is a GOOS=wasip1 module, with Go's runtime linked in. Its import section is that runtime's reach for
   the unit, so the ceiling is build_proof's prove-module! over the module bytes. A module with no map (unknown
   imports, nothing proven) refuses.

   No second checker. Both checks below are vs.host/check-world! from claude/bazel-cap-p1, which takes the
   instantiation grant as an explicit argument (a §6.1 grant map or a Roots record) and uses vs.host.roots'
   Roots / field-caps:
     1. instantiation: the capabilities of every import the grant does not supply are passed as `required`
        against the SPAWN grant. check-world! throws missing-grant, naming the first capability (sockets/tcp
        for sock_accept). This namespace adds the import that proved it to the error.
     2. budget: shipped proven = ceiling ∩ granted, passed as `required` against the BUDGET (the declared
        needs as a grant map). An over-wide spawn grant fails here, naming the capability.

   An import is supplied when its capabilities meet the grant, or when none of them is a Roots capability:
   wasi:io/poll (sched_yield) has no Roots field (IMPL-PLAN §2), so it carries no authority to withhold. Mixed
   preview1 calls (fd_write: streams + filesystem + stdout + stderr) are supplied when any of their capabilities
   is granted. Every other import is refused BY NAME at instantiation, before the module runs.

   The supplied set becomes the wasmtime world: --dir only under :dirs, --env only under :env, --tcplisten only
   under :net. So the runner provides no ambient authority beyond the grant either."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.host.roots :as roots]
            [vs.toolchain.build-proof :as proof]))

(def roots-caps
  "every capability some Roots field grants (vs.host.roots/field-caps): the capabilities a grant can withhold"
  (into #{} (mapcat val roots/field-caps)))

(defn- import-name [r] (str (:module r) "/" (:name r)))

(defn ceiling
  "the runtime's full reach for the unit (never narrowed): prove-module! over the module bytes b ->
   {:imports [\"module/name\" …] :rows [import-row …] :proven #{…}}. Throws when there is no map to file."
  [b]
  (let [p (proof/prove-module! b)]
    (when (or (empty? (:imports p)) (empty? (:proven p)))
      (throw (ex-info "runtime has no capability map on file" {:type :glj-grant/no-map})))
    {:imports (mapv import-name (:imports p)) :rows (:imports p) :proven (:proven p)}))

(defn granted
  "the capability names a spawn grant (a §6.1 grant map or a Roots record) grants, through vs.host.roots"
  [grant]
  (roots/granted-caps (roots/as-roots grant)))

(defn supplied?
  "true when the import row r is supplied under the granted capability set g"
  [r g]
  (let [caps (:caps r)
        authority (filter roots-caps caps)]
    (or (empty? authority) (boolean (some g caps)))))

(defn instantiate!
  "Plan the grant-restricted instantiation of a glj unit's module bytes b under spawn grant `grant` and budget
   `budget` (the declared needs, a grant map). Throws when an import is refused, or when ceiling ∩ grant leaves
   the budget. On success answers {:ceiling :supplied :proven :wasmtime-args}. :proven is the shipped set,
   ceiling ∩ (granted ∪ the authority-free capabilities)."
  [b grant budget]
  (let [c (ceiling b)
        g (granted grant)
        refused (filterv (fn [r] (not (supplied? r g))) (:rows c))]
    (when (seq refused)
      (let [need (into (sorted-set) (filter roots-caps (mapcat :caps refused)))]
        (try
          (host/check-world! need grant #{})
          (catch :default e
            (let [d (ex-data e)
                  cap0 (:capability d)
                  by (first (filter (fn [r] (contains? (:caps r) cap0)) refused))]
              (throw (ex-info (str "glj-grant: refused at instantiation — " (ex-message e)
                                   " — proved by " (import-name by))
                              (assoc d :type :glj-grant/refused
                                       :import (import-name by)
                                       :refused (mapv import-name refused)))))))))
    (let [shipped (into #{} (filter (fn [x] (or (contains? g x) (not (roots-caps x)))) (:proven c)))]
      (try
        (host/check-world! (into (sorted-set) (filter roots-caps shipped)) budget #{})
        (catch :default e
          (throw (ex-info (str "glj-grant: ceiling ∩ spawn grant is not ⊆ budget — " (ex-message e))
                          (assoc (ex-data e) :type :glj-grant/over-budget)))))
      {:ceiling (:proven c)
       :supplied (mapv import-name (:rows c))
       :proven shipped
       :wasmtime-args (vec (concat
                            (mapcat (fn [e] ["--dir" (str (key e) "::" (or (:guest (val e)) (key e)))]) (:dirs grant))
                            (when (map? (:env grant))
                              (mapcat (fn [e] ["--env" (str (key e) "=" (val e))]) (:env grant)))
                            (when (:net grant) ["--tcplisten" (str (get-in grant [:net :listen] "127.0.0.1:0"))])))})))
