(ns vs.tool.wat-roundtrip
  "wat-roundtrip — one process of the WAT → VS → WAT round trip (`vs/toolchain/wat-roundtrip` drives it).

     plan     <in.wat> <budget>                  W <start> <n> lines: the module's funcs in windows of at most
                                                 <budget> bytes of func text (a func past it gets one alone)
     fns      <in.wat> <out> <start> <n>         the funcs [start, start+n) through the round trip
     preamble <in.wat> <out>                     everything before the funcs (types · imports · … · tags)
     exports  <in.wat> <out>                     the module-level exports after them

   The round trip is `vs.wasm.parse/wat->vs-raw` then vs-to-wat's own steps (`restore-w-prefixes`,
   `build-module-ctx`, and the emit seam `emit-preamble-str` / `emit-fn-window-str` / `emit-exports-str`, whose
   fragments stitched as `(module <preamble> <window>… <exports>)` are vs-to-wat's single-shot text byte for byte —
   transpile.vs's own contract). One process takes one window because one process cannot take the module: every
   vector, list and map is kept until the process exits, and each costs kilobytes (MEASURED 2026-10-03: a
   2-element vector ~2 KB, a 3-element list ~4 KB, a 2-key map ~7.6 KB; the single-shot round trip of the
   105 KB interpreter.wat peaked at 540 MB, so the 674 KB boot.wat and 1.1 MB program-runtime.wat pass the 2 GiB
   slab). A window's module is the whole module text with every func outside the window cut to its signature
   (`$name`, inline exports, params, result): the ingest still sees every import, tag, name and export, so the
   window's funcs convert and emit exactly as in the whole module. The cutting is a character scan over strings
   (cheap here); the module is never read into a tree whole."
  (:require [vs.wasm.parse :as p]
            [vs.wasm.transpile :as tp]
            [clojure.string :as cs]))

;; ── a character scan of WAT text (codes, never one-character strings) ─────────────────────────

(defn- code-at [s n i] (if (< i n) (.charCodeAt s i) -1))

(defn- ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13)))

(defn- line-end [s n i]
  (loop [i i] (if (or (>= i n) (= (.charCodeAt s i) 10)) i (recur (inc i)))))

(defn- block-comment-end
  "Past the `(; … ;)` at i (they nest)."
  [s n i]
  (loop [i (+ i 2), depth 1]
    (let [c (code-at s n i)
          d (code-at s n (inc i))]
      (cond
        (< c 0)                 (throw (ex-info "wat-roundtrip: unterminated block comment" {:at i}))
        (and (= c 40) (= d 59)) (recur (+ i 2) (inc depth))
        (and (= c 59) (= d 41)) (if (= depth 1) (+ i 2) (recur (+ i 2) (dec depth)))
        :else                   (recur (inc i) depth)))))

(defn- string-end
  "Past the string literal whose opening quote is at i."
  [s n i]
  (loop [i (inc i)]
    (let [c (code-at s n i)]
      (cond
        (< c 0)  (throw (ex-info "wat-roundtrip: unterminated string" {:at i}))
        (= c 34) (inc i)
        (= c 92) (recur (+ i 2))
        :else    (recur (inc i))))))

(defn- skip-blank
  "The first index at or after i that is no whitespace and in no comment."
  [s n i]
  (loop [i i]
    (let [c (code-at s n i)
          d (code-at s n (inc i))]
      (cond
        (ws? c)                 (recur (inc i))
        (and (= c 59) (= d 59)) (recur (line-end s n i))
        (and (= c 40) (= d 59)) (recur (block-comment-end s n i))
        :else                   i))))

(defn- atom-end [s n i]
  (loop [i i]
    (let [c (code-at s n i)]
      (if (or (< c 0) (ws? c) (= c 40) (= c 41) (= c 59) (= c 34))
        i
        (recur (inc i))))))

(defn- form-end
  "Past the form (list, string or atom) at i."
  [s n i]
  (let [c (code-at s n i)]
    (cond
      (= c 40)
      (loop [j (inc i), depth 1]
        (let [c (code-at s n j)
              d (code-at s n (inc j))]
          (cond
            (< c 0)                 (throw (ex-info "wat-roundtrip: unbalanced `(`" {:at i}))
            (= c 34)                (recur (string-end s n j) depth)
            (and (= c 59) (= d 59)) (recur (line-end s n j) depth)
            (and (= c 40) (= d 59)) (recur (block-comment-end s n j) depth)
            (= c 40)                (recur (inc j) (inc depth))
            (= c 41)                (if (= depth 1) (inc j) (recur (inc j) (dec depth)))
            :else                   (recur (inc j) depth))))
      (= c 34) (string-end s n i)
      :else    (atom-end s n i))))

(defn- head-at
  "The head atom of the list whose `(` is at i, or nil when i holds no list."
  [s n i]
  (when (= (code-at s n i) 40)
    (let [j (skip-blank s n (inc i))]
      (vs.core/byte-subs s j (atom-end s n j)))))

(defn- module-fields
  "The texts of the module's fields, in order: the children of the first form in `src` after its head."
  [src]
  (let [n  (vs.core/byte-count src)
        m0 (skip-blank src n 0)]
    (when-not (= "module" (head-at src n m0))
      (throw (ex-info "wat-roundtrip: input does not start with (module …)" {})))
    (let [m-end (form-end src n m0)]
      (loop [i (skip-blank src n (atom-end src n (skip-blank src n (inc m0)))), out (transient [])]
        (if (or (>= i m-end) (= (code-at src n i) 41))
          (persistent! out)
          (let [e (form-end src n i)]
            (recur (skip-blank src n e) (conj! out (vs.core/byte-subs src i e)))))))))

(def ^:private signature-heads #{"export" "param" "result" "type"})

(defn- signature-of
  "A func's text cut to its signature: `(func` and its leading `$name`, `(export …)`, `(param …)`,
   `(result …)` and `(type …)` children — no locals, no body."
  [t]
  (let [n (vs.core/byte-count t)]
    (loop [i (skip-blank t n (atom-end t n (skip-blank t n 1)))]
      (let [c (code-at t n i)]
        (if (or (< c 0) (= c 41))
          t
          (if (or (= c 36) (contains? signature-heads (head-at t n i)))   ;; $name · a signature list
            (recur (skip-blank t n (form-end t n i)))
            (str (vs.core/byte-subs t 0 i) ")")))))))

(defn- func? [t] (= "func" (head-at t (vs.core/byte-count t) 0)))

(defn- window-module
  "The module text with every func outside [start, start+cnt) cut to its signature."
  [fields start cnt]
  (let [nf (count fields)]
    (loop [i 0, k 0, out (transient [])]
      (if (>= i nf)
        (str "(module " (cs/join " " (persistent! out)) ")")
        (let [f  (nth fields i)
              fn? (func? f)]
          (recur (inc i)
                 (if fn? (inc k) k)
                 (conj! out (if (and fn? (or (< k start) (>= k (+ start cnt)))) (signature-of f) f))))))))

;; ── the reduced window, for a module in vs-to-wat's own layout ──────────────────────────────────────
;; program-runtime.wat (5.2 MB: 2,589 funcs, 1,118 exports, 355 imports) does not fit one slab even cut: the cut
;; module is ~206 KB of signatures, exports and imports before the window's own funcs, and every window, the
;; preamble's too, ran the slab out (MEASURED 2026-10-19: `out of memory: no memory left in the slab`). When the module
;; is in vs-to-wat's own layout — every func named, each export right after its func and at most one per func, no
;; inline export, type use, table, element segment, start function, `ref.func` or `call_indirect` — a window's text
;; depends only on its funcs, their exports, the signatures of the funcs they name, and the module's other fields
;; (imports, memories, globals, tags, data; transpile.vs emit-preamble-str / emit-fn-window-str / emit-exports-str):
;; the window module keeps exactly those. The preamble and the exports keep no func and no export (such a module's
;; exports fragment holds only what follows the funcs: each export is at its func). Any other module windows as above.

(defn- field-head [t] (head-at t (vs.core/byte-count t) 0))

(defn- second-at
  "The index of the second child of the list whose `(` is at 0 (past its head atom)."
  [t]
  (let [n (vs.core/byte-count t)] (skip-blank t n (atom-end t n (skip-blank t n 1)))))

(defn- func-name
  "A func's `$name`, or nil when it has none."
  [t]
  (let [n (vs.core/byte-count t) j (second-at t)]
    (when (= (code-at t n j) 36) (vs.core/byte-subs t j (atom-end t n j)))))

(defn- export-func-target
  "The `$name` an `(export \"x\" (func $name))` field names, or nil for another kind or spelling."
  [t]
  (let [n (vs.core/byte-count t) i (second-at t)]
    (when (= (code-at t n i) 34)
      (let [k (skip-blank t n (string-end t n i))]
        (when (= "func" (head-at t n k))
          (let [j (skip-blank t n (atom-end t n (skip-blank t n (inc k))))]
            (when (= (code-at t n j) 36) (vs.core/byte-subs t j (atom-end t n j)))))))))

(def ^:private unreducible-in-func ["(export " "(type " "ref.func" "call_indirect"])

(defn- reducible?
  "The module is in vs-to-wat's own layout (above)."
  [fields]
  (let [nf (count fields)]
    (loop [i 0, prev nil, exported false]   ;; prev: the func just before (its $name), exported: its export seen
      (if (>= i nf)
        true
        (let [f (nth fields i) h (field-head f)]
          (cond
            (= h "func")   (let [nm (func-name f)]
                             (if (and nm (not (some (fn [m] (cs/includes? f m)) unreducible-in-func)))
                               (recur (inc i) nm false)
                               false))
            (= h "export") (if (and prev (not exported) (= prev (export-func-target f)))
                             (recur (inc i) prev true)
                             false)
            (contains? #{"type" "table" "elem" "start"} h) false
            :else          (recur (inc i) nil false)))))))

(defn- dollar-names!
  "Every `$name` atom of t (strings and comments skipped) conj!ed onto the transient set s."
  [t s]
  (let [n (vs.core/byte-count t)]
    (loop [i 0, s s]
      (let [c (code-at t n i)
            d (code-at t n (inc i))]
        (cond
          (< c 0)                 s
          (= c 34)                (recur (string-end t n i) s)
          (= c 36)                (let [e (atom-end t n i)] (recur e (conj! s (vs.core/byte-subs t i e))))
          (and (= c 59) (= d 59)) (recur (line-end t n i) s)
          (and (= c 40) (= d 59)) (recur (block-comment-end t n i) s)
          :else                   (recur (inc i) s))))))

(defn- reduced-window-module
  "[text start'] for a reducible module: the fields other than funcs and exports, the funcs [start, start+cnt) with
   their exports, and the signature of every other func a window func names; start' the window's first func among
   the funcs kept. cnt 0 (the preamble, the exports) keeps no func and no export."
  [fields start cnt]
  (let [nf    (count fields)
        in?   (fn [k] (and (>= k start) (< k (+ start cnt))))
        names (loop [i 0, k 0, s (transient #{})]
                (if (>= i nf)
                  (persistent! s)
                  (let [f (nth fields i)]
                    (if (func? f)
                      (recur (inc i) (inc k) (if (in? k) (dollar-names! f s) s))
                      (recur (inc i) k s)))))]
    (loop [i 0, k 0, kept 0, start' 0, keep-export false, out (transient [])]
      (if (>= i nf)
        [(str "(module " (cs/join " " (persistent! out)) ")") start']
        (let [f (nth fields i)]
          (cond
            (func? f)                       (let [s' (if (= k start) kept start')]
                                              (cond
                                                (in? k)                         (recur (inc i) (inc k) (inc kept) s' true (conj! out f))
                                                (contains? names (func-name f)) (recur (inc i) (inc k) (inc kept) s' false (conj! out (signature-of f)))
                                                :else                           (recur (inc i) (inc k) kept s' false out)))
            (= "export" (field-head f))     (recur (inc i) k kept start' false (if keep-export (conj! out f) out))
            :else                           (recur (inc i) k kept start' false (conj! out f))))))))

(defn- plan-lines
  "W <start> <n> per window: consecutive funcs while their text stays within `budget` bytes."
  [fields budget]
  (let [nf    (count fields)
        sizes (loop [i 0, acc (transient [])]
                (if (>= i nf)
                  (persistent! acc)
                  (let [f (nth fields i)]
                    (recur (inc i) (if (func? f) (conj! acc (vs.core/byte-count f)) acc)))))
        nfn   (count sizes)]
    (loop [k 0, start 0, acc 0, out (transient [])]
      (cond
        (>= k nfn)
        (persistent! (if (> k start) (conj! out (str "W " start " " (- k start))) out))

        (and (> k start) (> (+ acc (nth sizes k)) budget))
        (recur k k 0 (conj! out (str "W " start " " (- k start))))

        :else
        (recur (inc k) start (+ acc (nth sizes k)) out)))))

(let [args   (vec *command-line-args*)
      mode   (nth args 0 nil)
      in     (nth args 1 nil)]
  (when (or (nil? in) (not (contains? #{"plan" "fns" "preamble" "exports"} mode)))
    (throw (ex-info "usage: wat-roundtrip plan <in.wat> <budget> | fns <in.wat> <out> <start> <n> | preamble <in.wat> <out> | exports <in.wat> <out>" {})))
  (let [fields (module-fields (slurp in))]
    (if (= mode "plan")
      (let [lines (plan-lines fields (read-string (nth args 2)))]
        (println (cs/join "\n" lines)))
      (let [out   (nth args 2)
            fns?  (= mode "fns")
            start (if fns? (read-string (nth args 3)) 0)
            cnt   (if fns? (read-string (nth args 4)) 0)
            red?  (reducible? fields)
            win   (if red? (reduced-window-module fields start cnt) [(window-module fields start cnt) start])
            dsl   (tp/restore-w-prefixes (p/wat->vs-raw (nth win 0)))
            built (tp/build-module-ctx dsl)
            frag  (cond
                    fns?                  (tp/emit-fn-window-str built (nth win 1) cnt)
                    (= mode "preamble")   (tp/emit-preamble-str built)
                    :else                 (tp/emit-exports-str built))]
        (spit out frag)
        (println (str "wrote " out " mode=" mode (if red? " reduced" "") " (" (vs.core/byte-count frag) " bytes)"))))))
