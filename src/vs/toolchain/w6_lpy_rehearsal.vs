(ns vs.toolchain.w6-lpy-rehearsal
  "W6-A gate rehearsal on the miniature :lpy leg (Coordinator 2026-11-29 10:00 PM ET;
   IMPL-PLAN §5 W6-A). Install + reload of test/fixtures/build/mini/py/mini_paths.py's unit
   into a session graph under the official 5-name spawn grant, with the :wait-crossing default
   (John's DP-3, vs.build-install/default-policy). An out-of-grant import is refused by name.
   Timings use the item-10 harness arithmetic (vs.toolchain.link-latency). The narrowed
   runtime pin is recorded here; the blob is not in git."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.build-engine :as eng]
            [vs.build-install :as bi]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.link-latency :as ll]
            [vs.toolchain.sha256 :as sha]))

(b/init-bytes!)

(def official-grant
  "the official 5-name spawn grant (W4-B; must not be widened)"
  #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
    "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"})

(def runtime-pin
  "sha256 of the box narrowed python.wasm (environ_*/args_* absent from the import section)"
  "aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf")

(def runtime-path
  "/workspace/jobs/bazel-vs-impl/lanes/basilisp-runtime/narrowed-aa68165b/cross-build/wasm32-wasip1/python.wasm")

(defn- fail [type msg data]
  (throw (ex-info msg (assoc data :type type))))

;; ── tiny core modules (import section only; enough for prove-module!) ────────────────────────────────

(defn- bs [ints] (b/bytes-of-ints ints))
(defn- nm [s] (b/join-bytes [(b/uleb (.-length s)) s]))
(defn- vec-of [items] (b/join-bytes (cons (b/uleb (count items)) items)))
(defn- sec [id content] (b/join-bytes [(bs [id]) (b/uleb (.-length content)) content]))

(defn preview1-module
  "a core module that imports wasi_snapshot_preview1 `name` (type [nparams 1], i32 only)"
  [name nparams]
  (let [ty (vec-of [(bs (concat [0x60 nparams] (repeat nparams 0x7f) [1 0x7f]))])
        im (vec-of [(b/join-bytes [(nm "wasi_snapshot_preview1") (nm name) (bs [0 0])])])]
    (b/join-bytes [(bs [0 0x61 0x73 0x6d 1 0 0 0]) (sec 1 ty) (sec 2 im)])))

(def admitted-leg
  "clock_res_get lowers to wall-clock + monotonic-clock, both in the 5-name grant"
  (preview1-module "clock_res_get" 2))

(def refused-leg
  "sock_send lowers to wasi:sockets/tcp + wasi:sockets/udp, both outside the 5-name grant"
  (preview1-module "sock_send" 4))

;; ── admission ───────────────────────────────────────────────────────────────────────────────────────

(defn admit
  "the :lpy unit's Layer-2 reach against official-grant (or `grant`). -> {:reach :grant :digest :bytes}.
   Refuses :w6-lpy/refused naming the first extra capability (sorted) and carrying :extras."
  ([module] (admit module official-grant))
  ([module grant]
   (let [pm (proof/prove-module! module)
         reach (:proven pm)
         outside (into (sorted-set) (remove grant reach))
         extras (reduce (fn [acc r]
                          (reduce (fn [a c]
                                    (if (contains? outside c)
                                      (assoc a c (conj (or (get a c) []) (str (:module r) "/" (:name r))))
                                      a))
                                  acc (:caps r)))
                        {} (:imports pm))]
     (if (seq outside)
       (fail :w6-lpy/refused
             (str "instantiation refused: :lpy unit needs " (first outside)
                  " — not in the 5-name spawn grant (extras " (pr-str extras) ")")
             {:capability (first outside) :reach reach :grant grant :outside outside :extras extras
              :digest (sha/hex module)})
       {:reach reach :grant grant :digest (sha/hex module) :bytes module}))))

;; ── session graph: mini :lpy unit + a VS dependent + an unrelated ns ────────────────────────────────

(defn mini-graph
  "the miniature shape for this rehearsal: mini.app (:vs) depends on mini.paths (the :lpy unit);
   mini.unused is unrelated. Digests are placeholders until install."
  []
  (-> (eng/empty-graph)
      (eng/add-unit 'mini.paths :ns)
      (eng/add-unit 'mini.app :ns)
      (eng/add-unit 'mini.unused :ns)
      (eng/add-dep 'mini.app 'mini.paths)
      (eng/set-digest 'mini.paths "p0")
      (eng/set-digest 'mini.app "a0")
      (eng/set-digest 'mini.unused "u0")
      (eng/set-action 'mini.paths {:grant official-grant :tool {:id "lpy" :digest runtime-pin}})
      (assoc-in [:units 'mini.paths :sister] :lpy)))

(defn install-lpy
  "admit `module` under official-grant, then install the :lpy unit with that digest into the graph.
   A refused module never reaches install (no log row)."
  ([g module] (install-lpy (bi/empty-state) g module))
  ([state g module]
   (let [a (admit module official-grant)
         {st :state g2 :graph ins :install rl :reload} (bi/install state g ['mini.paths] {'mini.paths (:digest a)})]
     {:state st :graph g2 :install ins :reload rl :admit a})))

(defn wait-crossing-eval
  "a crossing eval of mini.app under the default :wait-crossing policy (no operator switch)"
  [state graph]
  (let [cfg (bi/config nil nil)
        d (bi/on-eval state cfg graph #{'mini.app})
        st2 (bi/reloaded state cfg (:reload-first d))]
    {:decision d :state st2 :policy bi/default-policy :touched (bi/touched st2)}))

;; ── item-10 measurement of admit + install + wait-crossing reload ───────────────────────────────────

(defn- now-us [] (quot (System/nanoTime) 1000))

(defn measure
  "n admit+install+:wait-crossing-reload edits of the admitted :lpy leg, timed with System/nanoTime,
   folded through vs.toolchain.link-latency/summary and verdict (item-10 bar). Each edit admits the
   same grant-fitting module (the reach does not change) but installs a fresh digest, as an edited
   source would: an unchanged digest would be change-pruned and would not reload dependents."
  [n]
  (let [es (loop [k 1 g (mini-graph) st (bi/empty-state) out []]
             (if (> k n)
               out
               (let [t0 (now-us)
                     a (admit admitted-leg official-grant)
                     {st2 :state g2 :graph ins :install rl :reload}
                     (bi/install st g ['mini.paths] {'mini.paths (str (:digest a) ":" k)})
                     ev (wait-crossing-eval st2 g2)
                     us (- (now-us) t0)
                     clean (not (contains? (:touched ev) 'mini.unused))
                     ok (and (= ['mini.paths] ins)
                             (= ['mini.app] rl)
                             (= ['mini.app] (:reload-first (:decision ev)))
                             (= :wait-crossing (:policy ev))
                             (empty? (:notes (:decision ev)))
                             clean)
                     e {:k k :us us :ur us :dus 0 :qus 0 :ok ok :bad []
                        :want (:digest a) :ans (:digest a)}]
                 (recur (inc k) g2 (:state ev) (conj out e)))))
        v (ll/verdict es n (:p95-ms ll/bar) (:max-ms ll/bar))]
    {:edits es :verdict v :stat (ll/stat-line "lpy-wait-crossing" es)}))
