(ns r1r2
  "EM4 C2 — the value word (ARCHITECTURE.md §2): the same 500-key map built and read under R1 and R2, timing get, assoc
   and count. R2: a map value IS its root header block — here the header's slab offset, the integer eve's code reads
   through. R1: a map value is a small VS block [type domain offset] — a deftype whose every field is hinted, so one
   fixed-layout slab block (vs/docs/semantics.md), its offset read on every op and a new block made for every new
   version. Both drive eve.map's own HAMT functions (hamt-assoc, hamt-get-bytes) over the process's heap domain, so
   what differs is the representation alone. Runs over EM4's vehicle tree (tools/mktree.sh: JIT-12's letfn
   workaround). *command-line-args*: <r1|r2> <get|assoc|count> [M]; prints `C2 <rep> <op> <ns/op> <B kept/op>`."
  (:require [eve.map :as m]
            [eve.codec :as codec]
            [eve.hamt-util :as hu]
            [eve.slab-io :as slab]
            [eve.deftype-proto.alloc :as alloc]
            [vs.memstat :as ms]))

(def sio (alloc/current-sio))
(def N 500)
(defn kb [k] (codec/encode-key k))
(defn vb [v] (codec/encode-val sio v))

(defn r2-empty [] (m/write-map-header! sio 0 m/NIL_OFFSET))
(defn r2-count [h] (slab/read-i32 sio h 4))
(defn r2-get [h k]
  (let [b (kb k) vbytes (m/hamt-get-bytes sio (slab/read-i32 sio h 8) (hu/portable-hash-bytes b) b)]
    (when vbytes (codec/decode sio vbytes))))
(defn r2-assoc [h k v]
  (let [cnt (r2-count h) root (slab/read-i32 sio h 8) b (kb k)
        [nr added?] (m/hamt-assoc sio root (hu/portable-hash-bytes b) b (vb v) 0)]
    (if (== nr root) h (m/write-map-header! sio (if added? (inc cnt) cnt) nr))))

(deftype H [^:int32 tid ^:int32 dom ^:int32 off])
(defn r1-empty [] (H. 237 0 (r2-empty)))
(defn r1-count [h] (r2-count (.-off h)))
(defn r1-get [h k] (r2-get (.-off h) k))
(defn r1-assoc [h k v] (let [o (.-off h) n (r2-assoc o k v)] (if (== n o) h (H. 237 0 n))))

(def args *command-line-args*)
(def rep (or (first args) "r2"))
(def op (or (second args) "get"))
(def M (parse-long (or (nth args 2 nil) "500")))
(def ks (mapv (fn [i] (keyword (str "k" i))) (range N)))
(def ops (if (= rep "r1") {:empty r1-empty :count r1-count :get r1-get :assoc r1-assoc}
             {:empty r2-empty :count r2-count :get r2-get :assoc r2-assoc}))
(def built (reduce (fn [h i] ((:assoc ops) h (nth ks i) i)) ((:empty ops)) (range N)))
(when-not (and (= N ((:count ops) built)) (= 7 ((:get ops) built (nth ks 7))))
  (println "C2 WRONG" rep ((:count ops) built) ((:get ops) built (nth ks 7))))
(def sink (atom nil))
(ms/lap!)
(let [t0 (System/nanoTime)]
  (case op
    "get" (dotimes [i M] (reset! sink ((:get ops) built (nth ks (mod i N)))))
    "assoc" (dotimes [i M] (reset! sink ((:assoc ops) built (nth ks (mod i N)) (- -1 i))))
    "count" (dotimes [i M] (reset! sink ((:count ops) built))))
  (let [dt (- (System/nanoTime) t0) lap (ms/lap!) [a fr] (ms/lap-bytes lap)]
    (println "C2" rep op (quot dt M) (quot (- a fr) M))))
