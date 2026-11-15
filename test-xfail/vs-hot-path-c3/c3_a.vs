(ns vs-hot-path.c3
  "L20 C3, process A (c3-cross-process.sh): defines T1 T2 T3 in that order, creates an eve mmap domain through L19's
   VS adapter (eve.deftype-proto.alloc/mmap-domain-sio!, under vs-eve-host), and writes one block per instance:
   [the type's word (vs.core/rt-tw-of) · the int32 field n]."
  (:require [clojure.string :as str]
            [eve.deftype-proto.alloc :as alloc]
            [eve.slab-io :as slab]))

(defprotocol Who (who [x]))
(deftype T1 [^:int32 n] Who (who [_] [:t1 n]))
(deftype T2 [^:int32 n] Who (who [_] [:t2 n]))
(deftype T3 [^:int32 n] Who (who [_] [:t3 n]))

(def sio (alloc/mmap-domain-sio! (System/getenv "EVE_BASE") {:create? true}))
(defn put! [x]
  (let [o (slab/alloc! sio 16)]
    (slab/write-i32! sio o 0 (vs.core/rt-tw-of x))
    (slab/write-i32! sio o 4 (.-n x))
    o))
(def offs [(put! (T1. 11)) (put! (T2. 22)) (put! (T3. 33))])
(println "C3 A wrote" (str/join " " offs))
(println "C3 A words" (str/join " " (map vs.core/rt-tw-of [(T1. 0) (T2. 0) (T3. 0)])) "answers" (mapv who [(T1. 11) (T2. 22) (T3. 33)]))
