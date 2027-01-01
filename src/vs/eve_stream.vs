;; THE SERVED STREAM's roots (specs/eve-surface/EVE-IN-LANDING-PLAN.md §4, the carrier; scripts/vs-wasm-leg THE SERVED
;; STREAM): the vendored eve namespaces compiled ONCE per builder — these and everything they require (eve's own
;; sources and adapters, vs.interop, the class files their Java spellings load) are compiled through THE SESSION into
;; one record stream, and a program of VS's own trees that requires any of them links that stream as run 0 instead of
;; compiling eve in front of itself. The stream is rebuilt when this file, vendor/eve/PIN, a source it was compiled
;; from, or the builder changes.
;; THE GOAL, NOT MET: every vendored eve namespace a root (a76d0c8bf8, 148 roots, 237 closure sources). MEASURED
;; (2026-11-26 2:42-3:59 PM ET, CP30's pair ff5e48959672d77b, toolchain/eve-mint over those 237 sources): REFUSED —
;; the one session ran out of slab at request 4,786 of 6,705 (~2.04 GB, the 32,768-page ceiling), and eve.dataset's and
;; eve.tensor's defprotocol forms answered "Wrong number of args (9) passed to a fn" (8 E rows). Coordinator decision
;; (cp19-updates, 4:14 PM ET): the four roots below now, so CP27-CP30 merge with a minted family; then the session's
;; memory and the defprotocol defect are fixed at their producers and the 148 roots return.
;; eve.thread is the fifth root (landing lane, 2026-11-26 8:4x PM ET): vs.thread, the one public thread API (A1, CP27),
;; requires it, and without it every vs.thread program compiled eve.thread's 7 sources in front of itself — MEASURED on
;; CP30's pair: A1's future_join_hold_test WALLED at its 300 s compile bound, `(vs.thread/future 42)` 11-20 min. The
;; fifth root adds exactly those 7 sources (eve/thread.cljc and eve/thread/*.cljc, 2,590 lines): 146 closure sources.
;; vs.type, vs.compare, vs.deftype and vs.thread are the sixth to ninth (coordinator decision, 2026-12-25 10:05 PM ET): the
;; public facades programs name, with eve.type and eve.compare under them, 6 sources, 224 lines. Three of the four and
;; eve.type hold macros, and a macro in a source left in front of a program puts the program on THE SESSION (vs.main.build
;; macro-source?), whether it calls the macro or not. MEASURED before (2026-12-25, main 5febf4addbf): 101 of the suite's
;; 127 programs over eve took THE SESSION for these files alone; test/vs/eve_facade_macros_test.vs holds them here.
;; THE JAVA PRELUDE, whole (K6, 2026-12-09): after these roots' closure, toolchain/eve-closure.txt lists every other
;; class file under src/java and src/clojure (119), in require order, minted with eve's (eve-mint over the prelude's
;; sources), so a Clojure program links its Java prelude from records and compiles none of it. MEASURED before
;; (usermanager on the K6 pair da57e7541ab9dac5): 57 of those files compiled in front of the program, java.io.File,
;; java.net.URI and clojure.java.io the largest (44, 43 and 41 forms).
(ns vs.eve-stream
  (:require [eve.flat.chunk] [eve.map] [eve.vec] [eve.atom] [eve.thread]
            [vs.type] [vs.compare] [vs.deftype] [vs.thread]))
