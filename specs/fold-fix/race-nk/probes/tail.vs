
(def __tl (atom []))
(defn __mark [tag i] (swap! __tl conj [tag i (System/nanoTime)]) nil)
(def P-kmul (atom 2))
(def P-bs (atom 8388608))
(def P-map (atom 0))

(defn __row-map-pscr [w m0]
  (let [tb (+ w 128) ents (+ w (mmap/i64 (+ w 40))) names (+ w (mmap/i64 (+ w 48))) n (mmap/i64 (+ w 16))
        tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)]
    (if (= tab 0)
      (__row-map w m0)
      (let [r (loop [j 0]
                (if (< j n)
                  (let [s (+ tb (* 32 (mmap/i32 (+ ents (* 4 j)))))
                        a (vs.ThreadUnsafePscr/add-row! tab (mmap/bytes (+ names (mmap/i32 (+ s 20))) (mmap/i32 (+ s 16)))
                                                        (mmap/i32 (+ s 4)) (mmap/i64 (+ s 24)) (mmap/i32 (+ s 8)) (mmap/i32 (+ s 12)) 0 0 0)]
                    (if (= a 0) (recur (inc j)) 2))
                  0))]
        (if (= r 0)
          (vs.ThreadUnsafePscr/finish! tab 2)
          (do (vs.ThreadUnsafePscr/close! tab) (__row-map w m0)))))))

(defn __row-try [fr m0 kb]
  (__mark :try0 0)
  (let [nw (vs.core/prog--available-processors--0) k0 (if (< nw 2) 1 (* (deref P-kmul) nw)) bs (max 262144 (min (deref P-bs) (quot 268435456 k0)))
        w0 (__row-take kb bs) fd (vs.core/fr-open-stamped fr) e (__row-tail fd (wasi/file-size fd) w0)]
    (wasi/close fd) (__row-give w0)
    (__mark :tail 0)
    (if (< e 1) -1
      (let [k (if (< e (* k0 65536)) 1 k0)
            idxs (loop [i 0 v []] (if (< i k) (recur (inc i) (conj v i)) v))
            rs (vs.core/prog--thread-pmap-chunks--2
                 (fn [i] (__mark :u0 i)
                   (let [w (__row-take kb bs) _ (__mark :utook i) c (__row-unit fr e i k w)] (__mark :u1 i) (if (= c 0) w (do (__row-give w) c)))) idxs)
            _ (__mark :joined k)
            worst (loop [j 0 b 0] (if (< j k) (let [x (nth rs j)] (recur (inc j) (if (< x 0) (if (= x -1) -1 (if (= b -1) -1 -2)) b))) b))]
        (if (< worst 0)
          (do (loop [j 0] (if (< j k) (do (if (< 0 (nth rs j)) (__row-give (nth rs j)) nil) (recur (inc j))) nil)) worst)
          (let [dst (nth rs 0)
                mc (loop [j 1] (if (< j k) (let [c (__row-merge dst (nth rs j))] (if (< c 0) c (recur (inc j)))) 0))
                _ (__mark :merged 0)
                out (if (< mc 0) mc (if (= (deref P-map) 1) (if (= 0 (count m0)) (__row-map-pscr dst m0) (__row-map dst m0)) (__row-map dst m0)))]
            (__mark :mapped 0)
            (loop [j 0] (if (< j k) (do (__row-give (nth rs j)) (recur (inc j))) nil))
            (__mark :given 0)
            out))))))
