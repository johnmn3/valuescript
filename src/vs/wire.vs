(ns vs.wire
  "vs.wire — the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L8): eve.wire's every public name
   (eve's implementation, eve.net's bytes: eve.bin binaries since eve's U2, 2026-12-09), and the names the old VS namespace (vs.base.wire, base) offered that eve's do not
   take. A name both define is eve's here; a caller of the old meaning (a byte string) stays on the base until U1b moves it
   onto the binary. A program names this namespace."
  (:refer-clojure :exclude [set-codec! encode decode data? encodable? TAG-MAP TAG-SET TAG-VEC])
  (:require [eve.wire :as e]
            [vs.base.wire :as b0]))

;; eve.wire
(def set-codec! e/set-codec!)
(def encode e/encode)
(def decode e/decode)
(def data? e/data?)
(def encodable? e/encodable?)

;; what the old wire offered (its names that eve's do not take), through vs.base.wire
(def TAG-MAP b0/TAG-MAP)
(def TAG-SET b0/TAG-SET)
(def TAG-VEC b0/TAG-VEC)
