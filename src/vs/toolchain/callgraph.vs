(ns vs.toolchain.callgraph
  "vs.toolchain.callgraph — THE LINK's by-name trampolines and the call graph, over vs.toolchain.wasm's reader
   (vs/toolchain/README.md, \"The call graph\").

   The trampolines' two layouts (`arms`: $lk_trampfill's linear arms; `buckets`: $lk_bkbody's content buckets;
   `trampoline` reads whichever applies), `live-arms` (the shadowing rule), `call-graph` (a trampoline counts its live
   arms only), `roots` and `reach`. Malformed input is refused with the reader's ex-info naming the defect. The call
   graph is int arrays: a link's trampolines hold thousands of arms, and every persistent conj / assoc costs kilobytes
   on the compiled path (vs/toolchain/README.md, \"Memory\"). Solution code (rule 16): no host interop."
  (:require [clojure.string :as str]
            [vs.toolchain.wasm :as wasm]))

;; ── THE LINK's by-name trampolines ──────────────────────────────────────────────────────────────────────

(defn- arm-at
  "the arm at p (`local.get 0 · i32.const k | global.get g · i32.eq · if` … `end`) -> [arm offset-after], or nil when p
   starts no arm. An arm is {:operand [:const k] | [:global g] :kind :ret | :throw | :remap :target :calls}"
  [s p e f]
  (when (and (< (+ p 3) e) (= (.charCodeAt s p) 0x20) (= (.charCodeAt s (+ p 1)) 0)
             (or (= (.charCodeAt s (+ p 2)) 0x41) (= (.charCodeAt s (+ p 2)) 0x23)))
    (let [c? (= (.charCodeAt s (+ p 2)) 0x41)
          opnd (if c? [:const (wasm/sleb s (+ p 3))] [:global (wasm/uleb s (+ p 3))])
          q (wasm/leb-end s (+ p 3))]
      (when (and (<= (+ q 3) (.-length s))
                 (= (.charCodeAt s q) 0x46) (= (.charCodeAt s (+ q 1)) 0x04) (= (.charCodeAt s (+ q 2)) 0x40))
        (loop [q (+ q 3) calls [] ret false thr false remap nil last41 nil]
          (let [op (.charCodeAt s q)]
            (case op
              0x20 (recur (wasm/leb-end s (+ q 1)) calls ret thr remap last41)
              0x21 (if (not= 0 (wasm/uleb s (+ q 1)))
                     (wasm/refuse (str "arm local.set " (wasm/uleb s (+ q 1)) " at " (wasm/leb-end s (+ q 1)) " in function " f) {})
                     (recur (wasm/leb-end s (+ q 1)) calls ret thr last41 last41))
              0x41 (recur (wasm/leb-end s (+ q 1)) calls ret thr remap (wasm/sleb s (+ q 1)))
              0x23 (recur (wasm/leb-end s (+ q 1)) calls ret thr remap nil)
              0x10 (recur (wasm/leb-end s (+ q 1)) (conj calls [0x10 (wasm/uleb s (+ q 1))]) ret thr remap last41)
              0x0f (recur (+ q 1) calls true thr remap last41)
              0x08 (recur (wasm/leb-end s (+ q 1)) calls ret true remap last41)
              0x0b (let [q (+ q 1)]
                     (cond ret [{:operand opnd :kind :ret :target (if (seq calls) (second (peek calls)) nil) :calls calls} q]
                           thr [{:operand opnd :kind :throw :target nil :calls calls} q]
                           (and (some? remap) (empty? calls)) [{:operand opnd :kind :remap :target remap :calls calls} q]
                           :else (wasm/refuse (str "arm at " p " in function " f ": neither returns, throws nor remaps") {})))
              (wasm/refuse (str "arm opcode " op " at " q " in function " f) {}))))))))

(defn arms
  "a trampoline's arms in the LINEAR layout ($lk_trampfill) -> [arms, the offset where the tail begins] — the tail is
   the dispatcher call and the `end`"
  [m f]
  (let [s (:bytes m) e (wasm/body-end m f)]
    (loop [p (wasm/code-start m f) out []]
      (if-let [[a q] (arm-at s p e f)] (recur q (conj out a)) [out p]))))

(defn buckets
  "a trampoline in the CONTENT-BUCKETED layout ($lk_bkbody) -> [the arms of each used bucket, the offset where the tail
   begins, the prologue's calls], or nil when the body is not that layout — read strictly: an operand in two buckets,
   a br_table label outside the used buckets, a `br` that does not leave to $tail are not that layout"
  [m f]
  (let [s (:bytes m) p (wasm/code-start m f) e (wasm/body-end m f)]
    (when (and (= (.charCodeAt s p) 0x02) (= (.charCodeAt s (+ p 1)) 0x40))
      (let [pro (loop [q (+ p 2) depth 1 seq-ops [] pre []]
                  (if (and (< q e) (not= (.charCodeAt s q) 0x0e))
                    (let [op (.charCodeAt s q)
                          q2 (if (or (= op 0x10) (= op 0x12) (= op 0xd2)) (wasm/leb-end s (+ q 1)) (wasm/instr-end s q))
                          pre (if (or (= op 0x10) (= op 0x12) (= op 0xd2)) (conj pre [op (wasm/uleb s (+ q 1))]) pre)]
                      (cond (< q2 0) nil
                            (or (= op 0x02) (= op 0x03) (= op 0x04) (= op 0x06) (= op 0x1f))
                            (recur q2 (+ depth 1) (conj seq-ops [op q]) pre)
                            (= op 0x0b) (if (< (- depth 1) 1) nil (recur q2 (- depth 1) (conj seq-ops [op q]) pre))
                            :else (recur q2 depth (conj seq-ops [op q]) pre)))
                    [q depth seq-ops pre]))]
        (when pro
          (let [[q depth seq-ops pre] pro nu (- depth 1) ns (count seq-ops)]
            (when (and (< q e) (>= nu 1) (>= ns (+ nu 1)) (= (first (nth seq-ops (- ns 1))) 0x20)
                       (every? (fn [i] (let [x (second (nth seq-ops i))]
                                         (and (= (.charCodeAt s x) 0x02) (= (.charCodeAt s (+ x 1)) 0x40))))
                               (range (- ns 1 nu) (- ns 1))))
              (let [nb (wasm/uleb s (+ q 1))
                    [labels q] (loop [i 0 q (wasm/leb-end s (+ q 1)) out []]
                                 (if (< i nb) (recur (+ i 1) (wasm/leb-end s q) (conj out (wasm/uleb s q))) [out q]))
                    dflt (wasm/uleb s q) q (wasm/leb-end s q)
                    low (into #{} (filter (fn [x] (< x nu)) labels))]
                (when (and (= dflt nu) (every? (fn [x] (<= x nu)) labels)
                           (= (count low) nu) (every? (fn [x] (contains? low x)) (range nu)))
                  (loop [r 0 q q groups [] home {}]
                    (if (< r nu)
                      (when (and (< q e) (= (.charCodeAt s q) 0x0b))
                        (let [g (loop [q (+ q 1) grp [] home home]
                                  (if (and (< q e) (not= (.charCodeAt s q) 0x0c))
                                    (when-let [[a q2] (arm-at s q e f)]
                                      (let [h (get home (:operand a) r)]
                                        (when (= h r) (recur q2 (conj grp a) (assoc home (:operand a) r)))))
                                    [q grp home]))]
                          (when g
                            (let [[q grp home] g]
                              (when (and (< q e) (= (wasm/uleb s (+ q 1)) (- nu r 1)) (seq grp))
                                (recur (+ r 1) (wasm/leb-end s (+ q 1)) (conj groups grp) home))))))
                      (when (and (< q e) (= (.charCodeAt s q) 0x0b))
                        [groups (+ q 1) pre]))))))))))))

(defn live-arms
  "the arms that can run -> [live arms, the number shadowed]. An arm that ends the call (it returns, or throws the
   name) on operand X shadows every later arm on X — unless a remap arm in between wrote X into local 0. A remap
   writes a CANONICAL baked leaf (`i32.const C`), so it re-opens a :const operand only; a :global operand is a
   relocated leaf no remap can produce. Every remap re-opens its const, shadowed or not (a conservative reading)"
  [xs]
  (loop [xs xs closed #{} live [] sh 0]
    (if (seq xs)
      (let [a (first xs) opnd (:operand a)]
        (cond (= (:kind a) :remap)
              (let [closed (disj closed [:const (:target a)])]
                (recur (rest xs) closed (if (contains? closed opnd) live (conj live a)) sh))
              (contains? closed opnd) (recur (rest xs) closed live (+ sh 1))
              :else (recur (rest xs) (conj closed opnd) (conj live a) sh)))
      [live sh])))

(def trampoline-prefix "CALL/utility.call-by-name-")

(defn trampoline
  "trampoline f's layout -> {:layout :bucketed | :linear :groups [[arm …] …] :tail offset :pre prologue-calls}; a body
   in neither layout reads :linear with no arm (read whole)"
  [m f]
  (if-let [[groups t pre] (buckets m f)]
    {:layout :bucketed :groups groups :tail t :pre pre}
    (let [[xs t] (arms m f)] {:layout :linear :groups [xs] :tail t :pre []})))

(defn trampolines
  "the trampolines' function indices: tramps (a set, the module's own table's) when given, else the functions the name
   section names with `trampoline-prefix`"
  [m tramps]
  (if (some? tramps)
    tramps
    (let [names (wasm/func-names m) nf (wasm/func-count m)]
      (loop [f 0 out #{}]
        (if (< f nf)
          (let [nm (vs.core/aget names f)]
            (recur (+ f 1) (if (and (some? nm) (str/starts-with? nm trampoline-prefix)) (conj out f) out)))
          out)))))

;; ── a trampoline's edges, over int arrays ─────────────────────────────────────────────────────────────
;; `call-graph` reads a trampoline's arms with the rule `arms` / `buckets` / `live-arms` state (the same layouts, the
;; same refusals, the same shadowing) but keeps nothing per arm but integers: a link's nine bucketed trampolines hold
;; thousands of arms, and a map an arm and a persistent set of the closed operands do not fit the slab (MEASURED on
;; gen-1's link, 4,156,462 B: the map form ran past 32,768 pages). `trampoline` and `live-arms` stay for `facts`.

(defn- arm-scan
  "the arm at p in [p, e) of function f -> the offset after it, or -1 when p starts no arm; refuses as `arm-at` does.
   ab: 0 operand kind (0 const, 1 global) · 1 operand value · 2 kind (0 ret, 1 throw, 2 remap) · 3 the remap's
   target · 4 its calls' start in cb · 5 their end (cb: the targets of its calls; 4 is read as where to write)"
  [s p e f ab cb]
  (if (and (< (+ p 3) e) (= (.charCodeAt s p) 0x20) (= (.charCodeAt s (+ p 1)) 0)
           (or (= (.charCodeAt s (+ p 2)) 0x41) (= (.charCodeAt s (+ p 2)) 0x23)))
    (let [c? (= (.charCodeAt s (+ p 2)) 0x41) q (wasm/leb-end s (+ p 3))]
      (if (and (<= (+ q 3) (.-length s))
               (= (.charCodeAt s q) 0x46) (= (.charCodeAt s (+ q 1)) 0x04) (= (.charCodeAt s (+ q 2)) 0x40))
        (do (vs.core/aset ab 0 (if c? 0 1)) (vs.core/aset ab 1 (if c? (wasm/sleb s (+ p 3)) (wasm/uleb s (+ p 3))))
            (loop [q (+ q 3) n (vs.core/aget ab 4) ret false thr false remap? false remap 0 has41 false last41 0]
              (let [op (.charCodeAt s q)]
                (cond
                  (= op 0x20) (recur (wasm/leb-end s (+ q 1)) n ret thr remap? remap has41 last41)
                  (= op 0x21) (if (not= 0 (wasm/uleb s (+ q 1)))
                                (wasm/refuse (str "arm local.set " (wasm/uleb s (+ q 1)) " at " (wasm/leb-end s (+ q 1)) " in function " f) {})
                                (recur (wasm/leb-end s (+ q 1)) n ret thr has41 last41 has41 last41))
                  (= op 0x41) (recur (wasm/leb-end s (+ q 1)) n ret thr remap? remap true (wasm/sleb s (+ q 1)))
                  (= op 0x23) (recur (wasm/leb-end s (+ q 1)) n ret thr remap? remap false 0)
                  (= op 0x10) (do (vs.core/aset cb n (wasm/uleb s (+ q 1))) (recur (wasm/leb-end s (+ q 1)) (+ n 1) ret thr remap? remap has41 last41))
                  (= op 0x0f) (recur (+ q 1) n true thr remap? remap has41 last41)
                  (= op 0x08) (recur (wasm/leb-end s (+ q 1)) n ret true remap? remap has41 last41)
                  (= op 0x0b) (do (vs.core/aset ab 5 n)
                                  (cond ret (vs.core/aset ab 2 0)
                                        thr (vs.core/aset ab 2 1)
                                        (and remap? (= n (vs.core/aget ab 4))) (do (vs.core/aset ab 2 2) (vs.core/aset ab 3 remap))
                                        :else (wasm/refuse (str "arm at " p " in function " f ": neither returns, throws nor remaps") {}))
                                  (+ q 1))
                  :else (wasm/refuse (str "arm opcode " op " at " q " in function " f) {})))))
        -1))
    -1))

;; An operand set: open addressing over int arrays (kind, value, stamp); an entry belongs to the set whose stamp it
;; carries, so a new set is a new stamp. A removed entry keeps its slot as stamp - 1 (a tombstone of that set).

(defn- slot-of
  "the slot of operand (k, v) in set stamp t, or the first slot free for it (-1 - slot)"
  [os k v t]
  (let [ks (:k os) vs (:v os) ts (:t os) mask (- (vs.core/alength ts) 1)]
    (loop [h (bit-and (+ (* v 2) k) mask) free -1]
      (let [st (vs.core/aget ts h)]
        (cond (and (or (= st t) (= st (- t 1))) (= (vs.core/aget ks h) k) (= (vs.core/aget vs h) v)) h
              (or (= st t) (= st (- t 1))) (recur (bit-and (+ h 1) mask) (if (and (< free 0) (= st (- t 1))) h free))
              :else (- -1 (if (< free 0) h free)))))))

(defn- member? [os k v t] (let [h (slot-of os k v t)] (and (>= h 0) (= (vs.core/aget (:t os) h) t))))

(defn- add! [os k v t]
  (let [h (slot-of os k v t) h (if (< h 0) (- -1 h) h)]
    (vs.core/aset (:k os) h k) (vs.core/aset (:v os) h v) (vs.core/aset (:t os) h t)))

(defn- remove! [os k v t]
  (let [h (slot-of os k v t)] (when (and (>= h 0) (= (vs.core/aget (:t os) h) t)) (vs.core/aset (:t os) h (- t 1)))))

(defn- operand-set [n] (let [z (loop [z 16] (if (< z (* 2 n)) (recur (* z 2)) z))]
                         {:k (vs.core/int-array z) :v (vs.core/int-array z) :t (vs.core/int-array z)}))

(defn- emit-arm!
  "the arm in ab, against the closed operands of group stamp t: its calls written as edges from n when it is live
   -> the next n, or (- -1 n) when it is shadowed"
  [ab cb os t edges n]
  (let [k (vs.core/aget ab 0) v (vs.core/aget ab 1) kind (vs.core/aget ab 2)
        live (if (= kind 2)
               (do (remove! os 0 (vs.core/aget ab 3) t) (not (member? os k v t)))
               (if (member? os k v t) false (do (add! os k v t) true)))]
    (if live
      (loop [i (vs.core/aget ab 4) n n] (if (< i (vs.core/aget ab 5)) (do (vs.core/aset edges n (* (vs.core/aget cb i) 4)) (recur (+ i 1) (+ n 1))) n))
      (if (= kind 2) n (- -1 n)))))

(defn- linear-edges!
  "a trampoline read in the LINEAR layout from p: its live arms' calls from edge n -> [the tail's offset, n, shadowed]"
  [s p e f st n]
  (let [{:keys [ab cb os edges]} st t (+ 2 (* 2 (vs.core/aget (:stamp st) 0)))]
    (vs.core/aset (:stamp st) 0 (+ 1 (vs.core/aget (:stamp st) 0)))
    (loop [p p n n sh 0]
      (vs.core/aset ab 4 0)
      (let [q (arm-scan s p e f ab cb)]
        (if (< q 0)
          [p n sh]
          (let [r (emit-arm! ab cb os t edges n)] (if (< r 0) (recur q (- -1 r) (+ sh 1)) (recur q r sh))))))))

(defn- block-0x40? [s x] (and (= (.charCodeAt s x) 0x02) (= (.charCodeAt s (+ x 1)) 0x40)))

(defn- bucketed-edges!
  "a trampoline read in the CONTENT-BUCKETED layout (`buckets`' strict reading): its prologue's calls, then its live
   arms' calls, per bucket, from edge n -> [the tail's offset, n, shadowed], or nil when the body is not that layout"
  [s p e f st n]
  (when (block-0x40? s p)
    (let [{:keys [ab cb os edges home]} st
          pro (loop [q (+ p 2) depth 1 ns 0 last-op -1 n n]           ; the prologue: its calls, its block structure
                (if (and (< q e) (not= (.charCodeAt s q) 0x0e))
                  (let [op (.charCodeAt s q) call? (or (= op 0x10) (= op 0x12) (= op 0xd2))
                        q2 (if call? (wasm/leb-end s (+ q 1)) (wasm/instr-end s q))]
                    (when call? (vs.core/aset edges n (wasm/edge-of op (wasm/uleb s (+ q 1)))))
                    (vs.core/aset (:seq st) ns q)
                    (cond (< q2 0) nil
                          (or (= op 0x02) (= op 0x03) (= op 0x04) (= op 0x06) (= op 0x1f)) (recur q2 (+ depth 1) (+ ns 1) op (if call? (+ n 1) n))
                          (= op 0x0b) (if (< (- depth 1) 1) nil (recur q2 (- depth 1) (+ ns 1) op (if call? (+ n 1) n)))
                          :else (recur q2 depth (+ ns 1) op (if call? (+ n 1) n))))
                  [q depth ns last-op n]))]
      (when pro
        (let [[q depth ns last-op n] pro nu (- depth 1)]
          (when (and (< q e) (>= nu 1) (>= ns (+ nu 1)) (= last-op 0x20)
                     (loop [i (- ns 1 nu)] (cond (= i (- ns 1)) true (block-0x40? s (vs.core/aget (:seq st) i)) (recur (+ i 1)) :else false)))
            (let [nb (wasm/uleb s (+ q 1))
                  [q seen] (loop [i 0 q (wasm/leb-end s (+ q 1)) seen (vs.core/int-array (+ nu 1)) ok true]
                             (if (< i nb)
                               (let [l (wasm/uleb s q)]
                                 (when (< l nu) (vs.core/aset seen l 1))
                                 (recur (+ i 1) (wasm/leb-end s q) seen (and ok (<= l nu))))
                               [(if ok q -1) seen]))]
              (when (and (>= q 0) (= (wasm/uleb s q) nu)
                         (loop [i 0] (cond (= i nu) true (= 1 (vs.core/aget seen i)) (recur (+ i 1)) :else false)))
                (let [tr (vs.core/aget (:stamp st) 0) th (+ 2 (* 2 tr))]        ; the home stamp; each bucket's closed set below
                  (vs.core/aset (:stamp st) 0 (+ tr 1))
                  (loop [r 0 q (wasm/leb-end s q) n n sh 0]
                    (if (< r nu)
                      (when (and (< q e) (= (.charCodeAt s q) 0x0b))
                        (let [t (+ 2 (* 2 (vs.core/aget (:stamp st) 0)))
                              _ (vs.core/aset (:stamp st) 0 (+ 1 (vs.core/aget (:stamp st) 0)))
                              g (loop [q (+ q 1) n n sh sh arms 0]
                                  (if (and (< q e) (not= (.charCodeAt s q) 0x0c))
                                    (do (vs.core/aset ab 4 0)
                                        (let [q2 (arm-scan s q e f ab cb) k (vs.core/aget ab 0) v (vs.core/aget ab 1)]
                                          (when (>= q2 0)
                                            ;; an operand belongs to one bucket: its first
                                            (let [h (slot-of home k v th)
                                                  b (if (and (>= h 0) (= (vs.core/aget (:t home) h) th)) (vs.core/aget (:b home) h) r)]
                                              (when (= b r)
                                                (when (< h 0) (let [h (- -1 h)] (vs.core/aset (:k home) h k) (vs.core/aset (:v home) h v)
                                                                (vs.core/aset (:t home) h th) (vs.core/aset (:b home) h r)))
                                                (let [x (emit-arm! ab cb os t edges n)]
                                                  (if (< x 0) (recur q2 (- -1 x) (+ sh 1) (+ arms 1)) (recur q2 x sh (+ arms 1)))))))))
                                    [q n sh arms]))]
                          (when g
                            (let [[q n sh arms] g]
                              (when (and (< q e) (= (wasm/uleb s (+ q 1)) (- nu r 1)) (> arms 0))
                                (recur (+ r 1) (wasm/leb-end s (+ q 1)) n sh))))))
                      (when (and (< q e) (= (.charCodeAt s q) 0x0b))
                        [(+ q 1) n sh]))))))))))))

(defn- trampoline-state
  "the work arrays for reading trampolines of bodies up to len bytes"
  [len]
  (let [arms (+ 16 (quot len 4)) home (operand-set arms)]
    {:ab (vs.core/int-array 6) :cb (vs.core/int-array (+ 16 len)) :os (operand-set arms) :seq (vs.core/int-array (+ 16 len))
     :home (assoc home :b (vs.core/int-array (vs.core/alength (:t home)))) :stamp (vs.core/int-array 1)}))

;; ── the call graph, the roots, the reachable set ────────────────────────────────────────────────────────

(defn call-graph
  "the call graph over every defined function -> {:edges :offsets :ok :bad :shadowed :tramps :bucketed}: function f's
   edges are :edges [(vs.core/aget offsets f), (vs.core/aget offsets (+ f 1))) (see `edge-op`, `edge-target`, `out-edges`); :ok holds 1
   for a function whose walk reached its end (else 0), :bad lists the others. A trampoline (`trampolines`: tramps, or
   the name section when nil; #{} discounts nothing) contributes its prologue's calls, its LIVE arms' calls and its
   tail's. Refuses an edge to a function the module does not have"
  [m tramps]
  (let [s (:bytes m) nimp (:nimp m) nf (wasm/func-count m) tset (trampolines m tramps)
        code (wasm/section m 10)
        edges (vs.core/int-array (+ (:ndef m) (if code (quot (- (second code) (first code)) 2) 0)))
        offs (vs.core/int-array (+ nf 1)) ok (vs.core/int-array nf)
        st (assoc (trampoline-state (reduce (fn [l f] (if (and (>= f nimp) (< f nf)) (max l (- (wasm/body-end m f) (wasm/body-start m f))) l)) 0 tset))
                  :edges edges)]
    (loop [f nimp n 0 bad [] sh 0 nt 0 nb 0]
      (vs.core/aset offs f n)
      (if (< f nf)
        (let [e (wasm/body-end m f) end? (= (.charCodeAt s (- e 1)) 0x0b)]
          (if (contains? tset f)
            (let [b (bucketed-edges! s (wasm/code-start m f) e f st n)
                  [tail n1 sh2] (or b (linear-edges! s (wasm/code-start m f) e f st n))
                  n2 (wasm/walk-into s tail e edges n1)
                  good (and (>= n2 0) end?)]
              (vs.core/aset ok f (if good 1 0))
              (recur (+ f 1) (if (< n2 0) (- -1 n2) n2) (if good bad (conj bad f)) (+ sh sh2) (+ nt 1)
                     (if b (+ nb 1) nb)))
            (let [n2 (wasm/walk-into s (wasm/code-start m f) e edges n) good (and (>= n2 0) end?)]
              (vs.core/aset ok f (if good 1 0))
              (recur (+ f 1) (if (< n2 0) (- -1 n2) n2) (if good bad (conj bad f)) sh nt nb))))
        (do (loop [i 0]
              (when (< i n)
                (when (>= (wasm/edge-target (vs.core/aget edges i)) nf)
                  (wasm/refuse (str "an edge to function " (wasm/edge-target (vs.core/aget edges i)) " of " nf) {}))
                (recur (+ i 1))))
            {:edges edges :offsets offs :ok ok :bad bad :shadowed sh :tramps nt :bucketed nb})))))

(defn out-edges
  "function f's edges in the call graph g -> [[opcode target] …]"
  [g f]
  (wasm/edge-pairs (:edges g) (vs.core/aget (:offsets g) f) (vs.core/aget (:offsets g) (+ f 1))))

(defn roots
  "the functions a module's user can reach without a call, in order, each once with its first reason: [[f reason]],
   reason [:export i] (export i) · [:start] · [:element-segment] · [:global-init] — and, given the module's table
   {:rows [{:fi :kind :key}] :slots [[name fi]]}, `_start` alone of the exports, then every row's function
   ([:row kind key]) and every slot's ([:slot name]) instead, since a later link can bind any of them"
  ([m] (roots m nil))
  ([m table]
   (let [nf (wasm/func-count m) seen (vs.core/int-array nf)
         add (fn [out f why]
               (cond (or (< f 0) (>= f nf)) (wasm/refuse (str "a root names function " f " of " nf) {:reason why})
                     (= 1 (vs.core/aget seen f)) out
                     :else (do (vs.core/aset seen f 1) (conj out [f why]))))
         out (loop [i 0 out []]
               (if (< i (:nexports m))
                 (recur (+ i 1) (if (and (= 0 (wasm/export-kind m i)) (or (nil? table) (= (wasm/export-name m i) "_start")))
                                  (add out (wasm/export-index m i) [:export i])
                                  out))
                 out))
         out (if table
               (let [out (reduce (fn [out r] (if (>= (:fi r) 0) (add out (:fi r) [:row (:kind r) (:key r)]) out))
                                 out (:rows table))]
                 (reduce (fn [out [nm x]] (if (>= x 0) (add out x [:slot nm]) out)) out (:slots table)))
               out)
         out (if (some? (:start m)) (add out (:start m) [:start]) out)
         out (reduce (fn [out x] (add out x [:element-segment])) out (:elem-funcs m))]
     (reduce (fn [out x] (add out x [:global-init])) out (:global-funcs m)))))

(defn reach
  "breadth-first from the roots ([[f reason]] or function indices) over the call graph g -> an int array over the
   function indices: each reached function's parent, -1 for a root, -2 where unreached"
  [g rs]
  (let [offs (:offsets g) edges (:edges g) nf (- (vs.core/alength offs) 1) par (vs.core/int-array nf) q (vs.core/int-array nf)]
    (loop [f 0] (when (< f nf) (vs.core/aset par f -2) (recur (+ f 1))))
    (let [n (reduce (fn [n r] (let [f (if (vector? r) (first r) r)]
                                (if (= -2 (vs.core/aget par f)) (do (vs.core/aset par f -1) (vs.core/aset q n f) (+ n 1)) n)))
                    0 rs)]
      (loop [i 0 n n]
        (when (< i n)
          (let [f (vs.core/aget q i) b (vs.core/aget offs (+ f 1))
                n (loop [j (vs.core/aget offs f) n n]
                    (if (< j b)
                      (let [x (wasm/edge-target (vs.core/aget edges j))]
                        (if (= -2 (vs.core/aget par x)) (do (vs.core/aset par x f) (vs.core/aset q n x) (recur (+ j 1) (+ n 1))) (recur (+ j 1) n)))
                      n))]
            (recur (+ i 1) n)))))
    par))

(defn reached
  "the functions reach's parents mark reached, in index order"
  [par]
  (loop [f 0 out []] (if (< f (vs.core/alength par)) (recur (+ f 1) (if (= -2 (vs.core/aget par f)) out (conj out f))) out)))

(defn reached-count
  "how many functions reach's parents mark reached — reached's count with nothing allocated (MEASURED: dropdel --verify
   over a gen1 link peaks near the slab's 2 GiB ceiling, 1,981,652 KB on chain-c8; on chain-c9's gen1, 30 KB larger,
   the summary's (count (reached par)) was the allocation past it: rc 134 in rt-vconj)"
  [par]
  (loop [f 0 n 0] (if (< f (vs.core/alength par)) (recur (+ f 1) (if (= -2 (vs.core/aget par f)) n (+ n 1))) n)))
