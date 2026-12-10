(ns vs.tool.drophc
  "drophc <stream-dir> — THE LINK's DROP_HC rule: every member any of whose
   records' modules calls the interop imports h.c0 / h.c1 / h.c2 (a `call` or `return_call` to them), or whose module
   is already zeroed, is dropped whole — its defn's record and its closure records (`clo-…`) — by truncating each of
   its modules to 0 bytes, so the template's whole member stays. Idempotent. Run compiled, `/` preopened as `/`." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.stream :as stream]
            [vs.toolchain.bytes :as b]
            [vs.file :as file]))

(b/init-bytes!)   ;; `call-bytes` builds its byte strings with vs.toolchain.bytes

(defn- owned-records
  "the stream's records in order as [name owner zeroed?]: owner is the record's own name, or for a closure record
   (`clo-…`) the nearest preceding named record's (kept.py's owner); zeroed? when m<k>.wasm is missing or empty"
  [d]
  (let [st (stream/read-stream (file/read-file (str d "/all.rec")))]
    (when (:bad-tag st) (throw (ex-info (str "bad tag " (:bad-tag st) " at " (:at st)) {})))
    (loop [k 0 owner nil out []]
      (if (= k (:records st))
        out
        (let [nm (stream/record-name st k) clo? (.startsWith nm "clo-") owner (if clo? owner nm)]
          (recur (inc k) owner (conj out [nm owner (< (stream/file-size (str d "/m" k ".wasm")) 1)])))))))

(defn- section-at
  "the content [start end] of the first section with id sid, or nil"
  [s sid]
  (let [n (.-length s)]
    (loop [p 8]
      (when (< p n)
        (let [q (wasm/leb-end s (inc p)) e (+ q (wasm/uleb s (inc p)))]
          (if (= (.charCodeAt s p) sid) [q e] (recur e)))))))

(defn- limits-end [s p] (let [q (wasm/leb-end s (inc p))] (if (= 1 (bit-and (.charCodeAt s p) 1)) (wasm/leb-end s q) q)))

(defn- interop-imports
  "the function indices of the imports h.c0, h.c1, h.c2 as [i0 i1 i2] (-1 where absent) — read byte by byte: a module
   walk that allocates per module does not fit a generation's 3,000+ modules in one slab"
  [s]
  (let [sec (section-at s 2)]
    (if (nil? sec)
      [-1 -1 -1]
      (loop [k (wasm/uleb s (first sec)) p (wasm/leb-end s (first sec)) fi 0 h0 -1 h1 -1 h2 -1]
        (if (= k 0)
          [h0 h1 h2]
          (let [ml (wasm/uleb s p) mp (wasm/leb-end s p) np (+ mp ml) nl (wasm/uleb s np) fp (wasm/leb-end s np) kp (+ fp nl)
                kind (.charCodeAt s kp) q (inc kp)
                e (cond (= kind 0) (wasm/leb-end s q) (= kind 1) (limits-end s (inc q)) (= kind 2) (limits-end s q)
                        (= kind 3) (+ q 2) :else (wasm/leb-end s (inc q)))
                hc? (and (= kind 0) (= ml 1) (= (.charCodeAt s mp) 104) (= nl 2) (= (.charCodeAt s fp) 99))
                d (.charCodeAt s (inc fp))
                ;; each recur value bound first: an `if` over loop locals as a recur argument is an emitter gap
                n0 (if (and hc? (= d 48)) fi h0) n1 (if (and hc? (= d 49)) fi h1) n2 (if (and hc? (= d 50)) fi h2)
                fi2 (if (= kind 0) (inc fi) fi)]
            (recur (dec k) e fi2 n0 n1 n2)))))))

(defn- body-calls?
  "the instructions in [q, e) call or return_call function h0, h1 or h2"
  [s q e h0 h1 h2]
  (cond
    (>= q e) false
    (or (= (.charCodeAt s q) 0x10) (= (.charCodeAt s q) 0x12))
    (let [x (wasm/uleb s (inc q))] (if (or (= x h0) (= x h1) (= x h2)) true (recur s (wasm/leb-end s (inc q)) e h0 h1 h2)))
    :else (let [r (wasm/instr-end s q)] (if (< r 0) false (recur s r e h0 h1 h2)))))

(defn- past-locals [s b] (loop [j (wasm/uleb s b) q (wasm/leb-end s b)] (if (= j 0) q (recur (dec j) (inc (wasm/leb-end s q))))))

(defn- call-bytes "the bytes of `call` (0x10) or `return_call` (0x12) to function h, a string" [op h]
  (b/bytes-of-ints (cons op (wasm/enc-u h))))

(defn- may-call?
  "some `call` / `return_call` to h0, h1 or h2 can be in s: its bytes occur somewhere in the module (`__vs-rt-str-find`,
   the kernel's byte search). Where none occurs no body calls them, so the instruction walk is skipped — the same verdict
   (MEASURED, Act 4 U4.1: every one of the stream's 6,375 modules imports h.c*, 73 of them hold such bytes)"
  [s h0 h1 h2]
  (some (fn [h] (and (>= h 0) (or (some? (__vs-rt-str-find s (call-bytes 0x10 h) 0)) (some? (__vs-rt-str-find s (call-bytes 0x12 h) 0)))))
        [h0 h1 h2]))

(defn- interop-calls?
  "the module bytes s call (`call` or `return_call`) one of the function imports h.c0, h.c1, h.c2"
  [s]
  (let [hs (interop-imports s) h0 (nth hs 0) h1 (nth hs 1) h2 (nth hs 2) code (section-at s 10)]
    (if (or (nil? code) (and (< h0 0) (< h1 0) (< h2 0)) (not (may-call? s h0 h1 h2)))
      false
      (loop [k (wasm/uleb s (first code)) p (wasm/leb-end s (first code))]
        (if (= k 0)
          false
          (let [b (wasm/leb-end s p) e (+ b (wasm/uleb s p))]
            (if (body-calls? s (past-locals s b) e h0 h1 h2) true (recur (dec k) e))))))))

(let [args (vec *command-line-args*)]
  (when (not= (count args) 1) (println "usage: drophc <stream-dir>") (System/exit 2))
  (let [d (first args)
        rs (owned-records d)
        module (fn [i] (str d "/m" i ".wasm"))
        scan (vec (map-indexed (fn [i r] (if (nth r 2) [(second r) false] [(second r) (interop-calls? (file/read-file (module i)))])) rs))   ; a vector: `hc` reads it by index
        scanned (count (filter (fn [r] (not (nth r 2))) rs))
        hc (set (keep (fn [[i r]] (when (or (nth r 2) (second (nth scan i))) (second r))) (map-indexed vector rs)))
        dropped (keep (fn [[i r]] (when (and (contains? hc (second r)) (not (nth r 2))) (do (file/write-file (module i) "") r)))
                      (map-indexed vector rs))]
    (println (str d ": scanned " scanned " non-empty modules, dropped " (count dropped) " (" (count hc) " members; "
                  (count (filter (fn [r] (.startsWith (first r) "clo-")) dropped)) " closure records dropped with their owner)"))))
