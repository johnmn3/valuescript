;; thread.vs — threads: workers over the shared slab.
;;
;; MECHANISM (decided by probe 2026-07-31, recorded in the work report —
;; no design doc per rule 17): E3 — in-module chunked fold.
;;   - wasi-threads (`wasmtime -S threads=y`) EXECUTES on the pinned
;;     wasmtime 45 (spawn probe returned 100/100) but wasmtime's own
;;     stderr declares the flag a HARD ERROR from wasmtime 47.0.0
;;     (2026-07-20 — already past at decision time). Same upstream
;;     deprecation class as the capability table's F3 sockets row.
;;   - shared-everything-threads' `thread.spawn_ref` does not parse in
;;     wasmtime 45 (`unknown operator`) — no executable in-module spawn.
;;   - shared memory + atomics (-W threads=y -W shared-memory=y) all
;;     pass (rmw/wait/notify probes) and remain the artifact memory
;;     contract (env.memory: 256..32768
;;     shared). The substrate stays; only host spawn is foreclosed.
;;   - fold shapes at N=200M under wasmtime 45: straight serial 0.131s,
;;     64Ki-chunked serial 0.136s (chunk overhead ~ noise), 4-thread
;;     wasi 0.048s — all three bit-identical results. The dividend the
;;     fold forgoes is re-openable: the partition boundary below is the
;;     dispatch seam a future executable spawn slots into, unchanged.
;;
;; ARMED AT THE ROUTE (2026-08-01, e3-flip work): thread.js dispatches
;; E3 by default (VS_THREAD_E3=0 escape hatch, one release-cycle — see
;; the flag in thread.js). The provider seam (setE3Provider /
;; e3ProviderFromRuntime) routes to THESE compiled units when a runtime
;; installs them; with no provider the route runs thread.js's in-module
;; serial legs, whose bodies the units below mirror — the migration
;; harness proves armed-with-provider == armed-without == serial by
;; execution. Parity: test/v_thread_fold_parity_test.mjs compiles THIS
;; source through the live compiler and executes it against thread.js
;; on identical inputs (1brc fold shape at 1k/10k among them).
;;
;; UNITS STAGED HERE (§5.11's open set, THR-14 excepted): THR-08
;; `pmapSync` · THR-09 `future` · THR-04 `pmap` (serial + chunked
;; shapes) · THR-10 page-sync. THR-14 (worker message protocol,
;; thread.js:2189-2714) has NO .vs destination under E3 — it is the
;; worker-pool wire itself, meaningless without host spawn; it stays
;; live in thread.js until the pool's flip-death and is flagged in the
;; work report, not ported. Per-unit parity legs ride the same harness.
;;
;; The loader BUILTIN 'vs.thread' (loader.js:126) maps `configure-pool!`
;; to thread.js today; that registration is require-time and untouched
;; by this staged file.
;;
;; NAME SEAM — RE-MEASURED GONE AT THE FLIP TIP (2026-08-01, e3-flip
;; work; the port-work note recorded var_<id> bindings on its base):
;; compileNamespaceToJsModule binds every defn here by FULL NAME
;; ($ns["vs.thread/<name>"], probe-verified at arm time), so
;; e3ProviderFromRuntime's name-keyed reads reach the compiled fns
;; directly. The arm precondition the old note set ("fix the emit-time
;; unintern miss or register names loader-side") is satisfied by the
;; emit itself; both harnesses assert sha-stamped _cid provenance so a
;; seam regression would fail loud, not silently shadow.

(ns vs.base.thread
  "vs.base.thread — the mesh: the thread substrate core, the kernel (kernel/wasm/mesh.vs binds these names) and eve's
   VS adapters (eve.thread-host, eve.process, eve.host) are built on. Not a program's API: a program names vs.thread
   (eve.thread over this, and every name this namespace offers) — John's layering, 2026-11-26 (INSPECT-SIMULATOR-PLAN
   U1, row A1). Was vs.thread."
  {:vs/lang true})

;; THR-08 `pmapSync`, terminal form. Contract mirrored from
;; src/vs/thread.js pmapSync's serial leg (thread.js:1444-1446) and the
;; worker drain's "one elem per partial" shape (thread.js:1626-1645):
;; a vector of (f partition) in partition order, one entry per
;; partition; n=0 => []. The 3-arity accepts a combiner and ignores it,
;; mirroring the live seam — the CORE_IMPLS row ('thread-pmap-sync',
;; runtime_host.js:3466) is 2-ary and drops a third argument; the
;; combiner rides the OUTER reduce the auto-par-fuse rewriter emits
;; (macros.js:1578-1590), never this fn.
;;
;; Rule-11 conformance is by construction: no state outside the reduce
;; accumulator (nothing closure-shared, nothing module-level), no
;; instanceof, no page-sync dependency — single-instance in-module
;; execution is the mechanism.
;;
;; ONE ENGINE (L06 C14): the three pmap bodies of this module
;; delegate to the core rows (core.vs prog--thread-pmap-sync--2/--3, prog--thread-pmap--2: the engine that dispatches
;; to workers under the mesh and runs the serial branch hostless), so a (:require [vs.thread :refer [thread-pmap]])
;; no longer shadows the core name with a second, serial-only body. The prose above is the E3 history of that body.
;; The core rows are named by their row names (vs.core/prog--thread-pmap-sync--2, prog--thread-pmap--2): this module
;; defines thread-pmap-sync / thread-pmap itself, so the spellings clojure.core/thread-pmap-sync (self-recursion:
;; MEASURED 2026-10-13, call stack exhausted at this very form) and vs.core/thread-pmap-sync (RUN-TRIP: no such def)
;; both fail; the row names resolve on the committed builder (MEASURED: `vs -e '(vs.core/prog--thread-pmap-sync--2 inc [1 2])'`).
(defn thread-pmap-sync
  ([f coll]
   (vs.core/prog--thread-pmap-sync--2 f coll))
  ([f coll _combiner]
   (vs.core/prog--thread-pmap-sync--2 f coll)))

;; ── MESH HOOKS (declared here, defined at the END of this file) ───────
;; Serial placeholders the thread transform (vs/wasm-threads/transform.py) rewires, by name, to its appended
;; primitives when a program runs on the worker mesh (L05). This file is compiled into every program that requires
;; vs.thread, so a hook here reaches the mesh with the program, not with a builder. They are DEFINED AFTER EVERY
;; CALLER: the compiler inlines a small defn's body into the same-namespace callers compiled after it (MEASURED
;; 2026-10-13: `(defn ph [] 1)` then `(defn u [] (ph))` emits `i32.const 1` in u; a declared-then-later-defined
;; ph emits `call ph`), and an inlined placeholder is a call the transform can never reach.
(declare mesh-active? mesh-pool-size mesh-spawn mesh-await mesh-result mesh-claim mesh-rethrow worker-id
         mesh-active?* mesh-pool-size* mesh-spawn* mesh-await* mesh-result* mesh-claim* mesh-rethrow* worker-id*)

;; The pool's state is an atom (a slab value: on the mesh every thread reads the one main made). Its CONFIG is not here:
;; it is the atom `pool-config` below, the one place the core rows read and write by its var name (L06 C14 / audit N5).
(def pool-state (atom {:closed false}))

;; ── THR-09 `future` ──────────────────────────────────────────────────
;; `thread-future` answers the core row's VFuture (L05 C6: a future handle is a VALUE -- def-held, derefable,
;; joinable, never a raw slot index that reads as nil). On one thread it is `future-call`: the body runs now, on the
;; caller. On the mesh the body is posted to a worker and the VFuture holds the task's handle (core.vs
;; prog-h-vfuture-from-slot: the same record `future` makes there). The 2/3-arity legs delegate through a 0-arity
;; thunk. After `thread-shutdown` a spawn throws RejectedExecutionException (java.util.concurrent.ExecutorService's
;; contract, which VSv1's pool shutdown stood for; L05 C11).
;; the pool is closed when either spelling's thread-shutdown ran: this module's own flag, or the core's place " vs-pool-closed"
;; (core.vs prog-h-pool-closed?; the bare `thread-shutdown` the link binds to the core row sets only that one). Reading the
;; place needs only rt-var-find, a row every builder carries (L06 C14, the L15 round-3 audit's hand-off MF-2).
(defn pool-closed? []
  (or (:closed @pool-state)
      (let [c (vs.core/rt-var-find " vs-pool-closed")]
        (if (nil? c) false (boolean @c)))))

(defn thread-future
  ([f]
   (if (pool-closed?)
     (throw (vs.core/prog-h-throwable "java.util.concurrent.RejectedExecutionException"
                                      "thread-future: the pool was shut down (thread-shutdown)"))
     (if (mesh-active?)
       ;; the bindings in force here go with the task (L05 C7; Clojure's binding-conveyor-fn): pushed around f on the
       ;; worker that runs it -- bindings are per thread
       (let [m (get-thread-bindings)
             h (mesh-spawn (if (empty? m) f (fn [] (with-bindings* m f))))]
         (if (neg? h)
           (throw (vs.core/prog-h-throwable "java.lang.IllegalStateException"
                                            "thread-future: every mesh slot holds a task or a future nobody joined"))
           (vs.core/prog-h-vfuture-from-slot h)))
       (future-call f))))
  ([f a] (vs.base.thread/thread-future (fn [] (f a))))
  ([f a b] (vs.base.thread/thread-future (fn [] (f a b)))))

;; a settled VFuture's cell [status payload] (core.vs VFUTURE: 1 value, 2 the thrown value, 3 cancelled) as
;; thread-join answers it: the value, the body's OWN exception rethrown (L05 C5: "thread-join rethrows the stored
;; payload", not the ExecutionException a deref wraps it in), CancellationException for a cancelled future
(defn join-settled [c]
  (let [st (nth c 0)]
    (if (= st 1)
      (nth c 1)
      (if (= st 2)
        (throw (nth c 1))
        (throw (vs.core/prog-h-throwable "java.util.concurrent.CancellationException" "future was cancelled"))))))

;; the mesh join of a slot-backed VFuture: wait until the task settles (3 done, 4 thrown, 5 cancelled), read its
;; result word, then claim (release) the slot in the state just read -- one compare-and-swap of (generation, state),
;; the transform's claim -- and write the cell, so every later deref, future-done? or join reads the cell. A slot
;; another joiner claimed first answers 0: that joiner writes the cell, which the next turn reads. A thrown task's
;; result word is the throw's payload (the 'vsx ' marker a catch unwraps): the joiner that claimed it throws it again
;; as it came, and the cell keeps the thrown VALUE (rt-thrown-value), as the core row's own settle does.
(defn join-slot [fut slot]
  (let [cell (vs.core/prog-h-vfuture-cell fut)]
    (loop []
      (let [c @cell]
        (if (pos? (nth c 0))
          (join-settled c)
          (let [st (mesh-await slot -1)]
            (if (or (= st 3) (= st 4) (= st 5))
              (let [r (mesh-result slot)]
                (if (= (mesh-claim slot st) 1)
                  (if (= st 4)
                    (do (vreset! cell [2 (if (vs.core/rt-thrown? r) (vs.core/rt-thrown-value r) r)])
                        (mesh-rethrow r))
                    (vreset! cell [(if (= st 3) 1 3) (if (= st 3) r nil)]))
                  nil)
                (recur))
              (recur))))))))

;; `thread-join` -- wait for a future and answer its value; anything that is not a future is answered as-is
(defn thread-join
  ([fut]
   (if (future? fut)
     (let [slot (vs.core/prog-h-vfuture-slot fut)]
       (if (nil? slot)
         (try (deref fut)
              (catch java.util.concurrent.ExecutionException e
                (throw (if (nil? (ex-cause e)) e (ex-cause e)))))
         (join-slot fut slot)))
     fut)))

;; `thread-worker-loop` -- the worker dispatch loop; the host enters it on every worker (the transform rewires it to
;; vs_worker_loop). On main, and on one thread, it returns nil at once.
(defn thread-worker-loop
  ([] nil))

;; `thread-worker?` -- true on a worker instance, false on main and on one thread
(defn thread-worker?
  ([] (pos? (worker-id))))

;; ── POOL CONTROL (L05 C11; VSv1 1b37d45e:src/vs/runtime.js:5815-5847, 6186-6195, thread.js:1117-1136, 1322-1354)
;; available-processors -- the pool's thread count: the --workers count on the mesh, 1 on one thread.
(defn available-processors [] (mesh-pool-size))
;; thread-pcalls -- every fn run as a future (on the mesh: on workers, in parallel), their values a vector in order.
;; TWO BODIES, ONE CONTRACT (L09 round 5, audit N7): vs.core's `thread-pcalls` (core.vs prog--thread-pcalls--N / the spread row,
;; the bare spelling) and this one (the qualified `vs.base.thread/thread-pcalls`). Both post every fn through their own `thread-future`
;; and join in order; they stay two because this module is compiled INTO each program that requires it and must run on any
;; builder, including one whose core row has the old `[f & args]` shape (the committed builder's: `(vs.core/thread-pcalls f g)`
;; reads `g` as an argument list there), so it cannot delegate to the core row. Each spelling has its mesh row: this one
;; l05-c11-pool-api-pcalls (progs/pool_api.vs `:refer`s it), the core one l09-cc-pool-02-mesh (progs/l09_cc_pool_02.vs, bare name).
(defn thread-pcalls [& fns]
  (let [fs (mapv (fn [f] (vs.base.thread/thread-future f)) fns)]
    (mapv vs.base.thread/thread-join fs)))
;; thread-shutdown -- close the pool: every later spawn throws RejectedExecutionException; tasks already posted run to
;; the end. Answers nil (VSv1's shutdown).
(defn thread-shutdown []
  (swap! pool-state assoc :closed true)
  ;; the core's row closes the one flag the core's thread-future reads (core.vs thread-shutdown: bare and qualified spellings
  ;; of the operation agree after either shutdown)
  (vs.core/thread-shutdown)
  nil)
;; thread-configure-pool -- VSv1's configures a REMOTE pool ({:threads [{:url ..}]}, workers over HTTP); a mesh pool's
;; threads are the host's (--workers), so the options are kept for (thread-pool-config) and nil is answered (VSv1's).
;; The options live in ONE place: this atom, whose var-table row "vs.base.thread/pool-config" the core's thread-configure-pool /
;; thread-pool-config / thread-shutdown find by name (core.vs prog-h-pool-config-place: rt-var-find; MEASURED 2026-10-13
;; 11:57 PM ET on the committed builder, a program's `(vs.core/rt-var-find "vs.base.thread/pool-state")` answers the module's
;; atom) -- both spellings answer the same config and either shutdown clears it (L06 C14, the round-1 audit's N5); when
;; vs.thread is not composed the core keeps its own place " vs-pool-config". Changed only by swap.
(def pool-config (atom nil))
(defn thread-configure-pool [opts] (swap! pool-config (fn [_] opts)) nil)
(defn thread-pool-config [] @pool-config)
;; thread-warm-pool! -- the mesh host starts every worker before main runs, so the pool is warm: a realized deref-able
;; value of its size, VSv1's shape ('thread-warm-pool!' -> _createVFuture(warmPool(n)), a Promise<int> the consumer
;; derefs: 67a2cd0d4:src/vs/runtime.js:4457-4462; bench/1brc/idiomatic_1brc_fold.vs:78 `@(thread-warm-pool!)`), the shape
;; the core row prog--thread-warm-pool!--0 answers (L06 C16) -- so the bare spelling (the core row) and this one agree
;; (L06 C14, one pool two spellings). L05 C11 says the surface "follows VSv1"; its first pin read the row as a number
;; and was corrected to VSv1's `@` (test/vs/threading/pool_api_test.vs, 2026-10-13). The value is this module's own
;; delay over mesh-pool-size (the same TCB count the core row's available-processors reads under the mesh), not a call
;; of the core row: chain10's committed builder has no body for that row, and this module's tests run on it.
(defn thread-warm-pool!
  ([] (let [d (delay (mesh-pool-size))] (force d) d))
  ;; VSv1's optional n (warmPool(n), the target count): a mesh pool's threads are the host's, so n is accepted
  ([_n] (vs.base.thread/thread-warm-pool!)))

;; ── THR-04 `pmap`, terminal form — straight serial shape ─────────────
;; Contract mirrored from src/vs/thread.js pmap's serial leg
;; (thread.js:1299-1311): one result per element, input order,
;; n=0 => []. The promise-await half of that leg (thread.js:1313-1318)
;; is host semantics for async f and dies with the host tier; under E3
;; f is synchronous in-module. Live consumers at the seam: the LIVE
;; CORE_IMPLS row 'thread-pmap' (runtime_host.js:3440) and the
;; `pmap`/`dotimes` macro emissions (macros.js:1045, :3739).
;;
;; Rule-11 conformance:
;;   - call-site state on closure-shared objects: none — the reduce
;;     accumulator is call-local.
;;   - module-level mutable state: none.
;;   - instanceof: none.
;;   - page-sync delay: tolerated by construction (single instance).
(defn thread-pmap
  [f coll]
  ;; the core engine's semi-lazy pmap, as it answers: a lazy seq in input order -- the bare `thread-pmap` the link binds
  ;; to the core row and this spelling are the same call (L06 C14: one engine, one answer)
  (vs.core/prog--thread-pmap--2 f coll))

;; THR-04, chunked shape — the E3 probe's second execution shape (the
;; N=200M probe ran straight serial AND 64Ki-chunked serial AND
;; 4-thread wasi and required bit-identical results; this is pmap's
;; chunked leg). The grouping boundary below is the dispatch seam a
;; future executable spawn slots into, unchanged: chunks are built in
;; input order (thread.js pmap's chunk build, :1346-1354), each chunk
;; folds to a partial (the worker wrapper's tight loop, :1363-1368),
;; and partials concatenate in chunk order (:1374-1384) — executed
;; in-module. chunk-size contract: >= 1 (thread.js's chunkSize is
;; always >= 1, :1341).
;;
;; Rule-11 conformance: as thread-pmap — accumulator-only state; the
;; chunk vectors are freshly built per call and never escape; no
;; instanceof; no page-sync dependency. No intra-ns defn references
;; (each unit is self-contained — nothing here resolves through the
;; ns at call time).
;;
;; SUBSTRATE NOTES (measured 2026-07-31, this work's parity battery +
;; ops probes — two findings that shaped this body):
;;
;; 1. Z5 FALSE-COLD, named would-be consumer: n-arity vector literals
;;    ([[x] ...], [[] []]) emit $.vector(a, b), which at this tip
;;    routes through the wasm vector leg (_routeToVs,
;;    core_host.js:2443) and dies on the Z5-cold stub
;;    `vs.core/vector-fallback` ("resurrect from git with a named
;;    consumer", core_host.js:135). Exactly core_host.js:2731-2732's
;;    false-cold class: the census that stubbed it predated any
;;    compiled .vs executing an n-arity vector literal. Resurrection
;;    is core_host's work, not this one's (file locks). Until then,
;;    pairs are built with conj onto 0-arity [] — $.vector() is proven
;;    green in every other unit here. The accumulator pair is
;;    [open-partial done-partials], nth 0 / nth 1.
;;
;; 2. VALUE ROUND-TRIP CONTRACT: numbers, strings, and plain JS
;;    objects conj'd into a compiled vector read back IDENTICAL
;;    (reference-equal) through both nth and reduce iteration; JS
;;    ARRAYS do not (copied/slab-converted on the read path). So f's
;;    INPUTS (the caller's partitions — JS arrays on the live seam)
;;    must never be staged inside .vs collections: this body applies f
;;    DURING the single pass over the input coll (reduce over a JS
;;    array yields raw items — the proven path every serial unit here
;;    uses) and buffers only f's OUTPUTS in the per-chunk partial.
;;    thread.js's worker path stages inputs because they must cross a
;;    wire (chunk build :1496-1504); in-module there is no wire, and
;;    the dispatch seam is the partial-buffer boundary itself.
(defn thread-pmap-chunked
  [f coll _chunk-size]
  ;; the core engine chunks at m-auto-par-chunk-size (1024); chunk-size is accepted for signature compatibility
  ;; (L06 C14: one engine, no second serial body)
  (vec (vs.core/prog--thread-pmap--2 f coll)))

;; ── MESH HOOKS, defined (see the declare above; the transform rewires each) ──
;; TWO LEVELS, BECAUSE THE INLINER COPIES (B-11, 2026-10-27). THE INLINER (program_runtime.vs) copies a small defn's
;; body into every root compiled after it — of any namespace, lifted closures included — and a copy is never rewired:
;; with `(defn worker-id [] 0)` the closure of a later unit that reads `(worker-id)` carried `i32.const 0`, so inside
;; a worker it answered 0 (p3-identity `in-worker-pos false`; demo-shapes lost the workers' renders). Definition
;; order defends only this file's own callers. So each public hook's body is ONE CALL to its leaf (`<hook>*`), and
;; the leaves, the literal placeholders, are defined after every public hook: a public hook's template is that call
;; (its leaf has no template yet when it is compiled — declared above, defined below), a copy of it is that call, and
;; the transform rewires the LEAVES by name (transform.py HOOKS / HOOK_CALLERS; check-mesh-hooks holds the order and
;; that a leaf is named by its public hook alone). Nothing but its public hook may call a leaf.
(defn mesh-active? [] (mesh-active?*))        ;; -> 1: the program is thread-transformed
(defn mesh-pool-size [] (mesh-pool-size*))    ;; -> the host's --workers count, boxed
(defn mesh-spawn [f] (mesh-spawn* f))         ;; -> post f to a worker; the task's handle, boxed (-1: no slot free)
(defn mesh-await [slot ms] (mesh-await* slot ms))   ;; -> wait (ms < 0: forever) until settled or freed; the state, boxed
(defn mesh-result [slot] (mesh-result* slot)) ;; -> the task's result word
(defn mesh-claim [slot st] (mesh-claim* slot st))   ;; -> 1 when this caller released the slot in state st, boxed
(defn mesh-rethrow [p] (mesh-rethrow* p))     ;; -> throw the stored payload again, as it came
;; `worker-id` -- this instance's thread id: 0 on main, the worker's id (>= 1) on a worker (L13 C14). Rewired.
(defn worker-id
  ([] (worker-id*)))
;; THE LEAVES: the serial placeholders, rewired by name. Defined last; called by their public hook only.
(defn mesh-active?* [] false)
(defn mesh-pool-size* [] 1)
;; mesh-spawn* also ROOTS the slot's transfer rows in every program that requires vs.thread (G1 Y2b, 2026-10-31): a
;; program link keeps only the rows its code reaches, and the transform (wasm-threads/transform.py) lets a slot's hold go
;; with rt-take — the joiner's take of a task's result, the worker's of the closure it ran — and holds a result across the
;; task's unit end with rt-unit-end-hold. With neither reached (MEASURED on pair c3b47e11: both link stubs, `unreachable`, in
;; g1_y2a_cce_min.vs) the closure a thread-future posted was held by nothing and its poster's scope freed it under the
;; worker (the ClassCastException #object[] of a reused block invoked), and the result was freed under its joiner. The
;; core's own rows root rt-mesh-hold the same way (core.vs prog--vs--run-begin--0, prog-h-mesh-spawn). On one thread
;; this body never runs (thread-future posts only when mesh-active?); if it did, the calls are a unit opened and closed
;; around nil.
(defn mesh-spawn* [f]
  (vs.core/rt-unit-end-hold (vs.core/rt-unit-begin) (vs.core/rt-take (vs.core/rt-nil)))
  (throw (vs.core/prog-h-throwable "java.lang.IllegalStateException" "mesh-spawn: no worker mesh on this leg")))
(defn mesh-await* [slot ms] -1)
(defn mesh-result* [slot] nil)
(defn mesh-claim* [slot st] 0)
(defn mesh-rethrow* [p] p)
(defn worker-id* [] 0)
