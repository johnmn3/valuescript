(ns museum.view-csv-project-typed)
;; THE VIEW TYPE, generated — perf-C (2026-12-01). The cursor contract of a row type, generated from its declaration:
;;   (defview T {:sep B :end B} [field kind …])   kind :run (a byte run, never a string) | :long | :cents (a long written d.cc)
;;   (defpipe name In Out :where <test over In's fields> :select [<one form an Out field, over In's fields>])
;; defpipe answers ONE typed loop over longs — In's ROW READER (the fields found in place at the cursor, held in the
;; loop's locals), its STRIDE (the row's end byte), the test, and Out's ROW WRITER (the fields' bytes written straight into
;; the output window) — the shape bench/perfc/view-spike/view_csv_project.vs wrote by hand. No row value is ever built.
;; (name ib ob lim) reads the rows whole in ib's first lim bytes and answers rows * 65536 + the bytes written at ob.
(def view-schemas (atom {}))
(defmacro defview [nm opts fields]
  (swap! view-schemas assoc (name nm) {:sep (:sep opts) :end (:end opts) :fields (vec (map vec (partition 2 fields)))})
  (list 'def nm (name nm)))
(defn vw-s [f] (symbol (str (name f) "--s")))
(defn vw-e [f] (symbol (str (name f) "--e")))
(defn vw-nest [pairs else] (reduce (fn [acc pr] (list 'if (first pr) (second pr) acc)) else (reverse pairs)))
(defn vw-put [ob o d b] (list 'mmap/u8! (if (= d 0) (list '+ ob o) (list '+ ob (list '+ o d))) b))
(defn vw-gen [nm in out where select]
  (let [P 'vw--p O 'vw--o ROWS 'vw--rows FLD 'vw--fld M 'vw--m K 'vw--k V 'vw--v DV 'vw--dv IB 'vw--ib OB 'vw--ob LIM 'vw--lim B 'vw--b
        fields (:fields in) n (count fields)
        fv (vec (mapcat (fn [fk] (if (= (second fk) :run) [(vw-s (first fk)) (vw-e (first fk))] [(first fk)])) fields))
        vars (vec (concat [P O ROWS FLD M K V DV] fv))
        rc (fn [ov] (cons 'recur (map (fn [x] (get ov x x)) vars)))
        f0 (first fields) fl (last fields)
        reset (reduce (fn [m fk] (if (= (second fk) :run) (assoc m (vw-s (first fk)) 0 (vw-e (first fk)) 0) (assoc m (first fk) 0))) {} fields)
        ofields (:fields out) no (count ofields)
        steps (vec (map (fn [i] [(second (nth ofields i)) (nth select i) (if (= i (dec no)) (:end out) (:sep out))]) (range no)))
        starts (vec (reductions + 1 (map (fn [s] (if (= (first s) :run) 1 2)) steps)))
        entry (fn [i start]
                (if (= i no)
                  (merge reset {M 0 FLD 0 K 0 V 0 DV 1} (if (= (second f0) :run) {(vw-s (first f0)) start} {}))
                  (let [s (nth steps i) k (first s) e (second s)]
                    (cond (= k :run) {M (nth starts i) K (vw-s e)}
                          (= k :long) {M (nth starts i) V e DV 1}
                          :else {M (nth starts i) V (list 'quot e 100) K (list 'rem e 100) DV 1}))))
        close-last (if (= (second fl) :run) {(vw-e (first fl)) P} {})
        on-sep (vw-nest (map (fn [i] (let [a (nth fields i) b (nth fields (inc i))]
                                       [(list '= FLD i)
                                        (rc (merge {P (list 'inc P) FLD (inc i)}
                                                   (if (= (second a) :run) {(vw-e (first a)) P} {})
                                                   (if (= (second b) :run) {(vw-s (first b)) (list 'inc P)} {})))]))
                                (range (dec n)))
                           (rc {P (list 'inc P) FLD (list 'inc FLD)}))
        on-end (let [keep (rc (merge {P (list 'inc P) ROWS (list 'inc ROWS)} close-last (entry 0 nil)))
                     drop (rc (merge (entry no (list 'inc P)) {P (list 'inc P) ROWS (list 'inc ROWS)}))]
                 (if (nil? where) keep (list 'if where keep drop)))
        on-byte (vw-nest (keep (fn [i] (let [a (nth fields i)]
                                         (if (= (second a) :run)
                                           nil
                                           [(list '= FLD i) (rc {P (list 'inc P) (first a) (list '+ (list '* (first a) 10) (list '- B 48))})])))
                               (range n))
                         (rc {P (list 'inc P)}))
        scan (list 'if (list '< P LIM)
                   (list 'let [B (list 'mmap/u8 (list '+ IB P))]
                         (list 'if (list '= B (:sep in)) on-sep (list 'if (list '= B (:end in)) on-end on-byte)))
                   (list '+ (list '* ROWS 65536) O))
        digits (fn [done] (list 'if (list '> DV 0)
                                (list 'do (vw-put OB O 0 (list '+ 48 (list 'quot V DV)))
                                      (rc {O (list 'inc O) V (list 'rem V DV) DV (list 'quot DV 10)}))
                                done))
        modes (vec (mapcat (fn [i]
                             (let [s (nth steps i) k (first s) t (nth s 2) m0 (nth starts i) nx (entry (inc i) P)]
                               (if (= k :run)
                                 [[(list '= M m0)
                                   (list 'if (list '< K (vw-e (second s)))
                                         (list 'do (vw-put OB O 0 (list 'mmap/u8 (list '+ IB K))) (rc {O (list 'inc O) K (list 'inc K)}))
                                         (list 'do (vw-put OB O 0 t) (rc (merge {O (list 'inc O)} nx))))]]
                                 [[(list '= M m0)
                                   (list 'if (list '< (list 'quot V DV) 10) (rc {M (inc m0)}) (rc {DV (list '* DV 10)}))]
                                  [(list '= M (inc m0))
                                   (digits (if (= k :long)
                                             (list 'do (vw-put OB O 0 t) (rc (merge {O (list 'inc O)} nx)))
                                             (list 'do (vw-put OB O 0 46)
                                                   (vw-put OB O 1 (list '+ 48 (list 'quot K 10)))
                                                   (vw-put OB O 2 (list '+ 48 (list 'rem K 10)))
                                                   (vw-put OB O 3 t)
                                                   (rc (merge {O (list '+ O 4)} nx)))))]])))
                           (range no)))
        body (vw-nest (cons [(list '= M 0) scan] (butlast modes)) (second (last modes)))
        inits (vec (mapcat (fn [x] [x (if (= x DV) 1 0)]) vars))]
    (list 'defn nm ['vw--ib0 'vw--ob0 LIM]
          (list 'let [IB (list 'long 'vw--ib0) OB (list 'long 'vw--ob0)]
                (list 'loop inits body)))))
(defmacro defpipe [nm in out & kvs]
  (let [o (apply hash-map kvs) s (deref view-schemas)]
    (vw-gen nm (get s (name in)) (get s (name out)) (:where o) (:select o))))

;; THE WINDOWED RUN (the type's chunk rule for a file: a window of whole rows): scan is a defpipe's loop
(def IB (mmap/reserve! 65536))
(def OB (mmap/reserve! 65536))
(def CHUNK 30000)
(defn last-row-end [n endb]
  (let [ib (long IB)] (loop [k (dec n)] (if (< k 0) 0 (if (= (mmap/u8 (+ ib k)) endb) (inc k) (recur (dec k)))))))
(defn view-file-run [scan endb in out]
  (let [fd (wasi/open in) ib (long IB) ob (long OB)]
    (wasi/path-write out "" 0)
    (loop [pos 0 rows 0]
      (let [got (long (wasi/pread! fd pos ib CHUNK))]
        (if (<= got 0)
          (do (wasi/close fd) rows)
          (let [end (last-row-end got endb)
                tail? (if (= end 0) true (if (< got CHUNK) (< end got) false))
                lim (if tail? (do (mmap/u8! (+ ib got) endb) (inc got)) end)
                r (scan IB OB lim)
                o (bit-and r 65535)]
            (if (> o 0) (wasi/path-write out (mmap/bytes ob o) 1) nil)
            (recur (+ pos (if tail? got end)) (+ rows (bit-shift-right r 16)))))))))

;; ── the museum's c02 csv_project, written with the types ──
(defview Sale {:sep 44 :end 10} [region :run product :run qty :long cents :long])
(defview Line {:sep 9 :end 10} [product :run region :run total :cents])
(defpipe project Sale Line :where (> qty 6) :select [product region (* qty cents)])

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))
(let [[in out] *command-line-args*
      [units allocs ns] (measure #(view-file-run project 10 in out))]
  (println "rows" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
