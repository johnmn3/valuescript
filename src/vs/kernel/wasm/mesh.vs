(ns vs.kernel.wasm.mesh
  "The wasm-DSL source of the kernel module `mesh`: the worker mesh's primitives (the TCB, the slots, the queues, the
   worker loop, the vfuture ops and the boxed hooks) that wasm-threads/transform.py appends to a program, as ONE
   link-parametric module for THE LINK to join (docs/mesh-in-the-link.md). What the transform bakes in per program is
   a link input here: the globals vs_tcb_base / vs_tcb_bump / vs_image_n (the link writes their inits), the imports
   link/image-publish and link/image-adopt (the link writes them over its relocated leaves), the program rows imported
   by name, and the tag (the program's tag 0). `mesh:<member>` exports name what a mesh link re-points each serial hook
   to. Converted by toolchain/wat-port-gen (the faithful ingest) from the standalone WAT that transform.py's own
   prims() / vfuture_box_prims() text makes under sentinels (L3, 2026-11-22); three changes of shape: $vs_invoke_guarded
   answers one value and leaves the status in the per-instance global vs_guard_st (the ingest has no multi-value); an
   atomic's memarg offset is added into its address (the DSL's atomics take none); every defn is :raw-memory (no
   keystream lowering: the host writes TCB words, and the TCB mixes plain and atomic access to one word).
   Parity: transform.py VS_MESH_PRIMS=<this module as WAT> runs vanilla_main answer-identical to prims() at 1 and 4
   workers. The gate is `scripts/dsl-port-gate mesh`. Not yet assembled by bake-cut: no build carries it.")

(def module-form
  '(wasm/module
     (wasm/import env/memory :memory 1 32768 :shared)
     (wasm/import program/leg:utility.apply-value-0 [:i32])
     (wasm/import kernel/alloc_release_thread_pages [])
     (wasm/import kernel/ks_sync [])
     (wasm/import program/vs.core/prog-h-future-cancelled-throw [])
     (wasm/import program/prog:vs.core/rt-unit-begin [])
     (wasm/import program/prog:vs.core/rt-unit-end [:i32])
     (wasm/import program/prog:vs.core/rt-unit-end-hold [:i32 :i32])
     (wasm/import program/prog:vs.core/rt-take [:i32])
     (wasm/import program/prog:vs.core/rt-mesh-hold [:i32])
     (wasm/import program/leg:r.ls [:i32 :i32])
     (wasm/import program/leg:r.so [])
     (wasm/import program/leg:r.sc [:i32 :i32])
     (wasm/import program/leg:runtime.box-i32 [:i32])
     (wasm/import link/image-publish [] :- :none)
     (wasm/import link/image-adopt [] :- :none)
     (wasm/tag vsx [:i32])   ;; the program's tag 0 — the link binds it to the template's
     (wasm/global vs_tcb_base 0)   ;; THE LINK writes: the TCB base (above the last active data segment)
     (wasm/global vs_tcb_bump 0)   ;; THE LINK writes: one past the last 1 MB region the TCB touches
     (wasm/global vs_image_n 0)   ;; THE LINK writes: the globals image's count
     (wasm/global vs_tid {:mut true} 0)
     (wasm/global vs_adopted {:mut true} 0)
     (wasm/global vs_cur_task {:mut true} 0)
     (wasm/global vs_has_task {:mut true} 0)
     (wasm/defn vs_mesh_set_worker_id {:raw-memory true :return :none} [id]
       ;; this instance's thread id: 0 = main, >= 1 = worker (mailbox index id - 1). Stamped by the host before any task.
       (wasm/global-set vs_tid id))
     (wasm/defn vs_thread_init {:raw-memory true} [nworkers]
       (wasm/let [ctr 0 old 0]
         ;; fence the TCB's regions off from the allocator (REGION_CTR, header cell 0), then publish the worker count.
         ;; Fresh shared memory is zero: no TCB word is cleared.
         (wasm/block done
           (wasm/loop bump
             (wasm/set! ctr (wasm/atomic-load :i32 0))
             (wasm/br-if done (wasm/>=u ctr (wasm/global-get vs_tcb_bump)))
             (wasm/set! old (wasm/atomic-rmw-cas :i32 0 ctr (wasm/global-get vs_tcb_bump)))
             (wasm/br-if done (wasm/= old ctr))
             (wasm/br bump)))
         (wasm/atomic-store :i32 (wasm/+ (wasm/global-get vs_tcb_base) 0) nworkers)
         (wasm/atomic-store :i32 (wasm/+ (wasm/global-get vs_tcb_base) 24) (wasm/global-get vs_image_n))
         0))
     (wasm/defn vs_mesh_shutdown {:raw-memory true :return :none} []
       ;; the host's exit: set the flag, then wake every worker parked on its queue so none waits out the 100 ms bound.
       (wasm/let [i 0 nw 0]
         (wasm/atomic-store :i32 (wasm/+ (wasm/global-get vs_tcb_base) 4) 1)
         (wasm/set! nw (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 0)))
         (wasm/loop w
           (wasm/when (wasm/<u i nw)
             (wasm/drop
               (wasm/atomic-notify
                 (q_entry i
                   (wasm/atomic-load :i32
                     (wasm/+ (wasm/+ (wasm/+ (wasm/global-get vs_tcb_base) 64) (wasm/shl i 4)) 4))) -1))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br w)))))
     (wasm/defn- q_entry {:raw-memory true} [w pos]
       (wasm/+ (wasm/+ (wasm/global-get vs_tcb_base) 1049664)
         (wasm/+ (wasm/* w 8192) (wasm/shl (wasm/bit-and pos 1023) 3))))
     (wasm/defn- slot_mbox {:raw-memory true} [h]
       (wasm/+ (wasm/+ (wasm/global-get vs_tcb_base) 1088) (wasm/shl (wasm/bit-and h 65535) 4)))
     (wasm/defn- handle_gen3 {:raw-memory true} [h]
       ;; the state word of this handle's allocation with state 0: generation << 3
       (wasm/shl (wasm/shr-u h 16) 3))
     (wasm/defn- settled {:raw-memory true} [st]
       (wasm/<=u (wasm/- st 3) 2))
     (wasm/defn- vs_globals_publish {:raw-memory true :return :none} []
       (link/image-publish))
     (wasm/defn- vs_globals_adopt {:raw-memory true} []
       ;; 0 adopted, 1 the image this module was transformed with is not the one main published
       (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 24))
                    (wasm/global-get vs_image_n))
         (wasm/return 1))
       (link/image-adopt)
       (wasm/drop (kernel/ks_sync))
       (wasm/global-set vs_adopted 1)
       0)
     (wasm/defn- vs_globals_ensure_published {:raw-memory true :return :none} []
       ;; main publishes once, at its first spawn: every leaf global is set before the first top-level form runs
       (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 12)) 2) (wasm/return))
       (wasm/if (wasm/zero? (wasm/atomic-rmw-cas :i32 (wasm/+ (wasm/global-get vs_tcb_base) 12) 0 1))
         (wasm/do
           (vs_globals_publish)
           (wasm/atomic-store :i32 (wasm/+ (wasm/global-get vs_tcb_base) 12) 2)
           (wasm/drop (wasm/atomic-notify (wasm/+ (wasm/global-get vs_tcb_base) 12) -1)))
         (wasm/loop w
           (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 12)) 2)
             (wasm/drop (wasm/atomic-wait :i32 (wasm/+ (wasm/global-get vs_tcb_base) 12) 1 100000000))
             (wasm/br w)))))
     (wasm/defn- slot_alloc {:raw-memory true} [st]
       ;; a free slot, taken by compare-and-swap (state 0 -> $st, generation + 1): the handle; -1 when no slot came free in
       ;; three full laps of the table with a 100 ms park after each (every one of the 65536 slots holds a task or a
       ;; settled future nobody has joined): the caller throws, naming it, instead of parking forever (L05 audit)
       (wasm/let [idx 0 mbox 0 w 0 gen 0 tries 0 laps 0]
         (wasm/loop scan
           (wasm/set! idx
             (wasm/bit-and (wasm/atomic-rmw-add :i32 (wasm/+ (wasm/global-get vs_tcb_base) 16) 1) 65535))
           (wasm/set! mbox (slot_mbox idx))
           (wasm/set! w (wasm/atomic-load :i32 mbox))
           (wasm/when (wasm/zero? (wasm/bit-and w 7))
             (wasm/set! gen (wasm/bit-and (wasm/+ (wasm/shr-u w 3) 1) 32767))
             (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 mbox w (wasm/bit-or (wasm/shl gen 3) st)) w)
               (wasm/return (wasm/bit-or (wasm/shl gen 16) idx))))
           ;; occupied (a future nobody has claimed) or the race was lost: the next slot; after a full lap, park briefly
           (wasm/set! tries (wasm/+ tries 1))
           (wasm/when (wasm/>=u tries 65536)
             (wasm/set! tries 0)
             (wasm/set! laps (wasm/+ laps 1))
             (wasm/when (wasm/>=u laps 3) (wasm/return -1))
             (wasm/drop (wasm/atomic-wait :i32 mbox w 100000000)))
           (wasm/br scan))
         (wasm/unreachable)))
     (wasm/defn- enqueue {:raw-memory true :return :none} [wid h]
       ;; post handle $h to worker $wid's ring: a position, room, the handle, then the sequence word that publishes it
       (wasm/let [t 0 ctrl 0 e 0 hd 0]
         (wasm/set! ctrl (wasm/+ (wasm/+ (wasm/global-get vs_tcb_base) 64) (wasm/shl wid 4)))
         (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ ctrl 8) 1))
         (wasm/set! t (wasm/atomic-rmw-add :i32 ctrl 1))
         (wasm/block room
           (wasm/loop full
             (wasm/set! hd (wasm/atomic-load :i32 (wasm/+ ctrl 4)))
             (wasm/br-if room (wasm/<u (wasm/- t hd) 1024))
             (wasm/drop (wasm/atomic-wait :i32 (wasm/+ ctrl 4) hd 100000000))
             (wasm/br full)))
         (wasm/set! e (q_entry wid t))
         (wasm/i32-store e h :offset 4)
         (wasm/atomic-store :i32 e (wasm/+ t 1))
         (wasm/drop (wasm/atomic-notify e -1))))
     (wasm/defn- vs_thread_spawn_to {:raw-memory true} [closure wid]
       ;; post a task: to worker $wid (a named worker), or round-robin when $wid < 0
       (wasm/let [nw 0 h 0 mbox 0 named 0]
         (vs_globals_ensure_published)
         (wasm/set! named (wasm/>= wid 0))
         (wasm/set! nw (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 0)))
         (wasm/if (wasm/< wid 0)
           (wasm/set! wid (least_loaded nw))
           (wasm/set! wid (wasm/rem-u wid nw)))
         (wasm/set! h (slot_alloc 7))
         (wasm/when (wasm/< h 0) (wasm/return -1))
         (wasm/set! mbox (slot_mbox h))
         (wasm/drop (program/prog:vs.core/rt-mesh-hold closure))
         (wasm/i32-store mbox closure :offset 4)
         ;; +12: 1 when the task is posted to a NAMED worker (only that worker runs it; a joining worker never helps with it)
         (wasm/i32-store mbox named :offset 12)
         ;; the state store is the release every reader of the closure synchronizes with
         (wasm/atomic-store :i32 mbox (wasm/bit-or (handle_gen3 h) 1))
         (enqueue wid h)
         h))
     (wasm/defn- least_loaded {:raw-memory true} [nw]
       ;; the worker with the fewest tasks posted to it and not yet finished (ctrl +8), scanning from a round-robin start
       ;; so equal loads spread: a task never queues behind a busy worker while another is idle (M7's imbalance)
       (wasm/let [start 0 best 0 bl 0 k 0 w 0 l 0]
         (wasm/set! start
           (wasm/rem-u (wasm/atomic-rmw-add :i32 (wasm/+ (wasm/global-get vs_tcb_base) 8) 1) nw))
         (wasm/set! best start)
         (wasm/set! bl (load_of start))
         (wasm/set! k 1)
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u k nw))
             (wasm/br-if done (wasm/zero? bl))
             (wasm/set! w (wasm/rem-u (wasm/+ start k) nw))
             (wasm/set! l (load_of w))
             (wasm/when (wasm/<u l bl)
               (wasm/set! best w)
               (wasm/set! bl l))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br scan)))
         best))
     (wasm/defn- load_of {:raw-memory true} [w]
       (wasm/atomic-load :i32 (wasm/+ (wasm/+ (wasm/+ (wasm/global-get vs_tcb_base) 64) (wasm/shl w 4)) 8)))
     (wasm/defn- vs_thread_spawn {:raw-memory true} [closure]
       (vs_thread_spawn_to closure -1))
     (wasm/defn- vs_thread_join {:raw-memory true} [h]
       ;; wait for the task to settle, claim the slot, answer the value; a thrown task rethrows its payload (state 4),
       ;; a cancelled one answers cancellation (state 5). A stale handle answers 0.
       (wasm/let [mbox 0 w 0 st 0 res 0 g3 0]
         ;; a negative handle is a spawn that found no slot (the auto-parallel prim joins without checking): trap, loudly
         (wasm/when (wasm/< h 0) (wasm/unreachable))
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! g3 (handle_gen3 h))
         (wasm/loop wait
           (wasm/set! w (wasm/atomic-load :i32 mbox))
           (wasm/when (wasm/not= (wasm/bit-and w -8) g3) (wasm/return 0))
           (wasm/set! st (wasm/bit-and w 7))
           (wasm/when (wasm/zero? st) (wasm/return 0))
           (wasm/when (wasm/zero? (settled st))
             (wasm/when (vs_help h w) (wasm/br wait))
             (wasm/drop (wasm/atomic-wait :i32 mbox w -1))
             (wasm/br wait)))
         (wasm/set! res (wasm/i32-load mbox :offset 8))
         ;; the take is the claim WINNER's, once, of a done or thrown slot's held value (a cancelled slot's word is no value)
         (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 mbox w g3) w)
           (wasm/drop (wasm/atomic-notify mbox -1))
           (wasm/when (wasm/<=u (wasm/- st 3) 1) (wasm/drop (program/prog:vs.core/rt-take res))))
         (wasm/when (wasm/= st 4) (wasm/throw vsx res))
         (wasm/when (wasm/= st 5) (wasm/drop (program/vs.core/prog-h-future-cancelled-throw)) (wasm/return 0))
         res))
     (wasm/defn- vs_vfuture_poll {:raw-memory true} [h]
       ;; the state of the handle's allocation; 0 for a freed or stale handle (the caller re-checks its own cell)
       (wasm/let [w 0]
         (wasm/set! w (wasm/atomic-load :i32 (slot_mbox h)))
         (wasm/when (wasm/not= (wasm/bit-and w -8) (handle_gen3 h)) (wasm/return 0))
         (wasm/set! w (wasm/bit-and w 7))
         (wasm/select 1 w (wasm/= w 7))))
     (wasm/defn- vs_vfuture_await {:raw-memory true} [h ms]
       ;; wait until the allocation settles (3/4/5) or is freed (0); $ms < 0 waits forever. A bounded wait is cut short
       ;; by a transition, so it re-waits a few times, then reports the state as it is.
       (wasm/let [mbox 0 w 0 st 0 g3 0 n 0 r 0]
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! g3 (handle_gen3 h))
         (wasm/loop again
           (wasm/set! w (wasm/atomic-load :i32 mbox))
           (wasm/when (wasm/not= (wasm/bit-and w -8) g3) (wasm/return 0))
           (wasm/set! st (wasm/bit-and w 7))
           (wasm/when (wasm/bit-or (wasm/zero? st) (settled st)) (wasm/return st))
           (wasm/when (wasm/>= ms 0)
             (wasm/set! r (wasm/atomic-wait :i32 mbox w (wasm/* (wasm/i64-extend-i32-s ms) 1000000)))
             (wasm/set! n (wasm/+ n 1))
             (wasm/when (wasm/bit-and (wasm/not= r 2) (wasm/<u n 4))
               (wasm/br again))
             (wasm/return (vs_vfuture_poll h)))
           (wasm/when (vs_help h w) (wasm/br again))
           (wasm/drop (wasm/atomic-wait :i32 mbox w -1))
           (wasm/br again))
         (wasm/unreachable)))
     (wasm/defn- vs_help {:raw-memory true} [h w]
       ;; A WORKER that waits for a task still PENDING (1) in a queue runs it itself, now, on its own thread: the nested
       ;; @(future @(future x)) at one worker, or two workers each waiting on a task queued behind the other, would
       ;; otherwise wait forever. Main never helps (a future's body runs on a worker, VSv1's pool), nor does anyone help
       ;; with a task posted to a NAMED worker (slot +12): `in` a worker handle runs on that worker. Answers 1 when it ran
       ;; (or lost the race to run) the task, 0 when the caller must wait.
       (wasm/when (wasm/zero? (wasm/global-get vs_tid)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/bit-and w 7) 1) (wasm/return 0))
       (wasm/when (wasm/i32-load (slot_mbox h) :offset 12) (wasm/return 0))
       (vs_run_task h)
       1)
     (wasm/defn- vs_vfuture_claim_ok {:raw-memory true} [h expect]
       ;; release a settled slot: 1 when this caller released it in the state it polled ($expect, 3/4/5), 0 when that is not a
       ;; settled state, the handle is stale, or another claimer won -- ONE compare-and-swap of (generation, state), so a
       ;; claim cannot take another allocation's slot. The caller reads the result word BEFORE it claims (the release wakes
       ;; a spawner parked on this slot). The answer is a flag, never the result word (L13 C17). A won claim of a done (3)
       ;; or thrown (4) slot TAKES the value the slot held (rt-take: the slot's hold goes, this thread's open scope keeps
       ;; it) -- the word read before the release, which is the word the caller read (the corpus joins, thread.vs join-slot
       ;; and core.vs prog-h-vfuture-deref-slot, read the result word, then claim, then store it in the future's cell).
       (wasm/let [mbox 0 full 0 res 0]
         (wasm/when (wasm/>u (wasm/- expect 3) 2) (wasm/return 0))
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! full (wasm/bit-or (handle_gen3 h) expect))
         (wasm/set! res (wasm/i32-load mbox :offset 8))
         (wasm/when (wasm/not= (wasm/atomic-rmw-cas :i32 mbox full (handle_gen3 h)) full)
           (wasm/return 0))
         (wasm/drop (wasm/atomic-notify mbox -1))
         (wasm/when (wasm/<=u (wasm/- expect 3) 1) (wasm/drop (program/prog:vs.core/rt-take res)))
         1))
     (wasm/defn- vs_signal_new {:raw-memory true} []
       ;; a signal slot (state 6): an allocation with no task, no queue entry
       (slot_alloc 6))
     (wasm/defn- vs_vfuture_resolve {:raw-memory true} [h value]
       ;; settle a task-pending (1) or signal-pending (6) slot as done (3): 1 won, 0 lost. The slot is reserved (7) while
       ;; the result is written, so a poller that sees 3 reads a finished result.
       (wasm/let [mbox 0 w 0 st 0 g3 0]
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! g3 (handle_gen3 h))
         (wasm/set! w (wasm/atomic-load :i32 mbox))
         (wasm/set! st (wasm/bit-and w 7))
         (wasm/when (wasm/bit-and (wasm/= (wasm/bit-and w -8) g3) (wasm/bit-or (wasm/= st 1) (wasm/= st 6)))
           (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 mbox w (wasm/bit-or g3 7)) w)
             ;; the slot holds what it carries (its claimer takes it)
             (wasm/drop (program/prog:vs.core/rt-mesh-hold value))
             (wasm/i32-store mbox value :offset 8)
             (wasm/atomic-store :i32 mbox (wasm/bit-or g3 3))
             (wasm/drop (wasm/atomic-notify mbox -1))
             (wasm/return 1)))
         0))
     (wasm/defn- vs_vfuture_cancel {:raw-memory true} [h]
       ;; cancel a task-pending (1), signal-pending (6) or RUNNING (2) allocation (5): 1 won, 0 lost. A pending task is
       ;; freed by the worker that pops its handle, a running one by the worker that finishes it (its result is dropped),
       ;; a signal by a claimer.
       (wasm/let [mbox 0 w 0 st 0 g3 0]
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! g3 (handle_gen3 h))
         (wasm/set! w (wasm/atomic-load :i32 mbox))
         (wasm/set! st (wasm/bit-and w 7))
         (wasm/when (wasm/bit-and (wasm/= (wasm/bit-and w -8) g3)
                      (wasm/bit-or (wasm/bit-or (wasm/= st 1) (wasm/= st 6)) (wasm/= st 2)))
           (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 mbox w (wasm/bit-or g3 5)) w)
             (wasm/drop (wasm/atomic-notify mbox -1))
             (wasm/return 1)))
         0))
     (wasm/defn- vs_mesh_active {:raw-memory true} []
       ;; the mesh leg is always active in a thread-transformed module
       1)
     (wasm/defn- vs_thread_init_active {:raw-memory true} []
       ;; there is no worker init to replay: the flag is always nil
       0)
     (wasm/global vs_guard_st {:mut true} 0)
     (wasm/defn- vs_invoke_guarded {:raw-memory true} [clo]
       ;; Invoke the closure; answer the payload, the status in $vs_guard_st: 3 done, 4 thrown (payload = the tag's i32,
       ;; the thrown value's reference). A throwing body settles the slot -- it never kills the worker.
       (wasm/let [r 0]
         (wasm/set! r
           (wasm/block catch :- :i32
             (wasm/try-table [[:catch vsx catch]] (wasm/set! r (program/leg:utility.apply-value-0 clo)))
             (wasm/global-set vs_guard_st 3) (wasm/return r)))
         (wasm/global-set vs_guard_st 4)
         r))
     (wasm/defn- vs_run_task {:raw-memory true :return :none} [h]
       ;; one queued handle's turn on this thread: claim it (1 -> 2), run it with this instance's current-task scope set to
       ;; it (the mesh `yield`, $vs_mesh_yield, settles THAT task), then settle it -- through the reserved state 7, so the
       ;; result word is written only by the settler that won: a task that yielded (already 3) keeps its yielded value, a
       ;; task cancelled while it ran (5) keeps its cancellation and this worker frees it (its result is dropped).
       (wasm/let [mbox 0 g3 0 pending 0 w 0 res 0 st 0 saved 0 saved_has 0 hmark 0 tscope 0 clo 0]
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! g3 (handle_gen3 h))
         (wasm/set! pending (wasm/bit-or g3 1))
         (wasm/when (wasm/= (wasm/atomic-load :i32 mbox) pending)
           (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 mbox pending (wasm/bit-or g3 2)) pending)
             (wasm/set! saved (wasm/global-get vs_cur_task))
             (wasm/set! saved_has (wasm/global-get vs_has_task))
             (wasm/global-set vs_cur_task h)
             (wasm/global-set vs_has_task 1)
             (wasm/set! hmark (program/prog:vs.core/rt-unit-begin))
             (wasm/set! tscope (program/leg:r.so))
             (wasm/set! clo (wasm/i32-load mbox :offset 4))
             (wasm/set! res (vs_invoke_guarded clo))
             (wasm/set! st (wasm/global-get vs_guard_st))
             ;; the closure has run: the post's hold goes, inside the unit (its scope keeps it, its toss frees it)
             (wasm/drop (program/prog:vs.core/rt-take clo))
             (wasm/global-set vs_cur_task saved)
             (wasm/global-set vs_has_task saved_has)
             ;; reserve the settle (2 -> 7) BEFORE the unit ends, so the result is held exactly when it is stored: a task
             ;; that yielded (3: the yield's value, held, stands) or was cancelled while it ran (5) stores nothing and holds
             ;; nothing. A canceller finds 7 and loses (cancel takes 1, 6 or 2): the task has finished.
             (wasm/if (wasm/= (wasm/atomic-rmw-cas :i32 mbox (wasm/bit-or g3 2) (wasm/bit-or g3 7))
                        (wasm/bit-or g3 2))
               (wasm/do
                 (wasm/drop (program/prog:vs.core/rt-unit-end-hold hmark res))
                 (wasm/drop (program/leg:r.sc 0 tscope))
                 (wasm/i32-store mbox res :offset 8)
                 (wasm/atomic-store :i32 mbox (wasm/bit-or g3 st)))
               (wasm/do
                 (wasm/drop (program/prog:vs.core/rt-unit-end hmark))
                 (wasm/drop (program/leg:r.sc 0 tscope))
                 ;; yielded (3: the yield's value stands) or cancelled while it ran (5: free it; a claimer may have won)
                 (wasm/drop (wasm/atomic-rmw-cas :i32 mbox (wasm/bit-or g3 5) g3))))
             (wasm/drop (wasm/atomic-notify mbox -1))
             (wasm/return)))
         ;; not runnable: cancelled before it was picked up -> free it; resolved early, run by a helper, or already freed ->
         ;; nothing to do
         (wasm/set! w (wasm/atomic-load :i32 mbox))
         (wasm/when (wasm/= w (wasm/bit-or g3 5))
           (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 mbox w g3) w)
             (wasm/drop (wasm/atomic-notify mbox -1))))))
     (wasm/defn- vs_mesh_yield {:raw-memory true} [v]
       ;; (yield v) inside a task this thread runs: the first yield settles the task (2 -> 7 -> 3) with v, so its joiner
       ;; wakes now; a later yield, or the body's own value, settles nothing (VSv1 thread.js:1913-1930). Answers 1 when it
       ;; settled, 0 outside any task (main: `yield` answers its argument) or after the first yield.
       (wasm/let [h 0 mbox 0 g3 0]
         (wasm/when (wasm/zero? (wasm/global-get vs_has_task)) (wasm/return 0))
         (wasm/set! h (wasm/global-get vs_cur_task))
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! g3 (handle_gen3 h))
         (wasm/when (wasm/not= (wasm/atomic-rmw-cas :i32 mbox (wasm/bit-or g3 2) (wasm/bit-or g3 7))
                      (wasm/bit-or g3 2))
           (wasm/return 0))
         ;; the slot holds what it carries: v is the task's, and the task's unit toss would free it under the joiner
         (wasm/drop (program/prog:vs.core/rt-mesh-hold v))
         (wasm/i32-store mbox v :offset 8)
         (wasm/atomic-store :i32 mbox (wasm/bit-or g3 3))
         (wasm/drop (wasm/atomic-notify mbox -1))
         1))
     (wasm/defn vs_worker_loop {:raw-memory true} [tcb wid]
       ;; Block on this worker's ring: the next entry's sequence word is the only thing waited on, so a posted task
       ;; starts within one wake. Answers 0 on shutdown, 1 when the globals image does not match (a named host error).
       (wasm/let [ctrl 0 h 0 e 0 s 0 hnd 0]
         (wasm/set! ctrl (wasm/+ (wasm/+ (wasm/global-get vs_tcb_base) 64) (wasm/shl wid 4)))
         (wasm/loop main
           (wasm/when (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 4))
             (kernel/alloc_release_thread_pages)
             (wasm/return 0))
           (wasm/set! e (q_entry wid h))
           (wasm/set! s (wasm/atomic-load :i32 e))
           (wasm/if (wasm/= s (wasm/+ h 1))
             (wasm/do
               (wasm/set! hnd (wasm/i32-load e :offset 4))
               (wasm/set! h (wasm/+ h 1))
               (wasm/atomic-store :i32 (wasm/+ ctrl 4) h)
               (wasm/drop (wasm/atomic-notify (wasm/+ ctrl 4) -1))
               (wasm/when (wasm/zero? (wasm/global-get vs_adopted))
                 ;; main published before it posted this handle (publish, then enqueue): adopt once
                 (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 12)) 2)
                   (wasm/return 1))
                 (wasm/when (vs_globals_adopt) (wasm/return 1)))
               (vs_run_task hnd)
               (wasm/drop (wasm/atomic-rmw-sub :i32 (wasm/+ ctrl 8) 1)))
             (wasm/drop (wasm/atomic-wait :i32 e s 100000000)))
           (wasm/br main))
         0))
     (wasm/defn- vs_unbox_int {:raw-memory true} [r]
       ;; the kernel's runtime_unbox_i32: the payload at +16 (an INT32 block; a LONG block's low word is the same read)
       (wasm/i32-load r :offset 16))
     (wasm/defn- vs_vf_spawn_b {:raw-memory true} [clo]
       (program/leg:runtime.box-i32 (vs_thread_spawn clo)))
     (wasm/defn- vs_vf_spawn_to_b {:raw-memory true} [clo wid]
       (program/leg:runtime.box-i32 (vs_thread_spawn_to clo (vs_unbox_int wid))))
     (wasm/defn- vs_vf_join_b {:raw-memory true} [g]
       (vs_thread_join (vs_unbox_int g)))
     (wasm/defn- vs_vf_poll_b {:raw-memory true} [g]
       (program/leg:runtime.box-i32 (vs_vfuture_poll (vs_unbox_int g))))
     (wasm/defn- vs_vf_await_b {:raw-memory true} [g ms]
       (program/leg:runtime.box-i32 (vs_vfuture_await (vs_unbox_int g) (vs_unbox_int ms))))
     (wasm/defn- vs_vf_claim_b {:raw-memory true} [g st]
       (program/leg:runtime.box-i32 (vs_vfuture_claim_ok (vs_unbox_int g) (vs_unbox_int st))))
     (wasm/defn- vs_vf_result {:raw-memory true} [g]
       (wasm/i32-load (slot_mbox (vs_unbox_int g)) :offset 8))   ;; a raw read of the slot's word: the value is held by the slot (the task's hold) until a join claims it; the take is the join's (once)
     (wasm/defn- vs_vf_resolve_b {:raw-memory true} [g v]
       (program/leg:runtime.box-i32 (vs_vfuture_resolve (vs_unbox_int g) v)))
     (wasm/defn- vs_vf_cancel_b {:raw-memory true} [g]
       (program/leg:runtime.box-i32 (vs_vfuture_cancel (vs_unbox_int g))))
     (wasm/defn- vs_vf_signal_b {:raw-memory true} []
       (program/leg:runtime.box-i32 (vs_signal_new)))
     (wasm/defn- vs_vf_claim1_b {:raw-memory true} [g]
       ;; the one-argument claim of a corpus that predates L13 C17's two-argument shape (the committed builder's core.vs
       ;; prog-h-vfuture-deref-slot reads `(= res -1)`): claim the slot in whatever settled state it holds and answer its
       ;; result word, or -1 (boxed) when it is not settled or another claimer won
       (wasm/let [h 0 mbox 0 w 0 g3 0 res 0]
         (wasm/set! h (vs_unbox_int g))
         (wasm/set! mbox (slot_mbox h))
         (wasm/set! g3 (handle_gen3 h))
         (wasm/set! w (wasm/atomic-load :i32 mbox))
         (wasm/when (wasm/bit-or (wasm/not= (wasm/bit-and w -8) g3) (wasm/zero? (settled (wasm/bit-and w 7))))
           (wasm/return (program/leg:runtime.box-i32 -1)))
         (wasm/set! res (wasm/i32-load mbox :offset 8))
         (wasm/when (wasm/not= (wasm/atomic-rmw-cas :i32 mbox w g3) w)
           (wasm/return (program/leg:runtime.box-i32 -1)))
         (wasm/when (wasm/<=u (wasm/- (wasm/bit-and w 7) 3) 1) (wasm/drop (program/prog:vs.core/rt-take res)))
         (wasm/drop (wasm/atomic-notify mbox -1))
         res))
     (wasm/defn- vs_vf_yield_b {:raw-memory true} [v]
       (program/leg:runtime.box-i32 (vs_mesh_yield v)))
     (wasm/defn- vs_vf_pool_size_b {:raw-memory true} []
       (program/leg:runtime.box-i32 (wasm/atomic-load :i32 (wasm/+ (wasm/global-get vs_tcb_base) 0))))
     (wasm/defn- vs_vf_rethrow {:raw-memory true} [p]
       ;; throw a task's stored exception payload again, as it came (the throw tag's payload: a 'vsx ' marker, or a trip)
       (wasm/throw vsx p))
     (wasm/defn- vs_vf_tid_b {:raw-memory true} []
       (program/leg:runtime.box-i32 (wasm/global-get vs_tid)))
     (wasm/defn- vs_worker_p {:raw-memory true} []
       (wasm/select 1 0 (wasm/global-get vs_tid)))
     (wasm/defn- vs_thread_worker_loop_hook {:raw-memory true} []
       (wasm/when (wasm/zero? (wasm/global-get vs_tid)) (wasm/return 0))
       (wasm/drop (vs_worker_loop 0 (wasm/- (wasm/global-get vs_tid) 1)))
       0)
     (wasm/defn f48 {:raw-memory true :export "mesh:vs.core/prog-h-mesh-active?"} []
       (vs_mesh_active))
     (wasm/defn f49 {:raw-memory true :export "mesh:vs.core/prog-h-mesh-init-active?"} []
       (vs_thread_init_active))
     (wasm/defn f50 {:raw-memory true :export "mesh:vs.core/prog-h-mesh-spawn"} [p0]
       (vs_vf_spawn_b p0))
     (wasm/defn f51 {:raw-memory true :export "mesh:vs.core/prog-h-vfuture-slot-poll"} [p0]
       (vs_vf_poll_b p0))
     (wasm/defn f52 {:raw-memory true :export "mesh:vs.core/prog-h-vfuture-slot-await"} [p0 p1]
       (vs_vf_await_b p0 p1))
     (wasm/defn f53 {:raw-memory true :export "mesh:vs.core/prog-h-vfuture-slot-claim"} [p0 p1]
       (vs_vf_claim_b p0 p1))
     (wasm/defn f54 {:raw-memory true :export "mesh:vs.core/prog-h-vfuture-slot-result"} [p0]
       (vs_vf_result p0))
     (wasm/defn f55 {:raw-memory true :export "mesh:vs.core/prog-h-vfuture-slot-resolve"} [p0 p1]
       (vs_vf_resolve_b p0 p1))
     (wasm/defn f56 {:raw-memory true :export "mesh:vs.core/prog-h-vfuture-slot-cancel"} [p0]
       (vs_vf_cancel_b p0))
     (wasm/defn f57 {:raw-memory true :export "mesh:vs.core/prog-h-signal-new"} []
       (vs_vf_signal_b))
     (wasm/defn f58 {:raw-memory true :export "mesh:vs.core/prog-h-mesh-yield"} [p0]
       (vs_vf_yield_b p0))
     (wasm/defn f59 {:raw-memory true :export "mesh:vs.base.thread/mesh-active?"} []
       (vs_mesh_active))
     (wasm/defn f60 {:raw-memory true :export "mesh:vs.base.thread/mesh-pool-size"} []
       (vs_vf_pool_size_b))
     (wasm/defn f61 {:raw-memory true :export "mesh:vs.base.thread/mesh-spawn"} [p0]
       (vs_vf_spawn_b p0))
     (wasm/defn f62 {:raw-memory true :export "mesh:vs.base.thread/mesh-await"} [p0 p1]
       (vs_vf_await_b p0 p1))
     (wasm/defn f63 {:raw-memory true :export "mesh:vs.base.thread/mesh-result"} [p0]
       (vs_vf_result p0))
     (wasm/defn f64 {:raw-memory true :export "mesh:vs.base.thread/mesh-claim"} [p0 p1]
       (vs_vf_claim_b p0 p1))
     (wasm/defn f65 {:raw-memory true :export "mesh:vs.base.thread/mesh-rethrow"} [p0]
       (vs_vf_rethrow p0))
     (wasm/defn f66 {:raw-memory true :export "mesh:vs.base.thread/worker-id"} []
       (vs_vf_tid_b))
     (wasm/defn f67 {:raw-memory true :export "mesh:vs.base.thread/mesh-active?*"} []
       (vs_mesh_active))
     (wasm/defn f68 {:raw-memory true :export "mesh:vs.base.thread/mesh-pool-size*"} []
       (vs_vf_pool_size_b))
     (wasm/defn f69 {:raw-memory true :export "mesh:vs.base.thread/mesh-spawn*"} [p0]
       (vs_vf_spawn_b p0))
     (wasm/defn f70 {:raw-memory true :export "mesh:vs.base.thread/mesh-await*"} [p0 p1]
       (vs_vf_await_b p0 p1))
     (wasm/defn f71 {:raw-memory true :export "mesh:vs.base.thread/mesh-result*"} [p0]
       (vs_vf_result p0))
     (wasm/defn f72 {:raw-memory true :export "mesh:vs.base.thread/mesh-claim*"} [p0 p1]
       (vs_vf_claim_b p0 p1))
     (wasm/defn f73 {:raw-memory true :export "mesh:vs.base.thread/mesh-rethrow*"} [p0]
       (vs_vf_rethrow p0))
     (wasm/defn f74 {:raw-memory true :export "mesh:vs.base.thread/worker-id*"} []
       (vs_vf_tid_b))
     (wasm/defn f75 {:raw-memory true :export "mesh:vs.core/prog-h-future-spawn"} [p0]
       (vs_vf_spawn_b p0))
     (wasm/defn f76 {:raw-memory true :export "mesh:vs.core/prog-h-future-join"} [p0]
       (vs_vf_join_b p0))
     (wasm/defn f77 {:raw-memory true :export "mesh:vs.core/prog-h-worker?"} []
       (vs_worker_p))
     (wasm/defn f78 {:raw-memory true :export "mesh:vs.core/prog--available-processors--0"} []
       (vs_vf_pool_size_b))
     (wasm/defn f79 {:raw-memory true :export "mesh:vs.base.thread/thread-worker-loop"} []
       (vs_thread_worker_loop_hook))
     (wasm/defn f80 {:raw-memory true :export "mesh:vs.base.thread/thread-join"} [p0]
       (vs_vf_join_b p0))))
