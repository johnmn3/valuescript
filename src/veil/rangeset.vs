(ns veil.rangeset
  "Position-indexed decoration storage — RangeSet.
   Phase 4 of the Veil code editor." {:vs/lang true}
  (:require [veil.changeset :as cs]))

(def MAX_CHUNK 250)

(defn- make-chunk [from-arr to-arr vals max-pt]
  {:type :chunk
   :from-arr from-arr
   :to-arr to-arr
   :values vals
   :max-point max-pt})

(defn empty-range-set []
  {:type :range-set
   :chunk-pos []
   :chunks []
   :next-layer nil
   :max-point -1})

(defn range-set-empty? [rs]
  (and (empty? (:chunks rs))
       (or (nil? (:next-layer rs))
           (range-set-empty? (:next-layer rs)))))

(defn range-set-size [rs]
  (loop [i 0 total 0]
    (if (>= i (count (:chunks rs)))
      total
      (recur (inc i)
             (+ total (count (:from-arr (nth (:chunks rs) i))))))))

(defn- empty-bld []
  {:chunks [] :chunk-pos []
   :cur-from [] :cur-to [] :cur-vals [] :cur-base 0 :cur-max -1
   :overflow [] :max-pt -1 :last-to 0})

(defn- flush-bld [b]
  (if (empty? (:cur-from b))
    b
    (assoc b
      :chunks (conj (:chunks b)
                    (make-chunk (:cur-from b) (:cur-to b)
                                (:cur-vals b) (:cur-max b)))
      :chunk-pos (conj (:chunk-pos b) (:cur-base b))
      :cur-from [] :cur-to [] :cur-vals [] :cur-max -1)))

(defn- bld-add [b from to v]
  (let [pt (- to from)
        lt (:last-to b)]
    (if (and (pos? lt) (> lt from))
      (assoc b
        :overflow (conj (:overflow b) {:from from :to to :val v})
        :max-pt (max (:max-pt b) pt))
      (let [b2 (if (>= (count (:cur-from b)) MAX_CHUNK)
                 (flush-bld b)
                 b)
            base (if (empty? (:cur-from b2))
                   from
                   (:cur-base b2))]
        (assoc b2
          :cur-from (conj (:cur-from b2) (- from base))
          :cur-to (conj (:cur-to b2) (- to base))
          :cur-vals (conj (:cur-vals b2) v)
          :cur-base base
          :cur-max (max (:cur-max b2) pt)
          :max-pt (max (:max-pt b2) pt)
          :last-to (max (:last-to b2) to))))))

(defn- finish-bld [b]
  (let [b2 (flush-bld b)
        oflow (:overflow b2)
        next-layer
        (when (pos? (count oflow))
          (let [sorted (sort-by (fn [x] (:from x)) oflow)
                nb (loop [i 0 acc (empty-bld)]
                     (if (>= i (count sorted))
                       acc
                       (let [r (nth sorted i)]
                         (recur (inc i)
                                (bld-add acc
                                         (:from r) (:to r) (:val r))))))]
            (finish-bld nb)))]
    {:type :range-set
     :chunk-pos (:chunk-pos b2)
     :chunks (:chunks b2)
     :next-layer (when (and next-layer
                            (not (range-set-empty? next-layer)))
                   next-layer)
     :max-point (:max-pt b2)}))

(defn range-set-of [ranges]
  (let [b (loop [i 0 acc (empty-bld)]
            (if (>= i (count ranges))
              acc
              (let [r (nth ranges i)]
                (recur (inc i)
                       (bld-add acc (:from r) (:to r) (:val r))))))]
    (finish-bld b)))

(defn range-set-builder []
  (atom (empty-bld)))

(defn builder-add! [b from to v]
  (swap! b (fn [s] (bld-add s from to v))))

(defn builder-finish [b]
  (let [st (swap! b (fn [s] s))]
    (finish-bld st)))

(defn range-set-map [rs changes]
  (if (range-set-empty? rs)
    rs
    (let [mapped
          (loop [ci 0 acc []]
            (if (>= ci (count (:chunks rs)))
              acc
              (let [base (nth (:chunk-pos rs) ci)
                    chunk (nth (:chunks rs) ci)
                    fa (:from-arr chunk)
                    ta (:to-arr chunk)
                    vs (:values chunk)
                    new-acc
                    (loop [ri 0 acc2 acc]
                      (if (>= ri (count fa))
                        acc2
                        (let [of (+ base (nth fa ri))
                              ot (+ base (nth ta ri))
                              nf (cs/map-pos changes of 1)
                              nt (if (= of ot)
                                   (cs/map-pos changes ot 1)
                                   (cs/map-pos changes ot -1))]
                          (if (or (and (= of ot) (<= nf nt))
                                     (and (not= of ot) (< nf nt)))
                            (recur (inc ri)
                                   (conj acc2 {:from nf :to nt :val (nth vs ri)}))
                            (recur (inc ri) acc2)))))]
                (recur (inc ci) new-acc))))
          sorted (sort-by (fn [x] (:from x)) mapped)
          base-rs (range-set-of sorted)
          next-mapped (when (:next-layer rs)
                        (range-set-map (:next-layer rs) changes))]
      (if next-mapped
        (assoc base-rs :next-layer next-mapped)
        base-rs))))

(defn range-set-spans [rs vf vt observer]
  (when (not (range-set-empty? rs))
    (loop [ci 0]
      (when (< ci (count (:chunks rs)))
        (let [base (nth (:chunk-pos rs) ci)
              chunk (nth (:chunks rs) ci)
              fa (:from-arr chunk)
              ta (:to-arr chunk)
              vs (:values chunk)]
          (loop [ri 0]
            (when (< ri (count fa))
              (let [rf (+ base (nth fa ri))
                    rt (+ base (nth ta ri))]
                (when (and (< rf vt) (> rt vf))
                  (observer rf rt (nth vs ri))))
              (recur (inc ri)))))
        (recur (inc ci))))
    (when (:next-layer rs)
      (range-set-spans (:next-layer rs) vf vt observer))))

(defn range-set-eq? [a b]
  (and
    (= (:chunk-pos a) (:chunk-pos b))
    (let [ca (:chunks a)
          cb (:chunks b)]
      (and
        (= (count ca) (count cb))
        (loop [i 0]
          (if (>= i (count ca))
            true
            (let [x (nth ca i)
                  y (nth cb i)]
              (if (and (= (:from-arr x) (:from-arr y))
                       (= (:to-arr x) (:to-arr y))
                       (= (:values x) (:values y)))
                (recur (inc i))
                false))))))
    (cond
      (and (nil? (:next-layer a)) (nil? (:next-layer b))) true
      (or (nil? (:next-layer a)) (nil? (:next-layer b))) false
      :else (range-set-eq? (:next-layer a) (:next-layer b)))))

(defn range-set-compare [old-rs new-rs changes observer]
  (let [old-mapped (range-set-map old-rs changes)
        old-acc (atom [])
        new-acc (atom [])]
    (range-set-spans old-mapped 0 999999
      (fn [f t v] (swap! old-acc (fn [a] (conj a {:from f :to t :val v})))))
    (range-set-spans new-rs 0 999999
      (fn [f t v] (swap! new-acc (fn [a] (conj a {:from f :to t :val v})))))
    (let [ors (swap! old-acc (fn [s] s))
          nrs (swap! new-acc (fn [s] s))]
      (when (not= ors nrs)
        (loop [i 0]
          (when (< i (count ors))
            (let [r (nth ors i)]
              (observer (:from r) (:to r) (:val r) nil))
            (recur (inc i))))
        (loop [i 0]
          (when (< i (count nrs))
            (let [r (nth nrs i)]
              (observer (:from r) (:to r) nil (:val r)))
            (recur (inc i))))))))
