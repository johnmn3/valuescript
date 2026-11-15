;; U1.1 hole (b) (2026-10-29): a def whose value is a collection literal — np2's form2 (vs.analyzer-scope/core-private-names)
;; in three strings. On the probe pair 15cdd5f897af8d8e the UNI frame gapped on the value and def-module-for's plain frame
;; emitted `call 0 <d.s>` / `call 1 <$entry>` for vec_create / vec_conj_off: INVALID. The frame now gaps (jit_wasm.vs
;; emit-wat-def), so this probe is never INVALID; it is VALID at expectation once the UNI frame frames the value.
;; expect: 3 s2
(ns dv)
(def v ["s0" "s1" "s2"])
(println (count v) (nth v 2))
