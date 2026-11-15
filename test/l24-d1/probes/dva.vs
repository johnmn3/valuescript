;; U1.1 hole (b) (2026-10-29): a def whose value is a collection literal, as the FIRST form (no ns, no earlier frame
;; attempt). On the probe pair c98bfb9e2f1de939 the UNI frame read a params list the boot had not held and freed (boot.vs
;; e4_frames, the irfn0 wrapper): `UNI-GAP w5-emit-vector: a non-uni env`, G 0 NDO user/v, compile rc 77. Its gate: no such
;; gap under VS_UNI_FRAME=why once the boot holds the wrapper; at expectation once the link stage passes too.
;; expect: 3 s2
(def v ["s0" "s1" "s2"])
(println (count v) (nth v 2))
