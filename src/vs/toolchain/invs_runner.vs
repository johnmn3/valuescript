(ns vs.toolchain.invs-runner
  "vs.toolchain.invs-runner — Wave 7 PREP (close-out item 12; IMPL-PLAN §3.7 Runners, §5 W7-C): the IN-VS
   RUNNER, the third execution point of 'one jar, three execution points'. It opens a vs_wasm_jar (the
   claude/bazel-w7-jar-caps shape: META-INF/vs/caps.edn + <sister>/<ns>.<sister>.leg entries, read with
   vs.toolchain.build-jar/jar-entries and jar-caps — not re-implemented here), and instantiates one leg
   IN-GUEST with grant-at-instantiation:

     grant    = caps.edn :caps for the leg  ∩  local policy           (§3.7: manifest world ∩ local policy)
     need     = the leg's proven imports (vs.toolchain.build-proof/prove-module!, Layer 2) ∪ any extra
                capability the caller's instantiation attempt requests
     roots    = vs.host.roots/roots-from-grant over the grant, masked to the granted fields, bound with
                bind-roots! (Capability Phase 1, claude/bazel-cap-p1)
     check    = vs.host.roots/check-world! over need (Phase 1's startup check, reused as is), then the
                manifest gate: need ⊆ grant exactly. Either refusal NAMES the capability.

   Nothing executes before both checks pass. A refused instantiation binds no roots.

   ENGINE. §3.7 names endive-in-TeaVM (interpreter-grade) as this point's engine; it depends on the W0-C
   TeaVM tree and is not built here. This PREP carries a pure-VS stand-in interpreter (:engine
   :vs-interp-standin) behind the same instantiate/run contract, so the grant path is the one the endive
   engine will sit behind. The stand-in runs the MVP i32 slice only — locals, i32.const/add/sub/mul,
   call (defined and imported), drop, return, end — and refuses any other opcode BY NAME, never guessing.
   Imports are served from the bound Roots carriers (vs.cap protocols) under a stand-in ABI (scalar i32
   in/out; a component import's canonical-ABI lowering is the endive engine's job):
     wasi:clocks/wall-clock      now                          () -> i32   cap/now
     wasi:clocks/monotonic-clock now                          () -> i32   cap/monotonic-now
     wasi:cli/stdout|stderr      [method]output-stream.blocking-write-and-flush  (i32) -> ()  decimal text
   A call reaching an import whose Roots field is nil is refused by name (defence in depth).

   Solution code (rule 16): no host interop; the reader, the jar reader, the proof tables and the Phase 1
   carriers are the only inputs."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.wasm :as wasm]))

(defn- fail [type msg data]
  (throw (ex-info msg (assoc data :type type))))

(defn- strip-version [module]
  (let [i (str/index-of module "@")] (if (nil? i) module (subs module 0 i))))

;; ── the jar (consumed, W7-A shape) ───────────────────────────────────────────────────────────────────

(defn- leg-of-entry
  "an entry name <sister>/<ns>.<sister>.leg -> the sister keyword, else nil"
  [nam]
  (let [i (str/index-of nam "/")]
    (when (and (not (nil? i)) (> i 0) (str/ends-with? nam ".leg")
               (not (str/starts-with? nam "META-INF/")))
      (keyword (subs nam 0 i)))))

(defn open-jar
  "jar bytes -> {:manifest caps.edn map · :label · :legs {sister leg-bytes}}. Refuses (build-jar's ex-info)
   a jar that is not a STORE zip or carries no META-INF/vs/caps.edn."
  [jar-bytes]
  (let [ents (jar/jar-entries jar-bytes)
        manifest (jar/jar-caps jar-bytes)
        legs (reduce (fn [acc [nam bs]]
                       (let [leg (leg-of-entry nam)]
                         (if (nil? leg) acc (assoc acc leg bs))))
                     {}
                     ents)]
    {:manifest manifest :label (:label manifest) :legs legs}))

;; ── grant = manifest ∩ local policy ──────────────────────────────────────────────────────────────────

(defn manifest-grant
  "the capability set the jar's caps.edn grants leg (its proven set, W4-D shape {sister #{…}}), narrowed
   by `policy` (a set of capability names; nil = no local narrowing). A leg the manifest does not name is
   refused: :invs-runner/no-manifest-leg."
  [manifest leg policy]
  (let [s (get (:caps manifest) leg)]
    (when-not (set? s)
      (fail :invs-runner/no-manifest-leg
            (str "instantiation refused: " (:label manifest) " has no proven caps for leg " leg
                 " in META-INF/vs/caps.edn")
            {:label (:label manifest) :leg leg}))
    (if (nil? policy) s (into #{} (filter (fn [c] (contains? policy c)) s)))))

(defn- any-of? [grant cs] (some (fn [c] (contains? grant c)) cs))

(defn roots-grant
  "the vs.host.roots grant map (IMPL-PLAN §6.1 shape) that mints carriers for a capability set. `opts`
   carries the local host's values (:clock, :random, :env, :args); defaults are frozen/zero."
  [grant opts]
  (cond-> {}
    (any-of? grant ["wasi:filesystem/types" "wasi:filesystem/preopens"]) (assoc :dirs {"/sandbox" {:guest "/"}})
    (contains? grant "wasi:cli/environment") (assoc :env (or (:env opts) {}) :args (or (:args opts) []))
    (any-of? grant ["wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"]) (assoc :clock (or (:clock opts) {:frozen 0}))
    (any-of? grant ["wasi:random/random" "wasi:random/insecure" "wasi:random/insecure-seed"]) (assoc :random (or (:random opts) {:seed 0}))
    (any-of? grant ["wasi:cli/stdin" "wasi:cli/stdout" "wasi:cli/stderr" "wasi:cli/exit"
                    "wasi:cli/terminal-input" "wasi:cli/terminal-output"]) (assoc :stdio :inherit)
    (any-of? grant ["wasi:sockets/network" "wasi:sockets/instance-network" "wasi:sockets/tcp"
                    "wasi:sockets/tcp-create-socket" "wasi:sockets/udp" "wasi:sockets/udp-create-socket"
                    "wasi:sockets/ip-name-lookup"]) (assoc :net {:tcp true :udp true :dns true})
    (any-of? grant ["wasi:http/types" "wasi:http/outgoing-handler"]) (assoc :http {:outgoing true})))

(def ^:private shared-transport
  "interfaces every stream/descriptor field lists; on their own they grant no Roots field"
  #{"wasi:io/streams"})

(defn mask-roots
  "Roots r with every field nil whose capabilities the grant does not name (shared transport interfaces
   aside): roots-from-grant mints by family (:stdio mints stdin, stdout, stderr, exit and terminal
   together); the instance gets only the fields its grant names."
  [r grant]
  (reduce (fn [acc [field cs]]
            (if (any-of? grant (remove shared-transport cs)) acc (assoc acc field nil)))
          r
          roots/field-caps))

(def ^:private roots-representable
  "every capability some Roots field carries (check-world! can only judge these)"
  (reduce (fn [a [_ cs]] (into a cs)) #{} roots/field-caps))

;; ── instantiation ────────────────────────────────────────────────────────────────────────────────────

(defn instantiate!
  "Instantiate leg of the jar in-guest under its caps.edn grant. opts: :policy (local narrowing set),
   :request (extra capability names the instantiation attempt asks for), :clock/:random/:env/:args (host
   values for the carriers). Refusals, each naming the capability:
     :invs-runner/refused — check-world! (Phase 1) refused the need against the bound grant roots
                            (:via :check-world!, its message and ex-data kept), or the manifest gate found
                            a need outside the grant that no Roots field separates (:via :manifest).
     plus prove-module!'s unknown-import refusal and :invs-runner/no-manifest-leg.
   Returns the instance map; *roots* is left bound to the instance's roots (host layer at instance start)."
  ([jar-bytes leg] (instantiate! jar-bytes leg {}))
  ([jar-bytes leg opts]
   (let [{:keys [manifest label legs]} (open-jar jar-bytes)
         bs (get legs leg)]
     (when (nil? bs)
       (fail :invs-runner/no-leg (str "instantiation refused: " label " jar carries no " leg " leg")
             {:label label :leg leg :legs (vec (sort (keys legs)))}))
     (let [grant (manifest-grant manifest leg (:policy opts))
           proven (:proven (proof/prove-module! bs))
           need (into proven (or (:request opts) #{}))
           outside (into (sorted-set) (remove grant need))
           r (mask-roots (roots/roots-from-grant (roots-grant grant opts) :wasi) grant)
           prev cap/*roots*]
       (roots/bind-roots! r)
       (let [cw (try (roots/check-world! (into #{} (filter roots-representable need))) nil
                     (catch :default e e))]
         (cond
           (some? cw)
           (let [d (ex-data cw)]
             (roots/bind-roots! prev)
             (fail :invs-runner/refused
                   (str "instantiation refused: " label " leg " leg " — " (ex-message cw)
                        " (not in META-INF/vs/caps.edn grant)")
                   {:via :check-world! :capability (:capability d) :code (:code d)
                    :check-world d :label label :leg leg :outside outside :grant grant}))

           (seq outside)
           (do
             (roots/bind-roots! prev)
             (fail :invs-runner/refused
                   (str "instantiation refused: " label " leg " leg " needs " (first outside)
                        " — not in META-INF/vs/caps.edn grant")
                   {:via :manifest :capability (first outside) :code "missing-grant"
                    :label label :leg leg :outside outside :grant grant}))

           :else
           {:label label :leg leg :engine :vs-interp-standin
            :grant grant :need need :roots r
            :module (wasm/parse bs) :out (atom "")}))))))

;; ── the stand-in engine (pure-VS MVP i32 slice) ──────────────────────────────────────────────────────

(defn- refuse-op [op at]
  (fail :invs-runner/unsupported-op
        (str "vs-interp-standin: opcode " op " is outside the stand-in slice (endive engine's)")
        {:opcode op :at at}))

(defn- wrap32 [v] (bit-and v 4294967295))

(defn- type-shape
  "function f's [nparams nresults]"
  [m f]
  (let [s (:bytes m)
        [a _] (wasm/type-range m (wasm/func-type m f))
        np (wasm/uleb s (+ a 1))
        p (+ (wasm/leb-end s (+ a 1)) np)]
    [np (wasm/uleb s p)]))

(defn- func-imports [m]
  (vec (filter (fn [x] (= 0 (:kind x))) (:imports m))))

(defn- import-names [m f]
  (let [s (:bytes m) imp (nth (func-imports m) f)]
    [(strip-version (subs s (first (:module imp)) (second (:module imp))))
     (subs s (first (:name imp)) (second (:name imp)))]))

(def ^:private import-field
  {"wasi:clocks/wall-clock" :wall-clock
   "wasi:clocks/monotonic-clock" :mono-clock
   "wasi:cli/stdout" :stdout
   "wasi:cli/stderr" :stderr})

(defn- host-call
  "serve import f from the instance's Roots carriers"
  [inst f args]
  (let [[iface fname] (import-names (:module inst) f)
        field (get import-field iface)
        carrier (when field (get (:roots inst) field))]
    (when (nil? field)
      (fail :invs-runner/no-host-binding
            (str "vs-interp-standin: no stand-in binding for " iface " " fname)
            {:capability iface :name fname}))
    (when (nil? carrier)
      (fail :invs-runner/refused
            (str "call refused: " iface " is not granted to this instance")
            {:via :call :capability iface :code "missing-grant"}))
    (cond
      (= field :wall-clock) [(wrap32 (cap/now carrier))]
      (= field :mono-clock) [(wrap32 (cap/monotonic-now carrier))]
      :else (let [t (str (first args))]
              (cap/blocking-write-and-flush carrier t)
              (when (= field :stdout) (swap! (:out inst) (fn [o] (str o t))))
              []))))

(declare invoke)

(defn- read-locals
  "the body's local declarations at p -> [declared-local-count code-start]"
  [s p]
  (let [ng (wasm/uleb s p)]
    (loop [i 0 q (wasm/leb-end s p) n 0]
      (if (= i ng)
        [n q]
        (let [k (wasm/uleb s q) q (wasm/leb-end s q)]
          (recur (inc i) (+ q 1) (+ n k)))))))

(defn- pop-n [stack n]
  [(subvec stack 0 (- (count stack) n)) (subvec stack (- (count stack) n))])

(defn- exec
  "run defined function f with args; returns its result vector"
  [inst f args]
  (let [m (:module inst)
        s (:bytes m)
        [_ bstart bend] (wasm/body m f)
        [nl code] (read-locals s bstart)
        [_ nres] (type-shape m f)]
    (loop [pc code stack [] locals (into (vec args) (repeat nl 0))]
      (let [op (.charCodeAt s pc) q (+ pc 1)]
        (cond
          (or (= op 0x0b) (= op 0x0f)) (second (pop-n stack nres))
          (= op 0x01) (recur q stack locals)
          (= op 0x1a) (recur q (pop stack) locals)
          (= op 0x41) (recur (wasm/leb-end s q) (conj stack (wrap32 (wasm/sleb s q))) locals)
          (= op 0x20) (recur (wasm/leb-end s q) (conj stack (nth locals (wasm/uleb s q))) locals)
          (= op 0x21) (recur (wasm/leb-end s q) (pop stack) (assoc locals (wasm/uleb s q) (peek stack)))
          (= op 0x22) (recur (wasm/leb-end s q) stack (assoc locals (wasm/uleb s q) (peek stack)))
          (or (= op 0x6a) (= op 0x6b) (= op 0x6c))
          (let [b (peek stack) st (pop stack) a (peek st) st (pop st)]
            (recur q (conj st (wrap32 (cond (= op 0x6a) (+ a b) (= op 0x6b) (- a b) :else (* a b)))) locals))
          (= op 0x10)
          (let [g (wasm/uleb s q)
                [np _] (type-shape m g)
                [st as] (pop-n stack np)]
            (recur (wasm/leb-end s q) (into st (invoke inst g as)) locals))
          :else (refuse-op op pc))))))

(defn- invoke [inst f args]
  (if (< f (:nimp (:module inst))) (host-call inst f args) (exec inst f args)))

(defn- export-index
  "the function index of export `nam`, else nil"
  [m nam]
  (let [s (:bytes m) ex (:exports m)]
    (loop [i 0]
      (when (< i (:nexports m))
        (let [o (* 6 i)]
          (if (and (= 0 (aget ex (+ o 2))) (= nam (subs s (aget ex o) (aget ex (+ o 1)))))
            (aget ex (+ o 3))
            (recur (inc i))))))))

(defn run-leg!
  "call export `nam` of an instantiated leg with args (i32s) under its roots. -> {:results [...] :stdout
   text the leg wrote :label :leg :engine}"
  ([inst nam] (run-leg! inst nam []))
  ([inst nam args]
   (let [f (export-index (:module inst) nam)]
     (when (nil? f)
       (fail :invs-runner/no-export (str "leg " (:leg inst) " of " (:label inst) " exports no function " nam)
             {:export nam}))
     (let [prev cap/*roots*]
       (roots/bind-roots! (:roots inst))
       (let [res (invoke inst f (vec args))]
         (roots/bind-roots! prev)
         {:results res :stdout @(:out inst) :label (:label inst) :leg (:leg inst) :engine (:engine inst)})))))

(defn run-jar!
  "open, instantiate under the jar's grant, and run export `nam` of leg: the in-VS execution point"
  ([jar-bytes leg nam] (run-jar! jar-bytes leg nam {}))
  ([jar-bytes leg nam opts]
   (run-leg! (instantiate! jar-bytes leg opts) nam (or (:call-args opts) []))))
