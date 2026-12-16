;; u7's diagnostic, 2026-12-15 (ts/mailbox in/u7-probe/; driven by drive.vs). Loaded after eve's closure files
;; 1-97 (toolchain/eve-closure.txt, through eve.flat.chunk and eve.mem) in a session run as eve-mint runs it. Prints
;; U7PROBE lines: (1) the session's own certificate rows per name (records.vs takes a record's `cost` lines from these);
;; (2) each probed form re-analyzed in its namespace, every definition's core, and the certificate computed without
;; record-certificate's catch (analyzer-certificate, the session's signatures), its exception printed.
;; v2 (C 9:43 PM ET: under `lazy` a top-level call is compiled and framed, not run; a def's init runs): every call is a
;; def's init, and every line goes to stdout and to the u7-log atom, which the last def writes to /u7probe.out, the
;; session's root (<work>/r0/u7probe.out). vs.file is named only there, so if it does not resolve only that request fails.
(ns u7-probe (:require [vs.analyzer :as an] [vs.cost.infer :as infer] [clojure.string :as str]))
(def u7-names ["eve.flat.chunk/col-min" "eve.flat.chunk/col-max" "eve.flat.chunk/->Ctx" "eve.flat.chunk/Ctx--vs-new" "eve.flat.chunk/IFlatHandle--vs-fn" "eve.flat.chunk/IGenericRecord--vs-fn" "eve.mem/-load-i32" "eve.mem/-add-i32!" "eve.mem/-add-i64!" "eve.mem/-exchange-i32!" "eve.mem/IMemRegion--vs-fn"])
(defn u7-rows [q] (let [pre (str q " ")] (count (filter (fn [r] (str/starts-with? r pre)) @an/cost-cert-rows))))
(def u7-log (atom []))
(defn u7-say [& xs] (let [l (apply str (interpose " " xs))] (swap! u7-log conj l) (println l) l))
(def u7-r1 (do (u7-say "U7PROBE cost-cert-rows" (count @an/cost-cert-rows)) nil))
(def u7-r2 (do (doseq [q u7-names] (u7-say "U7PROBE rows" q (u7-rows q))) nil))
(defn u7-probe [ns-src form-src]
  (try
    (let [nsc (vs.analyzer-scope/parse-ns-form (vs.reader/read-string ns-src nil))
          root (an/vs-analyze (vs.reader/read-string form-src nil) (vs.analyzer-scope/sc-new) nsc nil)
          ds (an/ty-root-defs root [])]
      (u7-say "U7PROBE form" (count ds) "defs")
      (doseq [d ds]
        (let [q (an/ty-qualify (.-name d) nsc)
              core (try (an/cost-core-of q (.-init d))
                        (catch Throwable e (u7-say "U7PROBE" q "core THREW" (pr-str (ex-message e))) nil))]
          (u7-say "U7PROBE" q "core" (if (nil? core) "nil" (let [s (pr-str core)] (subs s 0 (min 600 (count s))))))
          (try (u7-say "U7PROBE" q "cert ok" (count (infer/analyzer-certificate q core nil nil "{:vs.cost/certs true}")))
               (catch Throwable e (u7-say "U7PROBE" q "cert THREW" (pr-str (ex-message e)) (pr-str (ex-data e))))))))
    (catch Throwable e (u7-say "U7PROBE form THREW" (pr-str (ex-message e))))))
(def u7-p1 (do (u7-probe "(ns eve.mem (:refer-clojure :exclude [aget aset alength byte-array int-array long-array object-array into-array unchecked-byte unchecked-int unchecked-long unchecked-inc-int unsigned-bit-shift-right long double class locking transient persistent! conj! assoc! bytes objects const-bytes const-objects]) (:require [eve.host :refer [aget aset alength byte-array int-array long-array object-array into-array unchecked-byte unchecked-int unchecked-long unchecked-inc-int unsigned-bit-shift-right long double class locking transient persistent! conj! assoc! bytes objects const-bytes const-objects extend-default]] [eve.deftype-proto.data :as d] [eve.encoding :as enc] [eve.platform :as p]))" "(defprotocol IMemRegion
  \"A fixed-size region of shared memory with atomic int32 primitives.
   All offsets are byte offsets; atomic ops require 4-byte alignment.\"

  ;; --- metadata ---
  (-byte-length [r]
    \"Total size of the region in bytes.\")

  ;; --- atomic int32 ops ---
  (-load-i32 [r byte-off]
    \"Atomically load the i32 at byte-off (acquire semantics).
     Equivalent to Atomics.load on an Int32Array at (byte-off / 4).\")

  (-store-i32! [r byte-off val]
    \"Atomically store val at byte-off (release semantics).
     Equivalent to Atomics.store on an Int32Array at (byte-off / 4).\")

  (-cas-i32! [r byte-off expected desired]
    \"Atomic compare-and-exchange on the i32 at byte-off.
     Returns the *old* value — success iff (= returned expected).
     Equivalent to Atomics.compareExchange.\")

  (-add-i32! [r byte-off delta]
    \"Atomically add delta to the i32 at byte-off. Returns old value.\")

  (-sub-i32! [r byte-off delta]
    \"Atomically subtract delta from the i32 at byte-off. Returns old value.\")

  (-exchange-i32! [r byte-off val]
    \"Atomically store val at byte-off and return the old value.
     Equivalent to Atomics.exchange on an Int32Array at (byte-off / 4).\")

  ;; --- atomic int64 ops ---
  ;; Required only for mmap regions (slab headers).  SAB regions may throw.
  ;; Values are JS Number (double), lossless up to 2^53 (9 PB).
  ;; On JVM, values are native longs (full 64-bit range).

  (-load-i64 [r byte-off]
    \"Atomically load the i64 at byte-off (acquire semantics).
     Requires 8-byte alignment.\")

  (-store-i64! [r byte-off val]
    \"Atomically store val at byte-off (release semantics).
     Requires 8-byte alignment.\")

  (-cas-i64! [r byte-off expected desired]
    \"Atomic compare-and-exchange on the i64 at byte-off.
     Returns the *old* value — success iff (= returned expected).\")

  (-add-i64! [r byte-off delta]
    \"Atomically add delta to the i64 at byte-off. Returns old value.\")

  (-sub-i64! [r byte-off delta]
    \"Atomically subtract delta from the i64 at byte-off. Returns old value.\")

  ;; --- futex-like wait / notify ---
  (-wait-i32! [r byte-off expected timeout-ms]
    \"Block the calling thread until the i32 at byte-off differs from
     expected, or until timeout-ms milliseconds elapse.
     Returns :ok | :not-equal | :timed-out.
     May throw on the browser main thread (Atomics.wait is forbidden there).\")

  (-notify-i32! [r byte-off n]
    \"Wake up to n threads blocked in -wait-i32! on byte-off.
     Returns the number of threads actually woken.\")

  (-supports-watch? [r]
    \"Returns true if this region can back an Atomics.waitAsync watch loop.
     JsSabRegion returns true (SAB is a valid Atomics target).
     JvmByteBufferRegion returns true (LockSupport.park/unpark).
     File-backed NodeMmapRegion returns false.\")

  ;; --- non-atomic bulk byte I/O (data region reads / writes) ---
  (-read-bytes [r byte-off len]
    \"Copy len bytes starting at byte-off into a new byte array.
     Non-atomic — callers are responsible for any needed synchronisation.\")

  (-write-bytes! [r byte-off src]
    \"Copy all bytes from src into the region at byte-off.
     Non-atomic — callers are responsible for any needed synchronisation.\"))") nil))
(def u7-p2 (do (u7-probe "(ns eve.flat.chunk (:refer-clojure :exclude [bytes]) (:require [eve.host] [eve.codec :as codec] [eve.encoding :as enc] [eve.crypto :as crypto] [eve.crypto-io :as io] [eve.deftype-proto.data :as d] [eve.deftype-proto.serialize :as ser] [eve.flat.source :as source] [eve.flat-io :as fio] [eve.platform :as platform]) (:import [java.util Arrays HashMap ArrayList]))" "(defn- col-min [present] (reduce min (map long present)))") nil))
(def u7-p3 (do (u7-probe "(ns eve.flat.chunk (:refer-clojure :exclude [bytes]) (:require [eve.host] [eve.codec :as codec] [eve.encoding :as enc] [eve.crypto :as crypto] [eve.crypto-io :as io] [eve.deftype-proto.data :as d] [eve.deftype-proto.serialize :as ser] [eve.flat.source :as source] [eve.flat-io :as fio] [eve.platform :as platform]) (:import [java.util Arrays HashMap ArrayList]))" "(defn- col-max [present] (reduce max (map long present)))") nil))
(def u7-p4 (do (u7-probe "(ns eve.flat.chunk (:refer-clojure :exclude [bytes]) (:require [eve.host] [eve.codec :as codec] [eve.encoding :as enc] [eve.crypto :as crypto] [eve.crypto-io :as io] [eve.deftype-proto.data :as d] [eve.deftype-proto.serialize :as ser] [eve.flat.source :as source] [eve.flat-io :as fio] [eve.platform :as platform]) (:import [java.util Arrays HashMap ArrayList]))" "(defprotocol IFlatHandle
  (-rep [h] \"this handle's value as a rep, metadata included\")
  (-chunk-bytes [h] \"the bytes of the chunk this handle reads\"))") nil))
(def u7-p5 (do (u7-probe "(ns eve.flat.chunk (:refer-clojure :exclude [bytes]) (:require [eve.host] [eve.codec :as codec] [eve.encoding :as enc] [eve.crypto :as crypto] [eve.crypto-io :as io] [eve.deftype-proto.data :as d] [eve.deftype-proto.serialize :as ser] [eve.flat.source :as source] [eve.flat-io :as fio] [eve.platform :as platform]) (:import [java.util Arrays HashMap ArrayList]))" "(defprotocol IGenericRecord)") nil))
(def u7-p6 (do (u7-probe "(ns eve.flat.chunk (:refer-clojure :exclude [bytes]) (:require [eve.host] [eve.codec :as codec] [eve.encoding :as enc] [eve.crypto :as crypto] [eve.crypto-io :as io] [eve.deftype-proto.data :as d] [eve.deftype-proto.serialize :as ser] [eve.flat.source :as source] [eve.flat-io :as fio] [eve.platform :as platform]) (:import [java.util Arrays HashMap ArrayList]))" "(deftype Ctx [b ^bytes bs ^long root wide? syms shapes types ^clojure.lang.Atom decodes rhq rdigest ^clojure.lang.Atom plans])") nil))
(def u7-out (do (u7-say "U7PROBE done") (vs.file/write-file "/u7probe.out" (str (apply str (interpose "\n" @u7-log)) "\n")) nil))
