;; MEMCOST-OPCOST — the bytes one operation allocates, and how many of them it leaves allocated, measured with
;; vs.memstat's laps (the kernel's per-class alloc/free tracking) over 200 repetitions of each.
;;
;;   vs/bin/vs compile vs/bench/memcost/opcost.vs -o /tmp/opcost.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ /tmp/opcost.wasm
;;
;; A compiled program frees only what an atom's write replaces (vs/docs/architecture.md, Memory), so what an
;; operation leaves allocated stays until the process ends. "kept" below is per call, the loop's own cost (the first
;; row: the reset! that holds the result) included.
;;
;; MEASURED 2026-10-17 (ET) on the landed core 35bf6049b, alloc / kept per call:
;;   nothing (the loop)         1,888 /    160      {} empty map                5,792 /  2,464
;;   (+ i 100000)               1,888 /    160      {:a i}                     15,776 /  4,800
;;   (str "a" i)                2,353 /    369      4-key map literal          49,696 / 15,776
;;   [] empty vector            2,720 /    992      8-key map literal         102,944 / 35,232
;;   [i]                        4,896 /  1,568      9-key map literal         116,512 / 39,552
;;   [i i i i]                 12,128 /  4,000      (assoc m11 :parent i)       9,787 /  3,917
;;   (conj v32 i)               5,184 /  1,568      (get m11 :tag)              2,688 /    320
;;   (mapv inc [1 2 3])        20,160 /  7,968      (assoc big 7 i), 500 keys  28,604 / 21,111
;;   (swap! a assoc :k i)      10,115 /  2,453      (update big 7 inc)         29,472 / 21,440
;; and an 8-key map by every constructor (the result itself: one root and one 8-child node, ~2.7 KB):
;;   literal 102,912 / 35,200 · hash-map 92,817 / 37,521 · array-map 183,200 / 79,648 · zipmap 60,064 / 21,280
;;   into {} 130,880 / 47,808 · transient assoc! x8 49,470 / 18,886 · (vector i i i i) 17,696 / 8,416
;; The map is built one key at a time and every outgrown version stays: a HAMT node grows by copying into the next
;; size class (288 -> 576 -> 832 -> 1,088 -> 1,600 -> 2,112 B, alloc.vs) and the copy it replaced is never freed.
(ns opcost
  (:require [vs.memstat :as m]
            [clojure.string :as str]))

(defn top [lap]
  (str/join " " (keep (fn [c] (let [n (- (nth lap c) (nth lap (+ 16 c)))] (when (pos? n) (str "c" c ":" n)))) (range 15))))
(def sink (atom nil))
(defn cost [what f]
  (m/lap!)
  (dotimes [i 200] (reset! sink (f i)))
  (let [lap (m/lap!) [a fr] (m/lap-bytes lap)]
    (println (str "OPCOST " what ": " (quot a 200) " B alloc, " (quot (- a fr) 200) " B kept a call; net blocks/200: " (top lap)))))

(def m11 {:id 1 :kind :element :tag "DIV" :ns nil :attrs [] :props {} :style [] :children [] :parent 6 :text nil})
(def v32 (vec (range 32)))
(def big (into {} (map (fn [i] [i i]) (range 500))))

(cost "nothing (the loop and the reset!)" (fn [i] nil))
(cost "boxed int (+ i 100000)" (fn [i] (+ i 100000)))
(cost "(str \"a\" i)" (fn [i] (str "a" i)))
(cost "[] empty vector" (fn [i] []))
(cost "[i] one-item vector" (fn [i] [i]))
(cost "[i i i i] four-item vector" (fn [i] [i i i i]))
(cost "(vector i i i i)" (fn [i] (vector i i i i)))
(cost "transient conj! x4" (fn [i] (persistent! (-> (transient []) (conj! i) (conj! i) (conj! i) (conj! i)))))
(cost "(conj v32 i)" (fn [i] (conj v32 i)))
(cost "{} empty map" (fn [i] {}))
(cost "{:a i} one-key map" (fn [i] {:a i}))
(cost "{:a i :b i :c i :d i} four-key map" (fn [i] {:a i :b i :c i :d i}))
(cost "8-key map literal" (fn [i] {:a i :b i :c i :d i :e i :f i :g i :h i}))
(cost "9-key map literal" (fn [i] {:a i :b i :c i :d i :e i :f i :g i :h i :j i}))
(cost "(hash-map ...) 8 keys" (fn [i] (hash-map :a i :b i :c i :d i :e i :f i :g i :h i)))
(cost "(array-map ...) 8 keys" (fn [i] (array-map :a i :b i :c i :d i :e i :f i :g i :h i)))
(cost "(zipmap ks vs) 8 keys" (let [ks [:a :b :c :d :e :f :g :h]] (fn [i] (zipmap ks (repeat 8 i)))))
(cost "(into {} pairs) 8 keys" (fn [i] (into {} [[:a i] [:b i] [:c i] [:d i] [:e i] [:f i] [:g i] [:h i]])))
(cost "transient assoc! x8" (fn [i] (persistent! (-> (transient {}) (assoc! :a i) (assoc! :b i) (assoc! :c i) (assoc! :d i) (assoc! :e i) (assoc! :f i) (assoc! :g i) (assoc! :h i)))))
(cost "(assoc m11 :parent i)" (fn [i] (assoc m11 :parent i)))
(cost "(get m11 :tag)" (fn [i] (get m11 :tag)))
(cost "(assoc big 7 i) on 500 entries" (fn [i] (assoc big 7 i)))
(cost "(update big 7 inc)" (fn [i] (update big 7 inc)))
(cost "(mapv inc [1 2 3])" (fn [i] (mapv inc [1 2 3])))
(cost "(swap! a assoc :k i) on a 4-key map atom" (let [a (atom {:a 1 :b 2 :c 3 :k 0})] (fn [i] (swap! a assoc :k i))))
