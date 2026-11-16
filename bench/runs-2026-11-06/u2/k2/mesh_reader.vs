;; mesh_reader.vs — K2 fixture (e)3: a reader on ANOTHER WORKER under vs-mesh holds the array across a future's unit
;; and reads every slot after it. Prints three lines: [overlapped? held-ok? slots-ok?], :w, true.
;; Under vs-mesh K2's narrowing is OFF (design.md §2 P4: the gate cell is set once a worker publishes an allocator id
;; >= 2, alloc.vs:3460-3466), so every overwrite below releases into the run's scope exactly as today — this fixture
;; pins that the mesh keeps today's answer. It is also the shape a naive unit-root release would break: the writer's
;; unit frees "main-slot-0" at its end while the reader's frame (another thread, no count, no pin) still holds it.
;; Run (the mesh host check-scaling uses, scripts/check-scaling:31-32, 39):
;;   vs compile mesh_reader.vs -o m.wasm && python3 wasm-threads/transform.py m.wasm m.names m.threads.wasm \
;;     && python3 term/hosts/wasmtime/vs-mesh m.threads.wasm --workers 3
;; `overlapped?` is true when the reader read slot 0 while the writer's future was not yet done and then saw it done:
;; x was held across the writer's unit end. False means the futures did not overlap (the run is inconclusive for the
;; overlap, never wrong).
(defn fill! [a tag] (dotimes [j (alength a)] (aset a j (str tag "-slot-" j))) a)
(defn churn [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (str "churn-slot-" i)) x)))
(defn slots-ok? [a tag] (every? true? (map (fn [j] (= (aget a j) (str tag "-slot-" j))) (range (alength a)))))

(def a (fill! (object-array 100) "main"))
(def writer (future (dotimes [_ 200] (fill! a "w1")) (churn 2000) :w))
(def reader (future (let [pre (realized? writer)
                          x (aget a 0)
                          t0 (System/currentTimeMillis)
                          seen (loop [] (if (realized? writer) true
                                          (if (> (- (System/currentTimeMillis) t0) 20000) false (recur))))]
                      (churn 2000)
                      [(and (not pre) seen) (contains? #{"main-slot-0" "w1-slot-0"} x) (slots-ok? a "w1")])))
(println @reader)
(println @writer)
(println (slots-ok? a "w1"))
