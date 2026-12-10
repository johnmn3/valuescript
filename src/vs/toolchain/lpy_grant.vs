(ns vs.toolchain.lpy-grant
  "Spawn grant for an lpy (Python / Basilisp) leg (John's ruling 2026-11-29 6:24 PM ET).

   The sister runtime's FULL import reach is its ceiling, mapped and recorded, never
   narrowed. What must fit the library's budget is the spawn grant the harness gives
   the thread when it instantiates python.wasm:

     runtime reach ∩ spawn grant ⊆ the library's declared needs

   Gates fail any runtime with no capability map on file. The budget is not widened
   to the ceiling. Enforcement is at instantiation: lpy_action instantiates
   python.wasm with only the granted preview1 imports; ungranted-only imports are
   renamed to the denied module and satisfied by trap stubs (unreachable). Mixed
   preview1 functions (fd_read, fd_write, poll_oneoff) stay on wasi_snapshot_preview1
   because they also implement granted interfaces (streams, filesystem, clocks);
   fd-class / clock-id refinement is how traces refuse to treat them as cli stdio.

   New namespace: no records."
  {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.wasm :as wasm])
  (:refer-clojure :exclude [aget]))

(b/init-bytes!)

(def lpy-budget
  "the :lpy budget / inferred set for //:mini_paths — not widened"
  #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
    "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"})

(def spawn-grant
  "the official :lpy spawn grant: equal to the budget, never silently widened"
  lpy-budget)

(def ceiling-interfaces
  "python.wasm's full 14-interface reach (prove-module over the rehearsal blob)"
  #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
    "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"
    "wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr"
    "wasi:cli/stdin" "wasi:cli/stdout" "wasi:io/poll"
    "wasi:random/random" "wasi:sockets/tcp" "wasi:sockets/udp"})

(def denied-interfaces
  "ceiling − grant: the 9 extras the budget does not admit"
  #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr"
    "wasi:cli/stdin" "wasi:cli/stdout" "wasi:io/poll"
    "wasi:random/random" "wasi:sockets/tcp" "wasi:sockets/udp"})

(def preview1-module "wasi_snapshot_preview1")

(def denied-module
  "same length as wasi_snapshot_preview1 (22), so a grant patch is in-place"
  "lpy_denied_preview1___")

(def mixed-preview1
  "preview1 names whose caps intersect both the grant and the denied set;
   they stay linked to real WASI because they implement granted interfaces"
  #{"fd_read" "fd_write" "poll_oneoff"})

(defn subset?
  "true when every element of a is in b"
  [a b]
  (every? (fn [x] (contains? b x)) a))

(defn intersection
  "a ∩ b as a set"
  [a b]
  (into #{} (filter (fn [x] (contains? b x)) a)))

(defn- caps-of-name
  "preview1 function name -> the registry set preview1-caps assigns, or nil if unknown"
  [nm]
  (get proof/preview1-caps nm))

(defn ungranted-only?
  "true when a preview1 name's caps are non-empty and none of them is in grant
   (fd_close's empty set is not denied: it proves nothing)"
  [nm grant]
  (let [c (caps-of-name nm)]
    (and (set? c) (seq c) (empty? (intersection c grant)))))

(defn denied-names
  "preview1 function names that the grant must trap (ungranted-only)"
  [grant]
  (into #{} (filter (fn [nm] (ungranted-only? nm grant)) (keys proof/preview1-caps))))

(defn import-rows
  "prove-module rows of the module bytes b (a binary or a byte string)"
  [b]
  (:imports (proof/prove-module b)))

(defn capability-map
  "the runtime ceiling map: prove-module over bytes b, with an optional :runtime-sha256"
  [b digest]
  (let [p (proof/prove-module! b)]
    {:import-count (count (:imports p))
     :unknown (:unknown p)
     :proven (:proven p)
     :imports (mapv (fn [r] (str (:module r) "/" (:name r))) (:imports p))
     :runtime-sha256 digest}))

(defn map-equals-imports?
  "true when the map's :proven set equals the union of caps of its import trace
   (prove-module over the same bytes, or the :imports name list against preview1-caps)"
  [m b]
  (let [p (proof/prove-module b)]
    (and (= (:import-count m) (count (:imports p)))
         (= (:proven m) (:proven p))
         (= (:imports m) (mapv (fn [r] (str (:module r) "/" (:name r))) (:imports p)))
         (empty? (:unknown m))
         (empty? (:unknown p)))))

(defn grant-fits-budget?
  "grant ⊆ budget"
  [grant budget]
  (subset? grant budget))

(defn effective-reach
  "runtime reach ∩ spawn grant"
  [ceiling grant]
  (intersection ceiling grant))

(defn roots-from-grant
  "Roots record (capability plan §2 / §6.3): each field is true when granted, nil when not.
   io/streams has no Roots field of its own; filesystem preopens + clocks carry the :lpy grant."
  [grant]
  {:preopens (contains? grant "wasi:filesystem/preopens")
   :network (when (or (contains? grant "wasi:sockets/tcp") (contains? grant "wasi:sockets/udp")) true)
   :env (when (contains? grant "wasi:cli/environment") true)
   :wall-clock (when (contains? grant "wasi:clocks/wall-clock") true)
   :mono-clock (when (contains? grant "wasi:clocks/monotonic-clock") true)
   :secure-random (when (contains? grant "wasi:random/random") true)
   :insecure-random nil
   :insecure-seed nil
   :stdin (when (contains? grant "wasi:cli/stdin") true)
   :stdout (when (contains? grant "wasi:cli/stdout") true)
   :stderr (when (contains? grant "wasi:cli/stderr") true)
   :exit (when (contains? grant "wasi:cli/exit") true)
   :terminal nil
   :http-client (when (contains? grant "wasi:http/outgoing-handler") true)})

(defn check-world!
  "startup / packaging check (capability plan §8.2 check-world!, adapted to a shared-runtime
   leg under the 6:24 PM ET ruling). Throws if there is no capability map, if the grant is
   not ⊆ the budget, or if (ceiling ∩ grant) is not ⊆ the budget. Answers the Roots map."
  [{:keys [map grant budget]}]
  (when (or (nil? map) (not (set? (:proven map))) (zero? (or (:import-count map) 0)))
    (throw (ex-info "runtime has no capability map on file"
                    {:type :lpy-grant/no-map})))
  (let [g (or grant spawn-grant)
        bgt (or budget lpy-budget)
        ceiling (:proven map)
        effective (effective-reach ceiling g)]
    (when-not (grant-fits-budget? g bgt)
      (throw (ex-info (str "spawn grant is not ⊆ budget: "
                           (pr-str (into #{} (filter (fn [x] (not (contains? bgt x))) g))))
                      {:type :lpy-grant/grant-widens-budget :grant g :budget bgt})))
    (when-not (subset? effective bgt)
      (throw (ex-info (str "runtime reach ∩ spawn grant is not ⊆ budget: "
                           (pr-str (into #{} (filter (fn [x] (not (contains? bgt x))) effective))))
                      {:type :lpy-grant/effective-widens-budget :effective effective :budget bgt})))
    (roots-from-grant g)))

;; ── wasm helpers (byte strings; vs.toolchain.bytes) ─────────────────────────────────────────────

(defn- name-bytes [s] (b/join-bytes [(b/uleb (.-length s)) s]))

(defn- section-bytes [id body] (b/join-bytes [(b/byte-str id) (b/uleb (.-length body)) body]))

(defn- vec-bytes [items] (b/join-bytes (cons (b/uleb (count items)) items)))

(defn- magic [] (b/join-bytes (map b/byte-str [0 97 115 109 1 0 0 0])))

(defn- fn-type
  "a wasm functype: params and results are valtype bytes (0x7f = i32, 0x7e = i64, …)"
  [params results]
  (b/join-bytes (concat [(b/byte-str 96) (b/uleb (count params))]
                        (map b/byte-str params)
                        [(b/uleb (count results))]
                        (map b/byte-str results))))

(defn stub-wasm
  "a module that exports each of `funcs` (seq of [name params results], valtype bytes)
   as an `unreachable` function — the denied-import trap stubs"
  [funcs]
  (let [typs (vec (distinct (map (fn [f] [(nth f 1) (nth f 2)]) funcs)))
        tindex (into {} (map-indexed (fn [i t] [t i]) typs))
        types (vec-bytes (map (fn [t] (fn-type (nth t 0) (nth t 1))) typs))
        fsec (vec-bytes (map (fn [f] (b/uleb (get tindex [(nth f 1) (nth f 2)]))) funcs))
        exports (vec-bytes (map-indexed (fn [i f] (b/join-bytes [(name-bytes (nth f 0)) (b/byte-str 0) (b/uleb i)])) funcs))
        ;; body: size 3, 0 locals, unreachable, end
        one (b/join-bytes [(b/uleb 3) (b/byte-str 0) (b/byte-str 0) (b/byte-str 11)])
        code (vec-bytes (map (fn [_] one) funcs))]
    (b/join-bytes [(magic)
                   (section-bytes 1 types)
                   (section-bytes 3 fsec)
                   (section-bytes 7 exports)
                   (section-bytes 10 code)])))

(defn stub-funcs-for-rows
  "funcs for stub-wasm, taken from prove-module rows whose names are in deny"
  [rows deny]
  (mapv (fn [r]
          ;; We do not have param types on a prove-module row; the caller that
          ;; has parse-level types should use stub-funcs-from-module.
          [(:name r) [127 127] [127]])
        (filter (fn [r] (contains? deny (:name r))) rows)))

(defn- view-bytes
  "module bytes as a byte string"
  [b]
  (if (binary? b) (vs.core/rt-bin-str b) b))

(defn import-spans
  "import entries of module bytes b with module/name byte ranges:
   {:module :name :mod-off :mod-end :kind :type}"
  [b]
  (let [raw (view-bytes b)
        m (wasm/parse raw)]
    (mapv (fn [imp]
            (let [mo (first (:module imp)) me (second (:module imp))
                  no (first (:name imp)) ne (second (:name imp))]
              {:module (.slice raw mo me)
               :name (.slice raw no ne)
               :mod-off mo
               :mod-end me
               :kind (:kind imp)
               :type (:type imp)}))
          (:imports m))))

(defn patch-offsets
  "[{:name :mod-off}] for every import whose name is in deny and whose module is preview1"
  [spans deny]
  (filterv (fn [s] (and (contains? deny (:name s))
                        (= preview1-module (:module s))))
           spans))

(defn apply-grant-patches
  "copy of module bytes b with denied preview1 import module names rewritten to denied-module
   (same length). The import set of the result is the grant world: granted/mixed names stay
   on wasi_snapshot_preview1, denied-only names import from lpy_denied_preview1___."
  [b deny]
  (let [raw (view-bytes b)
        n (.-length raw)
        out (b/leaf n)
        spans (import-spans raw)
        patches (patch-offsets spans deny)]
    (when-not (= (.-length denied-module) (.-length preview1-module))
      (throw (ex-info "denied-module must be the same length as wasi_snapshot_preview1"
                      {:denied-module denied-module})))
    (b/put-str out 0 raw)
    (doseq [p patches]
      (b/put-str out (:mod-off p) denied-module))
    out))

(defn granted-import-names
  "preview1 function names that remain imported from wasi_snapshot_preview1 after the grant patch"
  [spans deny]
  (mapv :name (filter (fn [s] (and (= preview1-module (:module s))
                                   (not (contains? deny (:name s)))))
                      spans)))

(defn- type-sig
  "type index t of a parsed module m -> [params-valtypes results-valtypes]"
  [m t]
  (let [s (:bytes m)
        start (aget (:types m) (* 2 t))
        p (+ start 1)
        np (wasm/uleb s p)
        qp (wasm/leb-end s p)
        params (loop [i 0 out []]
                 (if (< i np)
                   (recur (inc i) (conj out (.charCodeAt s (+ qp i))))
                   out))
        rstart (+ qp np)
        nr (wasm/uleb s rstart)
        qr (wasm/leb-end s rstart)
        results (loop [i 0 out []]
                  (if (< i nr)
                    (recur (inc i) (conj out (.charCodeAt s (+ qr i))))
                    out))]
    [params results]))

(defn stub-funcs-from-module
  "funcs for stub-wasm, taken from the module's denied-only function imports and their types"
  [b deny]
  (let [raw (view-bytes b)
        m (wasm/parse raw)
        spans (import-spans raw)]
    (mapv (fn [sp]
            (let [sig (type-sig m (:type sp))]
              [(:name sp) (nth sig 0) (nth sig 1)]))
          (filter (fn [sp] (and (contains? deny (:name sp))
                                (= preview1-module (:module sp))))
                  spans))))
