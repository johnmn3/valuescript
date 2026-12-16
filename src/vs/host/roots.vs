(ns vs.host.roots
  "Roots record, *roots* binding, and the startup check (IMPL-PLAN §2,
   §6.3, §8.2). Built by the host layer at instance start from the grant.
   Every field is nullable; nil means not granted. vs.cap/*roots* is the
   one object the clojure.* compat facade will read (D1)."
  (:require [vs.cap :as cap]))

(defrecord Roots [preopens network env wall-clock mono-clock
                  secure-random insecure-random insecure-seed
                  stdin stdout stderr exit terminal http-client])

(defn- mint [ns-sym fn-sym]
  ((deref (ns-resolve ns-sym fn-sym))))

(defn- mint1 [ns-sym fn-sym handle]
  ((deref (ns-resolve ns-sym fn-sym)) handle))

(defn- carrier-ns [family]
  (if (= family :frame) 'vs.host.frame 'vs.host.wasi))

(defn- load-carriers! [family]
  (if (= family :frame)
    (require 'vs.host.frame)
    (require 'vs.host.wasi)))

(defn- clock-handles [grant]
  (let [clock (:clock grant :system)]
    (if (map? clock)
      {:wall (or (:frozen clock) 0)
       :mono (or (:frozen clock) 0)
       :resolution 1}
      {:wall 0 :mono 0 :resolution 1})))

(defn- random-handle [grant]
  (let [rng (:random grant :system)]
    (if (map? rng)
      {:counter (atom (or (:seed rng) 0))}
      {:counter (atom 0)})))

(defn- dirs-from-grant [grant family]
  (let [ns-sym (carrier-ns family)
        dirs (:dirs grant)
        mint-root (if (= family :frame) 'mint-root-dir 'mint-root-dir)]
    (when dirs
      (let [pairs (mapv (fn [e]
                          (let [guest (or (:guest (val e)) (key e))
                                d (mint ns-sym mint-root)]
                            [guest d]))
                        dirs)]
        (if (= family :frame)
          {:pairs pairs}
          (mint1 'vs.host.wasi 'mint-preopens {:dirs pairs}))))))

(defn roots-from-grant
  "Build a Roots record from a grant map (IMPL-PLAN §6.1). family is
   :wasi or :frame. Fields whose grant is absent stay nil (not granted)."
  ([grant] (roots-from-grant grant :wasi))
  ([grant family]
   (load-carriers! family)
   (let [ns-sym (carrier-ns family)
         ch (clock-handles grant)
         rh (random-handle grant)
         pre (dirs-from-grant grant family)
         env (when (contains? grant :env)
               (if (= family :frame)
                 nil
                 (mint1 'vs.host.wasi 'mint-environment
                        {:env (if (= :inherit (:env grant)) {} (:env grant))
                         :args (or (:args grant) [])
                         :cwd "/"})))
         wall (when (contains? grant :clock)
                (if (= family :frame)
                  nil
                  (mint1 'vs.host.wasi 'mint-wall-clock
                         {:now (:wall ch) :resolution (:resolution ch)})))
         mono (when (contains? grant :clock)
                (if (= family :frame)
                  nil
                  (mint1 'vs.host.wasi 'mint-mono-clock
                         {:now (:mono ch) :resolution (:resolution ch)})))
         timer (when (and (= family :frame) (contains? grant :clock))
                 (mint1 'vs.host.frame 'mint-timer-clock ch))
         srand (when (contains? grant :random)
                 (if (= family :frame)
                   (mint1 'vs.host.frame 'mint-frame-random rh)
                   (mint1 'vs.host.wasi 'mint-secure-random rh)))
         irand (when (and (contains? grant :random) (not= family :frame))
                 (mint1 'vs.host.wasi 'mint-insecure-random {:bytes (atom 0)}))
         seed (when (and (contains? grant :random) (not= family :frame))
                (mint1 'vs.host.wasi 'mint-seed {:seed [0 0]}))
         stdio? (contains? grant :stdio)
         stdin (when stdio?
                 (if (= family :frame)
                   (mint1 'vs.host.frame 'mint-stream-in {:buf (atom "")})
                   (mint1 'vs.host.wasi 'mint-stream-in {:buf (atom "")})))
         stdout (when stdio?
                  (if (= family :frame)
                    (mint1 'vs.host.frame 'mint-stream-out {:buf (atom "")})
                    (mint1 'vs.host.wasi 'mint-stream-out {:buf (atom "")})))
         stderr (when stdio?
                  (if (= family :frame)
                    (mint1 'vs.host.frame 'mint-stream-out {:buf (atom "")})
                    (mint1 'vs.host.wasi 'mint-stream-out {:buf (atom "")})))
         ex (when (and (contains? grant :stdio) (not= family :frame))
              (mint1 'vs.host.wasi 'mint-exit {:code (atom nil)}))
         term (when (and (contains? grant :stdio) (not= family :frame))
                (mint1 'vs.host.wasi 'mint-terminal {:kind :stdin :stream stdin}))
         net (when (:net grant)
               (if (= family :frame)
                 (mint1 'vs.host.frame 'mint-net {:dns {}})
                 (mint1 'vs.host.wasi 'mint-network {:dns {} :created (atom [])})))
         http (when (get-in grant [:http :outgoing])
                (if (= family :frame)
                  (mint1 'vs.host.frame 'mint-http-client {})
                  (mint1 'vs.host.wasi 'mint-http-client {})))]
     (->Roots pre
              net
              env
              (or timer wall)
              (or (when timer timer) mono)
              srand irand seed
              stdin stdout stderr ex term http))))

(defn bind-roots!
  "Install roots as the root binding of vs.cap/*roots* (IMPL-PLAN §6.3).
   Host layer only."
  [roots]
  (alter-var-root (var cap/*roots*) (fn [_] roots))
  roots)

(def field-caps
  "Roots field -> the capability names that field grants."
  {:preopens #{"wasi:filesystem/types" "wasi:filesystem/preopens"}
   :network #{"wasi:sockets/network" "wasi:sockets/instance-network"
              "wasi:sockets/tcp" "wasi:sockets/tcp-create-socket"
              "wasi:sockets/udp" "wasi:sockets/udp-create-socket"
              "wasi:sockets/ip-name-lookup"}
   :env #{"wasi:cli/environment"}
   :wall-clock #{"wasi:clocks/wall-clock"}
   :mono-clock #{"wasi:clocks/monotonic-clock"}
   :secure-random #{"wasi:random/random"}
   :insecure-random #{"wasi:random/insecure"}
   :insecure-seed #{"wasi:random/insecure-seed"}
   :stdin #{"wasi:cli/stdin" "wasi:io/streams"}
   :stdout #{"wasi:cli/stdout" "wasi:io/streams"}
   :stderr #{"wasi:cli/stderr" "wasi:io/streams"}
   :exit #{"wasi:cli/exit"}
   :terminal #{"wasi:cli/terminal-input" "wasi:cli/terminal-output"
               "wasi:cli/terminal-stdin" "wasi:cli/terminal-stdout"
               "wasi:cli/terminal-stderr"}
   :http-client #{"wasi:http/types" "wasi:http/outgoing-handler"}})

(def family-aliases
  "vs.host family keywords (today's VS_HOST_OPS names) -> registry caps,
   in announcement order (the first name is the one the startup error uses)."
  {:fs ["wasi:filesystem/types" "wasi:filesystem/preopens"]
   :net ["wasi:sockets/network" "wasi:sockets/tcp" "wasi:sockets/udp"]
   :fetch ["wasi:http/types" "wasi:http/outgoing-handler"]
   :http ["wasi:http/incoming-handler"]
   :timer ["wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"]
   :random ["wasi:random/random"]
   :kv ["wasi:keyvalue/store"]})

(defn roots-record?
  "true when g is a Roots record (has the Roots fields), not a grant map."
  [g]
  (and (map? g)
       (contains? g :preopens)
       (contains? g :wall-clock)
       (contains? g :http-client)
       (contains? g :insecure-seed)))

(defn as-roots
  "Coerce an instantiation grant to a Roots record. A Roots is returned
   as-is; a grant map is passed through roots-from-grant; nil stays nil.
   A grant map may carry :family (:wasi default, or :frame)."
  ([grant] (as-roots grant (or (and (map? grant) (:family grant)) :wasi)))
  ([grant family]
   (cond (nil? grant) nil
         (roots-record? grant) grant
         :else (roots-from-grant (if (map? grant) (dissoc grant :family) grant)
                                 family))))

(defn granted-caps
  "Capability names granted by a Roots record (non-nil fields)."
  [roots]
  (if (nil? roots)
    #{}
    (reduce (fn [s [field caps]]
              (if (nil? (get roots field))
                s
                (into s caps)))
            #{}
            field-caps)))

(defn- expand-required [required]
  (reduce (fn [s x]
            (if (contains? family-aliases x)
              (into s (get family-aliases x))
              (conj s x)))
          #{}
          required))

(defn check-world!
  "Compare the program's required families or capability names against
   an instantiation grant (a Roots record or nil) and, optionally, the
   host's announced VS_HOST_OPS set. Mismatch throws one precise error
   at startup (IMPL-PLAN section 8.2). Only start! calls System/getenv
   (VS_HOST_OPS, once). Returns the granted set when the check passes.

   Arities:
     (check-world! required) — grant is the bound vs.cap/*roots*, served-ops #{}
     (check-world! required served-ops) — grant is the bound *roots*
     (check-world! required roots served-ops) — explicit Roots (or nil).
       vs.host/check-world! is the W4-D entry: it coerces a grant map
       and defaults served-ops to (vs.host/served)."
  ([required] (check-world! required cap/*roots* #{}))
  ([required served-ops] (check-world! required cap/*roots* served-ops))
  ([required roots served-ops]
   (let [need (expand-required required)
         have (granted-caps roots)
         missing (into (sorted-set) (remove have need))]
     (if (empty? missing)
       have
       (let [served (if (seq served-ops) (pr-str served-ops) (pr-str have))
             fam (first (filter (fn [k]
                                  (some missing (get family-aliases k)))
                                (keys family-aliases)))
             cap0 (if fam
                    (first (filter missing (get family-aliases fam)))
                    (first missing))
             fam (or fam cap0)]
         (throw (ex-info
                 (str "program requires " fam " (" cap0 ") — host serves " served)
                 {:capability cap0
                  :interface cap0
                  :code "missing-grant"
                  :required need
                  :granted have
                  :grant roots
                  :served-ops served-ops})))))))


;; ── the mandatory startup check (type-system unit 4 step 7, docs/type-system/U4-capabilities.md §2.9; G9) ─────────

(defn- row-map [row] (if (set? row) {:caps row :cons #{}} row))

(defn- row-family
  "the vs.host family (family-aliases) whose capabilities hold cap, or nil for a cap no family serves"
  [cap]
  (first (filter (fn [f] (some (fn [c] (= c cap)) (get family-aliases f))) (sort (keys family-aliases)))))

(defn check-start
  "the ceiling a program starts under, pure: (vs.cap/grant->ceiling grant), or vs.cap/top when the program declares no
   grant. Throws, before any form of the program runs:
   - with a grant, when the row (a set of capability names, or {:caps :cons}) is not within its ceiling: check-world!'s
     shape, :code \"missing-grant\" (the compile refused this already; this repeats it for an artifact built by another
     compiler);
   - when the host announced served-ops (VS_HOST_OPS, non-empty), a family the row needs that it does not serve:
     check-announced!'s rule, :code \"missing-family\"."
  [row grant served-ops]
  (let [r (row-map row)
        c (if (nil? grant) cap/top (cap/grant->ceiling grant))]
    (when (and (some? grant) (not (cap/within? r c)))
      (let [cap0 (first (sort (remove (fn [k] (contains? c k)) (:caps r))))
            fam (or (row-family cap0) cap0)]
        (throw (ex-info (str "program requires " fam " (" cap0 ") — grant holds " (pr-str (into (sorted-set) (keys c))))
                        {:code "missing-grant" :capability cap0 :interface cap0 :required (:caps r) :grant grant}))))
    (when (seq served-ops)
      (let [missing (sort (map name (distinct (remove (fn [f] (or (nil? f) (contains? served-ops f))) (map row-family (:caps r))))))]
        (when (seq missing)
          (let [f (keyword (first missing)) cap0 (first (get family-aliases f))]
            (throw (ex-info (str "program requires " f " (" cap0 ") — host serves " (pr-str served-ops))
                            {:code "missing-family" :family f :capability cap0 :required (:caps r) :served-ops served-ops}))))))
    c))

(defn start!
  "the startup check a program's entry runs as its first form: the announcement (VS_HOST_OPS, read here, once), then
   check-start, then vs.cap/*ceiling*'s root set to the ceiling, once, before any thread exists. A refusal throws
   before the root is set, so the ceiling in force is unchanged. Mints no root and no carrier. Returns the ceiling"
  [row grant]
  (let [v (System/getenv "VS_HOST_OPS")
        served (if (or (nil? v) (= v "")) #{} (set (map keyword (re-seq #"[^,\s]+" v))))
        c (check-start row grant served)]
    (alter-var-root (var cap/*ceiling*) (fn [_] c))
    c))
