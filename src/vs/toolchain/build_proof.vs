(ns vs.toolchain.build-proof
  "vs.toolchain.build-proof — the Layer-2 import proof checker (Bazel build-out IMPL-PLAN §3.6, lane W1-D):
   given a built wasm module's bytes, extract its import section on the pure-VS reader (vs.toolchain.wasm),
   map every import to the capability it proves through the tables below, and answer the proven capability
   set in the vs.cap registry's vocabulary. An import no table maps is an UNKNOWN: collected and reported,
   never silently dropped; `prove-module!` refuses (ex-info naming every unknown) — the drift rule's
   build-failure shape, since proven ⊄ inferred cannot even be stated for an unnamed capability.

   The tables, as data:
   · preview1-caps — wasi_snapshot_preview1 function names → the WASI 0.2 interfaces the call lowers to in
     the standard preview1 adapter (wasi-libc's component adapter): fd_read/fd_write reach stdio as well as
     files, so they name the cli stdio interfaces beside io/streams and filesystem/types; a bare resource
     drop (fd_close) and fd_renumber lower to no interface call in 0.2 and prove the empty set. Every value
     is a key of vs.cap/capabilities (the test pins that).
   · frame-caps — the vs.host frame families (an import of module \"vs.host\" named <family>.<op>) → their
     interfaces, per the capability plan's convergence table (wasi-capability-mapping IMPL-PLAN §8.1):
     families land on their protocols' interfaces; sql is extension-tagged until the wasi-sql proposal
     stabilizes, and worker/prove are the browser/frame profile — both read vsx:host; eval and threads
     name their extensions.
   · a component-model import names its interface directly: module \"wasi:io/streams\" (an @version suffix
     is stripped) proves that interface when the registry carries it.
   · teavm-caps — the TeaVM sister's host import groups (teavmDate, teavmConsole, teavmJso, …) → interfaces (W4-A).
   · link-modules — THE LINK's own module universe (the kernel modules of src/vs/kernel/wasm and the
     linktools corpus): an import of a sibling module, satisfied by another module at link time. It proves
     no host capability and is reported as :link, in the open — the set is enumerated here, never a
     wildcard, and any module outside every table is UNKNOWN.

   Solution code (rule 16): no host interop; the reader and the registry are the only inputs."
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.wasm :as wasm]))

;; ── the mapping tables ──────────────────────────────────────────────────────────────────────────────

(def preview1-caps
  "wasi_snapshot_preview1 function name -> the set of WASI 0.2 registry names the call lowers to"
  {"args_get"            #{"wasi:cli/environment"}
   "args_sizes_get"      #{"wasi:cli/environment"}
   "environ_get"         #{"wasi:cli/environment"}
   "environ_sizes_get"   #{"wasi:cli/environment"}
   "clock_res_get"       #{"wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
   "clock_time_get"      #{"wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
   "random_get"          #{"wasi:random/random"}
   "proc_exit"           #{"wasi:cli/exit"}
   "poll_oneoff"         #{"wasi:io/poll" "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
   "sched_yield"         #{"wasi:io/poll"}
   "fd_prestat_get"      #{"wasi:filesystem/preopens"}
   "fd_prestat_dir_name" #{"wasi:filesystem/preopens"}
   "fd_read"             #{"wasi:io/streams" "wasi:filesystem/types" "wasi:cli/stdin"}
   "fd_write"            #{"wasi:io/streams" "wasi:filesystem/types" "wasi:cli/stdout" "wasi:cli/stderr"}
   "fd_close"            #{}
   "fd_renumber"         #{}
   "fd_advise"           #{"wasi:filesystem/types"}
   "fd_allocate"         #{"wasi:filesystem/types"}
   "fd_datasync"         #{"wasi:filesystem/types"}
   "fd_fdstat_get"       #{"wasi:filesystem/types"}
   "fd_fdstat_set_flags" #{"wasi:filesystem/types"}
   "fd_filestat_get"     #{"wasi:filesystem/types"}
   "fd_filestat_set_size"  #{"wasi:filesystem/types"}
   "fd_filestat_set_times" #{"wasi:filesystem/types"}
   "fd_pread"            #{"wasi:filesystem/types"}
   "fd_pwrite"           #{"wasi:filesystem/types"}
   "fd_readdir"          #{"wasi:filesystem/types"}
   "fd_seek"             #{"wasi:filesystem/types"}
   "fd_sync"             #{"wasi:filesystem/types"}
   "fd_tell"             #{"wasi:filesystem/types"}
   "path_create_directory"   #{"wasi:filesystem/types"}
   "path_filestat_get"       #{"wasi:filesystem/types"}
   "path_filestat_set_times" #{"wasi:filesystem/types"}
   "path_link"           #{"wasi:filesystem/types"}
   "path_open"           #{"wasi:filesystem/types"}
   "path_readlink"       #{"wasi:filesystem/types"}
   "path_remove_directory" #{"wasi:filesystem/types"}
   "path_rename"         #{"wasi:filesystem/types"}
   "path_symlink"        #{"wasi:filesystem/types"}
   "path_unlink_file"    #{"wasi:filesystem/types"}
   "sock_accept"         #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_recv"           #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_recv_from"      #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_send"           #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_send_to"        #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_shutdown"       #{"wasi:sockets/tcp" "wasi:sockets/udp"}})

(def frame-caps
  "vs.host frame family -> the set of registry names its operations prove (capability plan §8.1)"
  {"net"     #{"wasi:sockets/network" "wasi:sockets/tcp" "wasi:sockets/tcp-create-socket"
               "wasi:sockets/udp" "wasi:sockets/udp-create-socket" "wasi:sockets/ip-name-lookup"}
   "http"    #{"wasi:http/incoming-handler" "wasi:http/types"}
   "fetch"   #{"wasi:http/outgoing-handler" "wasi:http/types"}
   "kv"      #{"wasi:keyvalue/store"}
   "sql"     #{"vsx:host"}
   "timer"   #{"wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
   "opfs"    #{"wasi:filesystem/types"}
   "idb"     #{"wasi:filesystem/types"}
   "fs"      #{"wasi:filesystem/types" "wasi:filesystem/preopens"}
   "random"  #{"wasi:random/random"}
   "worker"  #{"vsx:host"}
   "prove"   #{"vsx:host"}
   "eval"    #{"vsx:eval"}
   "threads" #{"vsx:threads"}})

(def teavm-caps
  "the TeaVM sister's host import groups (TeaVM 0.14 wasm-gc runtime; served by src/hosts/teavm-sister/sister.py) → the
   interfaces each call reaches, keyed [module name] with \"*\" for a whole group. MEASURED 2026-11-29 (W4-A): a
   wasm-gc module of the fork at atom.broker lane-m/teavm-c1-j6 @ 8023e82a imports from teavmDate, wasm:js-string,
   teavmJso, teavm, teavmConsole (and env.memory, a :link). java.nio.file does NOT cross: TeaVM's classlib serves it
   from an in-memory file system, so no filesystem import appears. teavmJso is the runtime's JavaScript interop door:
   it can reach any host function, so it proves the host extension, never nothing. Names not listed are UNKNOWN."
  {["teavmDate" "*"]                  #{"wasi:clocks/wall-clock"}
   ["teavmConsole" "putcharStdout"]   #{"wasi:cli/stdout"}
   ["teavmConsole" "putcharStderr"]   #{"wasi:cli/stderr"}
   ["teavmMath" "random"]             #{"wasi:random/insecure"}
   ["teavmMath" "*"]                  #{}
   ["wasm:js-string" "*"]             #{}
   ["teavm" "takeStackTrace"]         #{}
   ["teavm" "decorateException"]      #{}
   ["teavm" "createWeakRef"]          #{}
   ["teavm" "deref"]                  #{}
   ["teavmJso" "*"]                   #{"vsx:host"}
   ["teavmAsync" "*"]                 #{}
   ["teavmMemory" "*"]                #{}})

(def link-modules
  "THE LINK's own module universe: imports of these are satisfied by sibling modules at link time and
   prove no host capability. Enumerated from the shipped corpus (the kernel modules of
   src/vs/kernel/wasm — kernel, eve, atom, alloc, hamt — the value modules string/list/vec, the env and
   host modules of the linktools fixtures, and the fixtures' single-letter module names). A record module's
   own ABI modules are u r h k env and l (l.<name>: a Var the pair resolves at load; the capability a
   host-bound one reaches is the record's own leaf/deps rows, vs.toolchain.release/direct-caps, never the
   import name), so prove-module! classifies a record module instead of refusing its l imports as UNKNOWN."
  #{"kernel" "eve" "atom" "alloc" "hamt" "string" "list" "vec" "host" "env" "sha256" "xxhash" "rb" "u" "r" "h" "k" "m" "l"})

;; ── the checker ─────────────────────────────────────────────────────────────────────────────────────

(defn- strip-version
  "a component interface name without its @version suffix"
  [module]
  (let [i (str/index-of module "@")] (if (nil? i) module (subs module 0 i))))

(defn classify-import
  "one import (module name, field name, kind byte) -> {:caps #{registry names} :class :capability|:link|:unknown}.
   A capability row's :caps may be empty (fd_close proves nothing); :link proves nothing by construction."
  [module name kind]
  (cond
    (= module "wasi_snapshot_preview1")
    (if (contains? preview1-caps name)
      {:caps (get preview1-caps name) :class :capability}
      {:caps #{} :class :unknown})

    (= module "vs.host")
    (let [i (str/index-of name ".")
          family (if (nil? i) name (subs name 0 i))]
      (if (contains? frame-caps family)
        {:caps (get frame-caps family) :class :capability}
        {:caps #{} :class :unknown}))

    (or (contains? teavm-caps [module name]) (contains? teavm-caps [module "*"]))
    {:caps (get teavm-caps [module name] (get teavm-caps [module "*"])) :class :capability}

    (contains? cap/capabilities (strip-version module))
    {:caps #{(strip-version module)} :class :capability}

    (contains? link-modules module)
    {:caps #{} :class :link}

    :else
    {:caps #{} :class :unknown}))

(defn- import-row
  "one of the reader's import entries, named: {:module :name :kind :class :caps}"
  [s imp]
  (let [module (vs.core/byte-subs s (first (:module imp)) (second (:module imp)))
        name (vs.core/byte-subs s (first (:name imp)) (second (:name imp)))
        c (classify-import module name (:kind imp))]
    {:module module :name name :kind (:kind imp) :class (:class c) :caps (:caps c)}))

(defn prove-module
  "the bytes b (a binary or a byte string, as the reader takes) -> {:imports [import-row …] in section
   order · :proven #{registry names} · :unknown [the :unknown rows]}. Refuses (the reader's ex-info) what
   is not a module."
  [b]
  (let [m (wasm/parse-imports b)
        rows (mapv (fn [imp] (import-row (:bytes m) imp)) (:imports m))]
    {:imports rows
     :proven (into #{} (mapcat (fn [r] (:caps r)) rows))
     :unknown (filterv (fn [r] (= :unknown (:class r))) rows)}))

(defn prove-module!
  "prove-module, refusing an unknown import: throws ex-info {:unknown [\"module/name\" …]} naming every
   unknown import — the build-failure shape of §3.6 (unknown import = build failure)."
  [b]
  (let [p (prove-module b)]
    (when (seq (:unknown p))
      (throw (ex-info (str "unknown import(s): "
                           (str/join ", " (map (fn [r] (str (:module r) "/" (:name r))) (:unknown p))))
                      {:unknown (mapv (fn [r] (str (:module r) "/" (:name r))) (:unknown p))})))
    p))

;; ── the drift rule and the Layer-2 budget re-check (W4-D; IMPL-PLAN §3.6) ───────────────────────────
;;
;; Per target per leg: proven ⊆ inferred is required. `proven` is the set prove-module answers over the
;; built module; `inferred` is the Layer-1 tagger's set for that leg (for the jank leg, the target's
;; DECLARED set from bazel.vs.edn — the caller passes it in the inferred slot). proven ⊄ inferred is a
;; build failure naming the capability and the import that proved it; inferred ⊋ proven is headroom,
;; reported, never an error. The proven set is what ships (lockfile :caps, jar manifest).

(defn- import-name [r] (str (:module r) "/" (:name r)))

(defn drift
  "a proof p (prove-module's answer) against the inferred set -> {:violations [{:capability c :imports
   [\"module/name\" …]} …] sorted by capability, one row per proven capability outside inferred, each naming
   every import that proved it (section order) · :headroom (sorted vector) the inferred names nothing proved}"
  [p inferred]
  (let [inf (set inferred)
        extra (sort (filter (fn [c] (not (contains? inf c))) (:proven p)))]
    {:violations (mapv (fn [c]
                         {:capability c
                          :imports (mapv import-name
                                         (filter (fn [r] (contains? (:caps r) c)) (:imports p)))})
                       extra)
     :headroom (vec (sort (filter (fn [c] (not (contains? (:proven p) c))) inf)))}))

(defn check-drift!
  "the drift rule for one leg of one target: answers (drift p inferred) when proven ⊆ inferred, else throws
   ex-info — the build-failure shape — {:type :build-proof/drift :label :leg :capability (the first
   violation) :import (the first import proving it) :violations […]}; the message names the label, the leg,
   every capability outside inferred and the import(s) that proved it."
  [label leg p inferred]
  (let [d (drift p inferred)
        v (:violations d)]
    (when (seq v)
      (throw (ex-info (str "drift: " label " leg " leg " proves "
                           (str/join "; " (map (fn [x] (str (:capability x) " (import "
                                                            (str/join ", " (:imports x)) ")"))
                                               v))
                           " outside its inferred set — proven ⊄ inferred")
                      {:type :build-proof/drift :label label :leg leg
                       :capability (:capability (first v)) :import (first (:imports (first v)))
                       :violations v})))
    d))

(defn check-budget!
  "the Layer-2 re-check of a library's D2 budget: a nil budget declares none (nothing to check); otherwise
   proven ⊄ budget throws ex-info {:type :build-proof/over-budget :phase :proof :label :leg :capability
   :import :extra […]} naming the first capability past the budget and the import that proved it.
   Programs never reach this check — their gate is the lockfile (build-model/lock-caps-problems)."
  [label leg p budget]
  (when (some? budget)
    (let [b (set budget)
          extra (vec (sort (filter (fn [c] (not (contains? b c))) (:proven p))))]
      (when (seq extra)
        (let [c (first extra)
              imp (first (filter (fn [r] (contains? (:caps r) c)) (:imports p)))]
          (throw (ex-info (str "budget: " label " leg " leg " proves " (str/join ", " extra)
                               " past its declared :caps budget (first proved by import "
                               (import-name imp) ") — D2: a library over budget fails at packaging")
                          {:type :build-proof/over-budget :phase :proof :label label :leg leg
                           :capability c :import (import-name imp) :extra extra}))))))
  true)

(defn package-leg!
  "THE PACKAGING STEP for one leg of one target (where build_proof runs in the packaging path):
   prove the built module's bytes (refusing an unknown import), apply the drift rule against inferred,
   and — for a library (kind :library, the default) — re-check its declared budget at Layer 2.
   Answers {:proven #{…} :headroom […] :imports n}: the proven set is what ships."
  [{:keys [label leg bytes inferred budget kind]}]
  (let [p (prove-module! bytes)
        d (check-drift! label leg p inferred)]
    (when-not (= kind :program) (check-budget! label leg p budget))
    {:proven (:proven p) :headroom (:headroom d) :imports (count (:imports p))}))

(defn unit-proof
  "a shared-runtime leg's proof (John's ruling 2026-11-29 6:04 PM ET, option (ii): \"Require the runtime's full
   reach to fit the budget.\"): proven = the runtime's FULL import reach c (prove-module of the shared runtime),
   the upper bound of anything a unit on it can do. The unit's observed set (W4-B: a WASI trace of one driver run)
   is recorded as information only. -> {:proven (:proven c) :imports (:imports c) :unknown (:unknown c)
   :observed #{…} :unobserved [proven − observed, sorted] :outside [observed names the runtime cannot import]}"
  [c observed]
  (let [obs (set observed)]
    {:proven (:proven c)
     :imports (:imports c)
     :unknown (:unknown c)
     :observed obs
     :unobserved (vec (sort (filter (fn [x] (not (contains? obs x))) (:proven c))))
     :outside (vec (sort (filter (fn [x] (not (contains? (:proven c) x))) obs)))}))

(defn shared-runtime-drift-message
  "the red line for a shared-runtime leg whose runtime reaches past inferred (one string; check-caps-drift and
   package-unit-leg! both print it)"
  [label leg digest violations]
  (str "drift: " label " leg " leg " on shared runtime sha256 " digest " reaches " (count violations)
       " capabilities outside its inferred set: "
       (str/join "; " (map (fn [x] (str (:capability x) " (import " (str/join ", " (:imports x)) ")")) violations))
       " — proven (the runtime's full import reach) ⊄ inferred"))

(defn package-unit-leg!
  "THE PACKAGING STEP for a SHARED-RUNTIME leg (:lpy — a .pyc on python.wasm, no per-target module).
   Strict (default; John's 6:04 PM ET ruling (ii) as first implemented): proven = the runtime's full import reach
   (its CEILING); reach ⊄ inferred throws ex-info {:type :build-proof/drift :label :leg :capability (first)
   :import (first import proving it) :violations […] :extra […] :runtime-digest}; a library's budget re-check
   runs against it.
   :provisional true — the cross-runtime enforcement model (John 6:24 PM ET, siding with the Coordinator's 6:15
   PM ET shape; the cohost harness is the global enforcer): the ceiling is mapped fresh per runtime digest; the
   leg's budget is its declared needs (bound = inferred ∩ budget; a program: inferred, its budget gate is the
   lockfile); the SPAWN GRANT is what the harness supplies when it spawns the runtime as a thread for this leg,
   grant {:caps #{…} :enforced bool :enforcer \"…\"}, default {:caps bound :enforced false}. Shipped proven =
   ceiling ∩ grant caps. A ceiling past the budget is not by itself a failure. Status:
     :over-grant — the grant caps ⊄ bound (a grant wider than the budget): red, :grant-excess […];
     :unproven   — the grant is not enforced (no harness / W6 check-world!/Roots enforcement yet) while the
                   ceiling exceeds bound: red, never a soft pass;
     :proven     — enforced grant (or a ceiling already ⊆ bound) and ceiling ∩ grant ⊆ bound.
   :runtime-excess [{:capability c :imports [\"module/name\" …]} …] = ceiling − bound with the imports reaching it.
   Answers {:status :proven :ceiling :headroom :imports n :observed :unobserved :runtime-excess :grant
   :grant-excess :runtime-sha256}."
  [{:keys [label leg runtime-bytes runtime-digest observed inferred budget kind provisional grant]}]
  (let [c (prove-module! runtime-bytes)
        p (unit-proof c observed)
        d (drift p inferred)
        v (:violations d)]
    (when (and (seq v) (not provisional))
      (throw (ex-info (shared-runtime-drift-message label leg runtime-digest v)
                      {:type :build-proof/drift :label label :leg leg :shared-runtime true
                       :capability (:capability (first v)) :import (first (:imports (first v)))
                       :violations v :extra (mapv :capability v) :runtime-digest runtime-digest})))
    (when-not provisional
      (when-not (= kind :program) (check-budget! label leg p budget)))
    (let [ceiling (set (:proven p))
          inf (set inferred)
          bound (if (or (= kind :program) (nil? budget)) inf (set (filter (fn [x] (contains? inf x)) budget)))
          g0 {:caps (set (if (some? (:caps grant)) (:caps grant) bound))
              :enforced (true? (:enforced grant))}
          g (if (and (:enforced g0) (:enforcer grant)) (assoc g0 :enforcer (:enforcer grant)) g0)
          shipped (set (filter (fn [x] (contains? (:caps g) x)) ceiling))
          with-imports (fn [names]
                         (mapv (fn [x] {:capability x
                                        :imports (mapv import-name (filter (fn [r] (contains? (:caps r) x)) (:imports p)))})
                               names))
          excess (with-imports (vec (sort (filter (fn [x] (not (contains? bound x))) ceiling))))
          grant-excess (vec (sort (filter (fn [x] (not (contains? bound x))) (:caps g))))
          status (cond (seq grant-excess) :over-grant
                       (and (seq excess) (not (:enforced g))) :unproven
                       :else :proven)]
      {:status status :proven (if provisional shipped ceiling) :ceiling ceiling
       :headroom (vec (sort (filter (fn [x] (not (contains? shipped x))) inf)))
       :imports (count (:imports c)) :observed (:observed p) :unobserved (:unobserved p)
       :runtime-excess excess :grant g :grant-excess grant-excess :runtime-sha256 runtime-digest})))

(defn unproven-line
  "the one red line for a shared-runtime leg that does not pass (build-proof, check-caps-drift, check-build-lock,
   build-lock verify all print it): UNPROVEN (grant not enforced) or OVER-GRANT (grant wider than the budget),
   the leg, the runtime sha256, every ceiling capability past the budget with the imports that reach it"
  ([label leg sha excess] (unproven-line label leg sha excess nil))
  ([label leg sha excess row]
   (let [g (:grant row)]
     (if (= :over-grant (:status row))
       (str "OVER-GRANT " label " leg " leg " on shared runtime sha256 " sha ": its spawn grant "
            (pr-str (vec (sort (:caps g)))) " is wider than its budget by " (pr-str (:grant-excess row))
            " — red: the harness may only grant a lib its declared needs (John 6:24 PM ET)")
       (str "UNPROVEN " label " leg " leg " on shared runtime sha256 " sha ": its ceiling (full import reach) exceeds"
            " its budget by " (count excess) " capabilities: "
            (str/join "; " (map (fn [x] (str (:capability x) " (import " (str/join ", " (:imports x)) ")")) excess))
            " — spawn grant " (if g (pr-str (vec (sort (:caps g)))) "(budget)") " not enforced (:enforced false):"
            " not a passing leg until the cohost harness (or W6 check-world!/Roots) enforces ceiling ∩ grant ⊆ budget"
            " (John 6:04/6:24 PM ET + Coordinator 6:15 PM ET)")))))

(defn runtime-pin-problem
  "a shared runtime that is a build output not kept in git (W4-B's narrowed python.wasm, 7 MB) carries a pin in its
   caps.modules.edn entry, :pin {:sha256 \"…\" :input-sha256 \"…\" :producer \"…\"}. -> nil when the runtime's digest
   (nil when the file is absent) matches; else the red line, naming the producer and the input to make it from."
  [label leg entry digest]
  (let [pin (:pin entry)]
    (cond (nil? pin) nil
          (nil? digest)
          (str "missing runtime " (:runtime entry) " of " label " leg " leg " (not in git) — produce it with "
               (:producer pin) " from input sha256 " (:input-sha256 pin) "; expected sha256 " (:sha256 pin))
          (not= digest (:sha256 pin))
          (str "runtime " (:runtime entry) " of " label " leg " leg " has sha256 " digest ", not its pin " (:sha256 pin)
               " — re-produce it with " (:producer pin) " from input sha256 " (:input-sha256 pin))
          :else nil)))
