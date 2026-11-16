#!/usr/bin/env python3
"""TRANSFIX (box 2026-11-15, John 10:45 PM ET, option 2): tally_refuse_transient accepts a transient published by the
thread that OWNS it (Clojure allows a transient in a def) and keeps refusing every cross-thread publish.
Producer of idiomatic_fold's trap: bench/1brc/idiomatic_1brc_fold.vs line 92 `(def stats-trans (... (transient {})))`
-> vars.vs vr_store -> tally_refuse_transient -> TRANSIENT (flag 4096) -> unreachable, before any output.
After: TRANSIENT and owned by this thread (tl_owner_is_me: the block's page owner = alloc_current_thread_id) -> published;
TRANSIENT and another thread's -> trap, as before. Every later mutation still runs tally_transient_guard (owner only),
and persistent! still clears the flag, so a var holding a transient is read-only to every other thread.
Usage: apply_transfix.py <vs-root>"""
import sys, os
p = os.path.join(sys.argv[1], 'src', 'vs', 'kernel', 'wasm', 'tally.vs'); s = open(p, encoding='utf-8').read()
if 'TRANSFIX (box 2026-11-15)' in s: sys.exit('apply_transfix: already applied')
old = """     (wasm/defn tally_refuse_transient {:export true} [v]
       (wasm/when (tl_has v (wasm/global-get TALLY_F_TRANSIENT)) (wasm/unreachable))
       1)"""
new = """     ;; TRANSFIX (box 2026-11-15, John: "Clojure allows a transient in a def"): the owner thread may publish its own
     ;; transient (a def / an atom slot holding it); a transient another thread owns still traps. Owner-only mutation
     ;; (tally_transient_guard) and persistent!'s clear are unchanged.
     (wasm/defn tally_refuse_transient {:export true} [v]
       (wasm/when (tl_has v (wasm/global-get TALLY_F_TRANSIENT))
         (wasm/when (wasm/zero? (tl_owner_is_me v)) (wasm/unreachable)))
       1)"""
doc_old = """var's root — vars.vs vr_store) traps when v is TRANSIENT\n"""
doc_new = """var's root — vars.vs vr_store) traps when v is TRANSIENT and another thread's\n     ;;                            (TRANSFIX: the owner may publish its own transient)\n"""
for a in (old, doc_old):
    n = s.count(a)
    if n != 1: sys.exit(f'apply_transfix: anchor found {n}x (want 1)')
s = s.replace(old, new).replace(doc_old, doc_new)
open(p, 'w', encoding='utf-8').write(s); print('apply_transfix: tally.vs tally_refuse_transient owner-aware')
