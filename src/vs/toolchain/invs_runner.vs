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
                bind-roots! at in-VS instance start (Capability Phase 1, claude/bazel-cap-p1)
     check    = vs.host.roots/check-world! over need (Phase 1, its explicit-grant arity), then the
                manifest gate: need ⊆ grant exactly. Either refusal NAMES the capability.

   Nothing executes before both checks pass. A refused instantiation binds no roots.

   THREE EXECUTION POINTS, ONE ADMISSION. `admit` is the grant check every point runs (John's shared-runtime
   ruling, 6279f59c: the leg's full reach is mapped as its ceiling; reach beyond the spawn grant refuses,
   naming every extra capability, each import reaching it, and the leg digest):
     in-VS     instantiate! / run-leg! / run-jar! — in-guest, Roots bound, the stand-in engine below
     wasmtime  wasmtime-plan — the wasmtime 45 CLI argv whose WASI flags grant exactly the caps.edn
               families (wasmtime-flags); a refused leg gets no argv. VS cannot spawn a process, so the
               argv is run by the host and its receipt is checked by test/vs/invs_wasmtime_test.vs.
     JVM       jvm-plan — the clojure -M:endive-jit argv (src/hosts/jvm, endive 1.2.0, folded from
               claude/bazel-w7-jvm-runner @ d5b6daf7b7) that runs the same jar's leg with --run-export
               so program stdout is the same value the other two points print; a refused leg gets no
               argv. VS cannot spawn a JVM, so the argv is run by the host and its receipt is checked
               by test/vs/invs_jvm_test.vs.

   ENGINE. §3.7 names endive-in-TeaVM (interpreter-grade) as the in-VS engine; it depends on the W0-C
   TeaVM tree and is not built here. This PREP carries a pure-VS stand-in interpreter (:engine
   :vs-interp-standin) behind the same contract. It runs the MVP i32 slice only — locals,
   i32.const/add/sub/mul/div_u/rem_u, i32.load/load8_u/store/store8 over one linear memory with
   active data segments, call, drop, return, end — and refuses any other opcode BY NAME. Imports are
   served from the bound Roots carriers: wasi_snapshot_preview1 fd_write (fd 1/2), and, under a scalar
   stand-in ABI, wasi:clocks/wall-clock|monotonic-clock now and wasi:cli/stdout|stderr write. A call
   reaching an import whose Roots field is nil is refused by name (defence in depth).

   Solution code (rule 16): no host interop; the reader, the jar reader, the proof tables and the Phase 1
   carriers are the only inputs."
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.invs-engine :as eng]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.wasm :as wasm]))

(b/init-bytes!)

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

;; ── admission: the one grant check every execution point runs ───────────────────────────────────────
;;
;; John's shared-runtime ruling (toby/coordinator-updates 6279f59c, 2026-11-29 6:24 PM ET): a runtime's
;; FULL reach is mapped and recorded as its ceiling — mapped, not narrowed — and what must fit is
;; reach ∩ spawn grant ⊆ the declared needs. Here the leg's reach is its proven import set (the
;; Layer-2 capability map; an unmapped import refuses: no map on file = fail), the spawn grant is
;; caps.edn ∩ local policy, and an instantiation whose reach exceeds that grant is refused, the error
;; naming every extra capability, each import reaching it, and the leg's digest. A refused leg is RED
;; until a spawn grant exists that admits it; nothing is narrowed silently.

(defn- extras-by-import
  "{capability [\"module/name\" …]} for the capabilities in `outside`, from prove-module's rows"
  [rows outside]
  (reduce (fn [acc r]
            (reduce (fn [a c]
                      (if (contains? outside c)
                        (assoc a c (conj (or (get a c) []) (str (:module r) "/" (:name r))))
                        a))
                    acc (:caps r)))
          {} rows))

(defn capability-map
  "the leg's capability map on file (the ruling's \"no map on file = fail\"): one row an import, in section
   order, [module name [capability …sorted]] — exactly the Layer-2 rows build-proof maps. The JVM point
   enforces from this map, so all three points decide from one table."
  [rows]
  (mapv (fn [r] [(:module r) (:name r) (vec (sort (:caps r)))]) rows))

(defn admit
  "The grant check shared by the in-VS, wasmtime, and JVM+endive execution points. -> {:label :leg :bytes
   :digest :reach (the leg's full mapped reach, its ceiling) :grant (spawn grant = caps.edn ∩ policy)
   :need (reach ∪ requested) :roots (Phase 1 Roots for the grant, masked; NOT bound)}. Refusals, each
   naming the capability (first in registry order) and carrying :extras {cap [imports]} and :digest:
     :invs-runner/refused :via :check-world! — Phase 1's check-world! (explicit-grant arity) refused
                                               the need against the grant's Roots; its ex-data kept
     :invs-runner/refused :via :manifest     — a need no Roots field separates is outside the grant
   plus prove-module!'s unknown-import refusal, :invs-runner/no-leg and :invs-runner/no-manifest-leg."
  ([jar-bytes leg] (admit jar-bytes leg {}))
  ([jar-bytes leg opts]
   (let [{:keys [manifest label legs]} (open-jar jar-bytes)
         bs (get legs leg)]
     (when (nil? bs)
       (fail :invs-runner/no-leg (str "instantiation refused: " label " jar carries no " leg " leg")
             {:label label :leg leg :legs (vec (sort (keys legs)))}))
     (let [digest (sha/hex bs)
           grant (manifest-grant manifest leg (:policy opts))
           pm (proof/prove-module! bs)
           reach (:proven pm)
           need (into reach (or (:request opts) #{}))
           outside (into (sorted-set) (remove grant need))
           extras (extras-by-import (:imports pm) outside)
           capmap (capability-map (:imports pm))
           r (mask-roots (roots/roots-from-grant (roots-grant grant opts) :wasi) grant)
           base {:label label :leg leg :digest digest :outside outside :extras extras
                 :grant grant :reach reach :capmap capmap}
           cw (try (roots/check-world! (into #{} (filter roots-representable need)) r #{}) nil
                   (catch :default e e))]
       (cond
         (some? cw)
         (let [d (ex-data cw)]
           (fail :invs-runner/refused
                 (str "instantiation refused: " label " leg " leg " (sha256 " digest ") — " (ex-message cw)
                      " (not in META-INF/vs/caps.edn grant; extras " (pr-str extras) ")")
                 (assoc base :via :check-world! :capability (:capability d) :code (:code d)
                        :check-world (dissoc d :grant))))

         (seq outside)
         (fail :invs-runner/refused
               (str "instantiation refused: " label " leg " leg " (sha256 " digest ") needs " (first outside)
                    " — not in META-INF/vs/caps.edn grant (extras " (pr-str extras) ")")
               (assoc base :via :manifest :capability (first outside) :code "missing-grant"))

         :else
         (assoc base :bytes bs :need need :roots r))))))

;; ── execution point 3: in-VS (in-guest) ─────────────────────────────────────────────────────────────

(defn instantiate!
  "Instantiate leg of the jar in-guest under its caps.edn grant (admit, then bind the Roots: the host
   layer at instance start). opts as admit, plus :clock/:random/:env/:args host values for carriers."
  ([jar-bytes leg] (instantiate! jar-bytes leg {}))
  ([jar-bytes leg opts]
   (let [a (admit jar-bytes leg opts)
         m (wasm/parse (:bytes a))]
     (roots/bind-roots! (:roots a))
     (assoc a :engine :vs-interp-standin :module m :mem (atom nil) :out (atom "")))))

;; ── execution point 2: wasmtime ─────────────────────────────────────────────────────────────────────

(defn wasmtime-flags
  "the wasmtime 45 CLI WASI flags that grant exactly the families of `grant` to a preview1 core module:
   everything the grant does not name is switched off (network, sockets, name lookup, http, keyvalue,
   inherited env and stdio); a preopen (host dir `preopen`, default the cwd, as guest /) is passed only when the filesystem is
   granted. Ordered, so the argv is a stable value."
  [grant preopen]
  (let [yn (fn [b] (if b "y" "n"))
        has (fn [cs] (boolean (any-of? grant cs)))]
    (vec (concat
          ["-S" "cli=y"
           "-S" (str "inherit-network=" (yn (has ["wasi:sockets/network" "wasi:sockets/instance-network"])))
           "-S" (str "tcp=" (yn (has ["wasi:sockets/tcp" "wasi:sockets/tcp-create-socket"])))
           "-S" (str "udp=" (yn (has ["wasi:sockets/udp" "wasi:sockets/udp-create-socket"])))
           "-S" (str "allow-ip-name-lookup=" (yn (has ["wasi:sockets/ip-name-lookup"])))
           "-S" (str "http=" (yn (has ["wasi:http/outgoing-handler" "wasi:http/types"])))
           "-S" (str "keyvalue=" (yn (has ["wasi:keyvalue/store"])))
           "-S" "inherit-env=n"
           "-S" (str "inherit-stdin=" (yn (has ["wasi:cli/stdin"])))
           "-S" (str "inherit-stdout=" (yn (has ["wasi:cli/stdout"])))
           "-S" (str "inherit-stderr=" (yn (has ["wasi:cli/stderr"])))]
          (if (has ["wasi:filesystem/preopens"]) ["--dir" (str (or preopen ".") "::/")] [])))))

(declare module-features wasmtime-feature-flags)

(defn wasmtime-plan
  "Execution point 2: the same admission, then the wasmtime invocation that runs the jar's leg with the
   caps.edn grant enforced as wasmtime's own WASI configuration. -> admit's map plus :argv
   [\"wasmtime\" \"run\" flags… leg-path] and :leg-path. The leg file holds exactly the jar's leg bytes
   (:digest); a refused leg gets no argv — wasmtime is never started for it."
  ([jar-bytes leg leg-path] (wasmtime-plan jar-bytes leg leg-path {}))
  ([jar-bytes leg leg-path opts]
   (let [a (admit jar-bytes leg opts)]
     (assoc (dissoc a :roots) :leg-path leg-path
            :argv (vec (concat ["wasmtime" "run"] (wasmtime-feature-flags (module-features (:bytes a)))
                          (wasmtime-flags (:grant a) (:preopen opts)) [leg-path]))))))

;; ── execution point 1: JVM + endive JIT ─────────────────────────────────────────────────────────────

(defn jvm-plan
  "Execution point 1 (JVM+endive JIT, IMPL-PLAN §3.7 / §5 W7-C): the same admission, then the argv
   that runs the jar's leg with clojure -M:endive-jit (src/hosts/jvm, endive 1.2.0) under the caps.edn
   grant. --run-export names the export whose program stdout is compared to the other two points
   (default \"_start\"). A refused leg gets no argv — the JVM is never started for it. opts :cache
   (default \"jit-cache\"), :run-export, :platform, :policy (already applied by admit; forwarded so
   the runner applies the same narrowing). The argv is run from src/hosts/jvm (the runner's deps.edn)."
  ([jar-bytes leg jar-path] (jvm-plan jar-bytes leg jar-path {}))
  ([jar-bytes leg jar-path opts]
   (let [a (admit jar-bytes leg opts)
         cache (or (:cache opts) "jit-cache")
         export (or (:run-export opts) "_start")]
     (assoc (dissoc a :roots) :jar-path jar-path
            :argv (vec (concat ["clojure" "-M:endive-jit" jar-path
                                "--cache" cache
                                "--leg" (name leg)
                                "--run-export" export]
                               (if (:platform opts) ["--platform" (:platform opts)] [])
                               (if (:policy opts)
                                 ["--policy" (str/join "," (vec (sort (:grant a))))]
                                 [])))))))

;; ── the stand-in engine (pure-VS MVP i32 slice) ──────────────────────────────────────────────────────

(defn- refuse-op [op at]
  (fail :invs-runner/unsupported-op
        (str "vs-interp-standin: opcode " op " is outside the stand-in slice (endive engine's)")
        {:opcode op :at at}))

;; an i32 value as the stand-in keeps it: SIGNED, the low 32 bits of v (the language model's (bit-and v 0xffffffff),
;; which answered a signed int32; a clock reading in ms truncates as ToInt32 did)
(defn- wrap32 [v] (unchecked-int (long v)))

(defn- u32 [v] (let [n (bit-and v 4294967295)] (if (neg? n) (+ n 4294967296) n)))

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
    [(strip-version (.slice s (first (:module imp)) (second (:module imp))))
     (.slice s (first (:name imp)) (second (:name imp)))]))

;; linear memory: one int array, a byte a slot, sized from the memory section's minimum; the active
;; data segments (flag 0, an i32.const offset) are copied in at first use

(defn- memory-pages [m]
  (let [sec (wasm/section m 5) s (:bytes m)]
    (if (and sec (> (wasm/uleb s (first sec)) 0))
      (let [p (wasm/leb-end s (first sec))] (wasm/uleb s (+ p 1)))
      0)))

(defn- init-memory! [inst]
  (let [m (:module inst) s (:bytes m)
        mem (int-array (* 65536 (memory-pages m)))
        sec (wasm/section m 11)]
    (when sec
      (loop [i 0 p (wasm/leb-end s (first sec))]
        (when (< i (wasm/uleb s (first sec)))
          (let [fl (wasm/uleb s p)
                p (wasm/leb-end s p)]
            (when-not (and (= fl 0) (= (.charCodeAt s p) 0x41))
              (fail :invs-runner/unsupported-op "vs-interp-standin: only active i32.const data segments"
                    {:at p}))
            (let [off (wasm/sleb s (+ p 1))
                  p (+ (wasm/leb-end s (+ p 1)) 1)
                  n (wasm/uleb s p)
                  p (wasm/leb-end s p)]
              (dotimes [k n] (vs.core/aset mem (+ off k) (.charCodeAt s (+ p k))))
              (recur (inc i) (+ p n)))))))
    (reset! (:mem inst) mem)
    mem))

(defn- mem-of [inst] (or @(:mem inst) (init-memory! inst)))

(defn- load32 [mem a]
  (wrap32 (+ (vs.core/aget mem a) (* 256 (vs.core/aget mem (+ a 1))) (* 65536 (vs.core/aget mem (+ a 2)))
             (* 16777216 (vs.core/aget mem (+ a 3))))))

(defn- store32! [mem a v]
  (let [v (u32 v)]
    (vs.core/aset mem a (rem v 256)) (vs.core/aset mem (+ a 1) (rem (quot v 256) 256))
    (vs.core/aset mem (+ a 2) (rem (quot v 65536) 256)) (vs.core/aset mem (+ a 3) (quot v 16777216))))

(defn- mem-text [mem a n]
  (apply str (map (fn [k] (b/byte-str (vs.core/aget mem (+ a k)))) (range n))))

(def ^:private import-field
  {"wasi:clocks/wall-clock" :wall-clock
   "wasi:clocks/monotonic-clock" :mono-clock
   "wasi:cli/stdout" :stdout
   "wasi:cli/stderr" :stderr})

(defn- write-out! [inst field t]
  (let [carrier (get (:roots inst) field)]
    (when (nil? carrier)
      (fail :invs-runner/refused
            (str "call refused: wasi:cli/" (name field) " is not granted to this instance")
            {:via :call :capability (str "wasi:cli/" (name field)) :code "missing-grant"}))
    (cap/blocking-write-and-flush carrier t)
    (when (= field :stdout) (swap! (:out inst) (fn [o] (str o t))))))

(defn- preview1-call
  "wasi_snapshot_preview1 imports the stand-in serves: fd_write to fd 1/2 (iovecs in linear memory,
   nwritten stored back, errno 0; any other fd errno 8 EBADF). Others refuse by name."
  [inst fname args]
  (if (= fname "fd_write")
    (let [[fd iovs n nw] args
          mem (mem-of inst)]
      (if (or (= fd 1) (= fd 2))
        (let [t (apply str (map (fn [i] (let [a (+ iovs (* 8 i))]
                                          (mem-text mem (load32 mem a) (load32 mem (+ a 4)))))
                                (range n)))]
          (write-out! inst (if (= fd 1) :stdout :stderr) t)
          (store32! mem nw (.-length t))
          [0])
        [8]))
    (fail :invs-runner/no-host-binding
          (str "vs-interp-standin: no stand-in binding for wasi_snapshot_preview1 " fname)
          {:capability "wasi_snapshot_preview1" :name fname})))

(defn- host-call
  "serve import f from the instance's Roots carriers"
  [inst f args]
  (let [[iface fname] (import-names (:module inst) f)]
    (if (= iface "wasi_snapshot_preview1")
      (preview1-call inst fname args)
      (let [field (get import-field iface)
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
          :else (do (write-out! inst field (str (first args))) []))))))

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

(defn- memarg-end [s q] (wasm/leb-end s (wasm/leb-end s q)))

(defn- memarg-offset [s q] (wasm/uleb s (wasm/leb-end s q)))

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
          (or (= op 0x6a) (= op 0x6b) (= op 0x6c) (= op 0x6e) (= op 0x70))
          (let [b (peek stack) st (pop stack) a (peek st) st (pop st)]
            (when (and (or (= op 0x6e) (= op 0x70)) (= b 0))
              (fail :invs-runner/trap "vs-interp-standin: integer divide by zero" {:at pc}))
            (recur q (conj st (wrap32 (cond (= op 0x6a) (+ a b) (= op 0x6b) (- a b) (= op 0x6c) (* a b)
                                            (= op 0x6e) (quot (u32 a) (u32 b))
                                            :else (rem (u32 a) (u32 b)))))
                   locals))
          (= op 0x28)                                     ;; i32.load
          (let [a (+ (u32 (peek stack)) (memarg-offset s q))]
            (recur (memarg-end s q) (conj (pop stack) (load32 (mem-of inst) a)) locals))
          (= op 0x2d)                                     ;; i32.load8_u
          (let [a (+ (u32 (peek stack)) (memarg-offset s q))]
            (recur (memarg-end s q) (conj (pop stack) (vs.core/aget (mem-of inst) a)) locals))
          (or (= op 0x36) (= op 0x3a))                    ;; i32.store / i32.store8
          (let [v (peek stack) st (pop stack) a (+ (u32 (peek st)) (memarg-offset s q))]
            (if (= op 0x36) (store32! (mem-of inst) a v) (vs.core/aset (mem-of inst) a (rem (u32 v) 256)))
            (recur (memarg-end s q) (pop st) locals))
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
          (if (and (= 0 (vs.core/aget ex (+ o 2))) (= nam (.slice s (vs.core/aget ex o) (vs.core/aget ex (+ o 1)))))
            (vs.core/aget ex (+ o 3))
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

;; ── execution point 1: JVM + endive JIT (teavm-driver's runner, claude/bazel-w7-jvm-runner) ──────────

(defn capmap-edn
  "the capability-map file the JVM point reads: the leg's sha256 and its rows (canonical, one line)"
  [a]
  (str (pr-str {:leg-sha256 (:digest a) :label (:label a) :leg (:leg a) :imports (:capmap a)}) "\n"))

(defn endive-point-plan
  "Execution point 1, strict form (folded with 1brc jvm-plan above, 6ac949290c): the same admission, then the JVM argv (src/hosts/jvm alias :endive-point, which runs the
   leg on endive's JIT through teavm-driver's tier-2 JIT cache and enforces the grant itself from the
   capability map). opts :jar-path :cache :capmap-path (strings) plus admit's. A refused leg gets no argv."
  [jar-bytes leg opts]
  (let [a (admit jar-bytes leg opts)]
    (assoc (dissoc a :roots :bytes)
           :argv (vec (concat ["clojure" "-M:endive-point" (:jar-path opts)
                               "--cache" (:cache opts) "--leg" (name leg) "--capmap" (:capmap-path opts)]
                              (if (:policy opts) ["--policy" (str/join "," (sort (:policy opts)))] []))))))

;; ── compiled legs: the in-VS engine (vs.toolchain.invs-engine) ──────────────────────────────────────────

(defn run-module
  "run module bytes' _start on the in-VS engine under host (vs.toolchain.invs-engine/instantiate's map) -> {:exit}"
  [bytes host]
  (eng/run-start (eng/instantiate bytes (.-length bytes) host)))

(defn module-features
  "the post-MVP features a core module's bytes declare, as wasmtime 45 must be told them: :threads (a shared
   memory, the VS compiled leg's slab) and :exceptions (a tag section). -> a set"
  [bs]
  (let [n (.-length bs)]
    (loop [p 8 f #{}]
      (if (>= p n)
        f
        (let [id (.charCodeAt bs p) sz (wasm/uleb bs (inc p)) c (wasm/leb-end bs (inc p))
              f (cond (= id 13) (conj f :exceptions)
                      (and (= id 5) (> (wasm/uleb bs c) 0)
                           (= 2 (bit-and 2 (.charCodeAt bs (wasm/leb-end bs c))))) (conj f :threads)
                      :else f)]
          (recur (+ c sz) f))))))

(defn wasmtime-feature-flags
  "the -W flags a leg with `features` needs under wasmtime 45 (none for an MVP leg, so its argv is unchanged).
   A VS compiled leg recurses deeply, so a featured leg also gets the stack bin/vs compile's legs run with."
  [features]
  (vec (concat (if (contains? features :threads) ["-W" "threads=y" "-W" "shared-memory=y"] [])
               (if (contains? features :exceptions) ["-W" "exceptions=y"] [])
               (if (seq features) ["-W" "max-wasm-stack=67108864"] []))))

(defn- carrier-or-refuse [r field cap-name nm]
  (let [c (get r field)]
    (when (nil? c)
      (fail :invs-runner/refused (str "call refused: wasi_snapshot_preview1/" nm " reaches " cap-name
                                      ", not granted to this instance")
            {:via :call :capability cap-name :code "missing-grant"}))
    c))

(defn- bytes-vec [x]
  (if (string? x) (mapv (fn [i] (.charCodeAt x i)) (range (.-length x))) (vec x)))

(defn compiled-host
  "the in-VS engine's host for admitted leg `a` (admit's map): every import call passes the gate first — the
   import's capability-map row must lie inside the spawn grant, else it is refused BY NAME — then is served
   from the bound Roots carriers (stdout/stderr writes, clocks, secure random, environment). stdin reads
   are empty (EOF). Output is also collected in `out` {:stdout :stderr}."
  [a out]
  (let [r (:roots a) grant (:grant a)
        rows (reduce (fn [m [mo nm cs]] (assoc m nm cs)) {} (:capmap a))
        inst {:roots r :out (atom "")}]
    {:gate (fn [nm]
             (doseq [c (get rows nm)]
               (when-not (contains? grant c)
                 (fail :invs-runner/refused
                       (str "call refused: wasi_snapshot_preview1/" nm " reaches " c " — not in the spawn grant")
                       {:via :call :capability c :code "missing-grant" :import nm}))))
     :write (fn [fd bs]
              (if (or (= fd 1) (= fd 2))
                (let [t (apply str (map (fn [x] (b/byte-str x)) bs)) k (if (= fd 1) :stdout :stderr)]
                  (write-out! inst k t)
                  (swap! out (fn [o] (assoc o k (str (get o k) t))))
                  0)
                8))
     :read (fn [fd n] (if (= fd 0) [] nil))
     :clock (fn [id]
              (if (= id 0)
                (cap/now (carrier-or-refuse r :wall-clock "wasi:clocks/wall-clock" "clock_time_get"))
                (cap/monotonic-now (carrier-or-refuse r :mono-clock "wasi:clocks/monotonic-clock" "clock_time_get"))))
     :random (fn [n] (bytes-vec (cap/get-random-bytes
                                 (carrier-or-refuse r :secure-random "wasi:random/random" "random_get") n)))
     :args (let [c (get r :env)] (if c (vec (cap/get-arguments c)) []))
     :env (let [c (get r :env)]
            (if c (mapv (fn [[k v]] (str k "=" v)) (cap/get-environment c)) []))}))

(defn run-compiled!
  "Execution point 3 for a COMPILED leg (bin/vs compile output: shared memory, exceptions, the full
   wasi_snapshot_preview1 import set): the same admission as every point, the Roots bound, then the leg's
   _start on the in-VS engine (vs.toolchain.invs-engine) under compiled-host.
   -> {:exit :stdout :stderr :label :leg :digest :engine :vs-invs-engine}. A refused leg runs nothing."
  ([jar-bytes leg] (run-compiled! jar-bytes leg {}))
  ([jar-bytes leg opts]
   (let [a (admit jar-bytes leg (assoc opts :args (or (:args opts) ["mini.core.vs.wasm"])))
         out (atom {:stdout "" :stderr ""})
         prev cap/*roots*]
     (roots/bind-roots! (:roots a))
     (let [res (run-module (:bytes a) (compiled-host a out))]
       (roots/bind-roots! prev)
       (merge @out {:exit (:exit res) :label (:label a) :leg (:leg a) :digest (:digest a)
                    :engine :vs-invs-engine})))))
