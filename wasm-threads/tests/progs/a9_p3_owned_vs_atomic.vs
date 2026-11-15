(ns a9-p3-owned-vs-atomic
  "L03 C38 (P3/P7), serial (run_serial, untransformed): 500,000
   alloc+free pairs of class 4 through the kernel loop row
   js/kr.alloc_free_pairs — first with the allocator id UNSET (fresh
   state: every page ATOMIC-ONLY, the shared protocol), then with the
   id set (OWNED-PLAIN pages, plain bit ops). Prints both times; the
   harness asserts owned/atomic <= 0.5. The unset phase runs first
   because the owned phase's pages are never served to the shared
   path, while the reverse order would leave owned pages behind."
  )
(let [t0 (System/nanoTime)
      _  (js/kr.alloc_free_pairs 4 500000)
      t1 (System/nanoTime)]
  (js/kr.alloc_set_thread_id 7)
  (let [t2 (System/nanoTime)
        _  (js/kr.alloc_free_pairs 4 500000)
        t3 (System/nanoTime)]
    (println "atomic-ms=" (/ (- t1 t0) 1000000.0)
             "owned-ms=" (/ (- t3 t2) 1000000.0))))
