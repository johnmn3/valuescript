#!/usr/bin/env python3
"""apply_bootintern.py <vs-root> — PAIR 11 lever 1, BOOTINTERN (box 2026-11-16; John 12:10 AM "profile first, then the biggest
lever"). A linked program's _start re-interns every compile-time leaf (THE LEAF RELOCATION: ~859 leg!intern calls for
vanilla, the whole core's literals) before its first form. Each string_intern miss is a persistent hm_assoc on the intern
atom: a path copy whose every new node is SEALED (sha256) and a CAS. MEASURED (pair 10c, wasmtime guest profiler, 50 us):
61% of a hello program's boot is under leg!intern, 41% in seal_block/_seal_sha0; boot is 26-33 ms of a 4w run.
BOOTINTERN: on the MAIN thread (alloc id 1) the first string_intern of the run opens a BATCH — a transient of the table's
root (hm_transient) that later interns assoc into in place (hm_assoc_mut, no per-insert seal or CAS) — and the run's
start (eve_hold_reset, which run-begin calls before the first form) closes it: hm_persistent seals every owned node once
and one CAS publishes it. Nothing else runs between: workers are parked until a form spawns, and their batch state is a
ThreadUnsafe_ global (outside the globals image), so a worker never opens one. A lost close CAS traps (it cannot happen:
no other thread interns before the first form). Interning stays single-valued: a batch hit answers the batch's leaf."""
import sys, pathlib
root = pathlib.Path(sys.argv[1]); K = root / "src/vs/kernel/wasm"
MARK = ";; BOOTINTERN (box 2026-11-16)"

def patch(path, old, new, count=1):
    t = path.read_text()
    if MARK in t and new in t: return False
    n = t.count(old)
    if n != count: sys.exit(f"apply_bootintern: anchor in {path.name} found {n}x (want {count}): {old[:90]!r}")
    path.write_text(t.replace(old, new)); return True

s = K / "string.vs"
old_head = "     (wasm/defn string_intern [src_off len]\n"
new_head = f"""     {MARK}: the boot batch (module docstring of specs/fold-fix/pair11/apply_bootintern.py).
     ;; SI_STATE 0 this thread never tried · 1 a batch is open · 2 no batch for the rest of the run
     (wasm/global ThreadUnsafe_SI_STATE {{:mut :i32}} 0)
     (wasm/global ThreadUnsafe_SI_BATCH {{:mut :i32}} 0)   ;; the open batch's transient root (0: none)
     (wasm/global ThreadUnsafe_SI_BASE {{:mut :i32}} 0)    ;; the table root it was opened over (the close CAS's old)
     (wasm/defn string_intern [src_off len]
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_SI_STATE)) (wasm/drop (string_intern_batch_open)))
       (wasm/when (wasm/global-get ThreadUnsafe_SI_BATCH) (wasm/return (string_intern_b src_off len)))
       (string_intern_p src_off len))
     ;; one try per thread per run, on the main thread (alloc id 1: _start's own stamp; a mesh worker's is 2..N+1)
     (wasm/defn- string_intern_batch_open []
       (wasm/let [a :- :i32 0
               root :- :i32 0
               t :- :i32 0]
         (wasm/global-set ThreadUnsafe_SI_STATE 2)
         (wasm/when (wasm/not= (alloc_current_thread_id) 1) (wasm/return 0))
         (wasm/set! a (string_intern_atom))
         (wasm/when (wasm/<= a 0) (wasm/return 0))
         (wasm/set! root (tally_atom_now a))
         (wasm/when (wasm/<= root 0) (wasm/return 0))
         (wasm/drop (tally_quiet_begin))
         (wasm/set! t (hm_transient root))
         (wasm/drop (tally_quiet_end))
         (wasm/when (wasm/<= t 0) (wasm/return 0))
         (wasm/global-set ThreadUnsafe_SI_BASE root)
         (wasm/global-set ThreadUnsafe_SI_BATCH t)
         (wasm/global-set ThreadUnsafe_SI_STATE 1)
         1))
     ;; string_intern_batch_close() -> 1 closed and published · 0 none open. Idempotent; after it this thread never
     ;; opens another (eve_hold_reset: a run's start, before its first form)
     (wasm/defn string_intern_batch_close {{:export true}} []
       (wasm/let [t :- :i32 (wasm/global-get ThreadUnsafe_SI_BATCH)
               c :- :i32 0]
         (wasm/global-set ThreadUnsafe_SI_STATE 2)
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/global-set ThreadUnsafe_SI_BATCH 0)
         (wasm/drop (tally_quiet_begin))
         (wasm/drop (hm_persistent t 1))
         (wasm/drop (tally_quiet_end))
         (wasm/set! c (tally_atom_cas (string_intern_atom) (wasm/global-get ThreadUnsafe_SI_BASE) t))
         (wasm/when (wasm/not= c 1) (wasm/unreachable))
         1))
     ;; a batch intern: string_intern_p's lookup and miss over the transient, the leaf made once and kept for the run
     (wasm/defn- string_intern_b [src_off len]
       (wasm/let [ws :- :i32 (alloc_block 3)
               t :- :i32 (wasm/global-get ThreadUnsafe_SI_BATCH)
               leaf :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< ws 0) (wasm/return ws))
         (xxh3_128 src_off len ws)
         (wasm/if (hm_get t ws src_off len (wasm/+ ws 20))
           (wasm/set! leaf (wasm/i32-load (wasm/i32-load (wasm/+ ws 20) :memory data) :memory data))
           (wasm/do
             (wasm/set! leaf (string_create src_off len))
             (wasm/when (wasm/< leaf 0)
               (wasm/drop (free_block_off ws))
               (wasm/return leaf))
             (wasm/i32-store (wasm/+ ws 16) leaf :memory data)
             (wasm/drop (tally_quiet_begin))
             (wasm/set! r (hm_assoc_mut t ws src_off len (wasm/+ ws 16) 4 (wasm/+ ws 28)))
             (wasm/drop (tally_quiet_end))
             (wasm/when (wasm/< r 0)
               (wasm/drop (free_block_off ws))
               (wasm/return r))))
         (wasm/drop (free_block_off ws))
         (wasm/drop (tally_permanent leaf))
         leaf))
     (wasm/defn- string_intern_p [src_off len]
"""
patch(s, old_head, new_head)
e = K / "eve.vs"
patch(e, "     (wasm/defn eve_hold_reset []\n       (region_hold_reset))",
      f"     (wasm/defn eve_hold_reset []\n       {MARK}: a run's start closes the boot intern batch (string.vs) before its first form\n       (wasm/drop (string_intern_batch_close))\n       (region_hold_reset))")
print("apply_bootintern: string.vs string_intern -> batch/open/close/_b/_p; eve.vs eve_hold_reset closes the batch")
