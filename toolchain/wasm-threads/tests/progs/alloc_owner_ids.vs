(ns alloc-owner-ids
  "L02 C8: both mesh hosts publish every instance's allocator id (alloc_set_current_thread_id, raw host id in,
   the kernel adds 1: main 1, worker i -> i + 1 with workers numbered from 1), so the pages an instance owns
   carry it. Each future allocates 10,000 strings of 90 characters (24 B of header + 90 B of text = 114 B, the
   128-B class 3) on the worker that picks it up, and answers the PHV2_OWNER of the page holding the last
   one (vs.core/rt-kstat-page-owner, program_runtime.vs over kernel rt_kstat_page_owner). Run at 2 workers:
   the owners of the futures are a subset of #{2 3} (and, with 8 futures, both), and the main thread's own
   page owner is 1. Today every page is stamped 1 under the committed hosts (allocator audit: 160,000 blocks
   all on owner-1 pages). The harness (vs/wasm-threads/tests/run.py, L05) states the verdict; this program
   prints `owners=` and `main-owner=` lines."
  (:require [vs.thread :refer [thread-future thread-join]]))

(defn- probe []
  (loop [i 0 last nil]
    (if (< i 10000)
      (recur (inc i) (apply str (repeat 90 \x)))
      (vs.core/rt-kstat-page-owner last))))

(let [fs (mapv (fn [_] (thread-future probe)) (range 8))
      owners (sort (set (map thread-join fs)))]
  (println "owners=" (vec owners))
  (println "main-owner=" (probe)))
