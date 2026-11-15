(ns vs-hot-path.c3
  "L20 C3, process B (c3-cross-process.sh): the same namespace, its types defined in the OPPOSITE order (T3 T2 T1) and T4
   besides, joins A's domain, reads each block's word and field, builds the instance of the type whose word it is — its
   own constructor, found by the word of its own instance — and calls the protocol on it. Each answer must be the type's own
   ([:t1 11] [:t2 22] [:t3 33]); a word it has no type for answers :no-type, never another type's method."
  (:require [clojure.string :as str]
            [eve.deftype-proto.alloc :as alloc]
            [eve.slab-io :as slab]))

(defprotocol Who (who [x]))
(deftype T4 [^:int32 n] Who (who [_] [:t4 n]))
(deftype T3 [^:int32 n] Who (who [_] [:t3 n]))
(deftype T2 [^:int32 n] Who (who [_] [:t2 n]))
(deftype T1 [^:int32 n] Who (who [_] [:t1 n]))

(def sio (alloc/mmap-domain-sio! (System/getenv "EVE_BASE") {:create? false}))
(def ctors {(vs.core/rt-tw-of (T1. 0)) ->T1 (vs.core/rt-tw-of (T2. 0)) ->T2
            (vs.core/rt-tw-of (T3. 0)) ->T3 (vs.core/rt-tw-of (T4. 0)) ->T4})
(def offs (mapv parse-long (str/split (System/getenv "EVE_OFFS") #" ")))
(def answers
  (mapv (fn [o]
          (let [w (slab/read-i32 sio o 0) n (slab/read-i32 sio o 4) c (get ctors w)]
            (if c (who (c n)) :no-type)))
        offs))
(println "C3 B words" (str/join " " (map vs.core/rt-tw-of [(T1. 0) (T2. 0) (T3. 0)])) "answers" answers)
(println (if (= answers [[:t1 11] [:t2 22] [:t3 33]]) "C3 PASS" "C3 FAIL"))
