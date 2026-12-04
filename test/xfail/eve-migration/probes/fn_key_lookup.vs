;; fn_key_lookup.vs — EM4 (2026-10-19 ET), VEHICLE, PRE-BRANCH-A: a fn as an eve map key on VS — the reading behind
;; reference-tag-test's one failure there, (= 1 (e/get (in-map f 1) f)). Over the vehicle tree (tools/mktree.sh):
;;   VS_CLJ_ROOTS="$(cat <veh>/roots)" vs compile fn_key_lookup.vs -o k.wasm && wasmtime run -W threads=y \
;;     -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 k.wasm
;; Measured: the map holds the key (decoded identical to f, value 1); the key's bytes are stable, equal to a fresh
;; encoding and to eve.map's own serialize-key-bytes; a lookup by those bytes (eve.map/hamt-get-bytes) HITS; a
;; keyword, a bigint and a non-ASCII string key are found through e/get — and e/get, invoking the map, e/contains?
;; and an assoc-then-get with the fn MISS. Cause (2026-10-19 ET, VS's): eve.core's ILookup has two signatures, so its
;; protocol fn is VS's variadic lowering, which hands EveHashMap's -lookup a copy of the fn; eve's reference table
;; (keyed by identity) issues the copy a new handle and the bytes miss. Red-first, no eve:
;; ../identity/arg_identity_test.vs; the report's §9.
;; The JVM and babashka pass reference-tag-test.
(ns em4.fn-key-lookup (:require [eve.codec :as codec] [eve.core :as e] [eve.deftype-proto.alloc :as alloc] [eve.hamt-util :as hu]
                    [eve.slab-io :as slab] [eve.map :as em] [eve.set] [eve.vec] [eve.list]))
(defn closure [n] (fn [x] (+ x n)))
(def f (closure 41))
(def s (alloc/heap-domain-sio! {}))
(def m (codec/decode s (codec/encode-value s {f 1})))
(def root (slab/read-i32 s (.-offset__ m) 8))
(def kb (codec/encode-key f))
(def kh (hu/portable-hash-bytes kb))
(println :kb (vec kb) :kh kh)
(println :fn-raw-hit (some? (em/hamt-get-bytes s root kh kb)) :fn-get (e/get m f))
(def km (codec/decode s (codec/encode-value s {:kw 1})))
(def kkb (codec/encode-key :kw))
(println :kw-raw-hit (some? (em/hamt-get-bytes s (slab/read-i32 s (.-offset__ km) 8) (hu/portable-hash-bytes kkb) kkb)) :kw-get (e/get km :kw))
(def bm (codec/decode s (codec/encode-value s {5N 1 "é" 2})))
(println :bigint-get (e/get bm 5N) :str-get (e/get bm "é") :bigint-kb (vec (codec/encode-key 5N)))
