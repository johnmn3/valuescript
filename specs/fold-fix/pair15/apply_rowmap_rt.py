#!/usr/bin/env python3
"""apply_rowmap_rt.py <program_runtime.vs> — RACE-NK R1, the runtime half of ROWMAP: rowmap, exported as
prog:vs.core/rt-row-map, builds the ROW fold's result map straight from the merged window in ONE bulk build
(kernel hm_build_entries: each node built and sealed once), where __row-map's assoc! chain rebuilt and re-sealed the
key's node on every add. MEASURED on pair 13 (probes p2/p5, v500k, 407 stations, 1 worker): __row-map's pieces — the
407 key strings 1.6 ms, the 407 vectors 0.9-1.6 ms, the assoc! chain 6.0 ms; PSCR's promotion of the same 407 rows
(pscr_promote_core, the same key/value/build steps as here) 2.65 ms. Keys are pscr_key_leaf's inline arm (kmap.vs tks
over the name's raw bytes: under the refusals below the raw bytes ARE the canonical bytes, as pscr_probe_window's
entry rule says); values are pscr_promote_core's vector arm (four Longs, here in __row-map's order: min sum max count);
the key mints are freed once the build has copied their spans. Answers the map, or 0 — not a map, and the caller's
assoc! chain runs — when the window holds 8 entries or fewer (an array map keeps the assoc chain's order), or a name is
escape-led (first byte 58 or 3-7) or longer than 1,950 bytes (pscr_key_leaf's tkr arm)."""
import sys, pathlib
p = pathlib.Path(sys.argv[1]); t = p.read_text()
MARK = ";; RACE-NK-ROWMAP (box 2026-11-16)"
if MARK in t: print("apply_rowmap_rt: already applied"); sys.exit(0)
anchor = '     ;; finish! [tab mode]: promote, then close the frame; answers the value\n'
if t.count(anchor) != 1: sys.exit("apply_rowmap_rt: finish! anchor missing")
new = f'''     {MARK}: the ROW fold's result map from its merged window, one bulk build (race-nk/r1/apply_rowmap_rt.py).
     ;; Window (analyzer.vs ROW helpers): +16 entries · +40 entries' offset · +48 names' offset · table at +128, 32 B a
     ;; slot (min i32 @4, max i32 @8, count i32 @12, name length i32 @16, name offset i32 @20, sum i64 @24) · the entries
     ;; (each station's slot index, i32, first-seen order). Answers the map, or 0 (refused: n <= 8, an escape-led or a
     ;; > 1,950-byte name) before anything is allocated.
     (wasm/defn rowmap {{:export "prog:vs.core/rt-row-map"}} [wv]
       (wasm/let [w :- :i32 0 n :- :i32 0 tb :- :i32 0 ents :- :i32 0 names :- :i32 0 pairs :- :i32 0
                  j :- :i32 0 s :- :i32 0 klen :- :i32 0 c :- :i32 0 kb :- :i32 0 vb :- :i32 0 buf :- :i32 0
                  root :- :i32 0]
         (wasm/set! w (mm_a wv))
         (wasm/set! n (wasm/i32-wrap-i64 (wasm/i64-load (wasm/+ w 16))))
         (wasm/when (wasm/<= n 8) (wasm/return (cbox_i32 0)))
         (wasm/set! tb (wasm/+ w 128))
         (wasm/set! ents (wasm/+ w (wasm/i32-wrap-i64 (wasm/i64-load (wasm/+ w 40)))))
         (wasm/set! names (wasm/+ w (wasm/i32-wrap-i64 (wasm/i64-load (wasm/+ w 48)))))
         (wasm/set! j 0)
         (wasm/block d0
           (wasm/loop l0
             (wasm/br-if d0 (wasm/>= j n))
             (wasm/set! s (wasm/+ tb (wasm/shl (wasm/i32-load (wasm/+ ents (wasm/shl j 2))) 5)))
             (wasm/set! klen (wasm/i32-load (wasm/+ s 16)))
             (wasm/when (wasm/>u klen 1950) (wasm/return (cbox_i32 0)))
             (wasm/when (wasm/> klen 0)
               (wasm/set! c (wasm/i32-load8-u (wasm/+ names (wasm/i32-load (wasm/+ s 20)))))
               (wasm/when (wasm/bit-or (wasm/= c 58) (wasm/bit-and (wasm/>= c 3) (wasm/<= c 7)))
                 (wasm/return (cbox_i32 0))))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br l0)))
         (wasm/set! pairs (alloc_sized (wasm/* n 8)))
         (wasm/set! j 0)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= j n))
             (wasm/set! s (wasm/+ tb (wasm/shl (wasm/i32-load (wasm/+ ents (wasm/shl j 2))) 5)))
             (wasm/set! kb (kernel/tks (wasm/+ names (wasm/i32-load (wasm/+ s 20))) (wasm/i32-load (wasm/+ s 16))))
             (wasm/set! buf (alloc_sized 256))
             (kernel/slot_store buf (mk_lng (wasm/i64-extend-i32-s (wasm/i32-load (wasm/+ s 4)))))
             (kernel/slot_store (wasm/+ buf 64) (mk_lng (wasm/i64-load (wasm/+ s 24))))
             (kernel/slot_store (wasm/+ buf 128) (mk_lng (wasm/i64-extend-i32-s (wasm/i32-load (wasm/+ s 8)))))
             (kernel/slot_store (wasm/+ buf 192) (mk_lng (wasm/i64-extend-i32-s (wasm/i32-load (wasm/+ s 12)))))
             (wasm/set! vb (kernel/vec_from_slots buf 4))
             (free_sized buf 256)
             (wasm/when (wasm/< vb 0) (wasm/unreachable))
             (wasm/i32-store (wasm/+ pairs (wasm/shl j 3)) kb)
             (wasm/i32-store (wasm/+ (wasm/+ pairs (wasm/shl j 3)) 4) vb)
             (wasm/set! j (wasm/+ j 1))
             (wasm/br l)))
         (wasm/set! root (kernel/hm_build_entries pairs n))
         (wasm/when (wasm/< root 0) (oom_map))
         ;; the key mints are dead: the build copied their spans (pscr_promote_core's own rule)
         (wasm/set! j 0)
         (wasm/block d6
           (wasm/loop l6
             (wasm/br-if d6 (wasm/>= j n))
             (wasm/drop (kernel/free_block_off (wasm/i32-load (wasm/+ pairs (wasm/shl j 3)))))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br l6)))
         (free_sized pairs (wasm/* n 8))
         root))
'''
p.write_text(t.replace(anchor, new + anchor)); print("apply_rowmap_rt: rowmap (prog:vs.core/rt-row-map) before finish!")
