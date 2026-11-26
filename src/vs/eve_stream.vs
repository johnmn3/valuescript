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
(ns vs.eve-stream
  (:require [eve.flat.chunk] [eve.map] [eve.vec] [eve.atom]))
