(ns vs.net.snapshot
  "vs.net.snapshot — the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L8): eve.net.snapshot's every public name
   (eve's implementation, eve.net's bytes: eve.bin binaries since eve's U2, 2026-12-09, which retired arr->vec and
   vec->arr — the codec's host byte array is viewed as a binary, no vector between them), and the names the old VS namespace (vs.base.net.snapshot, base) offered that eve's do not
   take. A name both define is eve's here; a caller of the old meaning (a byte string) stays on the base until U1b moves it
   onto the binary. A program names this namespace."
  (:refer-clojure :exclude [MAGIC VERSION trunk-bytes trunk-value slot slot-key slot? SLOT-SIZE old-references? SKEL-MAGIC SKEL-VERSION skeleton-blob skeleton-keys skeleton-refs serialize-scalar frame unframe unserialize by-content? snapshot entries root-keys value-of kids TAG-FALSE TAG-TRUE TAG-INT32 TAG-FLOAT64 TAG-STR-SHORT TAG-STR-LONG masked collection? masked-slot slot-sha serialize-value deserialize-value snapshot-serialize snapshot-deserialize root-key])
  (:require [eve.net.snapshot :as e]
            [vs.base.net.snapshot :as b0]))

;; eve.net.snapshot
(def MAGIC e/MAGIC)
(def VERSION e/VERSION)
(def trunk-bytes e/trunk-bytes)
(def trunk-value e/trunk-value)
(def slot e/slot)
(def slot-key e/slot-key)
(def slot? e/slot?)
(def SLOT-SIZE e/SLOT-SIZE)
(def old-references? e/old-references?)
(def SKEL-MAGIC e/SKEL-MAGIC)
(def SKEL-VERSION e/SKEL-VERSION)
(def skeleton-blob e/skeleton-blob)
(def skeleton-keys e/skeleton-keys)
(def skeleton-refs e/skeleton-refs)
(def serialize-scalar e/serialize-scalar)
(def frame e/frame)
(def unframe e/unframe)
(def unserialize e/unserialize)
(def by-content? e/by-content?)
(def snapshot e/snapshot)
(def entries e/entries)
(def root-keys e/root-keys)
(def value-of e/value-of)
(def kids e/kids)

;; what the old net.snapshot offered (its names that eve's do not take), through vs.base.net.snapshot
(def TAG-FALSE b0/TAG-FALSE)
(def TAG-TRUE b0/TAG-TRUE)
(def TAG-INT32 b0/TAG-INT32)
(def TAG-FLOAT64 b0/TAG-FLOAT64)
(def TAG-STR-SHORT b0/TAG-STR-SHORT)
(def TAG-STR-LONG b0/TAG-STR-LONG)
(def masked b0/masked)
(def collection? b0/collection?)
(def masked-slot b0/masked-slot)
(def slot-sha b0/slot-sha)
(def serialize-value b0/serialize-value)
(def deserialize-value b0/deserialize-value)
(def snapshot-serialize b0/snapshot-serialize)
(def snapshot-deserialize b0/snapshot-deserialize)
(def root-key b0/root-key)
