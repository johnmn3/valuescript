;; analyzer_scope.vs — the analyzer's Scope, NsContext and parseNsForm
;; (ns vs.analyzer-scope), as native .vs bodies over slab blocks.
;;
;; STRATUM (CLAUDE.md rule 13): this is a language-impl module, not a
;; kernel module. There is no kernel scope module; name this layer
;; ("analyzer-scope (lang-impl)") in every commit subject anyway.
;;
;;REPRESENTATION: a Scope IS an SFRAME offset and an NsContext an NSCTX
;; offset. Every operation below is a native .vs body over those blocks
;; (the `sc-*` / `nsc-*` API at the end of this file), and parse-ns-form
;; builds its NsContext natively end to end.
;;
;; READER FORMS are opaque to this file: every inspection goes through a
;; reader predicate or a form read, never the representation itself. The
;; host-bridge names that remain are armed in-module (the reader
;; predicates, the form reads, `reader-symbol-meta`) or are the eight
;; slab-frame primitives (in-module arm rows).
;;
;; PARITY: every body produces the same output as the JavaScript original
;; it replaced, for the same input; parse-import records the one deliberate
;; deviation. Those originals were the methods of JavaScript Scope /
;; NsContext classes that held the state, with only per-method logic routed
;; here (a nil return meant: fall back to the JS arm). The classes and the
;; JS arms are deleted; the notes below that quote JS bodies record the
;; semantics the native bodies keep.

(ns vs.analyzer-scope {:vs/lang true})

;; ── smoke (proves the wire end-to-end; keep first) ───────────────
;; Mirrors ir.vs `smoke-ir` (returns a plain number for an unambiguous
;; cross-boundary compare): the gate calls it through the dispatch table
;; and asserts 257, so a green smoke isolates a broken SEAM from a broken
;; BODY. Not a real scope op.
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare -refix-get -refix-put! -refix-room in-ns-ctx nsc-set-meta! parse-import parse-refer-clojure parse-require parse-require-wasm
  parse-require-wit parse-use sc-to-str -strlist-append nsc-add-refer! nsc-add-refers! -git-pin -nsmod-mid! -nsmod-new
  git-prefix-ns? nsc-add-alias! nsc-add-js-module! nsc-git-dep-add! nsc-refer-ns! nsc-name -list-append-off
  nsc-add-def! nsc-defs-has? nsc-add-wasm-module! sc-or-null sc-throw! nsc-wit-module-add! import-specs!
  nsc-refers-text nsc-onlys-text nsc-core-referred? nsc-private? nsc-mark-private!
  import-spec! nsc-add-import! java-implicit-import java-lang-a? java-lang-b? java-lang-c? java-lang-d?
  -last-dot -nx meta-get ns-qual-name nsc-import-get nsc-new spec-opt string-literal? nsc-registered bare-class-name)

;; Chain-extension declarations (per-form phase 2, gen2 evidence 2026-10-18): names the
;; migration census could not see — it only tracked names with a definition later in the
;; file. These four are ground leg rows (ground.json: reader-symbol-meta u.f1 $symm,
;; scope-frame-abs u.f1 $sfabs, ns-context-abs u.f1 $ncabs, frame-create-form u.f2
;; $fcre): the var exists, its definition is the template ground's, not this file's.
(declare reader-symbol-meta scope-frame-abs ns-context-abs frame-create-form)

(defn vs-scope-smoke [] 257)

;; ══ parseNsForm — native end to end ══════════════════════════════════
;;
;; The (ns …) clause-dispatch SPINE + the four per-clause sub-parsers, over
;; reader FORM blocks (`form-nth` / `scope-form-count`, armed) and the native
;; NsContext API (`nsc-*`). Returns the NSCTX offset (truthy) on every valid
;; form; an invalid (ns …) returns nil before constructing anything (the
;; route-or-throw entry, vs.scope-host/parseNsFormE, throws "Expected (ns
;; ...) form"). The Scope / NsContext operations (bind, lookup, child,
;; fn-child, loop-child, ns-resolve / -alias) are the sc-* / nsc-* fns
;; below; the Node field-bag's methods route to those.
;; An `(in-ns 'x)` form answers x's context too (UP1 C2): the compile driver re-threads it as it does an ns form's
;; (boot.vs analyze_threaded), so the forms after it read and define in x — x's registered context when the unit made
;; x before (its aliases, refers and defs kept, as Clojure's namespace keeps them), else a fresh one (in-ns-ctx below).
;; An `(ns x …)` form answers the same way (Branch A, per-form compilation 2026-10-18): a namespace's defs are
;; cumulative across a load — Clojure's rule, and the kernel compiler's form-by-form interning — so re-entering a
;; namespace the unit already made keeps its context, and this form's clauses apply onto it. Before, an `(ns x …)`
;; form minted a fresh context and only the whole-file ledger let a later segment see an earlier segment's defs;
;; with the at-form rule there is no ledger to hide that, and Clojure never reset the namespace either.
(defn parse-ns-form [form]
  (if (if (form-list? form)                                        ;; (in-ns 'x) / (clojure.core/in-ns 'x)
        (let [h (form-nth form 0)]
          (and (reader-symbol? h) (= (reader-symbol-name h) "in-ns")
               (or (nil? (reader-symbol-ns h)) (= (reader-symbol-ns h) "clojure.core"))))
        false)
    (in-ns-ctx form)
  (if (not (and (form-list? form)
                (reader-symbol? (form-nth form 0))
                (= (reader-symbol-name (form-nth form 0)) "ns")))
    nil
    (let [f1   (form-nth form 1)
          name (if (reader-symbol? f1) (ns-qual-name f1) (sc-to-str f1))
          reg  (nsc-registered name)
          ctx  (if (nil? reg) (nsc-new name) reg)
          len  (scope-form-count form)]
      (loop [i 2]
        (if (>= i len)
          ctx
          (let [clause (form-nth form i)]
            (cond
              ;; map/coll-literal-as-metadata: object, but not a list,
              ;; vector, keyword, or symbol (faithful to the JS check).
              (and (object-or-form? clause)
                   (not (form-list? clause))
                   (not (form-vector? clause))
                   (not (reader-keyword? clause))
                   (not (reader-symbol? clause)))
              (do (nsc-set-meta! ctx clause) (recur (inc i)))

              (not (form-list? clause))
              (recur (inc i))

              :else
              (let [head (form-nth clause 0)]
                (if (not (reader-keyword? head))
                  (recur (inc i))
                  (let [hn (.-name head)]
                    (cond
                      (= hn "require")      (do (parse-require ctx clause)      (recur (inc i)))
                      (= hn "require-wasm") (do (parse-require-wasm ctx clause) (recur (inc i)))
                      (= hn "require-wit")  (do (parse-require-wit ctx clause)  (recur (inc i)))
                      (= hn "import")       (do (parse-import ctx clause)       (recur (inc i)))
                      (= hn "refer-macros") (do (parse-require ctx clause)      (recur (inc i)))
                      (= hn "use")          (do (parse-use ctx clause)          (recur (inc i)))
                      (= hn "refer-clojure") (do (parse-refer-clojure ctx clause) (recur (inc i)))
                      :else                 (recur (inc i))))))))))))))

;; sym-or-str — `isSym(x) ? symName(x) : String(x)`.
(defn sym-or-str [x]
  (if (reader-symbol? x) (reader-symbol-name x) (sc-to-str x)))

;; ns-qual-name — `symNs(s) ? `${symNs(s)}.${symName(s)}` : symName(s)`.
(defn ns-qual-name [s]
  (let [n (reader-symbol-ns s)]
    (if n (str n "." (reader-symbol-name s)) (reader-symbol-name s))))

;; -truthy-str? — the JS `if (alias)` test on a string-or-nil.
(defn -truthy-str? [s] (if (nil? s) false (not (= s ""))))

;; collect-refers — append (sym-or-str r) for each r of the reader vector rv
;; onto the refers LIST-form l (0 ⇒ empty); returns the new list.
(defn collect-refers [l rv]
  (let [rlen (scope-form-count rv)]
    (loop [k 0 acc l]
      (if (< k rlen)
        (recur (+ k 1) (-strlist-append acc (sym-or-str (form-nth rv k))))
        acc))))

;; register-refers — addRefer(r, `${ns}/${r}`) for each r of the refers LIST-form, in one map build (nsc-add-refers!).
;; A private var is no public: Clojure's refer raises for it as for a missing one (register #36) — only when the unit's
;; own context of ns marks it, so a name a later-loaded namespace provides is never refused here. The names before it
;; are referred first, as the one-at-a-time loop did. MEASURED before (2026-12-21, dev image d3831ba2b7643aee-3ebfb527,
;; `session exec`): each refer rebuilt the whole map (-map-put), so 600 refers copied it 600 times; ten 600-refer
;; contexts grew the memory 1,345 -> 1,601 pages, against 1,345 -> 1,361 for the one build, the maps equal.
(defn register-refers [ctx ns refers]
  (let [n (if (= 0 refers) 0 (frame-count refers))
        tgt (nsc-registered ns)
        bad (if (nil? tgt)
              n
              (loop [k 0]
                (if (< k n) (if (nsc-private? tgt (frame-slot-string refers k)) k (recur (+ k 1))) n)))]
    (when (> bad 0) (nsc-add-refers! ctx ns refers bad))
    (when (< bad n) (sc-throw! (str (frame-slot-string refers bad) " does not exist")))
    nil))

;; parse-require — per spec in the clause: bare-sym specs are skipped (a
;; non-vector is skipped too); a vector spec parses :as / :refer / :sha /
;; :tag / :branch, then detects a JS/npm module (string literal OR ^:js) vs
;; a git dep (^{:git/repo}, an explicit pin, OR an io.github./io.gitlab.
;; prefix) vs a plain namespace, recording it natively.
;; is the string s prefixed by p — the runtime's byte rows, never the host method .startsWith: a module calling the
;; interop imports h.c0-2 is drop-hc and THE LINK keeps the frozen pair's body instead (check-artifact-freshness
;; kept-changed for parse-require and git-prefix-ns?, R4; M0 2026-10-25)
(defn git-prefix? [s p]
  (let [n (vs.core/rt-strlen p)]
    (if (< (vs.core/rt-strlen s) n) false (= (vs.core/rt-ssub s 0 n) p))))

(defn parse-require [ctx clause]
  (let [clen (scope-form-count clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (form-nth clause i)]
          (when (form-vector? spec)
            (let [head     (form-nth spec 0)
                  meta     (if (reader-symbol? head) (reader-symbol-meta head) nil)
                  ns       (sym-or-str head)
                  is-js    (or (string-literal? head)
                               (if meta (meta-get meta "js") nil))
                  git-repo (if meta (meta-get meta "git/repo") nil)
                  git-sha  (if meta (meta-get meta "git/sha") nil)
                  slen     (scope-form-count spec)]
              (loop [j 1 alias nil dep-sha git-sha dep-tag nil dep-branch nil refers 0]
                (if (>= j slen)
                  ;; opts parsed → detect kind + record
                  (cond
                    is-js
                    (nsc-add-js-module! ctx ns alias refers
                      (if meta (meta-get meta "npm/version") nil))
                    git-repo
                    (nsc-git-dep-add! ctx ns alias refers (-nsmod-mid! (-nsmod-new) git-repo dep-sha dep-tag dep-branch) (-git-pin dep-sha dep-tag dep-branch))
                    (or dep-sha dep-tag dep-branch
                        ;; git-prefix-ns? inlined (its defn below): in the pair-built
                        ;; lineage this file's git-prefix-ns? member is dropped at link
                        ;; and the by-name call lands on the template's fossil member,
                        ;; whose dynamic (string? …) call RUN-TRIPs (measured 2026-10-18).
                        (and (vs.core/rt-str? ns) (or (git-prefix? ns "io.github.") (git-prefix? ns "io.gitlab."))))
                    (nsc-git-dep-add! ctx ns alias refers (-nsmod-mid! (-nsmod-new) nil dep-sha dep-tag dep-branch) (-git-pin dep-sha dep-tag dep-branch))
                    :else
                    (do (when (-truthy-str? alias) (nsc-add-alias! ctx alias ns))
                        (register-refers ctx ns refers)
                        ;; `:refer :all` (UP1 C2): every public of the namespace (nsc-refer-ns!)
                        (when (let [r (spec-opt spec "refer")] (if (reader-keyword? r) (= (.-name r) "all") false))
                          (nsc-refer-ns! ctx ns 0 0))))
                  ;; parse one opt
                  (let [opt (form-nth spec j)]
                    (cond
                      (and (reader-keyword? opt) (= (.-name opt) "as"))
                      (recur (+ j 2) (sym-or-str (form-nth spec (+ j 1))) dep-sha dep-tag dep-branch refers)
                      (and (reader-keyword? opt) (= (.-name opt) "refer"))
                      (let [rv (form-nth spec (+ j 1))]
                        (recur (+ j 2) alias dep-sha dep-tag dep-branch
                               (if (form-vector? rv) (collect-refers refers rv) refers)))
                      (and (reader-keyword? opt) (= (.-name opt) "sha"))
                      (recur (+ j 2) alias (sym-or-str (form-nth spec (+ j 1))) dep-tag dep-branch refers)
                      (and (reader-keyword? opt) (= (.-name opt) "tag"))
                      (recur (+ j 2) alias dep-sha (sym-or-str (form-nth spec (+ j 1))) dep-branch refers)
                      (and (reader-keyword? opt) (= (.-name opt) "branch"))
                      (recur (+ j 2) alias dep-sha dep-tag (sym-or-str (form-nth spec (+ j 1))) refers)
                      :else (recur (+ j 1) alias dep-sha dep-tag dep-branch refers))))))))
        (recur (inc i))))))

;; ══ THE UNIT'S NAMESPACES (UP1 C2: top-level require, use, refer, alias, in-ns) ═════════════════════════════════
;; Every NsContext a static compile's top level made or switched to, by name — the unit's namespaces as Clojure's own
;; *loaded-libs* and the-ns know them: `(in-ns 'x)` back to a namespace takes its context again (its aliases, refers and
;; defs), a top-level `require` of a namespace the unit made finds it loaded, and `use` / `:refer :all` / `(:use …)`
;; refer its defs. A LIST-form of NSCTX offsets (-list-append-off), the latest registration of a name the one a lookup
;; answers. The analyzer runs single-threaded at compile time and one compile is one process (analyzer.vs
;; def-meta-kind's note: the same kind of state as cljs-dialect); a windowed compile re-analyzes every form, so every
;; window rebuilds it. vs.analyzer registers the context of each ns form (vs-ns) and of each top-level require, use,
;; refer and alias of a static unit; in-ns-ctx registers the one it mints.
(def ns-registry (atom 0))
;; each name's place in ns-registry + 1, its latest registration's, by one probe chain (the refers' index, -refix-probe).
;; MEASURED before (2026-12-25, a full replay of usermanager's compile): the list was scanned from its end by name for
;; every top-level form and every qualified name, 1.1 s
(def ns-registry-ix (atom 0))
(defn nsc-registered [nm]
  (let [e (-refix-get @ns-registry-ix nm)]
    (if (= 0 e) nil (frame-slot-offset @ns-registry (- e 1)))))
(defn nsc-register! [ctx]
  (let [l @ns-registry
        n (if (= 0 l) 0 (frame-count l))]
    (if (if (> n 0) (= (frame-slot-offset l (- n 1)) ctx) false)
      nil
      (let [x0 @ns-registry-ix
            x (-refix-room x0 1)]
        (-refix-put! x (nsc-name ctx) (+ n 1))
        (if (= x x0) nil (reset! ns-registry-ix x))
        (reset! ns-registry (-list-append-off l ctx))
        nil))))

;; X of a form (quote X), else nil — the reader reads 'X as (quote X)
(defn quoted-form [f]
  (if (and (form-list? f) (= (scope-form-count f) 2) (reader-symbol? (form-nth f 0))
           (= (reader-symbol-name (form-nth f 0)) "quote"))
    (form-nth f 1)
    nil))
;; the context `(in-ns 'x)` switches to: x's registered one, else a fresh one, registered; nil when the operand is no
;; quoted symbol (a namespace computed at run time: no compile-time switch)
(defn in-ns-ctx [form]
  (let [s (if (= (scope-form-count form) 2) (quoted-form (form-nth form 1)) nil)]
    (if (not (reader-symbol? s))
      nil
      (let [nm (ns-qual-name s)
            c (nsc-registered nm)]
        (if (nil? c)
          (let [c2 (nsc-new nm)] (nsc-register! c2) c2)
          c)))))

;; the public names of a namespace the core carries (core.vs's family LIBS and its clojure.string rows: Clojure 1.12's
;; publics of each), nil for any other — a `:refer :all`, `use` or `refer` of one refers these
(defn carried-publics [nm]
  (cond
    (= nm "clojure.string")
      ["blank?" "capitalize" "ends-with?" "escape" "includes?" "index-of" "join" "last-index-of" "lower-case"
       "re-quote-replacement" "replace" "replace-first" "reverse" "split" "split-lines" "starts-with?" "trim"
       "trim-newline" "triml" "trimr" "upper-case"]
    (= nm "clojure.set")
      ["difference" "index" "intersection" "join" "map-invert" "project" "rename" "rename-keys" "select" "subset?"
       "superset?" "union"]
    (= nm "clojure.walk")
      ["keywordize-keys" "macroexpand-all" "postwalk" "postwalk-demo" "postwalk-replace" "prewalk" "prewalk-demo"
       "prewalk-replace" "stringify-keys" "walk"]
    (= nm "clojure.edn") ["read" "read-string"]
    ;; UP1 finish unit 2 — the publics core.vs serves (clojure.repl's break-handler / thread-stopper / stack-element-str,
    ;; host thread and stack machinery, and clojure.pprint's XP block API are not carried)
    (= nm "clojure.template") ["apply-template" "do-template"]
    (= nm "clojure.repl")
      ["apropos" "demunge" "dir" "dir-fn" "doc" "find-doc" "pst" "root-cause" "source" "source-fn"]
    (= nm "clojure.pprint")
      ["cl-format" "code-dispatch" "formatter" "formatter-out" "fresh-line" "pp" "pprint" "print-table" "simple-dispatch"
       "with-pprint-dispatch" "write" "write-out"]
    :else nil))
;; the PRIVATE vars of clojure.core in Clojure 1.12.0 — core.clj and the files it loads into itself
;; (core_proxy / core_print / core_deftype / gvec) — extracted from the 1.12.0 sources' private def
;; forms and vetted against the doc table's publics (none is one): a private core var is referred
;; into no namespace, so a bare reference to it from another namespace does not resolve, as a unit
;; var's --vs-private already reads there (UP1 ns-reflection unit: c3728)
(def core-private-names
  [">0?" ">1?" "add-annotation" "add-annotations" "add-doc-and-meta" "ams-check" "assert-same-protocol"
   "binding-conveyor-fn" "build-positional-factory" "case-map" "check-cyclic-dependency" "check-valid-options"
   "data-reader-urls" "data-reader-var" "deref-as-map" "deref-future" "descriptor" "elide-top-frames"
   "emit-defrecord" "emit-deftype*" "emit-extend-protocol" "emit-extend-type" "emit-hinted-impl" "emit-impl"
   "emit-method-builder" "emit-protocol" "expand-method-impl-cache" "fits-table?" "generate-proxy"
   "get-super-and-interfaces" "group-by-sig" "imap-cons" "implements?" "into1" "is-annotation?"
   "is-runtime-annotation?" "libspec?" "lift-ns" "load-all" "load-data-reader-file" "load-data-readers"
   "load-lib" "load-libs" "load-one" "max-mask-bits" "max-switch-table-size" "maybe-min-hash"
   "merge-hash-collisions" "mk-am" "mk-bound-fn" "most-specific" "nary-inline" "normalize-slurp-opts"
   "parse-impls" "parse-opts" "parse-opts+specs" "parsing-err" "pr-on" "pref" "prep-hashes" "prep-ints"
   "prependss" "preserving-reduced" "print-map" "print-meta" "print-object" "print-prefix-map"
   "print-sequential" "print-tagged-object" "print-throwable" "process-annotation" "protocol?" "reduce1"
   "root-directory" "root-resource" "serialized-require" "shift-mask" "spread" "strip-ns" "super-chain"
   "system-newline" "tap-loop" "tapq" "tapset" "throw-if" "validate-fields" "when-class"])
(defn nsc-core-private? [nm]
  (let [v core-private-names
        n (count v)]
    (loop [i 0]
      (if (< i n) (if (= (nth v i) nm) true (recur (+ i 1))) false))))
;; is s in the LIST-form of names l (0 an empty one) — refer's filters (UP1 C2) and sc-local-names' dedup (UP1 D2):
;; each lane wrote this one; the UP1 final collation keeps one
(defn -strlist-has? [l s]
  (let [n (if (= 0 l) 0 (frame-count l))]
    (loop [i 0]
      (if (< i n) (if (= (frame-slot-string l i) s) true (recur (+ i 1))) false))))
;; refer every public of namespace nm into ctx — a carried namespace's names, else the defs of the unit's registered
;; context of nm (the analyzer's own `--vs…` notes aside) — kept to `only` and without `exclude` (LIST-forms of names,
;; 0 for none): Clojure's `refer` with its :only / :exclude filters
(defn nsc-refer-ns! [ctx nm only exclude]
  (let [cp (carried-publics nm)
        src (if (nil? cp) (nsc-registered nm) nil)
        ds (if (nil? src) 0 (frame-slot-offset (-nx src) 2))
        n (if (not (nil? cp)) (count cp) (if (= 0 ds) 0 (frame-count ds)))]
    (loop [i 0]
      (when (< i n)
        (let [d (if (not (nil? cp))
                  (nth cp i)
                  ;; the hashed set ($-nameset-new): slot 0 its count, an empty slot 0
                  (if (or (= i 0) (= 0 (frame-slot-offset ds i)))
                    nil
                    (frame-slot-string ds i)))]
          (when (and (not (nil? d))
                     (not (and (>= (count d) 4) (= (subs d 0 4) "--vs")))
                     (or (= 0 only) (-strlist-has? only d))
                     (not (-strlist-has? exclude d)))
            (nsc-add-refer! ctx d (str nm "/" d))))
        (recur (+ i 1))))))
;; the first name of the LIST-form `names` (0 for none) that a namespace the core carries has no public of — Clojure's
;; refer raises IllegalAccessError "<name> does not exist" for it (c3741, c3744) — else nil. nil for any other
;; namespace: a unit's own keeps no user macro among its defs (check-reserved-defmacro), so a name missing there may be one
(defn nsc-missing-public [nm names]
  (let [cp (carried-publics nm)
        n (if (or (= 0 names) (nil? cp)) 0 (frame-count names))]
    (loop [i 0]
      (if (< i n)
        (let [s (frame-slot-string names i)]
          (if (loop [j 0] (if (< j (count cp)) (if (= (nth cp j) s) true (recur (+ j 1))) false))
            (recur (+ i 1))
            s))
        nil))))
;; the form after the keyword k in a lib spec's options ([lib k v …], pairs from index 1), else nil
(defn spec-opt [spec k]
  (let [slen (scope-form-count spec)]
    (loop [j 1]
      (if (>= (+ j 1) slen)
        nil
        (let [opt (form-nth spec j)]
          (if (and (reader-keyword? opt) (= (.-name opt) k))
            (form-nth spec (+ j 1))
            (recur (+ j 2))))))))
;; a vector of names as a LIST-form of their strings (collect-refers), 0 when v is no vector
(defn name-list [v] (if (form-vector? v) (collect-refers 0 v) 0))
;; the ns form's (:refer-clojure :exclude [n …]): each name noted `--vs-exclude/<n>` among the ns's defs — clojure.core's
;; var of that name is not referred: a syntax-quote qualifies it to this namespace (analyzer.vs sq-qualify) and a
;; run-time resolve finds none (vs.core's "unmapped", analyzer.vs ns-load-form). UP1 finish unit 4: MEASURED before, the
;; clause was not read (c2329: `== read clojure.core/== after (:refer-clojure :exclude [==]))
(defn parse-refer-clojure [ctx clause]
  (let [ex (spec-opt clause "exclude")
        n (if (form-vector? ex) (scope-form-count ex) 0)]
    (loop [k 0]
      (when (< k n)
        (nsc-add-def! ctx (str "--vs-exclude/" (sym-or-str (form-nth ex k))))
        (recur (+ k 1)))))
  ;; (:refer-clojure :only [n …]): the restriction marker + one `--vs-only/<n>` note per kept
  ;; name — with the marker present, a core name is referred only when its note is (register #37)
  (let [on (spec-opt clause "only")]
    (when (form-vector? on)
      (nsc-add-def! ctx "--vs-only-restricted")
      (loop [k 0]
        (when (< k (scope-form-count on))
          (nsc-add-def! ctx (str "--vs-only/" (sym-or-str (form-nth on k))))
          (recur (+ k 1)))))))
(defn nsc-excluded? [ns nm] (nsc-defs-has? ns (str "--vs-exclude/" nm)))
;; is a clojure.core name referred into ns under its (:refer-clojure …) filters — not when
;; :exclude names it, and under :only only when :only names it (register #37). No clause at
;; all (the common case) answers true for every core name, as before.
(defn nsc-core-referred? [ns nm]
  (and (not (nil? ns))
       (not (nsc-excluded? ns nm))
       (or (not (nsc-defs-has? ns "--vs-only-restricted"))
           (nsc-defs-has? ns (str "--vs-only/" nm)))))
;; a var a namespace's defs mark private (defn-, ^:private, {:private true}) — the analyzer's
;; note beside the def, read by the cross-namespace reference check (register #36)
(defn nsc-private? [ns nm] (nsc-defs-has? ns (str "--vs-private/" nm)))
(defn nsc-mark-private! [ns nm] (nsc-add-def! ns (str "--vs-private/" nm)))
;; the excluded names as "a b …" text (vs.core's run-time *ns*, analyzer.vs ns-load-form)
(defn nsc-excludes-text [ns]
  (let [d (frame-slot-offset (-nx ns) 2)
        n (if (= 0 d) 0 (frame-count d))]
    (loop [i 0
           out ""]
      (if (< i n)
        (let [x (if (or (= i 0) (= 0 (frame-slot-offset d i)))
                  ""
                  (frame-slot-string d i))]  ;; the hashed set: slot 0 its count
          (recur (+ i 1)
                 (if (and (> (string-length x) 13)
                          (= (subs x 0 13) "--vs-exclude/"))
                   (str out (if (= out "") "" " ") (subs x 13 (string-length x)))
                   out)))
        out))))
;; the ns form's (:use spec …): each lib's publics referred (nsc-refer-ns!), kept to its :only, without its :exclude;
;; a bare symbol refers them all
(defn parse-use [ctx clause]
  (let [clen (scope-form-count clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (form-nth clause i)]
          (cond
            (reader-symbol? spec) (nsc-refer-ns! ctx (ns-qual-name spec) 0 0)
            (and (form-vector? spec) (> (scope-form-count spec) 0) (reader-symbol? (form-nth spec 0)))
              (nsc-refer-ns! ctx (ns-qual-name (form-nth spec 0))
                             (name-list (spec-opt spec "only")) (name-list (spec-opt spec "exclude")))
            :else nil))
        (recur (inc i))))))

;; parse-require-wasm — each spec is [<ns-sym> :as <a> :from <path>
;; :bind <map> :memory <opts>]; non-vector / empty / non-sym-head specs are
;; skipped. Records a wasm module + (when :as) an alias naming the MODULE's
;; namespace: `ctr/inc` resolves to `my.counter/inc`, which the analyzer's
;; foreign redirect (vs.analyzer/vs-foreign-ref) maps onto the binding the ns
;; form synthesized there. Before, the alias named the requiring namespace, so a
;; binding would have been interned under its bare export name beside the file's
;; own defs (`inc` / `count` shadowing clojure.core's). Missing :from throws the
;; exact error (sc-throw!: a catchable compile error).
(defn parse-require-wasm [ctx clause]
  (let [clen (scope-form-count clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (form-nth clause i)]
          (when (and (form-vector? spec) (> (scope-form-count spec) 0))
            (let [head (form-nth spec 0)]
              (when (reader-symbol? head)
                (let [ns   (ns-qual-name head)
                      slen (scope-form-count spec)]
                  (loop [j 1 alias nil from nil bind nil memory nil]
                    (if (>= j slen)
                      (if (not from)
                        (sc-throw! (str ":require-wasm " ns " — missing :from \"path.wasm\""))
                        (do (when (-truthy-str? alias) (nsc-add-alias! ctx alias ns))
                            (nsc-add-wasm-module! ctx ns alias from bind memory)))
                      (let [opt (form-nth spec j)
                            v   (form-nth spec (+ j 1))]
                        (cond
                          (and (reader-keyword? opt) (= (.-name opt) "as"))
                          (recur (+ j 2) (sym-or-str v) from bind memory)
                          (and (reader-keyword? opt) (= (.-name opt) "from"))
                          (recur (+ j 2) alias (sc-to-str v) bind memory)
                          (and (reader-keyword? opt) (= (.-name opt) "bind"))
                          (recur (+ j 2) alias from (sc-or-null v) memory)
                          (and (reader-keyword? opt) (= (.-name opt) "memory"))
                          (recur (+ j 2) alias from bind (sc-or-null v))
                          :else (recur (+ j 1) alias from bind memory))))))))))
        (recur (inc i))))))

;; parse-require-wit — :require-wasm's shape plus :wit / :world /
;; :interface; the alias names the module's namespace, as above. Missing :from
;; or :wit throws the exact error.
(defn parse-require-wit [ctx clause]
  (let [clen (scope-form-count clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (form-nth clause i)]
          (when (and (form-vector? spec) (> (scope-form-count spec) 0))
            (let [head (form-nth spec 0)]
              (when (reader-symbol? head)
                (let [ns   (ns-qual-name head)
                      slen (scope-form-count spec)]
                  (loop [j 1 alias nil from nil wit nil world nil iface nil memory nil]
                    (if (>= j slen)
                      (do
                        (when (not from) (sc-throw! (str ":require-wit " ns " — missing :from \"path.wasm\"")))
                        (when (not wit)  (sc-throw! (str ":require-wit " ns " — missing :wit \"path.wit\"")))
                        (when (-truthy-str? alias) (nsc-add-alias! ctx alias ns))
                        (nsc-wit-module-add! ctx ns alias from (-nsmod-mid! (-nsmod-new) wit world iface nil) memory))
                      (let [opt (form-nth spec j)
                            v   (form-nth spec (+ j 1))]
                        (cond
                          (and (reader-keyword? opt) (= (.-name opt) "as"))
                          (recur (+ j 2) (sym-or-str v) from wit world iface memory)
                          (and (reader-keyword? opt) (= (.-name opt) "from"))
                          (recur (+ j 2) alias (sc-to-str v) wit world iface memory)
                          (and (reader-keyword? opt) (= (.-name opt) "wit"))
                          (recur (+ j 2) alias from (sc-to-str v) world iface memory)
                          (and (reader-keyword? opt) (= (.-name opt) "world"))
                          (recur (+ j 2) alias from wit (sc-to-str v) iface memory)
                          (and (reader-keyword? opt) (= (.-name opt) "interface"))
                          (recur (+ j 2) alias from wit world (sc-to-str v) memory)
                          (and (reader-keyword? opt) (= (.-name opt) "memory"))
                          (recur (+ j 2) alias from wit world iface (sc-or-null v))
                          :else (recur (+ j 1) alias from wit world iface memory))))))))))
        (recur (inc i))))))

;; parse-import — `(:import spec ...)`: each spec names classes for this ns (import-spec!, below). NOTE: the
;; deleted JS body read `spec.name` / `spec.ns` off a marker STRING and so
;; recorded `{undefined: undefined}` for every import under the marker-
;; string rep (measured: `(ns i (:import java.util.Date foo.Bar))` →
;; imports {"undefined": undefined}); this body implements the intended
;; semantics, the one deliberate parity deviation.
(defn parse-import [ctx clause]
  (import-specs! ctx clause 1))

;; ══ JAVA INTEROP — what a class name names (UP1 A6, test/up1-conformance/A6-CONTRACT.md §5) ═══════════════════════
;; The analyzer's Java lowering (analyzer.vs, `java-lowering?` and the defns after it) reads these: the imports a ns
;; records, the classes every namespace imports, the method names the host legs serve, the program-runtime arms a
;; java.lang class names. vs/scripts/vs-wasm-leg's auto-load (THE JAVA PRELUDE) reads the three tables FROM THIS FILE,
;; between their BEGIN / END lines, so the launcher loads vs.interop exactly where this lowering can call it.

;; import-specs! — each spec of `form` from index `start`: an ns form's `(:import …)` clause, a top-level `(import …)`.
;; An import marks the ns `--vs-java`: vs.interop is in front, and the ns's `str` reads a Java object's toString
;; (analyzer.vs java-core-name)
(defn import-specs! [ctx form start]
  (let [n (scope-form-count form)]
    (when (< start n) (nsc-add-def! ctx "--vs-java"))
    (loop [i start]
      (when (< i n)
        (import-spec! ctx (form-nth form i))
        (recur (inc i))))))

;; import-spec! — one spec: `a.b.C` names C (a bare `C` itself, a qualified `a/C` a.C); `[a.b C D]` and `(a.b C D)`
;; name C and D of package a.b; `(quote spec)` is the spec (`(import '[java.io File])` reads so)
(defn import-spec! [ctx spec]
  (cond
    (reader-symbol? spec)
      (let [nm  (reader-symbol-name spec)
            sns (reader-symbol-ns spec)
            i   (-last-dot nm)]
        (cond sns      (nsc-add-import! ctx nm (str sns "." nm))
              (< i 0)  (nsc-add-import! ctx nm nm)
              :else    (nsc-add-import! ctx (subs nm (+ i 1)) nm)))
    (or (form-vector? spec) (form-list? spec))
      (let [n (scope-form-count spec)
            h (if (> n 0) (form-nth spec 0) nil)]
        (cond
          (not (reader-symbol? h)) nil
          (and (= (reader-symbol-name h) "quote") (= n 2)) (import-spec! ctx (form-nth spec 1))
          :else
            (let [pkg (ns-qual-name h)]
              (loop [k 1]
                (when (< k n)
                  (let [c (form-nth spec k)]
                    (when (reader-symbol? c)
                      (nsc-add-import! ctx (reader-symbol-name c) (str pkg "." (reader-symbol-name c)))))
                  (recur (inc k)))))))
    :else nil))

;; -last-dot — the index of the last "." in s, -1 when there is none
(defn -last-dot [s]
  (loop [i (- (string-length s) 1)]
    (cond (< i 0) -1
          (= (subs s i (+ i 1)) ".") i
          :else (recur (- i 1)))))

;; upper-initial? — s begins with A-Z (a class name's first letter). The core's char-code-at-0, named through vs.core:
;; the emitter answers an ASCII lead byte inline and calls the callee BY NAME for any other (backend.vs
;; d-emit-charcode0's host leg), and spelled bare here that name was vs.analyzer-scope/char-code-at-0, bound by
;; nothing. MEASURED before (lane D4, pair 9556c54e): every unresolved symbol whose first character is not ASCII —
;; `(println été)`, a bare U+0301 — stopped `X 2 0 … vs.analyzer-scope/char-code-at-0` where Clojure says
;; `Unable to resolve symbol: été in this context`
(defn upper-initial? [s]
  (if (< (string-length s) 1)
    false
    (let [c (vs.core/char-code-at-0 s)] (and (>= c 65) (<= c 90)))))

;; dotted-class-name? — `a.b.C`: a dot after the first letter, the last segment capitalized
(defn dotted-class-name? [nm]
  (let [i (-last-dot nm)]
    (and (> i 0) (< (+ i 1) (string-length nm)) (upper-initial? (subs nm (+ i 1))))))

;; class-name-for — the fully-qualified class a symbol's name names in ns ctx: an import of it, a dotted a.b.C itself,
;; else a default import (java-implicit-import), else a bare modelled class (bare-class-name), else nil
(defn class-name-for [ctx nm]
  (let [imp (nsc-import-get ctx nm)]
    (cond imp imp
          (dotted-class-name? nm) nm
          :else (or (java-implicit-import nm) (bare-class-name nm)))))

;; java-implicit-import — the class a simple name names with no :import: Clojure's default imports, which are
;; java.lang's public classes and three of other packages (clojure.lang.RT DEFAULT_IMPORTS); nil for any other name
;; BEGIN JAVA-LANG (vs/scripts/vs-wasm-leg reads this block: each "Name", and "Name" "a.b.Name" for another package)
(defn java-implicit-import [nm]
  (cond
    (not (upper-initial? nm)) nil
    (= nm "BigInteger") "java.math.BigInteger"
    (= nm "BigDecimal") "java.math.BigDecimal"
    (= nm "Callable") "java.util.concurrent.Callable"
    (or (java-lang-a? nm) (java-lang-b? nm) (java-lang-c? nm) (java-lang-d? nm)) (str "java.lang." nm)
    :else nil))
(defn java-lang-a? [nm]
  (or (= nm "Appendable") (= nm "AutoCloseable") (= nm "Boolean") (= nm "Byte") (= nm "Character")
      (= nm "Character$Subset") (= nm "Character$UnicodeBlock") (= nm "CharSequence") (= nm "Class")
      (= nm "ClassLoader") (= nm "ClassValue") (= nm "Cloneable") (= nm "Comparable") (= nm "Double") (= nm "Enum")
      (= nm "Float") (= nm "InheritableThreadLocal") (= nm "Integer") (= nm "Iterable") (= nm "Long") (= nm "Math")
      (= nm "Module") (= nm "ModuleLayer") (= nm "Number") (= nm "Object") (= nm "Package") (= nm "Process")
      (= nm "ProcessBuilder") (= nm "ProcessHandle") (= nm "Readable") (= nm "Record") (= nm "Runnable")))
(defn java-lang-b? [nm]
  (or (= nm "Runtime") (= nm "RuntimePermission") (= nm "SecurityManager") (= nm "Short")
      (= nm "StackTraceElement") (= nm "StackWalker") (= nm "StrictMath") (= nm "String") (= nm "StringBuffer")
      (= nm "StringBuilder") (= nm "System") (= nm "Thread") (= nm "Thread$State")
      (= nm "Thread$UncaughtExceptionHandler") (= nm "ThreadGroup") (= nm "ThreadLocal") (= nm "Throwable")
      (= nm "Void") (= nm "Deprecated") (= nm "FunctionalInterface") (= nm "Override") (= nm "SafeVarargs")
      (= nm "SuppressWarnings")))
(defn java-lang-c? [nm]
  (or (= nm "ArithmeticException") (= nm "ArrayIndexOutOfBoundsException") (= nm "ArrayStoreException")
      (= nm "ClassCastException") (= nm "ClassNotFoundException") (= nm "CloneNotSupportedException")
      (= nm "EnumConstantNotPresentException") (= nm "Exception") (= nm "IllegalAccessException")
      (= nm "IllegalArgumentException") (= nm "IllegalCallerException") (= nm "IllegalMonitorStateException")
      (= nm "IllegalStateException") (= nm "IllegalThreadStateException") (= nm "IndexOutOfBoundsException")
      (= nm "InstantiationException") (= nm "InterruptedException") (= nm "LayerInstantiationException")
      (= nm "MatchException") (= nm "NegativeArraySizeException") (= nm "NoSuchFieldException")
      (= nm "NoSuchMethodException") (= nm "NullPointerException") (= nm "NumberFormatException")
      (= nm "ReflectiveOperationException") (= nm "RuntimeException") (= nm "SecurityException")
      (= nm "StringIndexOutOfBoundsException") (= nm "TypeNotPresentException")
      (= nm "UnsupportedOperationException") (= nm "WrongThreadException")))
(defn java-lang-d? [nm]
  (or (= nm "AbstractMethodError") (= nm "AssertionError") (= nm "BootstrapMethodError")
      (= nm "ClassCircularityError") (= nm "ClassFormatError") (= nm "Error") (= nm "ExceptionInInitializerError")
      (= nm "IllegalAccessError") (= nm "IncompatibleClassChangeError") (= nm "InstantiationError")
      (= nm "InternalError") (= nm "LinkageError") (= nm "NoClassDefFoundError") (= nm "NoSuchFieldError")
      (= nm "NoSuchMethodError") (= nm "OutOfMemoryError") (= nm "StackOverflowError") (= nm "ThreadDeath")
      (= nm "UnknownError") (= nm "UnsatisfiedLinkError") (= nm "UnsupportedClassVersionError") (= nm "VerifyError")
      (= nm "VirtualMachineError")))
;; END JAVA-LANG

;; bare-class-name — the class a simple name names when it is one of the modelled classes the corpus's oracle
;; resolves by simple name alone (vendor/jolt-conformance/test-conformance/certify.clj's bare-class-names:
;; host-static-classes registers every modelled class under its simple name as well as its FQN, and the JVM
;; oracle supplies these to a bare `user`). Clojure's default imports do NOT cover them — java-implicit-import
;; answers nil — so a bare `(StringWriter.)` fell through every resolution to a make-new trap (UP1 host-surface
;; c5865 c1676 c1677; the dotted spelling worked). Only names whose class this tree models with a shim file are
;; listed: the oracle's StringTokenizer and Base64 have no shim here and stay unresolved, and a class a program
;; defines itself is asked first (the ns's own defs and leg-ctor-name stand ahead of this in the ctor heads).
;; This is a RESOLUTION table only — it adds nothing to any namespace's imports (the corpus pins (count
;; (ns-imports 'user)) at 96). vs/scripts/vs-wasm-leg reads this defn's rows as its BARE_CLASSES table, as it
;; reads JAVA-LANG, so the launcher loads the same shim file the analyzer resolves.
(defn bare-class-name [nm]
  (cond (= nm "StringWriter") "java.io.StringWriter"
        (= nm "StringReader") "java.io.StringReader"
        (= nm "PushbackReader") "java.io.PushbackReader"
        (= nm "InputStream") "java.io.InputStream"
        (= nm "HashMap") "java.util.HashMap"
        (= nm "Map") "java.util.Map"
        (= nm "Pattern") "java.util.regex.Pattern"
        (= nm "URLEncoder") "java.net.URLEncoder"
        (= nm "URLDecoder") "java.net.URLDecoder"
        (= nm "Charset") "java.nio.charset.Charset"
        (= nm "MapEntry") "clojure.lang.MapEntry"
        :else nil))

;; host-call-served? — the method names a host leg serves (the bake's h.c0 / h.c1 / h.c2 GROUND rows,
;; src/vs/kernel/wasm/ground.json, and the program runtime's array rewrite of `.push` / `.pop`, program-runtime.wat
;; $sv_imeth): a call of one keeps its host leg for any receiver that is no shim instance
;; BEGIN HOST-SERVED (vs/scripts/vs-wasm-leg reads this block)
(defn host-call-served? [m]
  (or (= m "count") (= m "toLowerCase") (= m "charCodeAt") (= m "indexOf") (= m "nth") (= m "get")
      (= m "includes") (= m "substring") (= m "startsWith") (= m "slice") (= m "charAt") (= m "endsWith")
      (= m "lastIndexOf") (= m "replace") (= m "push") (= m "pop")))
;; END HOST-SERVED

;; HOST-ARITIES — the arities a host leg serves each served name at (the bake's GROUND rows, ground.json: h.c0
;; toLowerCase; h.c1 charCodeAt indexOf includes startsWith charAt endsWith lastIndexOf substring slice; h.c2 substring
;; slice replace; push / pop the program runtime's array rewrite at any count), and the collection methods with Clojure's
;; arities (count 0 · nth 1, 2 · get 1: IPersistentCollection.count, Indexed.nth, ILookup.valAt). A call of a served
;; name at any other count is the reflective vs.interop/invoke (L15 C5); a collection method on a collection that is no
;; shim instance is core count / nth / get (C7). ONE TABLE for both legs: vs.analyzer's (.m …) dispatch and
;; java-served-node read these two defns, and vs/repl/gen-vocab.py reads this block's (= m "<m>") (= k <n>) rows to write
;; the REPL evaluator's method table (vs.repl.vocab/served-methods); scripts/check-js-roster holds the two equal.
;; BEGIN HOST-ARITIES
(defn host-served-arity? [m k]
  (or (and (= m "toLowerCase") (= k 0))
      (and (= m "charCodeAt") (= k 1)) (and (= m "indexOf") (= k 1)) (and (= m "includes") (= k 1))
      (and (= m "startsWith") (= k 1)) (and (= m "charAt") (= k 1)) (and (= m "endsWith") (= k 1))
      (and (= m "lastIndexOf") (= k 1))
      (and (= m "substring") (= k 1)) (and (= m "substring") (= k 2))
      (and (= m "slice") (= k 1)) (and (= m "slice") (= k 2))
      (and (= m "replace") (= k 2))
      (and (= m "count") (= k 0)) (and (= m "nth") (= k 1)) (and (= m "nth") (= k 2)) (and (= m "get") (= k 1))
      (= m "push") (= m "pop")))
(defn host-coll-method? [m] (or (= m "count") (= m "nth") (= m "get")))
;; END HOST-ARITIES

;; java-arm? — `C/m` names a program-runtime arm (`grep -o '"prog:[A-Z][^"]*"' program-runtime.wat`): kept as spelled,
;; never read as java.lang.C/m
;; BEGIN JAVA-ARMS (vs/scripts/vs-wasm-leg reads this block)
(defn java-arm? [full]
  (or (= full "System/currentTimeMillis") (= full "System/exit") (= full "System/getenv") (= full "System/nanoTime")
      (= full "Thread/sleep")))
;; END JAVA-ARMS

;; js-arm? — the `js/` names a program in a user namespace may spell (L15 C1-C3; vs/docs/abi.md §The js/ names): each
;; is served by the artifact with JavaScript's semantics — a program row (`grep -o 'prog:js/[^ ]*'
;; valuescript.names`: Number isNaN parseFloat parseInt process.exit), a ground row (ground.json's js/ rows: Math.abs
;; Math.trunc Number.isInteger Number.isFinite Number.isNaN Array.isArray Object.is), a core.vs row (prog--js--<name>: BigInt,
;; typeof and THE TASK LOOP's timers), the analyzer itself (undefined; the leg classes `leg-class` lowers, Error.
;; TypeError. RangeError. Date. URL.), and the language's own `kr.` / `V.` prefixes. Any other `js/<name>` in a user
;; namespace is refused at analysis (vs.analyzer vs-analyze-symbol), as Clojure refuses a symbol nothing binds. The
;; roster gate of docs/port-gap-closure/lanes/L15-host-interop.md §4 holds this block equal to the artifact's rows.
;; BEGIN JS-ARMS
(defn js-arm? [nm]
  (or (= nm "Number") (= nm "Number.isNaN") (= nm "Number.isFinite") (= nm "Number.isInteger")
      (= nm "Math.abs") (= nm "Math.trunc") (= nm "Array.isArray") (= nm "Object.is")
      (= nm "isNaN") (= nm "parseInt") (= nm "parseFloat") (= nm "process.exit") (= nm "typeof") (= nm "BigInt")
      (= nm "setTimeout") (= nm "setInterval") (= nm "clearTimeout") (= nm "clearInterval") (= nm "queueMicrotask")
      (= nm "undefined")
      (= nm "Error.") (= nm "TypeError.") (= nm "RangeError.") (= nm "Date.") (= nm "URL.")
      (string-starts-with? nm "kr.") (string-starts-with? nm "V.")))
;; END JS-ARMS

;; JS-ALIASES — a `js/` name a library serves under its own namespace (L15 C25): `js/fetch` is vs.fetch/fetch, answering
;; the response map (the call blocks; the host suspends or waits — never a Promise). The analyzer reads it as that var;
;; the launcher composes the library for a program that spells it (vs-wasm-leg alias_libs); check-js-roster counts it
;; served when the library defines it.
;; BEGIN JS-ALIASES
(defn js-alias [nm]
  (cond (= nm "fetch") "vs.http/fetch"
        :else nil))
;; END JS-ALIASES

;; ══ Same-name leaf defns ═════════════════════════════════════════════════
;; A host-bridge name given a pure `.vs` defn of the same kebab name in this
;; file resolves to that local def, so the analyzer emits no host call for
;; it (`present?` and `meta-get` below follow this recipe).
;;
;; The scope / ns-context operations the host used to serve (bindings, defs,
;; the closed-over set, the fn / loop flags, the constructors) are the
;; native sc-* / nsc-* API at the end of this file; the symbol-metadata read
;;is `reader-symbol-meta`, armed in-module. The accumulator-handle bridges
;; (aget-slab and the JS-array builders) have no call site left in this
;; file.

;;

;; present? — JS `(x) => x != null`. `!=` null is the loose test, i.e.
;; exactly "neither null nor undefined", which is what `nil?` decides.
(defn present? [x] (not (nil? x)))

;;

;;

;; ══ meta-get, and the ns-context / scope-frame names ══════════════════════
;; Same recipe as present? above: the kebab name becomes a pure `.vs` defn,
;; so the analyzer resolves it to a local def instead of emitting a host
;; call. meta-get is the one name of this group that is a pure leaf; the
;; others (the list after it) are served by the native sc-* / nsc-* API at
;; the end of this file.

;; meta-get — JS `(meta, key) => (meta ? (meta[key] ?? null) : null)`,
;; native over the meta OBJECT rep: a 'map '-shaped kv block [name value …]
;; whose keys are already the collapsed "ns/name" strings (in-module: the f1
;; reader table $symm hands back, program-runtime.wat's slab meta rep; on
;; Node: the scope runtime's reader-symbol-meta row hands the reader-host
;; object in that same kv shape). Last pair wins, as the f1 table's lookup
;; rule; a miss is nil. The module has no `aget-slab` (u.f2) site left.
;; -meta-index — the key slot of the LAST pair whose name is `key`, or -1 (the
;; -map-index scan shape, which is emit-CLEAN; the value read is a separate step).
(defn -meta-index [meta key]
  (let [n (scope-form-count meta)]
    (loop [i 0 hit -1]
      (if (>= i n)
        hit
        (recur (+ i 2) (if (= (form-nth meta i) key) i hit))))))
(defn meta-get [meta key]
  (if (nil? meta)
    nil
    (let [i (-meta-index meta key)]
      (if (< i 0) nil (form-nth meta (+ i 1))))))

;; ── Formerly HELD names, now native (the JS semantics each keeps) ──────────
;; Every name below is served natively by the sc-* / nsc-* API at the end of
;; this file — addJsModule → nsc-add-js-module! · addGitDepRepo/addGitDepPin
;; → nsc-add-git-dep! · addWasmModule → nsc-add-wasm-module! · addWitModule
;; → nsc-add-wit-module! · addImport → nsc-add-import! · setMeta →
;; nsc-set-meta! · setNextSlot → sc-set-next-slot! · orNull → sc-or-null ·
;; toStr → sc-to-str · newScope → sc-new · newNsContext → nsc-new. The notes
;; say why none could be a same-name leaf while JavaScript classes held the
;; state, and which JS semantics the native bodies keep.
;; addJsModule — the forward LOOKS like the addAlias/addRefer shape, but the
;;   METHOD it forwarded to is not idempotent: NsContext.addJsModule did
;;   `this.jsModules.push({...})` and returned undefined, while addAlias and
;;   addRefer are keyed SETS (`this.aliases[alias] = ns`), where a repeat is
;;   harmless. It also resolved its refers accumulator (`_resolveAccum(refers)`)
;;   and resynced the NSCTX shadow (`_syncNsctx()`). Every call appends a
;;   record, so a doubled call silently duplicates the :require entry;
;;   nsc-add-js-module! appends to the js-module LIST-form the same way.
;; addGitDepRepo / addGitDepPin — normalized every absent pin `?? undefined`;
;;   require_system's "^{:git/repo} without sha defaults to HEAD" asserts
;;   `opts.sha === undefined`, NOT null. `js-obj` stores a nil, i.e. null, so
;;   that distinction would be lost; the NSMOD pin mask (slot 9: sha 1 · tag 2
;;   · branch 4) records which pins are present.
;; addWasmModule / addWitModule — statement bodies that `.push` onto
;;   ctx.wasmModules / ctx.witModules and then `_syncNsctx()`: the
;;   addJsModule class, twice over.
;; addImport / setMeta — keyed sets, so the mutation itself is idempotent,
;;   but both ended in `_syncNsctx()` (`if (scopeFrameProducerActive())
;;   this._nsctx = _nsctxRebuild(this)`), the NSCTX slab-shadow rebuild —
;;   state coupling, not a pure body.
;; setNextSlot — `scope.nextSlot = n` followed by the SFRAME rebuild
;;   `if (scopeFrameProducerActive()) scope._sframe = _scopeRebuildFrame(scope)`,
;;   like closedOverAdd / setIsFn / setIsLoop, which also rebuilt the SFRAME.
;; orNull — `(x) => x || null` is JS truthiness, and `(or x nil)` is
;;   CLOJURE truthiness: JS makes 0, "", and NaN falsy while VS makes only nil
;;   and false falsy, so the two disagree on a 0 / "" :bind or :memory opt.
;;   sc-or-null spells the JS-falsy test out in this ns: a cross-ns require on
;;   this file's `(ns vs.analyzer-scope)` form hits the leg-layered cross-ns
;;   alias problem (see the loop-budget note in analyzer.vs).
;; toStr — `(x) => String(x)` needs the BARE global `String`, and every
;;   in-cluster `js/…` call is DOTTED, so that lowering is unproven; `(str x)`
;;   is not equivalent (nil renders "" where String(null) is "null"), so
;;   sc-to-str maps nil to "null" itself.
;; throwErr — EFFECT-ABI-special: a .vs defn of the host name frames as a vs1
;;   member, and both routes then trap message-less (see the host-throw-error
;;   note in analyzer.vs). The parse family calls sc-throw! instead.
;; newScope / newNsContext — `new Scope` / `new NsContext`, the constructors
;;   of the JavaScript classes that held the state; sc-new / nsc-new mint the
;;   SFRAME / NSCTX blocks directly.

;; ---- scope natives ----
;; Two reader predicates parse-require calls that have no host body:
;; native here, by the same-name-defn recipe of present? / meta-get (the
;; in-module legs are jit_wasm.vs's native arms for the same names).
;; string-literal?(x): typeof x==='string' && !isSym(x).
;; git-prefix-ns?(ns): ns starts with "io.github." or "io.gitlab.".
;;
;; The string test is spelled (vs.core/rt-str? …) — the ground runtime row
;; (prog:vs.core/rt-str?, kernel/string_is_string), the same device
;; analyzer.vs uses for (vs.core/rt-char? …). Measured on the phase-2 chain
;; (2026-10-18): in the pair-built lineage (gen1) every core-var spelling of
;; this test binds to a name-throwing stub, so gen1 RUN-TRIPs at form 0 of
;; any file whose ns form carries a vector libspec (vs.wasm.backend /
;; vs.wasm.encode first): bare (string? …) records a fossil leaf the link
;; binds to the template's stub; string-form? is a predicate the current
;; analyzer inlines, so no lineage ever grew a serving row for its qualified
;; leaf; (vs.core/string? …) binds to a stub under both the branch cut and a
;; main-boot cut — the real member vs.core/prog--string?--1 is reached only
;; through the core roster, which pair-built resolution does not consult for
;; a vs.* file's own fossil leaves. Ground prog: rows bind in every lineage.
(defn string-literal? [x]
  (if (vs.core/rt-str? x) (not (reader-symbol? x)) false))
(defn git-prefix-ns? [ns]
  (if (vs.core/rt-str? ns)
    (if (git-prefix? ns "io.github.") true (git-prefix? ns "io.gitlab."))
    false))

;; The NATIVE Scope / NsContext API over the scope-frame slab blocks (SFRAME /
;; SBIND / NSCTX / NSMOD; same layout and type keys as the slab substrate).
;; Every function takes the scope/ns as the analyzer holds it — a JS handle
;; on Node (resolved to its slab shadow through the `scope-frame-abs` /
;; `ns-context-abs` bridges, which also accept an abs offset) or the
;; SFRAME/NSCTX OFFSET itself in-module (the identity arm on the same two
;; names) — and reads / writes the block through the seven slab-frame
;; primitives (`frame-slot-int/-offset/-string`,
;; `frame-set-slot-int/-offset/-string`, `frame-create`; Node bodies in the
;; scope runtime, in-module arms in jit_wasm.vs). Sub-collections
;; (the bindings MAP-form, the closedOver SET-form of raw i32 slots, the
;; aliases / refers / imports MAP-forms, the defs SET-form, the module
;; LIST-forms) are FORM blocks: `frame-count` (count @+16) counts them and
;; the slot primitives read their elements. Mutators follow CLAUDE.md rule 12
;; (never zero; builders full-init): REBUILD the sub-form with the change and
;; OVERWRITE the header slot; the frame's identity (its offset) is stable, so
;; the analyzer's imperative use (bind on a scope held in a local; lookup
;; capturing into an enclosing fn frame) keeps its semantics. Every producer
;; full-inits every slot it allocates (frame-create zeroes nothing).
;;
;; Entry (SBIND) readers: bind-slot · bind-type · bind-rest? · bind-scope.
;; Scope:  sc-new · sc-child · sc-fn-child · sc-loop-child · sc-parent ·
;;         sc-next-slot · sc-fn? · sc-loop? · sc-binding · sc-lookup ·
;;         sc-closed-over-count · sc-closed-over-at · sc-bind! · sc-bind-self!
;;         · sc-closed-over-add! · sc-set-fn! · sc-set-loop! · sc-set-next-slot!
;; Ns:     nsc-new · nsc-name · nsc-defs-has? · nsc-resolve · nsc-resolve-alias
;;         · nsc-resolve-refer · nsc-import-get · nsc-meta · nsc-add-def! ·
;;         nsc-add-alias! · nsc-add-refer! · nsc-add-import! · nsc-set-meta! ·
;;         nsc-js-modules · nsc-git-deps · nsc-wasm-modules · nsc-wit-modules ·
;;         nsmod-count · nsmod-at · nsmod-kind · nsmod-ns · nsmod-alias ·
;;         nsmod-from · nsmod-wit · nsmod-world · nsmod-interface · nsmod-repo
;;         · nsmod-sha · nsmod-tag · nsmod-branch · nsmod-version
;; JS-method parity (the Node field-bag methods these replace):
;;   bind(name,{type,rest}) → sc-bind! [s name type rest] → slot (int); the JS
;;   Map.set position rule holds (an existing key keeps its position).
;;   lookup(name) → sc-lookup → SBIND tagged scope "local" | nil, with the
;;   fn-boundary closedOver capture (the JS `this.closedOver.add(found.slot)`).
;;   closedOverAll() → sc-closed-over-count / sc-closed-over-at (insertion order).
;;   resolve/resolveAlias/defsHas/importGet → nsc-*. addAlias/addRefer/addDef/
;;   addImport/setMeta → nsc-*!. child/fnChild/loopChild/bindSelf → sc-*.

(def -SFRAME-TK 1397117517)   ;; 'SFRM'
(def -SBIND-TK  1396854340)   ;; 'SBND'
(def -NSCTX-TK  1313035352)   ;; 'NCTX'
(def -FORM-MAP-TK 1835103264) ;; 'map '
(def -FORM-SET-TK 1936028704) ;; 'set '

;; resolve — handle or offset → validated abs; a non-scope WALLS loudly.
(defn -sf [s]
  (let [a (scope-frame-abs s)]
    (if (< a 0) (throw (ex-info "sc: not a Scope (no SFRAME)" nil)) a)))
(defn -nx [ns]
  (let [a (ns-context-abs ns)]
    (if (< a 0) (throw (ex-info "nsc: not an NsContext (no NSCTX)" nil)) a)))

;; ── SBIND entry readers ─────────────────────────────────────────────────
(defn bind-slot [e] (frame-slot-int e 0))
(defn bind-type [e] (frame-slot-string e 1))
(defn bind-rest? [e] (not (= 0 (frame-slot-int e 2))))
(defn bind-scope [e] (frame-slot-string e 3))

(defn -sbind-new [slot type rest scope]
  (let [b (frame-create -SBIND-TK 4)]
    (frame-set-slot-int b 0 slot)
    (frame-set-slot-string b 1 type)
    (frame-set-slot-int b 2 (if rest 1 0))
    (frame-set-slot-string b 3 scope)
    b))
;; `{...entry, scope: 'local'}` — a fresh SBIND with scope tagged.
(defn -sbind-tag-local [e]
  (-sbind-new (bind-slot e) (bind-type e) (bind-rest? e) "local"))

;; ── MAP-form [keyLeaf value …] scans (keys compared by content) ─────────
;; index of key in m (the key slot), or -1 — m may be 0 (empty).
(defn -map-index [m k]
  (if (= 0 m)
    -1
    (let [n (frame-count m)]
      (loop [i 0]
        (if (>= i n)
          -1
          (if (= (frame-slot-string m i) k) i (recur (+ i 2))))))))
;; the value slot (raw offset) for key k, or 0.
(defn -map-get-off [m k]
  (let [i (-map-index m k)]
    (if (< i 0) 0 (frame-slot-offset m (+ i 1)))))
;; the value slot as a string, or nil.
(defn -map-get-str [m k]
  (let [i (-map-index m k)]
    (if (< i 0) nil (frame-slot-string m (+ i 1)))))
;; Map.set / obj[k]=v: an existing key keeps its position (value overwritten in
;; the rebuilt copy), a new key appends. `v` is stored through setter `kind`:
;; 0 = an offset (an SBIND), 1 = a string.
(defn -map-put [m k v kind]
  (let [n (if (= 0 m) 0 (frame-count m))
        hit (-map-index m k)
        size (if (< hit 0) (+ n 2) n)
        nm (frame-create -FORM-MAP-TK size)]
    (loop [i 0]
      (when (< i n)
        (frame-set-slot-offset nm i (frame-slot-offset m i))
        (recur (+ i 1))))
    (if (< hit 0)
      (do (frame-set-slot-string nm n k)
          (if (= kind 1) (frame-set-slot-string nm (+ n 1) v) (frame-set-slot-offset nm (+ n 1) v)))
      (if (= kind 1) (frame-set-slot-string nm (+ hit 1) v) (frame-set-slot-offset nm (+ hit 1) v)))
    nm))

;; ── SET-form scans ──────────────────────────────────────────────────────
;; a SET-form of STRING_LEAF names (the NSCTX defs set)
(defn -nameset-new
  "an empty HASHED name set of cap slots (a power of two): a SET-form frame [count, cap name slots], every slot written
   empty (0) — the builder writes what it hands out"
  [cap]
  (let [s (frame-create -FORM-SET-TK (+ cap 1))]
    (frame-set-slot-int s 0 0)
    (loop [i 1]
      (when (<= i cap) (frame-set-slot-offset s i 0) (recur (+ i 1))))
    s))

(defn -name-hash
  "a name's probe hash over its leaf's bytes, a word at a time (a STRING leaf: length @+16, bytes from +24 — read as
   jit_wasm.vs -cid-leaf reads them), the last word masked to the length (the bytes past it are whatever the block
   held); h*31 xor word, kept to 24 bits so every step stays an i32. The compiler's own code: MEASURED with (hash k)
   gen-1's smoke compile trapped at stage 2 (`X 2 0 3201 hash`, not a callee in the builder), and with (.charCodeAt
   k i) THE LINK dropped the member (DROP_HC: an interop call) and left it unresolved"
  [k]
  (let [n (frame-count k)]
    (loop [i 0
           h n]
      (if (< (* i 4) n)
        (let [m (- n (* i 4))
              w (frame-slot-int k i)
              w (cond
                  (= m 1) (bit-and w 255)
                  (= m 2) (bit-and w 65535)
                  (= m 3) (bit-and w 16777215)
                  :else w)]
          ;; a word's top byte is folded back in, and the finished hash's high bits into the low ones a table's mask keeps:
          ;; MEASURED before (2026-12-24, cohost.core's def names in 1,024 slots): the 24-bit mask dropped every fourth
          ;; character and the low bits read only the first of each four, so a lookup compared 1.96 names, 42 at worst
          ;; (now 1.35 and 7)
          (recur (+ i 1) (bit-and (bit-xor (bit-xor (* h 31) (bit-and w 16777215))
                                           (* (bit-and (bit-shift-right w 24) 255) 2654))
                                  16777215)))
        (let [a (bit-xor h (bit-shift-right h 7))] (bit-xor a (bit-shift-right a 13)))))))

(defn -nameset-probe
  "the slot of name k in hashed name set s, or the empty slot k would take: open addressing from (-name-hash k), names
   compared by content"
  [s k]
  (let [m (- (frame-count s) 2)]
    (loop [j (bit-and (-name-hash k) m)]
      (let [i (+ j 1)]
        (if (= 0 (frame-slot-offset s i))
          i
          (if (= (frame-slot-string s i) k) i (recur (bit-and (+ j 1) m))))))))

(defn -nameset-has?
  "does hashed name set s (0: empty) hold name k — one probe chain, not a scan. MEASURED why: the defs set was a flat
   list copied whole on every add and scanned by content on every lookup, and the analyzer asks it for most symbols it
   resolves, so a resident session's analysis of a form grew with the defs before it (3.5 -> 14 ms per tiny defn over
   2,000 forms)"
  [s k]
  (if (= 0 s) false (not (= 0 (frame-slot-offset s (-nameset-probe s k))))))
(defn -nameset-add
  "hashed name set s (0: empty) with name k: k in its probe slot, in place (the set is the NSCTX's own, held nowhere
   else); past half full the set is rebuilt at twice the capacity and that set answered. The add is amortized O(1)"
  [s k]
  (let [s (if (= 0 s) (-nameset-new 16) s)
        i (-nameset-probe s k)]
    (if (not (= 0 (frame-slot-offset s i)))
      s
      (let [n (+ (frame-slot-int s 0) 1)
            cap (- (frame-count s) 1)]
        (if (> (* 2 n) cap)
          (let [g (-nameset-new (* 2 cap))]
            (loop [j 1]
              (when (<= j cap)
                (let [o (frame-slot-offset s j)]
                  (when (not (= 0 o))
                    (frame-set-slot-offset g
                                           (-nameset-probe g
                                                           (frame-slot-string s
                                                                              j))
                                           o)
                    (frame-set-slot-int g 0 (+ (frame-slot-int g 0) 1))))
                (recur (+ j 1))))
            (-nameset-add g k))
          (do
            (frame-set-slot-string s i k)
            (frame-set-slot-int s 0 n)
            s))))))
;; a SET-form of RAW i32 slots (the SFRAME closedOver set)
(defn -slotset-has? [s slot]
  (if (= 0 s)
    false
    (let [n (frame-count s)]
      (loop [i 0]
        (if (>= i n)
          false
          (if (= (frame-slot-int s i) slot) true (recur (+ i 1))))))))
(defn -slotset-add [s slot]
  (if (-slotset-has? s slot)
    s
    (let [n (if (= 0 s) 0 (frame-count s))
          ns (frame-create -FORM-SET-TK (+ n 1))]
      (loop [i 0]
        (when (< i n)
          (frame-set-slot-int ns i (frame-slot-int s i))
          (recur (+ i 1))))
      (frame-set-slot-int ns n slot)
      ns)))

;; ── Scope (SFRAME: 0 parent · 1 nextSlot · 2 isLoop · 3 isFn · 4 bindings · 5 closedOver)
(defn -sframe-new [parent-abs next-slot]
  (let [f (frame-create -SFRAME-TK 6)]
    (frame-set-slot-offset f 0 parent-abs)
    (frame-set-slot-int f 1 next-slot)
    (frame-set-slot-int f 2 0)
    (frame-set-slot-int f 3 0)
    (frame-set-slot-offset f 4 0)
    (frame-set-slot-offset f 5 0)
    f))
(defn sc-new [] (-sframe-new 0 0))
(defn sc-parent [s]
  (let [p (frame-slot-offset (-sf s) 0)]
    (if (= 0 p) nil p)))
(defn sc-next-slot [s] (frame-slot-int (-sf s) 1))
(defn sc-loop? [s] (= 1 (frame-slot-int (-sf s) 2)))   ;; slot 2: 1 a loop, 2 a try (sc-try-child), 0 neither
(defn sc-fn? [s] (not (= 0 (frame-slot-int (-sf s) 3))))
(defn sc-set-next-slot! [s n] (do (frame-set-slot-int (-sf s) 1 n) nil))
(defn sc-set-loop! [s b] (do (frame-set-slot-int (-sf s) 2 (if b 1 0)) nil))
(defn sc-set-fn! [s b] (do (frame-set-slot-int (-sf s) 3 (if b 1 0)) nil))
;; child — `new Scope(this)`: parent link + the parent's nextSlot.
(defn sc-child [s]
  (let [a (-sf s)]
    (-sframe-new a (frame-slot-int a 1))))
;; fnChild — child + isFn; an explicit startSlot overrides nextSlot.
(defn sc-fn-child [s start-slot]
  (let [c (sc-child s)]
    (sc-set-fn! c true)
    (when (not (nil? start-slot)) (sc-set-next-slot! c start-slot))
    c))
(defn sc-loop-child [s]
  (let [c (sc-child s)]
    (sc-set-loop! c true)
    c))
;; the binding entry stored under name in THIS frame (no chain walk), or nil.
(defn sc-binding [s name]
  (let [b (-map-get-off (frame-slot-offset (-sf s) 4) name)]
    (if (= 0 b) nil b)))
;; bind — `slot = nextSlot++; entry = {slot, type[, rest]}; bindings.set(name, entry)` → slot
(defn sc-bind! [s name type rest]
  (let [a (-sf s)
        slot (frame-slot-int a 1)]
    (frame-set-slot-offset a 4 (-map-put (frame-slot-offset a 4) name (-sbind-new slot type rest nil) 0))
    (frame-set-slot-int a 1 (+ slot 1))
    slot))
;; bindSelf — `bindings.set(name, {slot, type:'fnself'})` (nextSlot untouched)
(defn sc-bind-self! [s name slot]
  (let [a (-sf s)]
    (frame-set-slot-offset a 4 (-map-put (frame-slot-offset a 4) name (-sbind-new slot "fnself" false nil) 0))
    nil))
(defn sc-closed-over-add! [s slot]
  (let [a (-sf s)]
    (frame-set-slot-offset a 5 (-slotset-add (frame-slot-offset a 5) slot))
    nil))
(defn sc-closed-over-count [s]
  (let [c (frame-slot-offset (-sf s) 5)]
    (if (= 0 c) 0 (frame-count c))))
(defn sc-closed-over-at [s i] (frame-slot-int (frame-slot-offset (-sf s) 5) (bit-or (+ i 0.0) 0)))   ;; the index form (see nsmod-at)
;; lookup — the chain walk with the fn-boundary capture:
;;   local = bindings.get(name); if local → {...local, scope:'local'}
;;   parent → found = parent.lookup(name); if found && found.scope=='local' && isFn → closedOver.add(found.slot); found
;;   else nil
(defn sc-lookup [s name]
  (let [a (-sf s)
        local (-map-get-off (frame-slot-offset a 4) name)]
    (if (not (= 0 local))
      (-sbind-tag-local local)
      (let [p (frame-slot-offset a 0)]
        (if (= 0 p)
          nil
          (let [found (sc-lookup p name)]
            (when (and (not (nil? found))
                       (= (bind-scope found) "local")
                       (not (= 0 (frame-slot-int a 3))))
              (sc-closed-over-add! a (bind-slot found)))
            found))))))

;; ── NsContext (NSCTX: 0 name · 1 aliases · 2 defs · 3 refers · 4 imports ·
;;    5 jsModules · 6 gitDeps · 7 wasmModules · 8 witModules · 9 meta · 10 the refers' index, THE REFERS' INDEX)
(defn nsc-new [name]
  (let [x (frame-create -NSCTX-TK 11)]
    (frame-set-slot-string x 0 (if (nil? name) "user" name))
    (loop [i 1]
      (when (< i 11)
        (frame-set-slot-offset x i 0)
        (recur (+ i 1))))
    x))
(defn nsc-name [ns] (frame-slot-string (-nx ns) 0))
(defn nsc-defs-has? [ns nm] (-nameset-has? (frame-slot-offset (-nx ns) 2) nm))
(defn nsc-resolve-alias [ns alias] (-map-get-str (frame-slot-offset (-nx ns) 1) alias))
;; THE REFERS' INDEX (NSCTX slot 10): a refer's name -> where it stands in the refers map, by one probe chain, as the
;; defs set is asked (-nameset-has?). The map (slot 3) keeps the refers in order for nsc-refers-text. MEASURED before
;; (2026-12-24, the dev image of pair 7f39dc69, a session): every source on THE DEFAULT CORE refers cohost.core's 646
;; publics, and each name the analyzer resolved scanned them by content — 907 us a miss, 1,239 us a hit at 600 of 646,
;; 549 ms to build the map; through the index 33 us a miss. An entry is two slots, the name and an int: 0 for an empty
;; one, else (position + 1) * 2, plus 1 for a name core-inlined? answers
(def -REFIX-TK 0x52495831)                                       ;; 'RIX1' (odd: never leaf-like)
(defn -refix-new [cap]                                           ;; cap entries, a power of two; every slot written
  (let [x (frame-create -REFIX-TK (+ 1 (* 2 cap)))]
    (frame-set-slot-int x 0 0)
    (loop [i 1]
      (when (<= i (* 2 cap))
        (frame-set-slot-offset x i 0)
        (frame-set-slot-int x (+ i 1) 0)
        (recur (+ i 2))))
    x))
(defn -refix-probe [x k]                                         ;; k's name slot, or the empty one k would take
  (let [m (- (bit-shift-right (frame-count x) 1) 1)]
    (loop [j (bit-and (-name-hash k) m)]
      (let [i (+ 1 (* 2 j))]
        (if (= 0 (frame-slot-int x (+ i 1)))
          i
          (if (= (frame-slot-string x i) k) i (recur (bit-and (+ j 1) m))))))))
(defn -refix-put! [x k e]                                        ;; k's entry is e; x has room (-refix-room)
  (let [i (-refix-probe x k)]
    (when (= 0 (frame-slot-int x (+ i 1)))
      (frame-set-slot-string x i k)
      (frame-set-slot-int x 0 (+ (frame-slot-int x 0) 1)))
    (frame-set-slot-int x (+ i 1) e)
    nil))
(defn -refix-room [x more]                                       ;; x (0: none) with room for more names, at most half full
  (let [n (if (= 0 x) 0 (frame-slot-int x 0))
        cap (if (= 0 x) 0 (bit-shift-right (frame-count x) 1))]
    (if (<= (* 2 (+ n more)) cap)
      x
      (let [g (-refix-new (loop [c 16] (if (>= c (* 2 (+ n more))) c (recur (* 2 c)))))]
        (loop [i 1]
          (when (<= i (* 2 cap))
            (when (not (= 0 (frame-slot-int x (+ i 1))))
              (-refix-put! g (frame-slot-string x i) (frame-slot-int x (+ i 1))))
            (recur (+ i 2))))
        g))))
(defn -refix-get [x k]                                           ;; k's entry, 0 when k is not referred
  (if (= 0 x) 0 (frame-slot-int x (+ (-refix-probe x k) 1))))
;; THE NAMES CLOJURE'S COMPILER INLINES: core.clj's fns whose definition carries :inline (1.12.0's, less the array casts
;; its definline makes). (+ a b) compiles on the JVM to Numbers.add(a, b) and never reads the var #'+, so a redefinition
;; of one does not reach a call of it. On THE DEFAULT CORE such a call therefore compiles as it does under VS's own core
;; — the operation, not a call of core.clj's fn over the shim's fn over the operation — and the name in any other
;; position, or #'+, is still cohost.core's var (nsc-resolve-refer-var). MEASURED before (2026-12-24, pair 7f39dc69, ns a
;; call, VS's own core / the default core): quot 123 / 1,418, min 122 / 1,702, (= c \a) 90 / 3,018, get 2,257 / 6,390, and
;; mod, core.clj's fn over them, 6 / 4,068 (docs/receipts/2026-12-24-merge-pair/default-core-ops.txt)
(def core-inlines-text
  (str "nil? identical? = compare int < inc' inc +' + *' * / -' - <= > >= == max min abs dec' dec zero? count "
       "nth pos? neg? unchecked-inc-int unchecked-inc unchecked-dec-int unchecked-dec unchecked-negate-int "
       "unchecked-negate unchecked-add-int unchecked-add unchecked-subtract-int unchecked-subtract "
       "unchecked-multiply-int unchecked-multiply unchecked-divide-int unchecked-remainder-int quot rem bit-not "
       "bit-and bit-or bit-xor bit-and-not bit-shift-left bit-shift-right unsigned-bit-shift-right get boolean "
       "reduced? num long float double short byte char unchecked-byte unchecked-short unchecked-char "
       "unchecked-int unchecked-long unchecked-float unchecked-double alength aclone aget aset float-array "
       "boolean-array byte-array char-array short-array double-array object-array int-array long-array NaN? "
       "infinite?"))
(def core-inlines (atom 0))                                      ;; the names above as a hashed set, made once
(defn core-inline? [nm]
  (let [s @core-inlines
        s (if (= 0 s)
            (let [t core-inlines-text
                  n (string-length t)
                  g (loop [i 0 from 0 g (-nameset-new 256)]
                      (if (> i n)
                        g
                        (if (if (= i n) true (= (subs t i (+ i 1)) " "))
                          (recur (+ i 1) (+ i 1) (-nameset-add g (subs t from i)))
                          (recur (+ i 1) from g))))]
              (reset! core-inlines g)
              g)
            s)]
    (-nameset-has? s nm)))
(defn core-inlined? [nsname nm] (if (= nsname "cohost.core") (core-inline? nm) false))
;; the var a refer names, whatever the position: #'x, x as a value
(defn nsc-resolve-refer-var [ns sym]
  (let [x (-nx ns)
        e (-refix-get (frame-slot-offset x 10) sym)]
    (if (= 0 e) nil (frame-slot-string (frame-slot-offset x 3) (bit-shift-right e 1)))))
;; the refer a call head names, nil for an inlined core name — "is this name the core's?" to every asker that reads nil so
(defn nsc-resolve-refer [ns sym]
  (let [x (-nx ns)
        e (-refix-get (frame-slot-offset x 10) sym)]
    (if (= 0 e)
      nil
      (if (= 1 (bit-and e 1)) nil (frame-slot-string (frame-slot-offset x 3) (bit-shift-right e 1))))))
(defn nsc-import-get [ns nm] (-map-get-str (frame-slot-offset (-nx ns) 4) nm))
;; resolve — `defs.has(sym) ? name/sym : refers[sym] || null`
(defn nsc-resolve [ns sym]
  (if (nsc-defs-has? ns sym)
    (str (nsc-name ns) "/" sym)
    (nsc-resolve-refer ns sym)))
(defn nsc-resolve-var [ns sym]                                   ;; nsc-resolve over nsc-resolve-refer-var
  (if (nsc-defs-has? ns sym)
    (str (nsc-name ns) "/" sym)
    (nsc-resolve-refer-var ns sym)))
;; the aliases as "a t a t …" text — what the analyzer hands vs.core at run time (analyzer.vs ns-load-form, UP1 finish
;; unit 4: the run-time *ns*'s aliases)
(defn nsc-aliases-text [ns]
  (let [m (frame-slot-offset (-nx ns) 1)]
    (if (= 0 m)
      ""
      (let [n (frame-count m)]
        (loop [i 0 out ""]
          (if (>= i n) out (recur (+ i 1) (str out (if (= i 0) "" " ") (frame-slot-string m i)))))))))
(defn nsc-refers-text [ns]
  ;; the refers as "name qualified name qualified …" text — what the analyzer hands vs.core at
  ;; run time beside the aliases (analyzer.vs ns-load-form), so a run-time ns-refers / resolve
  ;; reads the same mappings the analyzer resolved with (register #43). Linear: the slots are pushed on one accumulator
  ;; and joined once (rt-accnew / rt-accpush / rt-str-all, vs.core/vs-json-escape-str's builder). MEASURED before
  ;; (2026-12-21, dev image d3831ba2b7643aee, `session exec`): the text grew by one `str` per slot, so 600 refers (1,200
  ;; slots, a 14,179-byte text) copied the growing text 1,200 times and the session's memory grew 1,281 -> 1,601 pages
  ;; (20 MB) for one call; the accumulator built the same text with no page added. Every source on THE DEFAULT CORE
  ;; refers cohost.core's ~600 publics, and THE SESSION kept what each ns form's compile allocated: usermanager's
  ;; harvest ran the 2 GiB slab out at its 131st of 144 files
  (let [m (frame-slot-offset (-nx ns) 3)]
    (if (= 0 m)
      ""
      (let [n (frame-count m)
            o (vs.core/rt-accnew)]
        (loop [i 0]
          (when (< i n)
            (when (> i 0) (vs.core/rt-accpush o " "))
            (vs.core/rt-accpush o (frame-slot-string m i))
            (recur (+ i 1))))
        (let [k (vs.core/rt-seqkind o)] (if (= k 0) "" (vs.core/rt-str-all o k (vs.core/rt-seqn o k))))))))
;; the (:refer-clojure :only …) names as "n n …" text, for the run-time ns (ns-load-form)
(defn nsc-onlys-text [ns]
  (let [d (frame-slot-offset (-nx ns) 2)
        n (if (= 0 d) 0 (frame-count d))]
    (loop [i 0
           out ""]
      (if (< i n)
        (let [x (if (or (= i 0) (= 0 (frame-slot-offset d i)))
                  ""
                  (frame-slot-string d i))]  ;; the hashed set: slot 0 its count
          (recur (+ i 1)
                 (if (and (> (string-length x) 10)
                          (= (subs x 0 10) "--vs-only/"))
                   (str out (if (= out "") "" " ") (subs x 10 (string-length x)))
                   out)))
        out))))
(defn nsc-add-def! [ns nm]
  (let [x (-nx ns)]
    (frame-set-slot-offset x 2 (-nameset-add (frame-slot-offset x 2) nm))
    nil))
(defn nsc-add-alias! [ns alias target]
  (let [x (-nx ns)]
    (frame-set-slot-offset x 1 (-map-put (frame-slot-offset x 1) alias target 1))
    nil))
(defn nsc-add-refer! [ns sym qn]
  (let [x (-nx ns)
        m (frame-slot-offset x 3)
        ix (-refix-room (frame-slot-offset x 10) 1)
        e (-refix-get ix sym)
        p (if (= 0 e) (if (= 0 m) 0 (frame-count m)) (- (bit-shift-right e 1) 1))]
    (-refix-put! ix sym (+ (* 2 (+ p 1)) (if (if (= qn (str "cohost.core/" sym)) (core-inline? sym) false) 1 0)))
    (frame-set-slot-offset x 10 ix)
    (frame-set-slot-offset x 3 (-map-put m sym qn 1))
    nil))
;; addRefer for each name of names[0, upto) (a LIST-form), to "<nsname>/<name>": the refers map built once. A name the map
;; holds keeps its position and a new one appends, once: the index hands out the positions first, so the frame is sized
;; for them and every slot it holds is written (the map's copied, then each name's own two)
(defn nsc-add-refers! [ns nsname names upto]
  (let [x (-nx ns)
        m (frame-slot-offset x 3)
        n (if (= 0 m) 0 (frame-count m))
        ix (-refix-room (frame-slot-offset x 10) upto)
        end (loop [k 0 at n]
              (if (< k upto)
                (let [r (frame-slot-string names k)
                      e (-refix-get ix r)
                      p (if (= 0 e) at (- (bit-shift-right e 1) 1))]
                  (-refix-put! ix r (+ (* 2 (+ p 1)) (if (core-inlined? nsname r) 1 0)))
                  (recur (+ k 1) (if (= 0 e) (+ at 2) at)))
                at))
        nm (frame-create -FORM-MAP-TK end)]
    (loop [i 0]
      (when (< i n)
        (frame-set-slot-offset nm i (frame-slot-offset m i))
        (recur (+ i 1))))
    (loop [k 0]
      (when (< k upto)
        (let [r (frame-slot-string names k)
              p (- (bit-shift-right (-refix-get ix r) 1) 1)]
          (frame-set-slot-string nm p r)
          (frame-set-slot-string nm (+ p 1) (str nsname "/" r)))
        (recur (+ k 1))))
    (frame-set-slot-offset x 10 ix)
    (frame-set-slot-offset x 3 nm)
    nil))
(defn nsc-add-import! [ns nm qn]
  (let [x (-nx ns)]
    (frame-set-slot-offset x 4 (-map-put (frame-slot-offset x 4) nm qn 1))
    nil))
;; meta — the (ns …) metadata map FORM (a reader map form offset), or nil.
(defn nsc-set-meta! [ns m] (do (frame-set-slot-offset (-nx ns) 9 m) nil))
(defn nsc-meta [ns]
  (let [m (frame-slot-offset (-nx ns) 9)]
    (if (= 0 m) nil m)))
;; lang? — true when the (ns …) attr-map (the meta form above) carries `:vs/lang true`: the explicit marker of a LANGUAGE
;; namespace (vs/docs/semantics.md "Which namespaces get the language's model", L10 C1-C4). The analyzer's model routing
;; (text-chars-ns?, user-def-meta?, num-ns?) reads this and never the namespace's name: a namespace is a language
;; namespace because its ns form says so, so `clojure.mylib` and `js.mylib` are user namespaces unless marked. The
;; meta form is a reader MAP form, a flat key/value walk (the keys are keyword forms: `:vs/lang` is name "lang", ns "vs").
(defn nsc-lang? [ns]
  (let [m (nsc-meta ns)]
    (if (nil? m)
      false
      (if (form-map? m)
        (let [n (scope-form-count m)]
          (loop [i 0]
            (if (>= i n)
              false
              (let [k (form-nth m i)]
                (if (and (reader-keyword? k) (= (.-name k) "lang") (= (vs.reader/keyword-ns k) "vs")
                         (= (form-nth m (+ i 1)) true))
                  true
                  (recur (+ i 2)))))))
        false))))
;; module LIST-forms of NSMOD blocks (0 ⇒ empty); nsmod-count/-at iterate.
(defn nsc-js-modules [ns] (frame-slot-offset (-nx ns) 5))
(defn nsc-git-deps [ns] (frame-slot-offset (-nx ns) 6))
(defn nsc-wasm-modules [ns] (frame-slot-offset (-nx ns) 7))
(defn nsc-wit-modules [ns] (frame-slot-offset (-nx ns) 8))
(defn nsmod-count [l] (if (= 0 l) 0 (frame-count l)))
(defn nsmod-at [l i] (frame-slot-offset l (bit-or (+ i 0.0) 0)))   ;; the index form: a by-name index may be a boxed f64 (jit_wasm.vs -acc-nth)
;; NSMOD (one shape, union over the 4 kinds): 0 kind (1 js · 2 git · 3 wasm · 4 wit)
;; · 1 ns/specifier · 2 alias · 3 from · 4 repo|wit · 5 sha|world · 6 tag|interface
;; · 7 branch · 8 version · 9 pinFlags
(defn nsmod-kind [m] (frame-slot-int m 0))
(defn nsmod-ns [m] (frame-slot-string m 1))
(defn nsmod-alias [m] (frame-slot-string m 2))
(defn nsmod-from [m] (frame-slot-string m 3))
(defn nsmod-wit [m] (frame-slot-string m 4))
(defn nsmod-repo [m] (frame-slot-string m 4))
(defn nsmod-world [m] (frame-slot-string m 5))
(defn nsmod-sha [m] (frame-slot-string m 5))
(defn nsmod-interface [m] (frame-slot-string m 6))
(defn nsmod-tag [m] (frame-slot-string m 6))
(defn nsmod-branch [m] (frame-slot-string m 7))
(defn nsmod-version [m] (frame-slot-string m 8))

;; ── the three pure helpers the parse family calls ──
;; They use the module's own `sc-*` names, not the host spellings
;; (`to-string` / `or-null` / `host-throw-error`): under a host spelling the
;; committed pair routes all 13 call heads out to u.f1 host imports even
;; though the bodies here are native. With `sc-*` names the calls stay
;; in-module on every leg, and the host spellings have no live site here.
;;
;; sc-to-str — JS `String(x)`: nil ⇒ "null" (String(null)); a string is itself; a
;; number renders as str does.
(defn sc-to-str [x] (if (nil? x) "null" (str x)))
;; sc-or-null — JS `x || null`: the JS-FALSY test spelled out (nil · false · 0 ·
;; "" · NaN ⇒ nil), never Clojure truthiness (0 and "" are truthy here).
(defn sc-or-null [x]
  (if (nil? x) nil
    (if (= x false) nil
      (if (= x 0) nil
        (if (= x "") nil
          (if (not (= x x)) nil x))))))
;; sc-throw! — a compile error a program can catch, carrying msg. The reader's error ctor
;; (`vs.reader/reader-error!`, a ground row: program-runtime's $rerr) throws the PROGRAM exception
;; {:message msg :data {:type :reader-exception}} — `(catch :default e (ex-message e))` reads msg, and
;; the compile verb's stage catch names it `X 2 0 <pages> <msg>` (program/xwhy). MEASURED before
;; (revive-2026-10-04.md rows 6, 10): `(throw (js/Error. msg))` lowers to `ex-info`, which inside the
;; pair is a trip — the X row read `X 2 0 1489 ex-info`, the message gone, and no `try` could take it.
(defn sc-throw! [msg] (vs.reader/reader-error! nil msg))

;; ── module records (NSMOD, 13 slots: 0 kind · 1 ns/specifier · 2 alias
;;    · 3 from · 4 repo|wit · 5 sha|world · 6 tag|interface · 7 branch · 8 version ·
;;    9 pinFlags (sha 1 · tag 2 · branch 4 · version-present 8) · 10 refers
;;    (LIST-form of names, 0 ⇒ none) · 11 bind · 12 memory (form offsets, 0 ⇒ none))
(def -NSMOD-TK 1313689412)     ;; 'NMOD'
(def -FORM-LIST-TK 1818850164) ;; 'list'
;; LIST-form append (rebuild n+1; 0 ⇒ empty) — offsets / names
(defn -list-append-off [l off]
  (let [n (if (= 0 l) 0 (frame-count l))
        nl (frame-create -FORM-LIST-TK (+ n 1))]
    (loop [i 0]
      (when (< i n)
        (frame-set-slot-offset nl i (frame-slot-offset l i))
        (recur (+ i 1))))
    (frame-set-slot-offset nl n off)
    nl))
;; ── form-vec-from-acc — a 'vec ' FORM block over an accumulator ─────────
;; The children producer, the same one the `make-form-vector` host bridge
;; implements: resolve the accumulator, then `form-vec-create` over the child
;; offsets (kernel_collections.vs:701). That is the FORM layout every frame here
;; uses (tk@+0 · count@+16 · slots@+24+4i), so it is `frame-create-form` with the
;; 'vec ' typekey and one `frame-set-slot-offset` per child, the same primitives
;; the SFRAME/NSCTX producers above use.
;; The accumulator reads are `scope-form-count` / `form-nth`: on the Node leg
;; both resolve a vec-accum handle (through the kernel-collections
;; resolve-accumulator); hostless they are `$fc` / `$fnth`, whose T_VEC arms
;; read the kernel-vec accumulator (program-runtime.wat). Slots hold the child
;; values RAW (an ANODE offset, a slot int) — `$mv`/`form_from_vec`'s slot
;; ABI and `form-vec-create`'s `-toI32` — so both legs mint the block the
;; ANODE consumers already read. It lives here and not in analyzer.vs because
;; the frame primitives are the scope runtime's bridges on the Node leg.
;; The typekey is the LITERAL 1986356000 ('vec ', kernel_collections.vs form-vec-typekey),
;; not a `def`: a new def would be a var the committed pair never interned, and
;; the boot tier's `bk` keys can only name interned strings (interpreter.wat).
;; `vs.analyzer/vs--form-vec` calls this at every children-list site (23 sites).
;; Prerequisite: every child copied out of the accumulator must ALREADY be an
;; anode offset or a slot int: `frame-set-slot-offset` stores `(bit-or child 0)`,
;; so a plain JS `{op}` node would land as 0 and read back as a nil child
;; (measured on the JS-text leg's quote twin). The analyzer's JS-text leg mints
;; every node bottom-up, so nothing here coerces — and nothing here can: this
;; file has no host reach.
;;
(defn form-vec-from-acc [acc]
  (let [n (if (nil? acc) 0 (scope-form-count acc))
        b (frame-create-form 1986356000 n)]
    (loop [i 0]
      (when (< i n)
        (frame-set-slot-offset b i (form-nth acc i))
        (recur (+ i 1))))
    b))

(defn -strlist-append [l s]
  (let [n (if (= 0 l) 0 (frame-count l))
        nl (frame-create -FORM-LIST-TK (+ n 1))]
    (loop [i 0]
      (when (< i n)
        (frame-set-slot-offset nl i (frame-slot-offset l i))
        (recur (+ i 1))))
    (frame-set-slot-string nl n s)
    nl))
;; every local name scope s sees, each once, innermost first — a macro call's &env (analyzer.vs, USER MACROS; UP1 D2):
;; a string list (-strlist-append's frame; 0 when none), read with sc-names-count / sc-names-at. The frames' binding maps
;; are read directly: sc-lookup would mark a local it finds across a fn boundary closed-over. MEASURED: an accumulator
;; of the names read back through form-nth in the analyzer answered nil, not the string (gen-1 of this lane's corpus).
(defn sc-local-names [s]
  (loop [a (-sf s) l 0]
    (let [m (frame-slot-offset a 4)
          n (if (= 0 m) 0 (frame-count m))
          l2 (loop [i 0 l l]
               (if (< i n)
                 ;; … but not a fn's SELF-NAME (a "fnself" binding): `defn` here names its fn after the def, Clojure's
                 ;; does not, so `&env` in a defn's body held the def's own name (MEASURED, specs/macro/sem/env1.vs
                 ;; against JVM Clojure 1.12.0: `(defn f [a b] (let [a 5] (count &env)))` 3 for 2). The price: an
                 ;; explicitly named `(fn g [] …)`'s `g`, which Clojure's LOCAL_ENV does hold, is not listed either
                 (recur (+ i 2) (let [nm (frame-slot-string m i)]
                                  (if (or (-strlist-has? l nm) (= (frame-slot-string (frame-slot-offset m (+ i 1)) 1) "fnself"))
                                    l
                                    (-strlist-append l nm))))
                 l))
          p (frame-slot-offset a 0)]
      (if (= 0 p) l2 (recur p l2)))))
(defn sc-names-count [l] (if (or (nil? l) (= 0 l)) 0 (frame-count l)))
(defn sc-names-at [l i] (frame-slot-string l (bit-or (+ i 0.0) 0)))   ;; the index form (see nsmod-at)
;; The NSMOD builder is THREE <=5-operand steps. A static call wider than six operands
;; rides the h.Y apply-by-name leg in the uni frame (jit_wasm.vs: u.f0..f6 cap at 6;
;; measured, an 8-operand -nsmod-head and the 8-operand nsc-add-git-dep! /
;; nsc-add-wit-module! calls were this file's three host crossings on the analyze
;; path), so every composed call here stays on direct sibling calls: (-nsmod-new)
;; mints the 13-slot frame, (-nsmod-head! m kind ns alias from) writes slots 0-3,
;; (-nsmod-mid! m s4 s5 s6 s7) slots 4-7, (-nsmod-tail m …) slots 8-12. Rule 12: the
;; composition full-inits every slot; no step is a complete value on its own.
(defn -nsmod-new [] (frame-create -NSMOD-TK 13))
(defn -nsmod-head! [m kind ns alias from]
  (frame-set-slot-int m 0 kind)
  (frame-set-slot-string m 1 ns)
  (frame-set-slot-string m 2 alias)
  (frame-set-slot-string m 3 from)
  m)
(defn -nsmod-mid! [m s4 s5 s6 s7]
  (frame-set-slot-string m 4 s4)
  (frame-set-slot-string m 5 s5)
  (frame-set-slot-string m 6 s6)
  (frame-set-slot-string m 7 s7)
  m)
;; the git pin mask (sha 1 · tag 2 · branch 4), computed at the parse site so the
;; six-operand nsc-git-dep-add! carries it as a value.
(defn -git-pin [sha tag branch]
  (+ (if (nil? sha) 0 1) (+ (if (nil? tag) 0 2) (if (nil? branch) 0 4))))
(defn -nsmod-tail [m version pin refers bind memory]
  ;; slots 8-12; returns the completed NSMOD offset.
  (frame-set-slot-string m 8 version)
  (frame-set-slot-int m 9 pin)
  (frame-set-slot-offset m 10 refers)
  (frame-set-slot-offset m 11 (if (nil? bind) 0 bind))
  (frame-set-slot-offset m 12 (if (nil? memory) 0 memory))
  m)
;; addJsModule(spec, alias, refers, {version}) — record + alias + refers[r] = spec/r
(defn nsc-add-js-module! [ns spec alias refers version]
  (let [x (-nx ns)
        a (if (-truthy-str? alias) alias nil)]
    (frame-set-slot-offset x 5 (-list-append-off (frame-slot-offset x 5)
                                                 (-nsmod-tail (-nsmod-head! (-nsmod-mid! (-nsmod-new) nil nil nil nil) 1 spec a nil) version 8 refers 0 0)))
    (when a (nsc-add-alias! ns a spec))
    (register-refers ns spec refers)
    nil))
;; addGitDep(ns, alias, refers, {repo sha tag branch}) — pins present-flagged
;; six-operand form: m is an NSMOD frame with slots 4-7 (repo sha tag branch) already
;; written by the caller's (-nsmod-mid! (-nsmod-new) …); pin from (-git-pin …).
(defn nsc-git-dep-add! [ns nsname alias refers m pin]
  (let [x (-nx ns)
        a (if (-truthy-str? alias) alias nil)]
    (frame-set-slot-offset x 6 (-list-append-off (frame-slot-offset x 6)
                                                 (-nsmod-tail (-nsmod-head! m 2 nsname a nil) nil pin refers 0 0)))
    (when a (nsc-add-alias! ns a nsname))
    (register-refers ns nsname refers)
    nil))
;; the 8-param entry scope_host.vs routes to by name (:1231/:1233); its own calls are narrow.
(defn nsc-add-git-dep! [ns nsname alias refers repo sha tag branch]
  (nsc-git-dep-add! ns nsname alias refers (-nsmod-mid! (-nsmod-new) repo sha tag branch) (-git-pin sha tag branch)))
(defn nsc-add-wasm-module! [ns nsname alias from bind memory]
  (let [x (-nx ns)]
    (frame-set-slot-offset x 7 (-list-append-off (frame-slot-offset x 7)
                                                 (-nsmod-tail (-nsmod-head! (-nsmod-mid! (-nsmod-new) nil nil nil nil) 3 nsname alias from) nil 0 0 bind memory)))
    nil))
;; six-operand form: m carries slots 4-7 (wit world iface nil) from the caller.
(defn nsc-wit-module-add! [ns nsname alias from m memory]
  (let [x (-nx ns)]
    (frame-set-slot-offset x 8 (-list-append-off (frame-slot-offset x 8)
                                                 (-nsmod-tail (-nsmod-head! m 4 nsname alias from) nil 0 0 0 memory)))
    nil))
;; the 8-param entry scope_host.vs routes to by name (:1237).
(defn nsc-add-wit-module! [ns nsname alias from wit world iface memory]
  (nsc-wit-module-add! ns nsname alias from (-nsmod-mid! (-nsmod-new) wit world iface nil) memory))
(defn nsmod-refers [m] (frame-slot-offset m 10))
;; a wasm / wit module's BOUND NAMES (slot 10, which only js / git modules use for refers): the
;; string "|n1|n2|…|" of the names its ns form synthesized a binding for, "@mem|" appended when the
;; module exports a memory — written by vs.analyzer/vs-ns, read by vs.analyzer/vs-foreign-ref;
;; nil until the ns form is analyzed.
(defn nsmod-bound [m] (let [v (frame-slot-offset m 10)] (if (= 0 v) nil (frame-slot-string m 10))))
(defn nsmod-set-bound! [m s] (do (frame-set-slot-string m 10 s) nil))
(defn nsmod-bind [m] (let [v (frame-slot-offset m 11)] (if (= 0 v) nil v)))
(defn nsmod-memory [m] (let [v (frame-slot-offset m 12)] (if (= 0 v) nil v)))
(defn nsmod-pin-flags [m] (frame-slot-int m 9))
;; TRY scopes (UP1 A3): slot 2 = 2 or 3 — the scope a try's body is analyzed in (2 when the try has a catch or a
;; finally, else 3), and a catch's handler or a finally (3). recur-validate refuses a recur whose loop or fn lies beyond
;; one, with Clojure's compiler's message: 2 "Cannot recur across try", 3 "Can only recur from tail position" (a catch,
;; a finally and a bare try's body are never in tail position). A loop or fn inside the try is its own target.
;; MEASURED before: such a recur compiled and crashed at run time (an out-of-bounds memory access, c0830 / c0831 /
;; c0833) or answered (c0832)
(defn sc-try? [s] (= 2 (frame-slot-int (-sf s) 2)))
(defn sc-try-tail? [s] (= 3 (frame-slot-int (-sf s) 2)))
(defn sc-try-child [s kind]
  (let [c (sc-child s)]
    (frame-set-slot-int (-sf c) 2 kind)
    c))
;; ---- end scope natives ----
