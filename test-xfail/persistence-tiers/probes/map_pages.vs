(ns map-pages (:require [vs.mmap :as mmap]))
;; N-E (L14 unit 7 round 3): how many pages does the C16 / C17 drivers' 10,000-entry map span? Its regions as the builder
;; claims them (test-browser/persistence_page.vs, test-hosts/workerd/progs/do_pages.vs build `(zipmap (range 10000) (map want
;; (range 10000)))`, want = 7 i): each 1 MiB region of the slab is one page of the exported map. The 64-page legs of both
;; drivers are exercised only by a map past 64 pages. usage: run.py map_pages.vs
(defn- want [i] (* 7 i))
(let [c0 (mmap/claimed-regions)
      m (zipmap (range 10000) (map want (range 10000)))
      c1 (mmap/claimed-regions)]
  (println (str "map-pages:" (count m) " entries, regions claimed by building it: " (- c1 c0))))
