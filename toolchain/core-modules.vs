(ns vs.tool.core-modules
  "core-modules <builder.wasm> <roster> <out> — THE CORE'S MODULES (the core enactment, 2026-10-19): which of the
   builder's functions the template leaves out, by module, and which names a program must spell to need each module.
   The template is the measured self-hosting core (vs/toolchain/core-set.tsv, the roster); everything else the builder
   serves is a module a program links in by linking over the template that carries it (vs/scripts/vs-wasm-leg THE
   CORE'S MODULES):
     lib  every `vs.core` definition whose name the roster does not keep (THE LINK's plumbing — the link layer's
          adapters and stubs, closure members — is never left out: it follows the walk);
     rx   the regex engine: the functions program_runtime.vs exports as `rx:<name>` (THE ENGINE'S BOUNDARY there) —
          what only they reach leaves with them.
   A function a `leg` or `arm` row or a slot names is never left out; the compiler's namespaces are not template roots and
   are not listed; every other function (the kernel, the program runtime, the link layer, closures, init forms)
   follows the walk.
   The leaves: lib's are the names a program spells to reach a left-out row — a Clojure name S whose `vs.core/prog--S'`
   row at some arity is left out (S' spelled as THE LINK spells it: `/` as `--`, `.` as `-`; S from the table's arity,
   arm, ground and override keys, and S' itself, which a name with neither spells as it is: the regex literal's
   `vs--regex`), `clojure.core/S` beside it, and each left-out function's own name; rx's are the names
   of the rows whose functions reach a `rx:` function in the builder's call graph, the walk stopping at the call-by-name
   dispatchers (the `arm` rows' functions: a dispatched name is the program's own spelling, read from its leaves) and at
   the four clojure.string rows that take a string or a pattern (replace, replace-first, split, split/3 — a literal call
   needs no engine), plus a regex literal's own leaves (`vs--regex`, rt-rgxl: it makes the value the engine runs on).
   Those four rows' leaves are `rx.text`, the run-time readers' (read-string, read, clojure.edn's, load-string) `rx.read`:
   a program that leaves one of each may read a pattern from text and hand it to them, so it needs rx too.
   Writes <out> (vs/src/vs/kernel/wasm/valuescript-core.modules beside a landing): `#` lines, then
   `drop <module> <funcidx> <name>` and `leaf <module> <name>` rows, tab-separated, sorted; the core is
   `valuescript.wasm core drop <the drop rows' funcidx and name> valuescript.wasm`. Prints `CORE-MODULES: …` with the
   counts. The table is the builder's sealed sidecar (`<stem>.symtab`), the names its `<stem>.names`. Exit 0 · 1 an
   input unreadable · 2 usage. Run compiled, with `/` preopened as `/`."
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.callgraph :as graph]
            [vs.toolchain.symtab :as symtab]
            [vs.toolchain.corpus :as corpus]))

(defn- fail [msg] (println (str "CORE-MODULES: " msg)) (System/exit 1))

(defn- link-name? [nm]
  (or (.startsWith nm "TRIP") (.startsWith nm "HOST-LEG") (.startsWith nm "leg:") (.startsWith nm "LEG!")
      (.startsWith nm "DIRECT/") (.startsWith nm "ROW") (.startsWith nm "pl:")))

(defn- module-of
  "a named function's module (`lib` / `rx`) when the template leaves it out, else nil. Only library definitions are
   left out: THE LINK's own plumbing — the link layer's adapters and stubs (ROW/ closure-row entries, DIRECT/ shape
   adapters, TRIP! throws, legs), a language namespace's closure members — follows the walk (MEASURED: dropping the 380
   ROW/ adapters the program-level readings never see reached lost 478 of the core's 493 closures, and S0 trapped)"
  [nm keep]
  (let [sl (.indexOf nm "/") ns (if (>= sl 0) (subs nm 0 sl) "")]
    (cond (.startsWith nm "program/rx:") "rx"
          (link-name? nm) nil
          (= ns "vs.core") (when-not (contains? keep nm) "lib")
          :else nil)))

(def ^:private compiler-namespaces
  "THE LINK's compiler namespaces but vs.reader (vs.core's own read path reaches it) — vs/toolchain/core-minimal.vs's list:
   not template roots, so what only they reach of lib is no reason to keep it"
  #{"vs.analyzer" "vs.analyzer-scope" "vs.ir" "vs.macros" "vs.jit-wasm" "vs.jit.runtime-abi" "vs.jit.wasm-builder"
    "vs.jit.wasm-numtype" "vs.compiler-utils" "vs.wasm.backend" "vs.wasm.encode"})

(defn- compiler-member? "is the named function a member of one of the compiler's namespaces" [nm]
  (if (nil? nm)
    false
    (let [sl (.indexOf nm "/")] (and (> sl 0) (contains? compiler-namespaces (subs nm 0 sl))))))

(defn- digits? "are the bytes [a, n) of s decimal digits, at least one" [s a]
  (let [n (.-length s)]
    (and (< a n) (loop [i a] (cond (= i n) true (let [c (.charCodeAt s i)] (and (>= c 48) (<= c 57))) (recur (+ i 1)) :else false)))))

(defn- mangle "THE LINK's member spelling of a Clojure name: `/` as `--`, `.` as `-` (boot.vs $lk_pmangle)" [s]
  (let [n (.-length s)]
    (loop [i 0 a 0 out ""]
      (if (= i n)
        (str out (.slice s a n))
        (let [c (.charCodeAt s i)]
          (cond (= c 47) (recur (+ i 1) (+ i 1) (str out (.slice s a i) "--"))
                (= c 46) (recur (+ i 1) (+ i 1) (str out (.slice s a i) "-"))
                :else (recur (+ i 1) a out)))))))

(defn- last-of "the last byte index at which s holds lit, -1 when none" [s lit]
  (let [k (.-length lit)]
    (loop [i (- (.-length s) k)] (cond (< i 0) -1 (= (.slice s i (+ i k)) lit) i :else (recur (- i 1))))))

(defn- strip-arity "an override key's name: its trailing `/<digits>` cut" [k]
  (let [i (last-of k "/")] (if (and (> i 0) (digits? k (+ i 1))) (.slice k 0 i) k)))

(defn- fields "the tab-separated fields of the bytes [a, b) of s" [s a b]
  (loop [p a out []]
    (let [e (loop [e p] (if (and (< e b) (not= (.charCodeAt s e) 9)) (recur (+ e 1)) e))]
      (if (>= e b) (conj out (.slice s p b)) (recur (+ e 1) (conj out (.slice s p e)))))))

(defn- line-fields "every line of s as its tab-separated fields" [s]
  (let [n (.-length s)]
    (loop [p 0 out []]
      (if (>= p n)
        out
        (let [e (loop [e p] (if (and (< e n) (not= (.charCodeAt s e) 10)) (recur (+ e 1)) e))]
          (recur (+ e 1) (if (> e p) (conj out (fields s p e)) out)))))))

(defn- member-name "a member key `vs.core/prog--S'` [`--&` | `--<n>`] -> S', else nil" [nm]
  (when (.startsWith nm "vs.core/prog--")
    (let [t (.slice nm 14) i (last-of t "--")]
      (if (and (> i 0) (or (= (.slice t (+ i 2)) "&") (digits? t (+ i 2)))) (.slice t 0 i) t))))

(let [args (vec *command-line-args*)]
  (when (not= (count args) 3) (println "usage: core-modules <builder.wasm> <roster> <out>") (System/exit 2))
  (let [[bpath rpath out] args
        stem (if (.endsWith bpath ".wasm") (subs bpath 0 (- (count bpath) 5)) bpath)
        roster (try (slurp rpath) (catch Exception e (fail (str rpath ": cannot be read"))))
        keep (reduce (fn [s p] (if (and (= (count p) 2) (= (nth p 0) "keep")) (conj s (nth p 1)) s))
                     #{} (line-fields roster))
        names (or (symtab/read-names (str stem ".names")) (fail (str stem ".names: cannot be read")))
        t (try (symtab/read-table (str stem ".symtab")) (catch Exception e (fail (ex-message e))))
        nf (:nfunc t)
        ;; the functions a leg, an arm or a slot names (never left out), the dispatchers (the arm rows')
        guard (vs.core/int-array (+ nf 1)) disp (vs.core/int-array (+ nf 1))
        _ (loop [r 0]
            (when (< r (:nrows t))
              (let [k (symtab/row-kind t r) f (symtab/row-fi t r)]
                (when (and (>= f 0) (< f nf) (or (= k 5) (= k 6))) (vs.core/aset guard f 1))
                (when (and (>= f 0) (< f nf) (= k 6)) (vs.core/aset disp f 1)))
              (recur (+ r 1))))
        _ (loop [i 0] (when (< i 19) (let [f (vs.core/aget (:slots t) i)] (when (and (>= f 0) (< f nf)) (vs.core/aset guard f 1))) (recur (+ i 1))))
        ;; every named function: its name and module (0 kept · 1 lib · 2 rx)
        nm-of (vs.core/make-array nf) mod (vs.core/int-array nf)
        _ (loop [k 0]
            (when (< k (:n names))
              (let [f (vs.core/aget (:idx names) k)]
                (when (and (>= f 0) (< f nf))
                  (let [nm (.slice (:bytes names) (vs.core/aget (:at names) k) (vs.core/aget (:end names) k)) m (module-of nm keep)]
                    (vs.core/aset nm-of f nm)
                    (vs.core/aset mod f (cond (= 1 (vs.core/aget guard f)) 0 (= m "lib") 1 (= m "rx") 2 :else 0)))))
              (recur (+ k 1))))
        ;; the program-facing names: S' -> S
        facing (loop [r 0 m {}]
                 (if (< r (:nrows t))
                   (let [k (symtab/row-kind t r)]
                     (recur (+ r 1)
                            (if (or (= k 3) (= k 4) (= k 6) (= k 8))
                              (let [s (if (= k 3) (strip-arity (symtab/row-key t r)) (symtab/row-key t r))]
                                (assoc m (mangle s) (conj (get m (mangle s) #{}) s)))
                              m)))
                   m))
        leaves-of (fn [nm]
                    (let [sp (member-name nm) ss (when sp (get facing sp))]
                      (concat [nm]
                              (when sp [sp])   ;; S' itself: a name with no `/` or `.` is its own spelling (`vs--regex`)
                              (when (.startsWith nm "vs.core/") [(subs nm 8)])
                              (when (.startsWith nm "program/prog:") [(strip-arity (subs nm 13))])
                              (mapcat (fn [s] (if (>= (.indexOf s "/") 0) [s] [s (str "clojure.core/" s)])) ss))))
        ;; rx: the rows' functions that reach an rx: function, the dispatchers ending the walk
        m (try (wasm/parse (slurp bpath)) (catch Exception e (fail (str bpath ": " (ex-message e)))))
        _ (when (not= (wasm/func-count m) nf) (fail (str stem ".symtab names " nf " functions, the module has " (wasm/func-count m))))
        g (graph/call-graph m (symtab/trampolines t))
        offs (:offsets g) edges (:edges g)
        ne (vs.core/aget offs nf)
        ;; A NAME TRAVELS WHOLE: THE LINK binds a Clojure name by name (a direct call at any arity, a value use through the
        ;; dispatcher, `apply` through the spread row), so a name the roster keeps at some arity keeps every `prog--S'` row,
        ;; and what those rows reach of lib comes back with them (the walk ending at the dispatchers)
        kept-s (loop [f 0 out #{}]
                 (if (< f nf)
                   (recur (+ f 1) (let [nm (vs.core/aget nm-of f) sp (when (and nm (= 0 (vs.core/aget mod f))) (member-name nm))] (if sp (conj out sp) out)))
                   out))
        ;; … and a name the core serves through a program-runtime override or ground row (resident, D4) is kept whole too
        kept-s (loop [r 0 out kept-s]
                 (if (< r (:nrows t))
                   (recur (+ r 1)
                          (let [k (symtab/row-kind t r) f (symtab/row-fi t r)]
                            (if (and (or (= k 3) (= k 4)) (>= f 0) (< f nf) (= 0 (vs.core/aget mod f)))
                              (conj out (mangle (if (= k 3) (strip-arity (symtab/row-key t r)) (symtab/row-key t r))))
                              out)))
                   out))
        wq (vs.core/int-array (+ nf 1))
        ;; THE TEMPLATE'S OWN CALLS: every function the template keeps from the start (a roster row, the kernel, the
        ;; program runtime, the link layer, closures) seeds the walk as well — a lib definition one of them calls is
        ;; reached by the template itself, and a program spells no name that would link it back: the kept row's name
        ;; needs no module. MEASURED on the 16265df1 landing: prog--conj kept, the prog-h-conj-seqv it calls left out
        ;; (its one leaf its own name), so every program `conj` of a vector reached an `unreachable` stub (merge2 rc 134,
        ;; `(println (conj [1] 2))` too); 117 such stubs in its core. The compiler's namespaces are no template roots and
        ;; seed nothing, and a dispatcher's callees are names a program spells (the walk below skips them).
        ns0 (loop [f 0 n 0]
              (if (< f nf)
                (if (and (= 0 (vs.core/aget mod f)) (= 0 (vs.core/aget disp f)) (not (compiler-member? (vs.core/aget nm-of f))))
                  (do (vs.core/aset wq n f) (recur (+ f 1) (+ n 1)))
                  (recur (+ f 1) n))
                n))
        nw (loop [f 0 n ns0]
             (if (< f nf)
               (let [nm (vs.core/aget nm-of f) sp (when (and nm (= 1 (vs.core/aget mod f))) (member-name nm))]
                 (if (and sp (contains? kept-s sp)) (do (vs.core/aset mod f 0) (vs.core/aset wq n f) (recur (+ f 1) (+ n 1))) (recur (+ f 1) n)))
               n))
        nwc (loop [i 0 n nw]
              (if (< i n)
                (let [f (vs.core/aget wq i)]
                  (recur (+ i 1)
                         (if (= 1 (vs.core/aget disp f))
                           n
                           (loop [j (vs.core/aget offs f) n n]
                             (if (< j (vs.core/aget offs (+ f 1)))
                               (let [x (wasm/edge-target (vs.core/aget edges j))]
                                 (if (= 1 (vs.core/aget mod x)) (do (vs.core/aset mod x 0) (vs.core/aset wq n x) (recur (+ j 1) (+ n 1))) (recur (+ j 1) n)))
                               n)))))
                n))
        wbytes (loop [i ns0 b 0] (if (< i nwc) (recur (+ i 1) (let [f (vs.core/aget wq i)] (+ b (- (wasm/body-end m f) (wasm/body-start m f))))) b))
        indeg (vs.core/int-array (+ nf 1)) roff (vs.core/int-array (+ nf 1)) redge (vs.core/int-array (+ ne 1)) fill (vs.core/int-array (+ nf 1))
        _ (loop [j 0] (when (< j ne) (let [x (wasm/edge-target (vs.core/aget edges j))] (vs.core/aset indeg x (+ 1 (vs.core/aget indeg x)))) (recur (+ j 1))))
        _ (loop [f 0 a 0] (when (<= f nf) (vs.core/aset roff f a) (vs.core/aset fill f a) (recur (+ f 1) (if (< f nf) (+ a (vs.core/aget indeg f)) a))))
        _ (loop [f 0]
            (when (< f nf)
              (loop [j (vs.core/aget offs f)]
                (when (< j (vs.core/aget offs (+ f 1)))
                  (let [x (wasm/edge-target (vs.core/aget edges j))] (vs.core/aset redge (vs.core/aget fill x) f) (vs.core/aset fill x (+ 1 (vs.core/aget fill x))))
                  (recur (+ j 1))))
              (recur (+ f 1))))
        ;; THE STRING ROWS THAT TAKE A PATTERN TOO — clojure.string/replace, replace-first, split, split/3: each reaches the
        ;; engine only through its regex arm, which runs on a regex value, and a program holds one only by making it — a
        ;; regex literal (`vs--regex` -> rt-rgxl: it reaches no engine function, so it is an rx leaf by name below),
        ;; `re-pattern` (an rx leaf by the walk), or the reader it runs at run time. So the walk ends at these rows and they
        ;; are no rx leaves: a literal call is the core's ("clojure.string's literal operations stay core", the brief); they
        ;; are `rx.text` leaves, and a program that leaves one AND a run-time reader (`rx.read`: read-string, read,
        ;; clojure.edn's, load-string — a pattern read from text) needs rx (vs/scripts/core-modules `need`)
        text-names #{"program/prog:clojure.string/replace" "program/prog:clojure.string/replace-first"
                     "program/prog:clojure.string/split" "program/prog:clojure.string/split/3"}
        read-names #{"vs.core/prog--read-string--1" "vs.core/prog--read-string--2" "vs.core/prog--read--0"
                     "vs.core/prog--read--1" "vs.core/prog--read--2" "vs.core/prog--read--3" "vs.core/prog--read--4"
                     "vs.core/prog--clojure-edn--read-string--&" "vs.core/prog--clojure-edn--read--&"
                     "vs.core/prog--load-string--1"}
        lit-names #{"vs.core/prog--vs--regex--1" "program/prog:vs.core/rt-rgxl"}
        poly (vs.core/int-array (+ nf 1))
        _ (loop [f 0] (when (< f nf) (when (contains? text-names (vs.core/aget nm-of f)) (vs.core/aset poly f 1)) (recur (+ f 1))))
        seen (vs.core/int-array (+ nf 1)) q (vs.core/int-array (+ nf 1))
        n0 (loop [f 0 n 0] (if (< f nf) (if (= 2 (vs.core/aget mod f)) (do (vs.core/aset seen f 1) (vs.core/aset q n f) (recur (+ f 1) (+ n 1))) (recur (+ f 1) n)) n))
        nq (loop [i 0 n n0]
             (if (< i n)
               (let [f (vs.core/aget q i)]
                 (if (and (or (= 1 (vs.core/aget disp f)) (= 1 (vs.core/aget poly f))) (>= i n0))
                   (recur (+ i 1) n)
                   (recur (+ i 1)
                          (loop [j (vs.core/aget roff f) n n]
                            (if (< j (vs.core/aget roff (+ f 1)))
                              (let [c (vs.core/aget redge j)]
                                (if (= 0 (vs.core/aget seen c)) (do (vs.core/aset seen c 1) (vs.core/aset q n c) (recur (+ j 1) (+ n 1))) (recur (+ j 1) n)))
                              n)))))
               n))
        rx-reach (loop [i n0 out []] (if (< i nq) (recur (+ i 1) (let [f (vs.core/aget q i) nm (vs.core/aget nm-of f)] (if (and nm (not= 1 (vs.core/aget disp f)) (not= 1 (vs.core/aget poly f))) (conj out nm) out))) out))
        named (fn [s] (loop [f 0 out []] (if (< f nf) (recur (+ f 1) (if (contains? s (vs.core/aget nm-of f)) (conj out (vs.core/aget nm-of f)) out)) out)))
        ;; the named functions that reach one named in `s` (themselves included), the walk ending at the dispatchers — the
        ;; rx walk's rule: a user namespace's call reaches these rows through the analyzer's rewrites (`clojure.string/replace`
        ;; -> vs.core/char-replace, `read-string` -> vs.core/num-read-string, MEASURED in the records of `compile pair`)
        rev-named (fn [s]
                    (let [sn (vs.core/int-array (+ nf 1)) qq (vs.core/int-array (+ nf 1))
                          m0 (loop [f 0 n 0]
                               (if (< f nf)
                                 (if (contains? s (vs.core/aget nm-of f)) (do (vs.core/aset sn f 1) (vs.core/aset qq n f) (recur (+ f 1) (+ n 1))) (recur (+ f 1) n))
                                 n))
                          mq (loop [i 0 n m0]
                               (if (< i n)
                                 (let [f (vs.core/aget qq i)]
                                   (if (and (= 1 (vs.core/aget disp f)) (>= i m0))
                                     (recur (+ i 1) n)
                                     (recur (+ i 1)
                                            (loop [j (vs.core/aget roff f) n n]
                                              (if (< j (vs.core/aget roff (+ f 1)))
                                                (let [c (vs.core/aget redge j)]
                                                  (if (= 0 (vs.core/aget sn c)) (do (vs.core/aset sn c 1) (vs.core/aset qq n c) (recur (+ j 1) (+ n 1))) (recur (+ j 1) n)))
                                                n)))))
                                 n))]
                      (loop [i 0 out []]
                        (if (< i mq) (recur (+ i 1) (let [f (vs.core/aget qq i) nm (vs.core/aget nm-of f)] (if (and nm (not= 1 (vs.core/aget disp f))) (conj out nm) out))) out))))
        text-rows (rev-named text-names) read-rows (rev-named read-names) lit-rows (named lit-names)
        rx-legs (filter (fn [nm] (or (.startsWith nm "leg:") (.startsWith nm "program/leg:"))) rx-reach)
        drops (loop [f 0 out []] (if (< f nf) (recur (+ f 1) (if (> (vs.core/aget mod f) 0) (conj out [(if (= 1 (vs.core/aget mod f)) "lib" "rx") f (vs.core/aget nm-of f)]) out)) out))
        leaf-rows (concat (mapcat (fn [[md f nm]] (when (= md "lib") (map (fn [l] (str "leaf\tlib\t" l)) (leaves-of nm)))) drops)
                          (mapcat (fn [nm] (map (fn [l] (str "leaf\trx\t" l)) (leaves-of nm))) rx-reach)
                          ;; a regex literal: its lowering's leaf (`vs--regex`, analyzer.vs) and the rows it calls
                          (mapcat (fn [nm] (map (fn [l] (str "leaf\trx\t" l)) (leaves-of nm))) lit-rows)
                          (when (seq lit-rows) ["leaf\trx\tvs--regex" "leaf\trx\tvs.core/vs--regex"])
                          (mapcat (fn [nm] (map (fn [l] (str "leaf\trx.text\t" l)) (leaves-of nm))) text-rows)
                          (mapcat (fn [nm] (map (fn [l] (str "leaf\trx.read\t" l)) (leaves-of nm))) read-rows))
        rows (corpus/sorted-vec (set (concat (map (fn [[md f nm]] (str "drop\t" md "\t" f "\t" nm)) drops) leaf-rows)))
        nlib (count (filter (fn [d] (= "lib" (first d))) drops)) nrx (- (count drops) nlib)]
    (try (spit out (str "# valuescript-core.modules — written by vs/toolchain/core-modules.vs from the builder beside it and vs/toolchain/core-set.tsv\n"
                        "# drop <module> <funcidx> <name>: a builder function the template leaves out · leaf <module> <name>: a name that needs it\n"
                        (apply str (map (fn [r] (str r "\n")) rows))))
         (catch Exception e (fail (str out ": cannot be written"))))
    (println (str "CORE-MODULES: " nf " functions · template roots " ns0 " · whole names: " (- nw ns0) " rows kept + "
                  (- nwc nw) " lib functions they and the roots reach, "
                  wbytes " B of code · drop lib " nlib " rx " nrx " · rx reached by " (count rx-reach)
                  " named functions · leaves " (count (filter (fn [r] (.startsWith r "leaf")) rows))
                  (if (seq rx-legs) (str " · LEGS REACH THE ENGINE: " (apply str (interpose " " rx-legs))) "")
                  " -> " out))))
