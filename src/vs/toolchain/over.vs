(ns vs.toolchain.over
  "vs.toolchain.over — THE DEFINITIONS ALONE: what turns THE LINK's delta of a program's own definitions (boot.vs
   $lk_delta, `pairlink <builder> program delta`) into a module a prebuilt program can load beside itself, on any run
   and on every thread (src/engine/aot/vs-embed-native-mesh.c, THE DEFINITIONS MODULE).

   The delta names an interned text by its address in the process that compiled it (`i32.const <address>`). Another
   process interns the same text elsewhere, so each such constant becomes an imported global `l.<k>`, the k-th text of
   the leaves file beside the module (dynamic-link-abi.md §3, the leaf globals; by number, since a text may hold a NUL).
   A constant is a leaf when its value is an address the stream lists for that module's run — the rule the records'
   canonical form uses (records.vs canonical)." {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.symtab :as symtab]
            [vs.toolchain.wasm :as wasm]))

(b/init-bytes!)

(defn- refuse [msg] (throw (ex-info msg {})))

(defn stream-leaves
  "every leaf a stream (`compile pair`'s p.rec, boot.vs THE STREAM) names: {address text}. Tag 1 a record: form · kind ·
   name · leaves (address · text)* · module size; 2 closures; 0 a run's end. Any other tag is refused."
  [r]
  (let [n (count r)
        text (fn [p] (let [q (wasm/leb-end r p)] [q (+ q (wasm/uleb r p))]))]
    (loop [p 0 out {}]
      (if (>= p n)
        out
        (let [tag (wasm/uleb r p) p (wasm/leb-end r p)]
          (cond
            (= tag 0) (recur p out)
            (= tag 1) (let [p (wasm/leb-end r (wasm/leb-end r p))
                            p (second (text p))
                            c (wasm/uleb r p)
                            [p out] (loop [k 0 p (wasm/leb-end r p) out out]
                                      (if (= k c)
                                        [p out]
                                        (let [a (wasm/uleb r p) [x y] (text (wasm/leb-end r p))]
                                          (recur (inc k) y (assoc out a (subs r x y))))))]
                        (recur (wasm/leb-end r p) out))
            (= tag 2) (let [c (wasm/uleb r p)]
                        (recur (loop [k 0 p (wasm/leb-end r p)]
                                 (if (= k c) p (recur (inc k) (wasm/leb-end r (wasm/leb-end r (second (text p)))))))
                               out))
            :else (refuse (str "the stream holds an entry (tag " tag ") the definitions' link does not read"))))))))

(defn- sections "[[id start end] …]" [s]
  (when-not (and (>= (count s) 8) (= (subs s 0 4) "\u0000asm")) (refuse "not a wasm module"))
  (loop [p 8 out []]
    (if (>= p (count s))
      out
      (let [q (wasm/leb-end s (inc p)) e (+ q (wasm/uleb s (inc p)))]
        (recur e (conj out [(.charCodeAt s p) q e]))))))

(defn- sec [id payload] (b/join-bytes [(b/byte-str id) (b/uleb (count payload)) payload]))

(defn- code-of
  "the code section [a e) with every `i32.const <leaf>` a `global.get` of the leaf's global: [payload, the addresses in
   the order of their globals]; ng is the module's own count of imported globals"
  [s a e leaves ng]
  (let [cnt (wasm/uleb s a)]
    (loop [k 0 p (wasm/leb-end s a) ix {} out [(b/uleb cnt)]]
      (if (= k cnt)
        [(b/join-bytes out) (mapv first (sort-by second (vec ix)))]
        (let [bs (wasm/leb-end s p) be (+ bs (wasm/uleb s p)) nl (wasm/uleb s bs)
              is (loop [j 0 q (wasm/leb-end s bs)] (if (< j nl) (recur (inc j) (inc (wasm/leb-end s q))) q))
              [parts ix] (loop [p is cut bs parts [] ix ix]
                           (if (>= p be)
                             [(conj parts (subs s cut be)) ix]
                             (let [q (wasm/instr-end s p)]
                               (when (< q 0) (refuse (str "an opcode the walk does not carry at " p)))
                               (if (= 0x41 (.charCodeAt s p))
                                 (let [v (wasm/sleb s (inc p))]
                                   (if (contains? leaves v)
                                     (let [ix (if (contains? ix v) ix (assoc ix v (count ix)))]
                                       (recur q q (conj parts (subs s cut p) "#" (b/uleb (+ ng (get ix v)))) ix))
                                     (recur q cut parts ix)))
                                 (recur q cut parts ix)))))
              nb (b/join-bytes parts)]
          (recur (inc k) be ix (conj out (b/uleb (count nb)) nb)))))))

(defn relocate
  "the delta `s` and its stream's leaves -> {:module bytes, :texts [text …] (the k-th the import l.<k>), :funcs the base
   program's functions it calls, by index}"
  [s leaves]
  (let [imports (:imports (wasm/parse s))
        ng (count (filter (fn [i] (= 3 (:kind i))) imports))
        secs (sections s)
        [_ ca ce] (or (some (fn [x] (when (= 10 (first x)) x)) secs) (refuse "the definitions' link wrote no code"))
        [code order] (code-of s ca ce leaves ng)
        globals (map (fn [k] (let [nm (str k)]
                               (b/join-bytes [(b/uleb 1) "l" (b/uleb (count nm)) nm (b/byte-str 3) (b/byte-str 0x7f) (b/byte-str 0)])))
                     (range (count order)))]
    (when-not (some (fn [x] (= 2 (first x))) secs) (refuse "the definitions' link imports nothing"))
    {:module (b/join-bytes
              (cons (subs s 0 8)
                    (map (fn [[id a e]]
                           (cond (= id 10) (sec 10 code)
                                 (= id 2) (sec 2 (b/join-bytes (concat [(b/uleb (+ (wasm/uleb s a) (count order))) (subs s (wasm/leb-end s a) e)] globals)))
                                 :else (sec id (subs s a e))))
                         secs)))
     :texts (mapv (fn [a] (get leaves a)) order)
     :funcs (vec (keep (fn [i] (let [[a z] (:name i)]
                               (when (and (= 0 (:kind i)) (= "f" (subs s a (inc a)))) (parse-long (subs s (inc a) z))))) imports))}))

(defn leaves-file
  "defs.leaves: `vs-defs-v1 <scratch> <intern> <count>` — the base program's loader rows, by function index — then each
   text's length and bytes"
  [scratch intern texts]
  (b/join-bytes (cons (str "vs-defs-v1 " scratch " " intern " " (count texts) "\n")
                      (mapcat (fn [t] [(str (count t) "\n") t "\n"]) texts))))

;; ── THE BASE: the prebuilt program (vs.main.build compile-base) ──────────────────────────────────────────────────────
;; A program link leaves out what the program cannot reach and the branches no value in it can take. The base must keep
;; both: what a definition written later calls is not known when the base is linked. So the base's stream gets one more
;; run, the keep run, which never executes and which THE LINK cannot tell from code that does: behind a test it cannot
;; decide, it calls every function the builder's symbol table names, with arguments of unknown value, and names more
;; distinct constants than the walk tracks (at 196,608 possible values it takes every value as possible, so no branch
;; is left out). MEASURED 2026-12-26: 10,603 of the builder's functions were left out without it, and the first
;; definition loaded trapped in one of them; with it, 14 rows are left out, all by-name dispatchers a definition's own
;; link writes for itself. The keep run's functions are emptied after the link (finish-base), so nothing of it ships.

(def ^:private keep-values 200000)
(def ^:private keep-modules 4)          ; THE LINK reads a module of at most ~996 KB
(def ^:private value-base 1610612736)   ; 0x60000000: past every address and tag
(def ^:private leaf-base 1342177280)    ; 0x50000000
(def ^:private i32 "\u007f")

(defn- str-bytes [s] (b/join-bytes [(b/uleb (count s)) s]))
(defn- const [v] (b/join-bytes ["A" (b/sleb v)]))
(defn- last-value "the last constant of keep module j" [j] (+ value-base (dec (quot (* (inc j) keep-values) keep-modules))))

(defn- values [j]
  (b/join-bytes (mapcat (fn [v] ["A" (b/sleb v) "\u001a"])
                        (range (+ value-base (quot (* j keep-values) keep-modules)) (inc (last-value j))))))

(defn- local-of "the keep function's parameter that an argument of type c reads (12 i32s, an i64, an f32, an f64); -1 none"
  [c k]
  (cond (= c 0x7f) (rem k 12) (= c 0x7e) 12 (= c 0x7d) 13 (= c 0x7c) 14 :else -1))

(defn- args "the locals a call of parameters ps reads, or nil for a type the keep function has no parameter of" [ps]
  (let [ls (mapv (fn [k] (local-of (.charCodeAt ps k) k)) (range (count ps)))]
    (when-not (some neg? ls) (b/join-bytes (mapcat (fn [l] [" " (b/uleb l)]) ls)))))

(defn- fn-shape "function f's [params results], each its type bytes" [m f]
  (let [s (:bytes m) [a _] (wasm/type-range m (wasm/func-type m f)) np (wasm/uleb s (inc a)) p (wasm/leb-end s (inc a))
        q (+ p np) nr (wasm/uleb s q) r (wasm/leb-end s q)]
    [(subs s p q) (subs s r (+ r nr))]))

(defn- keep-calls
  "the calls of every row of the table: {:body bytes :imports [[module.name shape] …] :leaves [text …]}. A runtime row
   is called through its own import, a member or closure by name through u.d<n>, as a record calls them"
  [t m]
  (loop [r 0 body [] imps [] ix {} leaves [] lx {}]
    (if (= r (:nrows t))
      {:body (b/join-bytes body) :imports imps :leaves leaves}
      (let [k (symtab/row-kind t r) fi (symtab/row-fi t r) key (symtab/row-key t r)]
        (if (or (neg? fi) (not (contains? #{1 3 4 5} k)))
          (recur (inc r) body imps ix leaves lx)
          (let [[ps rs :as shape] (fn-shape m fi)
                leg (= k 5)
                call (if leg
                       (when (and (pos? (.indexOf key ".")) (not (re-find #"^u\.(t:|d|f|tr)" key))) [key shape])
                       (when (and (<= (count ps) 8) (= rs i32) (every? (fn [i] (= 0x7f (.charCodeAt ps i))) (range (count ps)))
                                  (not (= "mesh" (subs key 0 (min 4 (count key))))))
                         [(str "u.d" (count ps)) [(str ps i32) i32]]))
                as (when call (args ps))]
            (if (nil? as)
              (recur (inc r) body imps ix leaves lx)
              (let [nm (first call)
                    new (not (contains? ix nm))
                    ix (if new (assoc ix nm (count imps)) ix)
                    n (symtab/row-n t r)
                    sfx (str "/" n)
                    leaf (cond leg nil
                               (and (= k 3) (not= n 255) (.endsWith key sfx)) (subs key 0 (- (count key) (count sfx)))
                               :else key)
                    newl (and (some? leaf) (not (contains? lx leaf)))
                    lx (if newl (assoc lx leaf (count leaves)) lx)]
                (recur (inc r)
                       (conj body as (if leaf (const (+ leaf-base (* 16 (get lx leaf)))) "") "\u0010" (b/uleb (get ix nm))
                             (if leg (apply str (repeat (count rs) "\u001a")) "\u001a"))
                       (if new (conj imps call) imps) ix
                       (if newl (conj leaves leaf) leaves) lx)))))))))

(defn- keep-module [j {:keys [body imports]}]
  (let [keep-shape [(str (apply str (repeat 12 i32)) "~}|") ""]
        entry-shape ["" i32]
        types (vec (distinct (concat [keep-shape entry-shape] (map second imports))))
        ti (into {} (map-indexed (fn [i t] [t i]) types))
        ni (count imports)
        load (fn [op align off] (b/join-bytes [(const 8) (b/byte-str op) (b/byte-str align) (b/uleb off)]))
        code (fn [x] (b/join-bytes [(b/uleb (count x)) x]))]
    (b/join-bytes
     ["\u0000asm\u0001\u0000\u0000\u0000"
      (sec 1 (b/join-bytes (cons (b/uleb (count types)) (mapcat (fn [[p r]] ["`" (str-bytes p) (str-bytes r)]) types))))
      (sec 2 (b/join-bytes (concat [(b/uleb (inc ni)) (str-bytes "env") (str-bytes "memory") (b/byte-str 2) (b/byte-str 3) (b/uleb 1) (b/uleb 32768)]
                                   (mapcat (fn [[nm shape]]
                                             (let [i (.indexOf nm ".")]
                                               [(str-bytes (subs nm 0 i)) (str-bytes (subs nm (inc i))) (b/byte-str 0) (b/uleb (get ti shape))]))
                                           imports))))
      (sec 3 (b/join-bytes [(b/uleb 2) (b/uleb 0) (b/uleb 1)]))
      (sec 7 (b/join-bytes [(b/uleb 1) (str-bytes "$entry") (b/byte-str 0) (b/uleb (inc ni))]))
      (sec 10 (b/join-bytes
               [(b/uleb 2)
                (code (b/join-bytes [(b/byte-str 0) body (values j) (b/byte-str 11)]))
                ;; the test: the word at address 8 is one no run writes
                (code (b/join-bytes
                       (concat [(b/uleb 1) (b/uleb 11) i32 (load 0x28 2 0) (const 2147483633) (b/byte-str 0x46) (b/byte-str 4) "@"]
                               (map (fn [k] (load 0x28 2 (* 4 k))) (range 12))
                               [(load 0x29 3 0) (load 0x2a 2 0) (load 0x2b 3 0) (b/byte-str 16) (b/uleb ni) (b/byte-str 11) (const 0) (b/byte-str 11)])))]))])))

(defn keep-run
  "the keep run over the builder's symbol table and its module -> {:modules [bytes …] :stream bytes}: the modules m0…
   of one more run, and that run's part of the stream (stream-leaves has the grammar)"
  [t m]
  (let [calls (keep-calls t m)
        mods (mapv (fn [j] (keep-module j (if (= j 0) calls {:body "" :imports []}))) (range keep-modules))]
    {:modules mods
     :stream (b/join-bytes
              (concat (mapcat (fn [j]
                                (let [ls (if (= j 0) (:leaves calls) [])]
                                  (concat [(b/uleb 1) (b/uleb j) (b/uleb 0) (b/uleb 0) (b/uleb (count ls))]
                                          (mapcat (fn [i] [(b/uleb (+ leaf-base (* 16 i))) (str-bytes (nth ls i))]) (range (count ls)))
                                          [(b/uleb (count (nth mods j)))])))
                              (range keep-modules))
                      [(b/uleb 0)]))}))

(defn finish-base
  "the linked base with the keep run's functions emptied -> {:module bytes :dead [function index …] :table entries}:
   :dead the functions the link left out (a body of `unreachable` alone), :table the function table's size"
  [s]
  (let [m (wasm/parse s)
        stub (b/join-bytes [(b/uleb 3) (b/byte-str 0) (b/byte-str 0) (b/byte-str 11)])
        ends (mapv (fn [j] (b/join-bytes [(const (last-value j)) (b/byte-str 26) (b/byte-str 11)])) (range keep-modules))
        n0 (:nimp m) n (wasm/func-count m)
        [out dead hit] (loop [f n0 cut nil out [] dead [] hit 0]
                         (if (= f n)
                           [(if cut (conj out (subs s cut (nth (wasm/body m (dec n)) 2))) out) dead hit]
                           (let [[a x e] (wasm/body m f)]
                             (cond
                               (some (fn [z] (and (> (- e x) (count z)) (= z (subs s (- e (count z)) e)))) ends)
                               (recur (inc f) nil (conj (if cut (conj out (subs s cut a)) out) stub) dead (inc hit))
                               (and (= 3 (- e x)) (= (subs s x e) (subs stub 1)))
                               (recur (inc f) (or cut a) out (conj dead f) hit)
                               :else (recur (inc f) (or cut a) out dead hit)))))
        code (b/join-bytes (cons (b/uleb (:ndef m)) out))
        [ts _] (wasm/section m 4)]
    (when-not (= hit keep-modules) (refuse (str "the base holds " hit " of the keep run's " keep-modules " functions")))
    {:module (b/join-bytes (cons (subs s 0 8) (map (fn [[id a e]] (if (= id 10) (sec 10 code) (sec id (subs s a e)))) (sections s))))
     :dead dead
     :table (wasm/uleb s (wasm/leb-end s (+ 2 ts)))}))
