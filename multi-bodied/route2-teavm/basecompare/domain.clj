(ns basecompare.domain
  "BASE bucket base-compare, step C: the Eve domain round-trip the route2
   body performs at startup, one stage per printed line, so a host
   that diverges names its stage. The body's own trap (banks 63/64)
   is at stage SWAP/DEREF1: (update :step inc) over the value the
   mint installed. Expected on a conforming host:
     BASE-COMPARE-C DEREF0={:step 0, :trail [], :by {}}
     BASE-COMPARE-C DEREF1={:step 1, :trail [], :by {}}
   The SCAN section probes eve.journal-file's journal-scan against
   a record its own journal-record-of wrote: a correct scanner
   reports newest-epoch 7 and torn false."
  (:gen-class)
  (:require [cohost.atom-eve-sab :as hosting]
            [cohost.atom :as atom-layer]
            [cohost.adapter :as adapter]
            [eve.journal-file :as jf]))

(defn- say [& xs]
  (apply println xs)
  (.flush System/out))

(defn- stage [label f]
  (try
    (let [v (f)]
      (say "BASE-COMPARE-C" label "OK")
      v)
    (catch Throwable t
      (say "BASE-COMPARE-C" label "FAIL" (.getName (class t)) (str (.getMessage t)))
      (throw t))))

(defn -main [& _]
  (say "BASE-COMPARE-C START")
  (stage "ADAPTER"
         (fn []
           (adapter/install! {:name :teavm
                              :core-ns 'clojure.core
                              :catch-all 'Throwable
                              :read-forms (fn [_ _] nil)
                              :ensure-bare-ns! (fn [s] (create-ns s))
                              :refer-from-core! (fn [_ _] nil)
                              :resolve-core (fn [sym] (resolve (symbol "clojure.core" (str sym))))
                              :lazy-seq (fn [f] (clojure.lang.LazySeq. f))
                              :delay (fn [f] (clojure.lang.Delay. f))
                              :exception? (fn [x] (instance? Throwable x))
                              :transient? (fn [_] false)
                              :lazy-seq? (fn [x] (instance? clojure.lang.LazySeq x))
                              :atom? (fn [x] (instance? clojure.lang.Atom x))})))
  (stage "INSTALL" (fn [] (hosting/install! {:dir "mb"})))
  (let [prog (stage "MINT" (fn [] (atom-layer/make-atom {:step 0 :trail [] :by {}})))]
    (say "BASE-COMPARE-C DEREF0=" (pr-str (stage "DEREF0" (fn [] (atom-layer/deref-atom prog)))))
    (stage "SWAP" (fn [] (atom-layer/swap-atom! prog (fn [v] (update v :step inc)))))
    (say "BASE-COMPARE-C DEREF1=" (pr-str (stage "DEREF1" (fn [] (atom-layer/deref-atom prog)))))
    (say "BASE-COMPARE-C DIGESTS=" (pr-str (stage "DIGESTS" (fn [] (hosting/root-digests prog))))))
  (stage "SCAN"
         (fn []
           (let [fd (jf/open-journal "base-compare-scan.journal")
                 table (byte-array (map unchecked-byte (range 64)))]
             (jf/journal-append! fd (jf/journal-record-of 7 table))
             (jf/journal-force! fd false)
             (let [scan (jf/journal-scan fd)]
               (say "BASE-COMPARE-C SCAN newest-epoch=" (:epoch (:newest scan)) "torn=" (:torn? scan)))
             (jf/journal-close! fd))))
  (stage "CLOSE" (fn [] (hosting/close-hosting!)))
  (say "BASE-COMPARE-C DONE"))
