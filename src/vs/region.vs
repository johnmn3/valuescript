(ns vs.region
  "vs.region — memory regions, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1, row L3):
     eve.region's regions — (make-heap-region n) (open-mmap-region …) — eve.mem's IMemRegion over the program's own
     linear memory, the regions eve's atoms and slabs live in on every host;
     and what vs.mmap offered: a file's pages mapped into the program's memory through the embedder's doorbell
     (map-file!, reserve!, sync!, flock!, evict!, the resident set, page windows …).
   eve.region is built on vs.base.region (was vs.mmap); a program names this namespace, never either of them."
  (:require [vs.base.region :as b]
            [eve.region :as e]))

;; eve.region
(def make-heap-region e/make-heap-region)
(def open-mmap-region e/open-mmap-region)
(def lustre-region? e/lustre-region?)

;; what vs.mmap offered, through the base
(defn reserve! [n] (b/reserve! n))
(defn map-file! ([path window-bytes] (b/map-file! path window-bytes)) ([path window-bytes opts] (b/map-file! path window-bytes opts)))
(defn try-map-file! [path window-bytes opts] (b/try-map-file! path window-bytes opts))
(defn extend-file! [w size] (b/extend-file! w size))
(defn file-size [w] (b/file-size w))
(defn unmap! [w] (b/unmap! w))
(defn sync! [addr len] (b/sync! addr len))
(defn flock! [addr off len] (b/flock! addr off len))
(defn funlock! [addr off len] (b/funlock! addr off len))
(defn truncate! [w size] (b/truncate! w size))
(defn scratch! [n] (b/scratch! n))
(defn claimed-regions [] (b/claimed-regions))
(defn slab-file-backed? [] (b/slab-file-backed?))
(defn evict! [addr len] (b/evict! addr len))
(defn resident-bitmap [n] (b/resident-bitmap n))
(defn resident-scan [n f] (b/resident-scan n f))
(defn resident? [rb k] (b/resident? rb k))
(defn resident-regions [n] (b/resident-regions n))
(defn page-window! ([] (b/page-window!)) ([n] (b/page-window! n)))
(defn map-page! [addr k] (b/map-page! addr k))
(defn map-value-page! [addr k] (b/map-value-page! addr k))
(defn tier-counts [] (b/tier-counts))
