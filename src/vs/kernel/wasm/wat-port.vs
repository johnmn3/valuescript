(ns vs.tool.wat-port
  "wat-port.vs — one process of a port's DSL → WAT emit, on the wasm leg (`scripts/dsl-port-gate` drives it).

   VS-DSL phase 2: each of the six WATs bake-cut assembles (boot slab-io vars program-runtime interpreter closures)
   has a DSL source, src/vs/kernel/wasm/<name>.vs (`-` → `_` in the file name), whose `module-form` — forward-
   transpiled by vs.wasm.transpile and assembled by wabt — must be the hand WAT's bytes.

     plan      <port.vs> <budget>              N <defns>, then W <start> <n> lines: the defns in windows of at most
                                               <budget> bytes of source text (a defn past it gets one alone);
                                               --context <f> writes the module text with every defn cut to its
                                               signature, --defns <f> each defn's `<start> <end>` source span;
                                               --prev <spans> --edit <p>:<qo>:<qn> rescans only from the edit
                                               (the port <spans> came from differs in bytes [p, qo) there, [p, qn)
                                               here), the rest of <spans> kept or shifted
     fns       <port.vs> <out> <start> <n>     the WAT of each defn k in [start, start+n) to <out><k>.wat and the
                                               runtime ops it calls to <out><k>.ops (vs.wasm.transpile/
                                               window-runtime-ops); the window's text is them space-joined
     preamble  <port.vs> <out> [<ops>]         the WAT before the funcs (types · imports · memory · globals · tags)
     exports   <port.vs> <out> [<ops>]         the module-level exports after them
     generated <port.vs>                       the port's generated NODE section against vs.kernel.wasm.node-shapes
                                               over src/vs/kernel_collections.vs: CURRENT, or a throw (exit 1)

   `fns`, `preamble` and `exports` take a trailing `--keystream` (L14 C7, operator ruling 2026-10-13 — the
   same flag vs-to-wat takes): transpile's `{:keystream? true}` threads into the fragment's
   build-module-ctx, so plain data-memory loads/stores/copies/fills emit ks.vs shim calls and the module
   carries the synthesized `ks_lowered` export as its build marker (the K1 build). `plan` builds nothing,
   but under `--keystream` it appends one tail window `W <N> 1`: build-module-ctx conj's the synthesized
   fn at index N (one past the last source defn), so without a window covering N it is never emitted.
   The lowering's shim calls are LOCAL text (`(call $ks_load32 …)`) and the shim bodies live only in
   ks.vs, spliced into the single kernel module by scripts/kernel-rebuild — no port module carries
   them, so the build modes under `--keystream` also declare the fourteen shims as imports from the
   kernel module (`(wasm/import kernel/ks_load32 [:i32] :as ks_load32)` …), bound by `:as` to the
   exact local names the calls use. The kernel instance is the modules' keystream provider at runtime
   (boot.vs already imports kernel/ks_enable the same way), and the kernel's own `ks_enable` is what
   sets the KS_ON_G mirror the shims read — a per-module spliced copy would hold a mirror nothing ever
   sets and pass bytes through forever. A shim the module already binds (a defn of the name, an import
   under the alias) is not re-declared. Absent the flag the emitted text is the plaintext build,
   byte-identical to before.

   Stitched as `(module <preamble> <window>… <exports>)` (space-joined, an empty fragment dropped) the fragments are
   vs-to-wat's single-shot text for the module, byte for byte (transpile.vs's own seam contract; <ops>, the windows'
   union, is the single shot's synth-import walk). One process takes one window: every vector, list and map is kept
   until the process exits (MEASURED 2026-10-03, Phase 1: a 2-element vector ~2 KB), so the module is never read
   whole. A window's module is the port's `(wasm/module …)` text with every defn outside the window cut to its
   signature (head · name · opts · params, body `(wasm/nop)` — the faithful ingest's own cut, toolchain/
   wat-roundtrip), read by read-string: the window's defns parse against every import, tag, global and signature
   exactly as in the whole module. The cutting is a byte scan of the source text: `.charCodeAt`, `.slice`, `.indexOf` and
   `.-length` all read UTF-8 bytes in a `vs.` namespace, which `defn-spans` writes as the spans."
  (:require [vs.wasm.transpile :as tp]
            [vs.kernel.wasm.node-shapes :as node-shapes]
            [clojure.string :as cs]))

;; ── a character scan of VS source text ─────────────────────────────────────────────────────────

(defn- code-at [s n i] (if (< i n) (.charCodeAt s i) -1))

(defn- ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 44)))   ;; a comma is whitespace

(defn- line-end [s n i]
  (loop [i i] (if (or (>= i n) (= (.charCodeAt s i) 10)) i (recur (inc i)))))

(defn- string-end
  "Past the string literal whose opening quote is at i."
  [s n i]
  (loop [i (inc i)]
    (let [c (code-at s n i)]
      (cond
        (< c 0)  (throw (ex-info "wat-port: unterminated string" {:at i}))
        (= c 34) (inc i)
        (= c 92) (recur (+ i 2))
        :else    (recur (inc i))))))

(defn- skip-blank
  "The first index at or after i that is no whitespace and in no comment."
  [s n i]
  (loop [i i]
    (let [c (code-at s n i)]
      (cond
        (ws? c)  (recur (inc i))
        (= c 59) (recur (line-end s n i))
        :else    i))))

(defn- opener? [c] (or (= c 40) (= c 91) (= c 123)))
(defn- closer? [c] (or (= c 41) (= c 93) (= c 125)))

(defn- token-end [s n i]
  (loop [i i]
    (let [c (code-at s n i)]
      (if (or (< c 0) (ws? c) (opener? c) (closer? c) (= c 59) (= c 34))
        i
        (recur (inc i))))))

(defn- form-end
  "Past the form at i: a list, vector or map (strings, comments and character literals inside skipped), a string,
   or a token."
  [s n i]
  (let [c (code-at s n i)]
    (cond
      (opener? c)
      (loop [j (inc i), depth 1]
        (let [c (code-at s n j)]
          (cond
            (< c 0)      (throw (ex-info "wat-port: unbalanced form" {:at i}))
            (= c 34)     (recur (string-end s n j) depth)
            (= c 59)     (recur (line-end s n j) depth)
            (= c 92)     (recur (+ j 2) depth)
            (opener? c)  (recur (inc j) (inc depth))
            (closer? c)  (if (= depth 1) (inc j) (recur (inc j) (dec depth)))
            :else        (recur (inc j) depth))))
      (= c 34) (string-end s n i)
      :else    (token-end s n i))))

(defn- head-at
  "The head token of the list whose `(` is at i, or nil."
  [s n i]
  (when (= (code-at s n i) 40)
    (let [j (skip-blank s n (inc i))]
      (.slice s j (token-end s n j)))))

;; ── the port's module items ─────────────────────────────────────────────────────────────────────

(defn- module-items
  "The `(wasm/module …)` items of `(def module-form '(wasm/module …))` in the port's text: [start end] spans."
  [src]
  (let [n   (.-length src)
        def (let [i (.indexOf src "(def module-form")] (when (>= i 0) i))
        _   (when (nil? def) (throw (ex-info "wat-port: the port has no (def module-form …)" {})))
        rel (let [i (.indexOf (.slice src def) "(wasm/module")] (when (>= i 0) i))
        _   (when (nil? rel) (throw (ex-info "wat-port: module-form is no (wasm/module …)" {})))
        m0  (+ def rel)
        end (dec (form-end src n m0))]
    (loop [i (skip-blank src n (token-end src n (skip-blank src n (inc m0)))), out (transient [])]
      (if (or (>= i end) (closer? (code-at src n i)))
        (persistent! out)
        (let [e (form-end src n i)]
          (recur (skip-blank src n e) (conj! out [i e])))))))

(defn- module-items-after-edit
  "THE INCREMENTAL SCAN (Act 4 U4.2): the module items of `src`, a port whose bytes differ from the port `prev` was
   scanned from only in [p, qo) there, now [p, qn) (dsl-emit diffs the two ports' bytes). The scan carries nothing
   from one item to the next but its position: an item's span is form-end from its start (reading up to its last
   byte, a token one past), the next start skip-blank from its end. So the items that end before p are prev's; the
   scan resumes from the last of them and stops where it lands on an item prev started at or past qo, shifted by
   qn - qo — at module depth, in no string or comment, so the rest is prev's, shifted. nil when the edit reaches the
   first item (the header moved: scan whole)."
  [src prev p qo qn]
  (let [n (.-length src)
        m (count prev)
        d (- qn qo)
        a (loop [i 0] (if (and (< i m) (< (second (nth prev i)) p)) (recur (inc i)) i))
        b (loop [i a] (if (and (< i m) (< (first (nth prev i)) qo)) (recur (inc i)) i))]
    (when (pos? a)
      (loop [i (skip-blank src n (second (nth prev (dec a)))), j b, out (transient (subvec prev 0 a))]
        (let [j (loop [j j] (if (and (< j m) (< (+ (first (nth prev j)) d) i)) (recur (inc j)) j))]
          (cond
            (and (< j m) (= i (+ (first (nth prev j)) d)))
            (persistent! (reduce (fn [o sp] (conj! o [(+ (first sp) d) (+ (second sp) d)])) out (subvec prev j m)))

            (closer? (code-at src n i)) (persistent! out)

            :else (let [e (form-end src n i)]
                    (recur (skip-blank src n e) j (conj! out [i e])))))))))

(defn- defn-item? [src n sp]
  (let [h (head-at src n (first sp))]
    (or (= h "wasm/defn") (= h "wasm/defn-"))))

(defn- signature-of
  "A defn's text cut to its signature: head, name, opts map (if any) and params, body `(wasm/nop)`."
  [t]
  (let [n  (.-length t)
        h  (skip-blank t n 1)                   ;; the head
        nm (skip-blank t n (token-end t n h))   ;; the name
        x  (skip-blank t n (token-end t n nm))  ;; opts or params
        p  (if (= 123 (code-at t n x)) (skip-blank t n (form-end t n x)) x)]
    (when-not (= 91 (code-at t n p))
      (throw (ex-info (str "wat-port: a defn without a params vector: " (.slice t 0 (min n 120))) {})))
    (str (.slice t 0 (form-end t n p)) " (wasm/nop))")))

(defn- window-text
  "The module text with every defn outside defns [start, start+cnt) cut to its signature. With cnt 0 every defn is
   cut: the port's CONTEXT, everything a window's emit reads besides its own defns (`plan … --context`)."
  [src items start cnt]
  (let [n (.-length src)
        m (count items)]
    (loop [i 0, k 0, out (transient [])]
      (if (>= i m)
        (str "(wasm/module " (cs/join " " (persistent! out)) ")")
        (let [sp  (nth items i)
              t   (.slice src (first sp) (second sp))
              fn? (defn-item? src n sp)
              cut? (and fn? (or (< k start) (>= k (+ start cnt))))]
          (recur (inc i) (if fn? (inc k) k) (conj! out (if cut? (signature-of t) t))))))))

(defn- window-form
  "The module form with every defn outside defns [start, start+cnt) cut to its signature."
  [src items start cnt]
  (read-string (window-text src items start cnt)))

(defn- defn-spans
  "`<start> <end>` per defn item, in order, newline-terminated: the defns' source spans (string offsets: UTF-8 bytes)."
  [src items]
  (let [n (.-length src)]
    (apply str (map (fn [sp] (str (first sp) " " (second sp) "\n")) (filter (fn [sp] (defn-item? src n sp)) items)))))

(defn- plan-lines
  "N <defns>, then W <start> <n> per window: consecutive defns while their text stays within `budget` bytes."
  [src items budget]
  (let [n     (.-length src)
        sizes (loop [i 0, acc (transient [])]
                (if (>= i (count items))
                  (persistent! acc)
                  (let [sp (nth items i)]
                    (recur (inc i) (if (defn-item? src n sp) (conj! acc (- (second sp) (first sp))) acc)))))
        nfn   (count sizes)]
    (loop [k 0, start 0, acc 0, out (transient [(str "N " nfn)])]
      (cond
        (>= k nfn)
        (persistent! (if (> k start) (conj! out (str "W " start " " (- k start))) out))

        (and (> k start) (> (+ acc (nth sizes k)) budget))
        (recur k k 0 (conj! out (str "W " start " " (- k start))))

        :else
        (recur (inc k) start (+ acc (nth sizes k)) out)))))

;; ── the generated section ───────────────────────────────────────────────────────────────────────

(defn- section-in
  "The port's lines from the BEGIN marker's through the END marker's, newline-joined; nil when it has none."
  [src]
  (let [lines (cs/split-lines src)]
    (loop [ls lines, in? false, out []]
      (if (empty? ls)
        nil
        (let [l (first ls)
              begin? (cs/includes? l node-shapes/begin-marker)
              end?   (cs/includes? l node-shapes/end-marker)]
          (cond
            (and in? end?)    (cs/join "\n" (conj out l))
            in?               (recur (rest ls) true (conj out l))
            begin?            (recur (rest ls) true [l])
            :else             (recur (rest ls) false out)))))))

;; ── the K1 shim imports ────────────────────────────────────────────────────────────────────────

(def ks-shim-imports
  "The fourteen ks.vs shims a `--keystream` lowering calls, as `(wasm/import kernel/<name> … :as <name>)`
   forms — signatures exactly ks.vs's exported defns: loads [ptr], stores [ptr v], bulk [dst src len]
   (the K1 kernel exports all fourteen under these names; kernel-k1.wasm measured). The `:as` binds the
   import to the bare local name (`$ks_load32`) the lowering's call text uses; unaliased it would land
   as `$kernel_ks_load32` and the calls would still dangle."
  '[(wasm/import kernel/ks_load8    [:i32]            :as ks_load8)
    (wasm/import kernel/ks_load16   [:i32]            :as ks_load16)
    (wasm/import kernel/ks_load32   [:i32]            :as ks_load32)
    (wasm/import kernel/ks_load64   [:i32] :- :i64    :as ks_load64)
    (wasm/import kernel/ks_load_f64 [:i32] :- :f64    :as ks_load_f64)
    (wasm/import kernel/ks_load_f32 [:i32] :- :f32    :as ks_load_f32)
    (wasm/import kernel/ks_store8   [:i32 :i32] :- :none :as ks_store8)
    (wasm/import kernel/ks_store16  [:i32 :i32] :- :none :as ks_store16)
    (wasm/import kernel/ks_store32  [:i32 :i32] :- :none :as ks_store32)
    (wasm/import kernel/ks_store64  [:i32 :i64] :- :none :as ks_store64)
    (wasm/import kernel/ks_store_f64 [:i32 :f64] :- :none :as ks_store_f64)
    (wasm/import kernel/ks_store_f32 [:i32 :f32] :- :none :as ks_store_f32)
    (wasm/import kernel/ks_copy     [:i32 :i32 :i32] :- :none :as ks_copy)
    (wasm/import kernel/ks_fill     [:i32 :i32 :i32] :- :none :as ks_fill)])

(defn- module-bound-names
  "The fn names a `(wasm/module …)` form already binds: its defn names and its imports' `:as` aliases.
   (An unaliased import binds `$<mod>_<name>`, never a shim's bare name, so it cannot collide.)"
  [form]
  (reduce (fn [s item]
            (cond
              (not (list? item)) s
              (contains? #{'wasm/defn 'wasm/defn- 'defn 'defn-} (first item))
              (conj s (second item))
              (contains? #{'wasm/import 'import} (first item))
              (let [alias (loop [xs (seq item)]
                            (cond
                              (nil? xs)          nil
                              (= :as (first xs)) (second xs)
                              :else              (recur (next xs))))]
                (if (nil? alias) s (conj s alias)))
              :else s))
          #{} (rest form)))

(defn- with-ks-shim-imports
  "`form` with a `(wasm/import kernel/ks_* …)` declaration prepended for every K1 shim it does not
   already bind. Only the preamble fragment emits imports, so the declarations ride into the stitched
   module there; the fns/exports builds carry them inertly. At runtime they resolve against the
   kernel instance, whose shims operate on the shared data memory the modules import."
  [form]
  (let [bound   (module-bound-names form)
        missing (filterv (fn [f] (not (contains? bound (last f)))) ks-shim-imports)]
    (if (empty? missing)
      form
      (let [items (rest form)]
        (if (symbol? (first items))
          (apply list (first form) (concat [(first items)] missing (rest items)))
          (apply list (first form) (concat missing items)))))))

;; THE SPANS (2026-10-28): `plan … --spans <file>` writes the port's module items ([start end] spans, `module-items`)
;; once; `fns` / `preamble` / `exports … --spans <file>` read them instead of rescanning the port. MEASURED before: the
;; scan is 52.8 s of program_runtime.vs's 6.1 MB on the session box, paid again by each of its 87 windows (~60 s a
;; window whatever its size), ~1,130 s of a 1,956 s cut. Same spans, same text: the WAT is byte for byte the same.
(defn- flag-arg [args flag]
  (loop [xs (seq args)]
    (cond
      (nil? xs)              nil
      (= flag (first xs))    (second xs)
      :else                  (recur (next xs)))))

(defn- spans-arg [args] (flag-arg args "--spans"))

(let [args (vec *command-line-args*)
      mode (nth args 0 nil)
      port (nth args 1 nil)]
  (when (or (nil? port) (not (contains? #{"plan" "fns" "preamble" "exports" "generated"} mode)))
    (throw (ex-info (str "usage: wat-port plan <port.vs> <budget> | fns <port.vs> <out> <start> <n> [--keystream] | "
                         "preamble <port.vs> <out> [<ops>] [--keystream] | exports <port.vs> <out> [<ops>] [--keystream] | generated <port.vs>") {})))
  (let [src (slurp port)]
    (cond
      (= mode "generated")
      (let [have (section-in src)
            want (node-shapes/section-text (slurp "src/vs/kernel_collections.vs") 5)]
        (cond
          ;; a verdict other than CURRENT throws past the top level: the run exits 1 (RUN-TRIP)
          (nil? have)   (let [m (str "GENERATED " port " NONE: no " node-shapes/begin-marker " section")]
                          (println m) (throw (ex-info m {})))
          (= have want) (println (str "GENERATED " port " CURRENT (" (.-length want) " bytes)"))
          :else         (let [m (str "GENERATED " port " STALE: the section differs from vs.kernel.wasm.node-shapes"
                                     " over src/vs/kernel_collections.vs")]
                          (println m) (throw (ex-info m {})))))

      (= mode "plan")
      (let [prev  (flag-arg args "--prev")
            edit  (flag-arg args "--edit")
            items (or (when (and prev edit)
                        (let [[p qo qn] (map read-string (cs/split edit #":"))]
                          (module-items-after-edit src (read-string (slurp prev)) p qo qn)))
                      (module-items src))
            _     (when-let [sf (spans-arg args)] (spit sf (pr-str items)))
            ;; THE EMIT CACHE (Act 4 U4.2): the context and the defn spans, which dsl-emit keys each defn's WAT by
            _     (when-let [cf (flag-arg args "--context")] (spit cf (window-text src items 0 0)))
            _     (when-let [df (flag-arg args "--defns")] (spit df (defn-spans src items)))
            lines (plan-lines src items (read-string (nth args 2)))
            ks?   (some (fn [a] (= a "--keystream")) args)
            ;; K1: the synthesized ks_lowered fn sits at index N in the built fn list (transpile.vs
            ;; conj's it onto fns-body under {:keystream? true}); the source windows partition
            ;; [0, N) only, so a tail window [N, N+1) is what emits it. Its runtime-ops are none
            ;; (body is the literal 1), so the ops union the other modes consume is unchanged.
            lines (if ks? (conj lines (str "W " (read-string (.slice (first lines) 2)) " 1")) lines)]
        (println (cs/join "\n" lines)))

      :else
      (let [items (if-let [sf (spans-arg args)] (read-string (slurp sf)) (module-items src))
            out   (nth args 2)
            fns?  (= mode "fns")
            start (if fns? (read-string (nth args 3)) 0)
            cnt   (if fns? (read-string (nth args 4)) 0)
            ops   (when (and (not fns?) (nth args 3 nil) (not (cs/starts-with? (nth args 3) "--")))
                    (read-string (slurp (nth args 3))))
            ks?   (some (fn [a] (= a "--keystream")) args)
            dsl   (tp/restore-w-prefixes (window-form src items start cnt))
            ;; K1: the lowered shim calls are local text and the shim bodies live only in the
            ;; kernel module — declare them as kernel imports (see ks-shim-imports above) so
            ;; the stitched module assembles and the calls resolve at runtime.
            dsl   (if ks? (with-ks-shim-imports dsl) dsl)
            ;; `--keystream` threads the K1 opt exactly as vs-to-wat's fragment modes do; without it the
            ;; opts are the ones passed before (build-module-ctx's 1-arity is the 2-arity with nil)
            built (tp/build-module-ctx dsl (let [o (when ops {:used-ops ops})]
                                             (if ks? (assoc (or o {}) :keystream? true) o)))
            ;; `fns` writes one fragment per defn, <out><k>.wat and its runtime ops <out><k>.ops (THE EMIT CACHE, Act 4
            ;; U4.2): a window's text is its defns' fragments space-joined (emit-fn-window-str), so dsl-emit keys,
            ;; keeps and stitches them per defn, whichever window emitted them
            frag  (cond
                    fns?                (loop [k start, bytes 0]
                                          (if (>= k (+ start cnt))
                                            (str bytes)
                                            (let [f (tp/emit-fn-window-str built k 1)]
                                              (spit (str out k ".ops") (pr-str (vec (tp/window-runtime-ops built k 1))))
                                              (spit (str out k ".wat") f)
                                              (recur (inc k) (+ bytes (.-length f))))))
                    (= mode "preamble") (tp/emit-preamble-str built)
                    :else               (tp/emit-exports-str built))]
        (when-not fns? (spit out frag))
        (println (str "wrote " out " mode=" mode " (" (if fns? frag (.-length frag)) " bytes)"))))))
