;; MEMCOST-DOM — what vs.dom's and vs.replicant's building blocks allocate, by vs.memstat laps: a write to a 500-node
;; mirror map, a push onto the op batch, a node record, 250 ops printed as one frame, and replicant rendering a
;; Veil-sized tree (the first render, the same tree rebuilt, one line's text changed) into the shadow document.
;;
;;   vs/bin/vs compile vs/bench/memcost/dombench.vs -o /tmp/dombench.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env VS_DOM=1 \
;;     --dir .::/ /tmp/dombench.wasm | grep -a '^BENCH'
;;
;; (VS_DOM=1: vs.dom batches its ops, as with a page; flush! prints them as _vsdom frames, filtered out above.)
;;
;; MEASURED 2026-10-17 (ET) on the landed core 35bf6049b:
;;   mirror write (500-entry map, one record's :parent)   34,298 B a write
;;   batch push (vector conj of a 4-item op)              31,622 B a push (27 KB of it freed: 4.5 KB kept)
;;   node record (11-key map)                            138,855 B a record
;;   250 ops printed as one frame                          8.6 MB
;;   hiccup build (21 lines + 30 tree items)               282 KB
;;   render, first (186 nodes)                           157.7 MB (78.8 MB freed)
;;   render, the same tree rebuilt                         5.5 MB
;;   render, one line's text changed                      15.8 MB (two DOM ops)
;; So vs.dom's own bookkeeping is small next to replicant's reconcile, whose cost is the maps it builds per node.
(ns dombench
  (:require [vs.memstat :as m]
            [vs.dom :as dom]
            [vs.replicant :as r]
            [clojure.string :as str]))

(defn top [lap]
  (str/join " " (keep (fn [c] (let [n (- (nth lap c) (nth lap (+ 16 c)))] (when (pos? n) (str "c" c ":" n)))) (range 15))))
(defn report [what n lap]
  (let [[a f] (m/lap-bytes lap)]
    (println (str "BENCH " what " x" n ": " (quot a 1024) " KB alloc (" (quot a n) " B each), "
                  (quot f 1024) " KB freed; net blocks " (top lap)))))

;; a 500-entry map of 11-key node records, written one entry at a time (vs.dom's -nodes)
(defn blank [id] {:id id :kind :element :tag "DIV" :ns nil :attrs [["class" "x"]] :props {} :style [] :children []
                  :parent 6 :text nil})
(def mirror (atom (into {} (map (fn [i] [i (blank i)]) (range 500)))))
(m/lap!)
(dotimes [i 200] (swap! mirror (fn [mm] (assoc mm (+ 100 i) (assoc (get mm (+ 100 i)) :parent 7)))))
(report "mirror write (500-entry map, one record's :parent)" 200 (m/lap!))

;; a growing op batch (vs.dom's -batch)
(def batch (atom []))
(m/lap!)
(dotimes [i 200] (swap! batch conj ["at" i "class" "veil-line"]))
(report "batch push (vector conj of a 4-item op)" 200 (m/lap!))

(m/lap!)
(def recs (doall (map blank (range 200))))
(report "node record (11-key map)" 200 (m/lap!))

(m/lap!)
(def frame (pr-str (vec (take 250 (repeat ["at" 123 "class" "veil-line"])))))
(report "250 ops printed as one frame" 1 (m/lap!))

;; replicant: a Veil-sized tree into the shadow document
(defn line [i text] [:div {:class "veil-line" :data-testid (str "line-" i) :data-line i}
                     [:span {:class "tok"} text]])
(defn tree [lines]
  [:div {:class "app"}
   [:div {:class "titlebar"} [:span "project"] [:span "core.vs"]]
   [:div {:class "sidebar"} (for [i (range 30)] [:div {:class "item" :key i} (str "file-" i)])]
   [:div {:class "editor"}
    [:div {:class "gutter"} (for [i (range (count lines))] [:div {:class "ln" :key i} (str (inc i))])]
    [:div {:class "content" :contenteditable "true"} (map-indexed (fn [i t] (line (inc i) t)) lines)]]
   [:div {:class "status"} [:span "Ln 1, Col 1"] [:span "21 lines"]]])
(def lines0 (vec (map (fn [i] (str "(defn f" i " [x] (+ x " i "))")) (range 21))))
(def el (dom/handle 6))
(m/lap!)
(def t0 (tree lines0))
(report "hiccup build (21 lines + 30 tree items)" 1 (m/lap!))
(r/render el t0)
(report "render, first" 1 (m/lap!))
(r/render el (tree lines0))
(report "render, same tree rebuilt" 1 (m/lap!))
(r/render el (tree (assoc lines0 5 "(defn changed [x] x)")))
(report "render, one line's text changed" 1 (m/lap!))
(println "BENCH mirror nodes" (count @dom/-nodes))
(dom/flush!)
(report "flush of the batch" 1 (m/lap!))
