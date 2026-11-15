;; vs-test-timeout: 900
;; gap_coll_c3b_skey_string_decode_test.vs — L08 C3, the skey string arm (post-work audit follow-up).
;;
;; `skey` (program_runtime.vs, the inline arm behind leg:r.g / leg:r.cp — compiled get / contains? on a
;; sorted root) decodes the probe's key mint through `k7_fromkey` for the comparator descent, and the
;; decode is dead once the answer is computed. The work freed it in the NUMBER arm only: a kind-1 mint's
;; decode is a fresh `runtime_box_f64` block, freed at the return. A kind-2 (string) mint's decode is
;; decided byte by byte in `k7_fromkey`: a ':'-led text is the interned keyword, a 0x04-led short one the
;; interned char, a 0x05-led one an exact number (interned by `nintern`), a 0x06-led one the canonical
;; Var, a 0x07-led one the identity value itself — none of those may be freed. But a PLAIN string's
;; decode (and a 0x03-escaped string's) is `leaf_of_buf` of the mint's bytes: a FRESH string leaf, owned
;; by the call, and the arm never freed it — one slab block leaked per inline get / contains? of a
;; plain-string key on a custom-comparator sorted root (the §1.7 leak shape the work removed elsewhere;
;; plan §3 item 4: "the decode v is dead in both arms — free it before returning").
;;
;; The first deftest measures net live-block growth over N inline gets with distinct plain-string
;; keys on a custom-comparator sorted map, against the identical loop on a hash map (no decode runs),
;; and asserts the sorted loop retains exactly what the hash loop retains: 0 net growth. The probe keys
;; are built once and held in a def, so the loop's own key strings are live throughout and are not the
;; signal; each loop is run once warm before it is measured, so first-touch interning is not either.
;; Live blocks are (reduce + (subvec (js/kr.alloc_class_audit) 0 15)), the plan §1 observable.
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_c3b
(ns gap-coll-c3b-skey-string-decode-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn live [] (reduce + (subvec (js/kr.alloc_class_audit) 0 15)))

(def nprobe 2000)
;; distinct plain-string probes, none of them a stored key of either fixture
(def probes (vec (map (fn [i] (str "absent-key-" i)) (range nprobe))))

(defn build-sorted-str [n]
  (loop [m (sorted-map-by (fn [a b] (compare a b))) i 0]
    (if (< i n) (recur (assoc m (str "stored-key-" i) i) (inc i)) m)))

(defn build-hash-str [n]
  (loop [m {} i 0]
    (if (< i n) (recur (assoc m (str "stored-key-" i) i) (inc i)) m)))

(defn delta [f] (let [l0 (live)] (f) (- (live) l0)))

(deftest skey-plain-string-decode-is-freed-on-a-get-miss
  (let [sm (build-sorted-str 100)
        hm (build-hash-str 100)
        get-loop (fn [m] (fn [] (dotimes [i nprobe] (get m (nth probes i)))))
        _ ((get-loop sm))
        _ ((get-loop hm))
        ;; one unmeasured measurement: first-touch bookkeeping, not retention. The FIRST delta taken reads one class-14
        ;; block more, whatever it wraps (measured 2026-10-24 on the v3 layout: run hash-first the hash loop took it; with
        ;; two warm loop pairs the first measured loop still did, and no later loop): one-time bookkeeping of the first
        ;; measurement itself, in the class of the allocator's one-time per-class side blocks (alloc.vs dir_ensure /
        ;; fl_ensure, the out-of-band directory and free list). Taking one delta of nothing first puts it outside both.
        _ (delta (fn [] nil))
        d-sorted (delta (get-loop sm))
        d-hash (delta (get-loop hm))]
    (println "C3b live-block deltas over" nprobe "absent plain-string gets: sorted" d-sorted "hash" d-hash)
    (is (= 0 (- d-sorted d-hash))
        "the sorted misses retain exactly what the hash misses retain: the string decode is freed")))

(deftest skey-comparator-equal-probes-still-answer-correctly
  ;; The s-not-=v arm: a probe comparator-equal to a stored key but not identical to it.
  ;; The fix frees decodes on this path too, so this deftest pins the BEHAVIOUR — if a
  ;; decode that is still needed were freed, these lookups would corrupt or crash.
  ;; (Slab accounting lives in the get-miss deftest above: hash-absent contains? probes
  ;; never reach skey, and a comparator-equal HIT's retention runs through decode sites
  ;; outside skey, so neither is this file's signal.)
  (let [by-len (fn [a b] (compare (count a) (count b)))
        runs (fn [ch] (loop [acc [] cur "" i 0]
                        (if (< i 26)
                          (let [ncur (str cur ch)] (recur (conj acc ncur) ncur (inc i)))
                          acc)))
        srun (runs "s")
        qrun (runs "q")
        sm (persistent!
             (loop [t (transient (sorted-map-by by-len)) i 0]
               (if (< i 26) (recur (assoc! t (nth srun i) i) (inc i)) t)))
        hits (loop [i 0 acc true]
               (if (< i 26)
                 (recur (inc i) (and acc
                                     (contains? sm (nth qrun i))
                                     (= i (get sm (nth qrun i)))))
                 acc))
        q27 (str (nth qrun 25) "q")]
    (is hits "every comparator-equal probe is found and returns the stored value")
    (is (not (contains? sm q27)) "a probe longer than every stored key is absent")
    (is (nil? (get sm q27)))))
