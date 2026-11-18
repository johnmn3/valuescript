;; THE SERVED STREAM's roots (specs/eve-surface/EVE-IN-LANDING-PLAN.md §4, the carrier; scripts/vs-wasm-leg THE SERVED
;; STREAM): the vendored eve namespaces compiled ONCE per builder — these and everything they require (eve's own
;; sources and adapters, vs.interop, the class files their Java spellings load) are compiled through THE SESSION into
;; one record stream, and a program of VS's own trees that requires any of them links that stream as run 0 instead of
;; compiling eve in front of itself. The roots are eve's surfaces VS's own code and probes reach today (E0's measured
;; closure: 128 source files). A root is added here when a consumer needs it and it is shown to compile; the stream is
;; rebuilt when this file, vendor/eve/PIN, a source it was compiled from, or the builder changes.
(ns vs.eve-stream
  (:require [eve.flat.chunk] [eve.map] [eve.vec] [eve.atom]))
