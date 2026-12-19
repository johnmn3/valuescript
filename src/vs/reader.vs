;; reader.vs — the language reader (ns vs.reader): source text → forms.
;;
;; STRATUM: this is the LANGUAGE-IMPL reader, src/vs/reader.vs, the file
;; the main compile pipeline drives. It is NOT src/vs/kernel/wasm/reader.vs
;; (the kernel-layer reader module). They share a base name and nothing
;; else.
;;
;; ─── Shape ───────────────────────────────────────────────────
;;
;; The headline entries (read-string / read-string-all) build a reader
;; cursor (core vocab make-reader / make-reader-all) and drive
;; `vs-read-form`, the recursive-descent dispatch. The char DISPATCH and
;; the form RECURSION live HERE, in .vs, as do the leaf token scanners
;; (numbers, keywords, symbols, chars, strings, regexes — see the LEAF
;; SCANNERS section). What stays primitive is:
;;   • the low-level char I/O — cursor-peek / cursor-peek-byte /
;;     cursor-advance / cursor-advance-byte / skipWhitespace / cursor-loc /
;;     cursor-at-end? — core vocabulary, not interop methods on a Reader;
;;   • node construction (make-list / reader-symbol / reader-keyword / …);
;;   • numeric conversions the .vs scanners do not cover, and the reader
;;     error constructor.
;; This mirrors ir.vs: dispatch + recursion in .vs, construction as
;; primitives.
;;
;; The dispatch's `:else` arm is reached only by unmatched closers
;; ( ) ] } ), and throws "Unexpected character" from .vs directly.
;;
;; ─── Sections ────────────────────────────────────────────────
;;
;;   headline entries ........ read-string / read-string-all
;;   read spine .............. vs-read-all, vs-read-form (char dispatch)
;;   collections ............. vs-read-until and the list/vector/map readers
;;   dispatch (#…) ........... the reader-macro hub and its sub-readers
;;   leaf scanners ........... char classes, whitespace, tokens, numbers,
;;                             strings, keywords, symbols, characters
;;   dispatch-leaf helpers ... #(…) anon-fn synthesis, #inst, #uuid, regex
;;   named members ........... pure helpers and the mint vocabulary used
;;                             by the analyzer and other namespaces

(ns vs.reader)

;; ── Headline read entries ───────────────────────────────────────
;; read-string builds a reader cursor and reads ONE form through the
;; .vs dispatch; read-string-all clears reader meta (inside
;; make-reader-all) and loops the .vs dispatch over every form.
;; Both go through the .vs read spine only; a char case the dispatch
;; does not handle THROWS rather than falling back elsewhere.

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
;; P2.6 re-base (Branch A at-form rule): names the merge of landing A (3659ca036) uses before their defn —
;; census4 over the merged corpus
(declare vs-cond-read-select)
(declare vs-read-form vs-read-all vs-skip-whitespace vs-read-anon-fn vs-read-discard vs-read-meta vs-read-ns-map
  vs-read-reader-conditional vs-read-regex vs-read-shebang vs-read-symbolic vs-read-tagged ns-map-key
  vs-skip-to-eol cursor-peek vs-apply-tag vs-read-inst vs-cond-require-paren vs-cond-result ratio-integral
  inst-long vs-advance-n vs-read-regex-token meta-kw-true meta-tag vs-cond-read-splice vs-number-whole
  vs-parse-float vs-read-char vs-read-deref vs-read-dispatch vs-read-keyword vs-read-list vs-read-map
  vs-read-number vs-read-quote vs-read-string-token vs-read-symbol vs-read-syntax-quote vs-read-unquote
  vs-read-vector)

;; Chain-extension declarations (per-form phase 2, gen2 evidence 2026-10-18): names the
;; migration census could not see — it only tracked names with a definition later in the
;; file. Three classes, all "the var exists; its definition is not in this file":
;;   ground (program_runtime.vs) — make-reader / make-reader-all / reader-accum-new /
;;     reader-accum-push are prog: exports; tagFloat / decimal-to-double are u.f1 ground
;;     leg rows (ground.json).
;;   defined NOWHERE — the rest: the landed builder binds their call sites to
;;     name-throwing stubs (TRIP!vs.reader/* in its names file). Dead port-era helpers
;;     whose arms never run; declaring keeps exactly that. (inst-literal / tag-reader left
;;     this class when they became native .vs defns below — D6-69 item 3.)
;; Unit N (N.6 item 2, done here on 2026-12-18): these 24 names are no longer declared. Each is spelled
;; `vs.reader/<name>` at its 204 sites, the var node the language's declare made, which the link serves. Clojure's
;; declare makes a Var with no root, and a call of it throws its name. MEASURED before (landing #29's seventh run,
;; pair ea4e81ec7a801627, the first of this lineage to pass the land's walk): its first compile answered
;; `X 1 0 1201 vs.reader/cursor-slice`. The six files unit N rewrote on 2026-12-12 did not include this one or ir.vs.

(defn read-string [input opts]
  (vs-read-form (vs.reader/make-reader input opts)))

(defn read-string-all [input opts]
  (vs-read-all (vs.reader/make-reader-all input opts)))

;; read-form-text — the text ONE form's read takes from the start of
;; input: leading whitespace, comments and #_ discards, then the form
;; (all of input's text when it holds no form). clojure.core's `read` /
;; `read+string` over *in* (vs.core prog-h-read-text) read a stream one
;; form at a time: they move its position past this text and read the
;; form's value from it through read-string-all.
(defn read-form-text [input]
  (let [r (vs.reader/make-reader input nil)]
    (loop [form (vs-read-form r)]
      (if (skip-sentinel? form)
        (recur (vs-read-form r))
        (vs.reader/cursor-slice r 0 (cursor-pos r))))))

;; ── The read spine (recursive descent) ──────────────────────────
;;
;; The form accumulator is the core-vocab ACCUMULATOR PAIR
;; `reader-accum-new` / `reader-accum-push` (threading: push RETURNS the
;; accumulator; APPEND — forward read order, no reverse at the consume
;; boundary). Each target backs the one vocabulary with its own rep:
;;   • JS runtime (vec_accum_native): scalar/offset elements ride the
;;     kernel transient vec; the first non-encodable push (keyword object,
;;     mixed-rep ._type sub-form array, tagged float, regex) demotes the
;;     entry to a JS array IN PLACE, preserving element identity + ._meta.
;;     (A raw core vector cannot hold the mixed corpus: knc toVal
;;     eveToKnc-rebuilds ._type arrays, losing identity/meta.)
;;   • wasm targets (jit_wasm.vs w5-emit-call arms, uni/wic frames):
;;     native kernel-vec accumulation — k.vc (vec_create) / k.vj
;;     (vec_conj_off), the always-present imports at funcidx 17/18.
;;     Elements ride RAW (slab value offsets or io handles); the loop
;;     never leaves the slab. The consume boundary (make-list /
;;     makeVector / makeSet / makeMap / toJsForm) materializes the vec
;;     through the io's handle-aware fv.
;;
;; itemsArray keeps a seq branch so a cons-list accumulator (as produced
;; by an older compiled reader reading this source) is still accepted.
;;
;; The #?@ splice is inlined at both accumulation loops (vs-read-all /
;; vs-read-until): a forward walk of the spliced form's elements through
;; the same push — the polymorphic form accessors (form-count /
;; form-nth) handle a slab FORM offset OR a JS ._type array.

;; vs-read-all — the read-string-all top-level loop. Reads forms until
;; EOF; drops #_ discards (SKIP); splices #?@ markers; returns the
;; materialized list of forms.
(defn vs-read-all [reader]
  (loop [forms (vs.reader/reader-accum-new)]
    (let [form (vs-read-form reader)]
      (cond
        (eof-sentinel? form)    forms
        (skip-sentinel? form)   (recur forms)
        (splice-marker? form)
        (recur (let [inner (vs.reader/splice-unwrap form)]
                 (loop [i 0 acc forms]
                   (if (< i (form-count inner))
                     (recur (+ i 1) (vs.reader/reader-accum-push acc (form-nth inner i)))
                     acc))))
        :else                (recur (vs.reader/reader-accum-push forms form))))))

;; vs-read-form — the central char dispatch. Skip whitespace, bail at
;; EOF, capture the start loc, dispatch on the next char, then attach
;; source-position meta. Only a form that opens a collection or a prefix
;; form — ( [ { # ' ` ~ @ ^ — takes a start: the analyzer asks the position
;; of a list / vector / map / set alone (vs-analyze), so a leaf token costs no
;; cursor-loc / attach-loc call (program-runtime THE SOURCE-LOCATION TABLE).
;; Collections + reader macros recurse through vs-read-form ITSELF (in
;; .vs); leaf atoms call the .vs token scanners below; an unmatched
;; closer throws the reader error IN .vs (see the :else note).
;;
;; The dispatch is BYTE-WISE — cursor-peek-byte returns a raw i32
;; code unit (-1 at EOF; native r.pb on the wasm targets, charCodeAt/byte on
;; the JS runtime) and the sigil compares are int-literal compares (native
;; i32.eq — no per-char `=` call, no per-peek 1-char STRING alloc). The number/symbol
;; predicates are INLINE byte tests (a raw byte must never cross a sibling-call
;; boundary — member params/results are offsets). The error branch keeps the
;; STRING peek for its message (cold).
(defn vs-read-form [reader]
  (vs-skip-whitespace reader)
  (if (cursor-at-end? reader)
    (vs.reader/eof-sentinel)
    (let [b     (cursor-peek-byte reader)
          coll  (or (= b 40) (= b 91) (= b 123) (= b 35) (= b 39) (= b 96) (= b 126) (= b 64) (= b 94))
          start (if coll (cursor-loc reader) nil)
          form  (cond
                  (= b 40)  (vs-read-list reader)          ;; (
                  (= b 91)  (vs-read-vector reader)        ;; [
                  (= b 123) (vs-read-map reader)           ;; {
                  (= b 34)  (vs-read-string-token reader)  ;; "
                  (= b 58)  (vs-read-keyword reader)       ;; :
                  (= b 92)  (vs-read-char reader)          ;; backslash
                  (= b 35)  (vs-read-dispatch reader)      ;; #
                  (= b 39)  (vs-read-quote reader)         ;; '
                  (= b 96)  (vs-read-syntax-quote reader)  ;; `
                  (= b 126) (vs-read-unquote reader)       ;; ~
                  (= b 64)  (vs-read-deref reader)         ;; @
                  (= b 94)  (vs-read-meta reader)          ;; ^
                  ;; number start (vs-starts-number inlined): a digit, or +/-
                  ;; followed by a digit (peek 1 past EOF = -1, never a digit).
                  (or (and (>= b 48) (<= b 57))
                      (and (or (= b 43) (= b 45))
                           (let [b1 (cursor-peek-byte reader 1)]
                             (and (>= b1 48) (<= b1 57)))))
                  (vs-number-whole reader (cursor-pos reader) (vs-read-number reader))
                  ;; symbol start (vs-is-sym-start inlined): any non-terminator
                  ;; (b ≥ 0 — EOF is handled by the atEnd guard above).
                  (not (or (= b 32) (= b 9) (= b 13) (= b 10) (= b 44)
                           (= b 41) (= b 93) (= b 125) (= b 59) (= b 34)))
                  (vs-read-symbol reader)
                  ;; only unmatched closers ) ] } reach here: throw
                  ;; "Unexpected character" with the offending char
                  ;; (a STRING peek — cold path).
                  ;;
                  :else (vs.reader/reader-error! reader
                          (str "Unmatched delimiter: " (cursor-peek reader 0))))]
      (if coll (attach-loc reader form start) form))))

;; ── Collections — vs-read-until drives the recursion ────────────
;;
;; vs-read-until is the workhorse: skip ws, throw at EOF, stop at the
;; closer, else read a form (recursing through vs-read-form) and
;; collect it (dropping EOF/SKIP, splicing #?@). The accumulator is the
;; reader-accum pair (kernel vec on the wasm targets, the vec_accum
;; registry on the JS runtime) threaded through recur; makeList/Vector/
;; Map/Set consume its materialized elements in read order (push appends).
;; The closer test is a NATIVE byte compare — the closer's code unit is
;; hoisted ONCE per collection (one .charCodeAt interop), and the per-item test
;; lowers to i32 ops: `(= 0 (- peek-byte cb))` rides the int-literal `=` arm
;; (the peek is raw i32; cb a boxed int the arith walk unboxes; EOF -1
;; never equals a closer byte, and the at-end guard precedes it anyway).
(defn vs-read-until [reader closer]
  (let [cb (.charCodeAt closer 0)]
    (loop [items (vs.reader/reader-accum-new)]
      (do
        (vs-skip-whitespace reader)
        (cond
          (cursor-at-end? reader)            (vs.reader/eof-error! reader closer)
          (= 0 (- (cursor-peek-byte reader) cb))  (do (cursor-advance-byte reader) items)
          :else
          (let [form (vs-read-form reader)]
            (cond
              (eof-sentinel? form)    (recur items)
              (skip-sentinel? form)   (recur items)
              (splice-marker? form)
              (recur (let [inner (vs.reader/splice-unwrap form)]
                       (loop [i 0 acc items]
                         (if (< i (form-count inner))
                           (recur (+ i 1) (vs.reader/reader-accum-push acc (form-nth inner i)))
                           acc))))
              :else                (recur (vs.reader/reader-accum-push items form)))))))))

(defn vs-read-list [reader]
  (cursor-advance-byte reader)
  (vs.reader/make-list (vs-read-until reader ")")))

(defn vs-read-vector [reader]
  (cursor-advance-byte reader)
  (vs.reader/make-vector (vs-read-until reader "]")))

(defn vs-read-map [reader]
  (cursor-advance-byte reader)
  (__vs-makeMap reader (vs-read-until reader "}")))

;; ── Dispatch (#…) — the reader-macro hub ──────────────────────────
;; Recursive sub-forms (#{set}, #(anon-fn), #'var, #_discard, #?cond,
;; #^meta, #!shebang, #tag) recurse through the .vs spine; the leaf
;; cases (#"regex", ##symbolic) call the leaf readers below.
(defn vs-read-dispatch [reader]
  (cursor-advance-byte reader)
  (if (cursor-at-end? reader)
    (vs.reader/eof-error-after-hash! reader)
    (let [b (cursor-peek-byte reader)]
      (cond
        (= b 123) (do (cursor-advance-byte reader) (__vs-makeSet (vs-read-until reader "}")))  ;; {
        (= b 40)  (vs-read-anon-fn reader)                                                     ;; (
        (= b 39)  (do (cursor-advance-byte reader) (__vs-varQuote (vs-read-form reader)))      ;; '
        (= b 95)  (vs-read-discard reader)                                                     ;; _
        (= b 63)  (vs-read-reader-conditional reader)                                          ;; ?
        (= b 34)  (vs-read-regex reader)                                                       ;; "
        (= b 35)  (vs-read-symbolic reader)                                                    ;; #
        ;; #^ is ^ (vs-read-meta steps over the ^ itself). MEASURED before (builder f87257fc): this arm stepped over it
        ;; too, so the meta's first char was swallowed — #^"[B" x read as ^[B" … and refused (UP1 D4)
        (= b 94)  (vs-read-meta reader)                                                        ;; ^ (it steps past the ^)
        (= b 33)  (vs-read-shebang reader)                                                     ;; !
        (= b 58)  (vs-read-ns-map reader)                                                      ;; :
        ;; #= (read-time eval) is refused, never evaluated. Before, it fell to the tag reader: `#=(+ 1 2)` read as
        ;; a tag `=(+` over 1, and only the stray `)` raised an error; `#=foo` read silently as a tagged literal.
        (= b 61)  (vs.reader/reader-error! reader "#= is not supported (no read-time eval)")             ;; =
        ;; #< — an unreadable object's printed form: Clojure's "Unreadable form" (UP1 finish unit 4; MEASURED before: the
        ;; tag reader read `<foo>` and the core's form read trapped out of bounds, c6418)
        (= b 60)  (vs.reader/reader-error! reader "Unreadable form")                                     ;; <
        :else     (vs-read-tagged reader)))))

;; #:ns{…} — a namespaced map (Clojure 1.9's reader, UP1 D5): a keyword or symbol key with no namespace takes ns, one
;; spelled with the namespace _ is bare (:_/k is :k), and a key with any other namespace keeps it. #::{…} and #::a{…}
;; name the current namespace or an alias, which the reader does not know: refused, named. MEASURED before (builder
;; f87257fc): `#:event{…}` read as a tagged literal `(tagged-literal :: …)`.
;; the namespace of #:ns{…}: its chars up to the `{` (vs-read-token reads a brace as part of a token)
(defn vs-read-ns-map-name [reader]
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (or (< b 0) (= b 123) (= b 32) (= b 9) (= b 13) (= b 10) (= b 44))
          nil
          (do (cursor-advance-byte reader) (recur)))))
    (if (= (cursor-pos reader) start)
      (vs.reader/reader-error! reader "Namespaced map must specify a namespace")
      (vs.reader/cursor-slice reader start (cursor-pos reader)))))
(defn vs-read-ns-map [reader]
  (cursor-advance-byte reader)
  (if (= (cursor-peek-byte reader) 58)
    (vs.reader/reader-error! reader "#:: (an auto-resolved namespaced map) is not supported")
    (let [nsname (vs-read-ns-map-name reader)]
      (vs-skip-whitespace reader)
      (if (not (= (cursor-peek-byte reader) 123))
        (vs.reader/reader-error! reader "Namespaced map must specify a map")
        (let [m (vs-read-map reader)
              n (form-count m)]
          (__vs-makeMap reader
            (loop [i 0 a (vs.reader/reader-accum-new)]
              (if (< i n)
                (recur (+ i 2) (vs.reader/reader-accum-push (vs.reader/reader-accum-push a (ns-map-key (form-nth m i) nsname)) (form-nth m (+ i 1))))
                a))))))))
;; keyword-ns — a READER keyword's namespace (a string, nil when it has none; nil for anything that is no reader
;; keyword). The compiler's own reads go through it, never `(.-ns k)`: the analyzer's var-member guard (UP1, f46ab8b288)
;; lowered `(.-ns x)` to `(if (var? x) …)`, so a builder whose analyzer carries that guard minted compiler code that
;; calls `var?` BY NAME, which the builder does not define: every keyword literal tripped `X 2 0 <pages> var?` (MEASURED,
;; U1.1 diagnosis, builder 15cdd5f897af8d8e). Not `namespace` either: the builder's `namespace` is core.vs
;; prog--namespace--1, whose keyword arm is the PROGRAM keyword ('kwlf', rt-kw?), and a reader keyword is a 'keyw' block
;; (program_runtime.vs leg:k.kw: "never the runtime 'kwlf' value"), which it refuses. So: the reader keyword's text
;; ":ns/name" as its program keyword (rt-kw-text, the shape core.vs's reader-keyword arm already uses), then that
;; keyword's namespace: `::name` (ns ":") reads ":" and `::alias/name` ":alias", as the h.g `ns` read did.
(defn keyword-ns [k]
  (if (reader-keyword? k) (vs.core/prog--namespace--1 (vs.core/rt-kw-text k)) nil))
(defn ns-map-key [k nsname]
  (cond
    (and (reader-keyword? k) (nil? (keyword-ns k))) (reader-keyword (.-name k) nsname)
    (and (reader-keyword? k) (= (keyword-ns k) "_")) (reader-keyword (.-name k) nil)
    (and (reader-symbol? k) (nil? (reader-symbol-ns k))) (vs.reader/reader-symbol (reader-symbol-name k) nsname)
    (and (reader-symbol? k) (= (reader-symbol-ns k) "_")) (vs.reader/reader-symbol (reader-symbol-name k) nil)
    :else k))

;; #_form — read and discard forms until a non-SKIP one is consumed,
;; then return SKIP (the parent loop skips without terminating).
(defn vs-read-discard [reader]
  (cursor-advance-byte reader)
  (loop [dropped (vs-read-form reader)]
    (if (skip-sentinel? dropped)
      (recur (vs-read-form reader))
      (vs.reader/skip-sentinel))))

;; #!shebang — skip to end of line, then read the next form.
(defn vs-read-shebang [reader]
  (vs-skip-to-eol reader)
  (vs-read-form reader))

;; #tag form — read the tag token, read the form (recurse), then apply
;; the tag (custom reader / #inst / #uuid / #js / tagged-literal) via
;; vs-apply-tag.
;; THE DIALECT (CLJSJ, docs/cljs-compat/design.md §6.1/§6.3). The launcher writes `#vs/dialect "cljs"` (or
;; "clj") before each file it composes when a compile has a ClojureScript file in it; from there on a reader
;; conditional is SELECTED for that feature (then :default) — Clojure's :allow mode, the feature the file's own
;; platform reads — instead of preserved. nil (no directive: every compile that has no CLJS file) keeps the
;; preserve posture the kernel arms answer ($rcnd / $fh), byte for byte the reading of before.
(def rc-dialect (atom nil))
;; the mode of a run-time read (vs.core's read rows) and its :features — rc-mode below (READER CONDITIONALS)
(def rc-mode (atom nil))
(def rc-features (atom nil))
;; *suppress-read*: true while a reader conditional's unselected branch is read (vs-cond-read-select below, Clojure's
;; LispReader.ConditionalReader). A tag read under it is not applied — vs-read-tagged reads its form as the data
;; (vs.reader/--tagged "tag" form), which the branch discards with everything else it read
(def rc-suppress (atom false))
(defn set-read-mode! [mode features]
  (reset! rc-mode mode)
  (reset! rc-features features)
  (reset! rc-suppress false)
  nil)

;; CLJSJ's two tags are read here, before vs-apply-tag — a member that calls the host legs (vs-apply-tag's #inst arm
;; does) is dropped at THE LINK (DROP_HC) and keeps the template's body, so its own arms would not exist:
;;   #js [..] / #js {..}  -> in the CLJS dialect, a call of vs.cljs's js-literal on the form: the fresh array / Object
;;                           (shallow, as CLJS); the launcher loads vs.cljs wherever #js is spelled. Anywhere else — the
;;                           VS dialect, a program's read-string — vs-apply-tag refuses it, as before (MEASURED: read
;;                           unconditionally, read_string_errors_test's three #js refusals failed)
;;   #vs/dialect "cljs"   -> THE DIALECT of the forms after it (rc-dialect), and (--vs-dialect "cljs") for the analyzer
;; a tag's token: a symbol's chars up to a delimiter — `{` `[` `(` `"` end it too, as Clojure reads the tag as a symbol
;; (MEASURED before: `#user.R{:a 42}` read the tag "user.R{:a", c5757 c5758)
(defn vs-read-tag-token [reader]
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (or (< b 0) (= b 32) (= b 9) (= b 13) (= b 10) (= b 44) (= b 41) (= b 93) (= b 125) (= b 59) (= b 34)
                (= b 123) (= b 91) (= b 40))
          nil
          (do (cursor-advance-byte reader) (recur)))))
    (if (= (cursor-pos reader) start)
      (vs.reader/reader-error! reader (str "Unexpected character: '" (cursor-peek reader 0) "'"))
      (vs.reader/cursor-slice reader start (cursor-pos reader)))))
(defn vs-tag-dotted? [tag]   ;; a record's class name: a '.' past its first char
  (let [n (count tag)] (loop [i 1] (if (< i n) (if (= (subs tag i (+ i 1)) ".") true (recur (+ i 1))) false))))
;; RECORD LITERALS (UP1 finish unit 4): #ns.Rec{k v …} / #ns.Rec[v …] read as
;; (vs.core/prog-h-record-lit "ns.Rec" (quote <map or vector>)) — the record built from its unevaluated fields where the
;; form runs, and by vs.core's read rows at a read-string. A RUN-TIME read (rc-mode set: vs.core's read rows) of any
;; other tag but #inst reads (vs.reader/--tagged "tag" form), which those rows give to *data-readers*, the default data
;; readers (#uuid), then *default-data-reader-fn* — Clojure's LispReader.TaggedReader order (c5083)
(defn vs-tag-form [head tag form]
  (vs.reader/make-list (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) head) tag) form)))
(defn vs-read-tagged [reader]
  (let [tag (vs-read-tag-token reader)]
    (cond
      (deref rc-suppress)   ;; an unselected #? branch: no tag is applied, #vs/dialect included
        (vs-tag-form (vs.reader/reader-symbol "--tagged" "vs.reader") tag (vs-read-form reader))
      (and (vs-tag-dotted? tag) (let [b (cursor-peek-byte reader)] (or (= b 123) (= b 91))))
        (vs-tag-form (vs.reader/reader-symbol "prog-h-record-lit" "vs.core") tag
                     (vs.reader/make-list (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "quote" nil)) (vs-read-form reader))))
      (and (not (nil? (deref rc-mode))) (not (= tag "inst")) (not (= tag "js")) (not (= tag "vs/dialect")))
        (vs-tag-form (vs.reader/reader-symbol "--tagged" "vs.reader") tag (vs-read-form reader))
      (and (= tag "js") (= (deref rc-dialect) "cljs"))        ;; the CLJS dialect only: elsewhere #js stays refused
        (vs.reader/make-list (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "js-literal" "vs.cljs"))
                                      (vs-read-form reader)))
      (= tag "vs/dialect")
        (let [d (vs-read-form reader)]
          ;; "vs": a host-root source (the launcher's VS_HOST_ROOTS) selects :vs and :default, never :clj. This arm was
          ;; held back from the tree until its records were minted and never restored; MEASURED without it (builder
          ;; 426737fe): the launcher wrote #vs/dialect "vs" over cohost's files and the read took their :clj arms —
          ;; `Unable to resolve symbol: frame-bindings`, `clojure.lang.RT/baseLoader` in cohost.io
          (reset! rc-dialect (if (= d "cljs") "cljs" (if (= d "vs") "vs" "clj")))
          (vs.reader/make-list (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "--vs-dialect" nil)) d)))
      ;; #inst: Clojure's instant, a java.util.Date (vs-read-inst, UP1 D5)
      (= tag "inst") (vs-read-inst reader (vs-read-form reader))
      :else (vs-apply-tag reader tag (vs-read-form reader)))))

;; #(…) anonymous fn — vs-read-anon-fn in the dispatch-leaf helpers
;; section below: max-arg scan + (fn [%1 …] body) synthesis, all in
;; .vs.

;; #?(…) / #?@(…) reader conditional — consume ?, the optional @, the
;; (; read the pairs (recurse via vs-read-until); finish (feature
;; select in :allow mode, else the :preserve reader-conditional form).
(defn vs-read-reader-conditional [reader]
  (cursor-advance-byte reader)
  (let [splicing (vs-cond-read-splice reader)]
    (do
      (vs-skip-whitespace reader)
      (vs-cond-require-paren reader)
      (let [mode (deref rc-mode)]
        (if (or (= mode "throw") (= mode "preserve"))
          (vs-cond-result reader (vs-read-until reader ")") splicing)
          (vs-cond-read-select reader splicing))))))

;; Quote family — each consumes its sigil then wraps the next form.
(defn vs-read-quote [reader]
  (cursor-advance-byte reader)
  (reader-wrap-symbol "quote" (vs-read-form reader)))

;; ` ~ ~@ wrap the next form in a clojure.core symbol — (clojure.core/syntax-quote x), (clojure.core/unquote x),
;; (clojure.core/unquote-splicing x) — as Clojure's LispReader spells ~ and ~@: quoted data holds clojure.core/unquote,
;; and a namespace may name its own var syntax-quote or unquote, which a bare head then calls (UP1 D3). The analyzer
;; expands the syntax-quote where Clojure's reader does (analyzer.vs, SYNTAX-QUOTE). MEASURED before (builder f87257fc):
;; all three read bare, '[~'c] held the symbol unquote, and (defn syntax-quote …) was refused as a special form's name.
(defn reader-wrap-core [nm form]
  (vs.reader/make-list (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol nm "clojure.core")) form)))

(defn vs-read-syntax-quote [reader]
  (cursor-advance-byte reader)
  (reader-wrap-core "syntax-quote" (vs-read-form reader)))

(defn vs-read-unquote [reader]
  (cursor-advance-byte reader)
  (if (= (cursor-peek-byte reader) 64)
    (do (cursor-advance-byte reader) (reader-wrap-core "unquote-splicing" (vs-read-form reader)))
    (reader-wrap-core "unquote" (vs-read-form reader))))

;; @x → (deref x) ; @@x → (vs.core/prog-h-deref2 x): the value of @x, dereferenced once more when it is itself a
;; derefable (a future of a future, an atom of an atom), as Clojure's nested (deref (deref x)) does, and the value
;; itself when it is not (VSv1's `@@` was (js-await (deref x)): await resolves a thenable and passes anything else
;; through, which cljs-thread's `@@(future 42)` relies on). The wasm leg lowers js-await to the identity (a linked
;; program is synchronous: program_runtime.vs, "an AWAIT is its operand"), so `@@f` of a future of a future answered
;; the INNER future — L13 C18, ASYNC-09. On a future `@` is a blocking join, so each level is one join.
;; A run-time read (rc-mode set: vs.core's read rows) reads @x as Clojure's LispReader does,
;; (clojure.core/deref x) — UP1 finish unit 4, c6413
(defn vs-read-deref [reader]
  (cursor-advance-byte reader)
  (if (nil? (deref rc-mode))
    (if (= (cursor-peek-byte reader) 64)
      (do (cursor-advance-byte reader)
          (vs.reader/make-list (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "prog-h-deref2" "vs.core"))
                                        (vs-read-form reader))))
      (reader-wrap-symbol "deref" (vs-read-form reader)))
    (reader-wrap-core "deref" (vs-read-form reader))))

;; ^meta form — read the meta (map / :kw→{:kw true} / tag→{:tag t}),
;; read the target form, attach (symbol side-table / collection meta /
;; scalar passthrough). Both reads recurse through the .vs spine; the
;; meta-shape construction + the attach are primitives.
(defn vs-read-meta [reader]
  (cursor-advance-byte reader)
  (vs-skip-whitespace reader)
  (let [b    (cursor-peek-byte reader)
        meta (cond
               (= b 123) (vs-read-form reader)
               (= b 58)  (meta-kw-true (vs-read-form reader))
               :else     (meta-tag (vs-read-form reader)))
        form (vs-read-form reader)]
    (__vs-attachMeta form meta)))

;; ══════════════════════════════════════════════════════════════════
;; LEAF SCANNERS — the recursive descent's token readers. The
;; SCANNING (which chars to consume, format detection, the token loop)
;; lives HERE in .vs; what stays primitive is the substrate: cursor
;; I/O (peek / advance / loc / at-end — raw char access), the OUTPUT-rep
;; constructors (reader-symbol / reader-keyword / make-list / __vs-tagFloat
;; / regex-literal / inst-literal), the numeric conversions not done in
;; .vs (BigInt / ratio / out-of-class floats), and the error ctor.
;; This mirrors ir.vs: the logic in .vs, construction + conversion as
;; primitives. These scanners carry every leaf token.
;;
;; ══════════════════════════════════════════════════════════════════

;; char-class lookup tables (referenced by the predicates below).
(def vs-digit-chars "0123456789")
(def vs-hex-chars   "0123456789abcdefABCDEF")
;; space tab CR LF comma ) ] } ; "  — the token terminators. The ;
;; inside the literal is a string char, not a comment (the reader is
;; between the quotes).
(def vs-terminator-chars " \t\r\n,)]};\"")

;; ── Whitespace + comments ───────────────────────────────────────────
(defn vs-skip-whitespace [reader]
  (loop []
    (let [b (cursor-peek-byte reader)]
      (cond
        (or (= b 32) (= b 9) (= b 13) (= b 10) (= b 44))
        (do (cursor-advance-byte reader) (recur))
        (= b 59)                                     ;; ; comment → skip to EOL/EOF
        (do
          (loop []
            (let [c (cursor-peek-byte reader)]
              (if (or (< c 0) (= c 10))
                nil
                (do (cursor-advance-byte reader) (recur)))))
          (recur))
        :else nil))))

;; ── Token scan: consume to the next terminator. ─────────────────────
;; an open bracket ( [ { ends every token, as LispReader.isTerminatingMacro ends it: `[parser text &{:as options}]`
;; (instaparse.core/parse) reads & then a map. MEASURED before (2026-12-05, usermanager on the default core): the
;; session read `&{:as` as one symbol and failed the prelude with "Unmatched delimiter: }". A run-time read (rc-mode
;; set: vs.core's read rows) also ends a token at Clojure's other terminating macro characters, @ ^ ` ~ \ —
;; `garbage!@` reads garbage! then @ (UP1 finish unit 4, c6413)
(defn vs-token-end? [b rt]
  (or (< b 0) (= b 32) (= b 9) (= b 13) (= b 10) (= b 44)
      (= b 41) (= b 93) (= b 125) (= b 59) (= b 34) (= b 40) (= b 91) (= b 123)
      (and rt (or (= b 64) (= b 94) (= b 96) (= b 126) (= b 92)))))
(defn vs-read-token [reader]
  (let [start (cursor-pos reader)
        rt (not (nil? (deref rc-mode)))]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (vs-token-end? b rt)
          nil                                        ;; EOF or terminator
          (do (cursor-advance-byte reader) (recur)))))
    (if (= (cursor-pos reader) start)
      (vs.reader/reader-error! reader (str "Unexpected character: '" (cursor-peek reader 0) "'"))
      (vs.reader/cursor-slice reader start (cursor-pos reader)))))

;; ── Numbers — scan and convert in .vs; BigInt/ratio via primitives.
(defn vs-scan-digits [reader]
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (and (>= b 48) (<= b 57))
          (do (cursor-advance-byte reader) (recur))
          nil)))
    (vs.reader/cursor-slice reader start (cursor-pos reader))))

(defn vs-scan-hexdigits [reader]
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (or (and (>= b 48) (<= b 57))
                (and (>= b 97) (<= b 102))
                (and (>= b 65) (<= b 70)))
          (do (cursor-advance-byte reader) (recur))
          nil)))
    (vs.reader/cursor-slice reader start (cursor-pos reader))))

(defn vs-scan-radix-digits [reader radix]
  (let [start (cursor-pos reader)]
    (loop []
      ;; digit value d without a lowercase intermediate: every cond branch is
      ;; ARITHMETIC on the byte (f64 in BOTH the local-decl walk and the emit
      ;; walk — a bare byte as an if-VALUE would type i32 under the cursor env
      ;; but host in the decl walk, a local-valtype divergence).
      (let [b0 (cursor-peek-byte reader)
            d  (cond (and (>= b0 48) (<= b0 57))  (- b0 48)    ;; '0'-'9' → 0-9
                     (and (>= b0 97) (<= b0 122)) (- b0 87)    ;; 'a'-'z' → 10-35
                     (and (>= b0 65) (<= b0 90))  (- b0 55)    ;; 'A'-'Z' → 10-35
                     :else 999)]                               ;; EOF/invalid
        (if (< d radix)
          (do (cursor-advance-byte reader) (recur))
          nil)))
    (vs.reader/cursor-slice reader start (cursor-pos reader))))

;; decimal / exponent / ratio / N-bigint / M-bigdecimal / plain tail.
(defn vs-number-finish [reader s0 is-float0]
  (let [has-dec (= (cursor-peek-byte reader) 46)                ;; . — its digits optional, as floatPat reads "1." (1.0)
        s1      (if has-dec
                  (str (str s0 (vs.reader/cursor-advance reader)) (vs-scan-digits reader))
                  s0)
        has-exp (let [eb (cursor-peek-byte reader)] (or (= eb 101) (= eb 69)))  ;; e E
        s2      (if has-exp
                  (let [se  (str s1 (vs.reader/cursor-advance reader))
                        se2 (let [sb (cursor-peek-byte reader)]
                              (if (or (= sb 43) (= sb 45))     ;; + -
                                (str se (vs.reader/cursor-advance reader))
                                se))]
                    (str se2 (vs-scan-digits reader)))
                  s1)
        is-float (or is-float0 has-dec has-exp)]
    (cond
      (= (cursor-peek-byte reader) 47)                          ;; /
      (let [sr  (str s2 (vs.reader/cursor-advance reader))
            sr2 (str sr (vs-scan-digits reader))]
        (ratio-integral (vs.reader/ratio-literal sr2)))
      (= (cursor-peek-byte reader) 78)                          ;; N
      ;; a float with an N suffix is no number (Clojure: `1e2N` / `1.5N` → NumberFormatException "Invalid number");
      ;; MEASURED before (UP1 A2): `(read-string "1e2N")` trapped in the BIGINT arm ($bigl's digit check) past every try
      (do (cursor-advance-byte reader)
          (if is-float
            (vs.reader/reader-error! reader (str "Invalid number: " s2 "N"))
            (vs.reader/bigint-literal s2)))
      (= (cursor-peek-byte reader) 77)                          ;; M
      (do (cursor-advance-byte reader) (bigdec s2))
      :else
      (let [num (vs-parse-float s2)]
        (if (js-nan? num)
          (vs.reader/reader-error! reader (str "Invalid number: \"" s2 "\""))
          (if is-float (vs.reader/tagFloat num) num))))))

;; a ratio literal whose denominator divides its numerator is an INTEGER, as Clojure's reader reads it (LispReader's
;; Numbers.divide: `4/2` is the Long 2, `-6/3` -2). The kernel's ratio-literal answers that integer as a number (its
;; JS-era leg's contract) past 2^53 as a BigInt block, which a user namespace's analyzer would read as a Double literal
;; (a FLOAT64 box) or a BigInt — so it is read back as an integer token reads: a raw int, a Long past i32 (inst-long),
;; past 2^53 by its digits (rt-int-token: a Long while it fits one, a BigInt past it). A Ratio block stays as it is. No
;; string-method call here (the DROP_HC note at vs-read-number-radix). MEASURED before (BASE 68844936c, UP1 D5):
;; (integer? 4/2) false, (= 2 4/2) false; 18014398509481984/2 read 9007199254740992N.
;; (a BigInt's `str` here is its printed text, the N suffix included — dropped for the token's digits)
(defn- ratio-integral [r]
  (if (vs.core/rt-ratio? r)
    r
    (if (vs.core/rt-xnum? r)
      (let [t (str r) n (count t)]
        (vs.core/rt-int-token (if (= (subs t (- n 1) n) "N") (subs t 0 (- n 1)) t) r))
      (inst-long r))))

;; parseInt(s, radix) in .vs over a PRE-VALIDATED, non-empty digit string
;; (call sites strip sign / 0x and pre-scan valid digits, so there is no
;; whitespace/sign/prefix/stop-at-invalid handling to do). f64-seeded
;; accumulator (0.0) so core */+ stay on the f64 rung and >2^53 precision
;; matches parseInt (no bignum auto-promote). Digit values come from
;; .charCodeAt arithmetic, as in vs-is-radix-digit.
(defn vs-parse-radix [s radix]
  (let [ls (.toLowerCase s)]
    (loop [i 0 acc 0.0]
      (if (< i (.-length ls))
        (let [c (.charCodeAt ls i)
              d (cond (and (>= c 48) (<= c 57))  (- c 48)         ;; '0'-'9'
                      (and (>= c 97) (<= c 122)) (+ (- c 97) 10)  ;; 'a'-'z'
                      :else 999)]                                  ;; invalid (unreachable)
          (if (< d radix) (recur (+ i 1) (+ (* acc radix) d)) acc))
        acc))))

;; vs-parse-digits — a PRE-VALIDATED decimal digit string's value as a LONG. vs-parse-radix answers the double its f64
;; accumulator holds; the digit folds below and the #inst fields do integer arithmetic and bit ops on what it reads, and a
;; long's bit ops take no double (type-system unit N: the marked model's numbers were all doubles, its bit ops ToInt32).
(defn vs-parse-digits [s] (long (vs-parse-radix s 10)))

;; parseFloat(s): the float token's text -> the double nearest its decimal
;; value, ties to even — every input, not only the strtod fast path's domain.
;; `decimal-to-double` is the kernel's correctly rounded conversion
;; (program-runtime.wat $dec_f64, grounded by ground.json's
;; vs.reader/decimal-to-double row, the tagFloat pattern): Clinger's exact fast
;; path (≤ 2^53 significand, |decimal-exp| ≤ 22: one exact multiply or divide),
;; else exact bignum division. This function was that fast path alone, applied
;; to every input with 10^|exp| built by repeated ×10 — `1.0e300` read one ulp
;; high, `1e-300` and `1e308` one low (FIXES-d2a.md D7).
(defn vs-parse-float [s]
  (vs.reader/decimal-to-double s))

;; Byte scans for two digit-string tests (.charCodeAt loops, as in
;; vs-parse-radix): all-digits? = nonempty AND every char '0'-'9' (/^\d+$/);
;; hex4? = length>=4 AND first FOUR chars hex (/^[0-9a-fA-F]{4}/,
;; prefix-anchored: false at EOF/short, as that regex is on a <4-char
;; slice).
(defn vs-all-digits? [s]
  (let [n (.-length s)]
    (if (= n 0)
      false
      (loop [i 0]
        (if (< i n)
          (let [c (.charCodeAt s i)]
            (if (and (>= c 48) (<= c 57)) (recur (+ i 1)) false))
          true)))))

(defn vs-hex4? [s]
  (if (< (.-length s) 4)
    false
    (loop [i 0]
      (if (< i 4)
        (let [c (.charCodeAt s i)]
          (if (or (and (>= c 48) (<= c 57))
                  (and (>= c 65) (<= c 70))
                  (and (>= c 97) (<= c 102)))
            (recur (+ i 1))
            false))
        true))))

;; NrDIGITS radix notation (e.g. 2r1010, 36rZZ; a leading - negates).
;; an integer token's digits that read as OCTAL: a leading 0 and at least one digit more (Clojure's `0[0-9]+`);
;; vs-octal-digits?: every digit 0-7. `subs` / `count` only — no string-method call, so the chain compiles them (the
;; DROP_HC note at vs-read-number-radix)
(defn vs-octal-token? [digits]
  (if (> (count digits) 1) (= (subs digits 0 1) "0") false))
(defn vs-octal-digits? [digits]
  (let [n (count digits)]
    (loop [i 0]
      (if (< i n)
        (let [c (subs digits i (+ i 1))]
          (if (or (= c "8") (= c "9")) false (recur (+ i 1))))
        true))))

;; a hex / radix / octal integer token's EXACT value past a long, never through a double (post-hex-bigint; JVM Clojure 1.12.0's
;; LispReader: a token whose value does not fit a long is a BigInt, N or not — `0xffffffffffffffff` and `0xffffffffffffffffN` are both
;; 18446744073709551615N). The digits fold into DECIMAL TEXT — vs-dec-muladd is s * m + d over a digit string, int arithmetic below 400
;; a step — and `bigint-literal` reads that text exactly, as it reads a decimal N literal. No string-method call here (the DROP_HC note at
;; vs-read-number-radix): subs / count / str, the digit values through vs-parse-radix, the table by index.
(def vs-dec-table "0123456789")
(defn vs-dec-muladd [s m d]
  (loop [i (count s) carry d out ""]
    (if (or (> i 0) (> carry 0))
      (let [dg (if (> i 0) (vs-parse-digits (subs s (- i 1) i)) 0)
            t  (+ (* dg m) carry)
            q  (quot t 10)                ;; t < 400, never negative: quot is the kernel row vs.core/num-quot (type-system unit N)
            r  (- t (* q 10))]
        (recur (if (> i 0) (- i 1) 0) q (str (subs vs-dec-table r (+ r 1)) out)))
      out)))
(defn vs-radix-decimal [digits radix]
  (let [n (count digits)]
    (loop [i 0 acc "0"]
      (if (< i n)
        (recur (+ i 1) (vs-dec-muladd acc radix (long (vs-parse-radix (subs digits i (+ i 1)) radix))))
        acc))))
;; does the decimal text (no sign) fit a long: 19 digits at most, and a 19-digit one no past 9223372036854775807 (…808 for a negative)
(defn vs-dec-fits-long? [dec neg]
  (let [n (count dec)]
    (cond
      (< n 19) true
      (> n 19) false
      :else
      (let [lim (if neg "9223372036854775808" "9223372036854775807")]
        (loop [i 0]
          (if (< i 19)
            (let [a (vs-parse-digits (subs dec i (+ i 1)))
                  b (vs-parse-digits (subs lim i (+ i 1)))]
              (cond (< a b) true
                    (> a b) false
                    :else (recur (+ i 1))))
            true))))))
;; is the signed value r past an i32: at or over 2^31, or under -2^31. The four integer paths asked it of the MAGNITUDE
;; (`(>= val 2147483648)`), so the one i32 whose magnitude is 2^31, -2147483648, took the Long token: a FLOAT64 block
;; in i32 range, which the literal's kind (program_runtime.vs litkind) reads as a FLOAT — the compiler emitted the
;; Double -2.147483648E9 for it. MEASURED 2026-12-19 on pair ccbf9e7cf22da3de (gdb on its compile: every dropped
;; definition was a throw out of num-bnot/1, THE BIT DOOR's row, on a "UPA2dbl " box 0xc1e0000000000000 — from
;; wasm_builder.vs's `(if neg -2147483648 0)` and an i32.const of the same literal): with the corpus under Clojure's
;; number rules (unit N) a bit operation refuses a Double, so every negative f64 constant and every i32.const
;; -2147483648 dropped its definition. 2^31 is spelled positive here: its own token is past i32 either way
(defn- past-i32? [r] (or (>= r 2147483648) (< r (- 0 2147483648))))

;; the token past i32 whose digits are `digits` in `radix`, `val` the double the reader made of its magnitude, `r` that double signed: a
;; value below 2^53 is the kernel's Long box (rt-radix-token) as before; past it the exact decimal text decides — a Long while it fits
;; one (rt-radix-token), else the BigInt of the text
(defn vs-radix-token [digits radix neg val r]
  (if (< val 9007199254740992)
    (vs.core/rt-radix-token digits radix (if neg 1 0) r)
    (let [dec (vs-radix-decimal digits radix)]
      (if (vs-dec-fits-long? dec neg)
        (vs.core/rt-radix-token digits radix (if neg 1 0) r)
        (vs.reader/bigint-literal (if neg (str "-" dec) dec))))))

;; s-sign is the token's sign ("", "-" or "+"), s-int the sign and the radix's digits — read apart by the caller, as
;; its plain integer path does, so this member makes no string-method call: the chain's DROP_HC rule
;; (toolchain/drophc.vs) keeps the frozen pair's body of a member that makes one, and that body never reached
;; $radix_tok (MEASURED on chain s2, 2026-10-06: 2r1111111111111111111111111111111111111111 compiled as the Double
;; 1.099511627775E12 while a program's read-string read the Long)
(defn vs-read-number-radix [reader s-sign s-int]
  (let [neg       (= s-sign "-")
        radix-str (subs s-int (count s-sign))]
    (if (vs-all-digits? radix-str)
      (let [radix (vs-parse-digits radix-str)]
        (cursor-advance-byte reader)
        (let [digits (vs-scan-radix-digits reader radix)
              val    (vs-parse-radix digits radix)
              r      (if neg (* -1 val) val)]
          ;; past i32 a Long by its exact digits (UP1 A2 slice 2, program-runtime.wat $radix_tok)
          (if (past-i32? r) (vs-radix-token digits radix neg val r) (long r))))
      (vs-number-finish reader s-int false))))

(defn vs-read-number [reader]
  (let [b0     (cursor-peek-byte reader)
        s-sign (if (or (= b0 43) (= b0 45))                     ;; + -
                 (vs.reader/cursor-advance reader)
                 "")
        zero?  (= (cursor-peek-byte reader) 48)                 ;; 0 (peek hit ⇒ not at end)
        s-zero (if zero? (str s-sign (vs.reader/cursor-advance reader)) s-sign)
        xb     (cursor-peek-byte reader)
        hex?   (and zero? (or (= xb 120) (= xb 88)))]           ;; x X
    (if hex?
      ;; strip the 0x prefix + sign to a BARE hex-digit string (like the
      ;; radix path splits sign from digits) so vs-parse-radix parses a
      ;; pre-validated digit run: "-0xFF" → vs-parse-radix("FF",16) = 255,
      ;; then apply the sign → -255.
      (do
        (cursor-advance-byte reader)               ;; consume the x/X
        (let [ds  (vs-scan-hexdigits reader)
              val (vs-parse-radix ds 16)
              r   (if (= s-sign "-") (* -1 val) val)]
          ;; past i32 a Long by its exact digits (UP1 A2 slice 2, program-runtime.wat $radix_tok), as the decimal
          ;; token below; MEASURED before (main 3c0c9d39): (str 0x7FFFFFFFFFFFFFFF) "9223372036854776000"
          (if (past-i32? r) (vs-radix-token ds 16 (= s-sign "-") val r) (long r))))
      (let [s-int (str s-zero (vs-scan-digits reader))]
        (let [rb (cursor-peek-byte reader)]
          (cond
            (or (= rb 114) (= rb 82))                           ;; r R → radix
            (vs-read-number-radix reader s-sign s-int)
            ;; a float / ratio / bigint / bigdecimal continuation follows — hand
            ;; off to the general finisher (it scans '.'/'e', '/', trailing N/M).
            (or (= rb 46) (= rb 101) (= rb 69)                  ;; . e E
                (= rb 47) (= rb 78) (= rb 77))                  ;; / N M
            (vs-number-finish reader s-int false)
            ;; a PLAIN decimal integer — no float / ratio / bigint
            ;; continuation follows. Parse it HERE, in vs-read-number's
            ;; frame — the SAME frame the 0x-hex path above returns from,
            ;; which boxes an INT block on the vs1 wasm target. Routing the
            ;; integer through vs-number-finish instead reads it back as a
            ;; float (that member's return is float-normalized — its cond is
            ;; number / float-dominated); produced here it reads as an INT,
            ;; exactly as 0xFF / 2r1010 do. s-int is (optional sign + decimal
            ;; digits); vs-parse-radix "42" == 42 on every target. Its f64
            ;; accumulation is exact below 2^53 and rounds at every step past
            ;; it (`99999999999999999999` read 100000000000000020000), so a
            ;; value that reaches 2^53 is read again as the correctly rounded
            ;; double (FIXES-d2a.md D7). The sign is s-sign's, the digits s-int
            ;; past it: no string-method call here, so the chain's DROP_HC rule
            ;; (toolchain/drophc.vs) no longer keeps the frozen pair's body of
            ;; this member in its place — it did, and the correction never ran
            ;; (MEASURED on chain-d2a-2: 99999999999999999999 still read
            ;; 100000000000000020000).
            :else
            (let [neg    (= s-sign "-")
                  digits (subs s-int (count s-sign))]
              (if (vs-octal-token? digits)
                ;; a leading 0 and more digits is OCTAL, as Clojure reads it (`042` is 34, `-042` -34; an 8 or a 9 in
                ;; one is an invalid number) — UP1 A2. MEASURED before (main 3c0c9d39): 042 read 42 (conformance
                ;; c5180 / c5181)
                (if (vs-octal-digits? digits)
                  (let [val (vs-parse-radix digits 8)
                        r   (if neg (* -1 val) val)]
                    (if (past-i32? r) (vs-radix-token digits 8 neg val r) (long r)))
                  (vs.reader/reader-error! reader (str "Invalid number: " s-int)))
                (let [v      (vs-parse-radix digits 10)
                      val    (if (>= v 9007199254740992) (vs.reader/decimal-to-double digits) v)
                      r      (if neg (* -1 val) val)]
                  ;; past i32 the token is a Long by its exact digits, past a long a BigInt (UP1 A2 slice 2 —
                  ;; program-runtime.wat $int_tok: a LONG box, or a BIGF the compiler reads as the double above); the
                  ;; double stays the value every JS-number reader of it sees. MEASURED before (main 3c0c9d39):
                  ;; 9223372036854775807 read as 9223372036854775808.0, (str 9223372036854775807) "9223372036854776000"
                  (if (past-i32? r) (vs.core/rt-int-token s-int r) (long r)))))))))))

;; a number's token runs to the next whitespace or terminating macro character, as LispReader.readNumber reads it: a
;; number read short of that (1a, 1_000, 1.2.3, 0x_52, 1e_5) is the whole token's NumberFormatException "Invalid number:
;; <token>" — MEASURED on JVM Clojure 1.12.0. Before (UP1 finish unit 4), the rest of the token read as a symbol after
;; the number: `1_000_000` was 1 and `_000_000`, `(read-string "1a")` 1 (c1570–c1573 c5413)
(defn vs-number-end? [b]
  (or (< b 0) (= b 32) (= b 9) (= b 13) (= b 10) (= b 44) (= b 41) (= b 93) (= b 125) (= b 59) (= b 34)
      (= b 40) (= b 91) (= b 123) (= b 92) (= b 94) (= b 96) (= b 126) (= b 64)))
;; a hex token's N suffix: the same integer as a BigInt (LispReader's intPat, its (N)? group after 0[xX]hex — 0xFFN is
;; 255N), read here past the hex path's own frame (vs-read-number boxes its integer by its return). MEASURED before (UP1
;; finish, bake 16): (read-string "0xFFN") threw "Invalid number: 0xFFN", the N left unread (c5728, green at BASE)
(defn vs-hex-token? [s]
  (let [t (if (or (= (vs.core/byte-subs s 0 1) "-") (= (vs.core/byte-subs s 0 1) "+")) (vs.core/byte-subs s 1) s)]
    (and (> (count t) 2) (= (subs t 0 1) "0") (or (= (subs t 1 2) "x") (= (subs t 1 2) "X")))))
;; the N token's integer is folded from the token's own digits — `n`, the value the hex path read, is a double past 2^53 and `(str n)` of it
;; is not the digits (MEASURED before: 0xffffffffffffffffN read 18446744073709552000N, 128 bits wide and past trapped in bigint-literal)
(defn vs-hex-bigint [tok]
  (let [c0  (vs.core/byte-subs tok 0 1)
        neg (= c0 "-")
        i   (if (or neg (= c0 "+")) 3 2)
        dec (vs-radix-decimal (subs tok i) 16)]
    (vs.reader/bigint-literal (if (and neg (not (= dec "0"))) (str "-" dec) dec))))
(defn vs-number-whole [reader start n]
  (if (vs-number-end? (cursor-peek-byte reader))
    n
    (if (and (= (cursor-peek-byte reader) 78) (vs-number-end? (cursor-peek-byte reader 1))
             (vs-hex-token? (vs.reader/cursor-slice reader start (cursor-pos reader))))
      (let [tok (vs.reader/cursor-slice reader start (cursor-pos reader))]
        (cursor-advance-byte reader)
        (vs-hex-bigint tok))
    (do (loop []
          (if (vs-number-end? (cursor-peek-byte reader)) nil (do (cursor-advance-byte reader) (recur))))
        (throw (vs.core/prog-h-throwable "java.lang.NumberFormatException"
                                         (str "Invalid number: " (vs.reader/cursor-slice reader start (cursor-pos reader)))))))))

;; ── Strings — escapes incl. \uXXXX ─────────────────────────────────
(defn vs-read-unicode-code [reader]
  ;; exactly four hex digits, as Clojure's LispReader requires; anything
  ;; else is a reader error, never a silent misread (register #42)
  (let [start (cursor-pos reader)
        ;; fewer than four bytes left (a truncated escape at end of input) slices as "" — the slice
        ;; past the end traps; the hex test then refuses it as it refuses any non-hex text
        s (if (>= (cursor-peek-byte reader 3) 0) (vs.reader/cursor-slice reader start (+ start 4)) "")]
    (if (vs-hex4? s)
      (do
        (vs-advance-n reader 4)
        (long (vs-parse-radix s 16)))
      (vs.reader/reader-error! reader (str "Invalid unicode escape: " (char 92) "u" s)))))
(defn vs-read-unicode-escape [reader]
  (char (vs-read-unicode-code reader)))
;; a string's \uXXXX: a high surrogate escape followed by a low one is the one character the pair encodes — Clojure's
;; and ClojureScript's strings are UTF-16, so "\ud83d\udcc1" IS 📁 (MEASURED before: each escape read alone, two lone
;; surrogates the page showed as ?? — Veil's activity bar glyphs); a lone surrogate is a reader
;; error (register #42): a VS string is UTF-8 and cannot hold one, so it never reads as garbage
(defn vs-read-string-unicode [reader]
  (let [hi (vs-read-unicode-code reader)]
    (cond
      (and (>= hi 55296) (<= hi 56319))
      (let [p (cursor-pos reader)
            ;; the pair lookahead needs six bytes (the \ and its uXXXX); at the end of the input
            ;; fewer remain and the slice past the end traps — a short lookahead is no pair, so the
            ;; lone-high-surrogate error below answers (UP1 wave-2 value-model, c5755)
            nxt (if (>= (cursor-peek-byte reader 5) 0) (vs.reader/cursor-slice reader (+ p 1) (+ p 6)) "")]
        (if (and (= (cursor-peek-byte reader) 92) (= (vs.core/byte-count nxt) 5)
                 (= (vs.core/byte-subs nxt 0 1) "u") (vs-hex4? (vs.core/byte-subs nxt 1 5)))
          (let [lo (long (vs-parse-radix (vs.core/byte-subs nxt 1 5) 16))]
            (if (and (>= lo 56320) (<= lo 57343))
              (do
                (vs-advance-n reader 6)
                (char (+ 65536 (+ (* (- hi 55296) 1024) (- lo 56320)))))
              (vs.reader/reader-error! reader
                             "Invalid unicode escape: a high surrogate is followed by an escape that is not a low surrogate")))
          (vs.reader/reader-error! reader "Invalid unicode escape: a lone high surrogate")))
      (and (>= hi 56320) (<= hi 57343))
      (vs.reader/reader-error! reader "Invalid unicode escape: a lone low surrogate")
      :else (char hi))))

;; a string's octal escape \NNN (Clojure's LispReader): one to three octal digits, at most 0377, read as that char —
;; "a\000b" is three chars, the middle one NUL (UP1 A1; before this, \0 read as the digit itself)
(defn vs-read-octal-escape [reader d0]
  (loop [k 1 v (- d0 48)]
    (let [b (cursor-peek-byte reader)]
      (if (if (< k 3) (if (>= b 48) (<= b 55) false) false)
        (let [d (- b 48)]
          (cursor-advance-byte reader)
          (recur (+ k 1) (+ (* v 8) d)))
        (if (> v 255)
          (vs.reader/reader-error! reader "Octal escape sequence must be in range [0, 377].")
          (vs.core/rt-char-of-code v))))))

;; an EOF inside a string or a regex is Clojure's LispReader error, "EOF while reading string" / "EOF while reading regex"
;; (UP1 D5: a program's read-string of "\"ab\\" is an EOF error, c5776). MEASURED before (BASE 68844936c): "Unterminated
;; string" / "Unterminated regex".
(defn vs-read-string-token [reader]
  (cursor-advance-byte reader)                     ;; consume the opening \"
  (loop [acc "" seg (cursor-pos reader)]
    (let [b (cursor-advance-byte reader)]
      (cond
        (< b 0)  (vs.reader/reader-error! reader "EOF while reading string")
        (= b 34)                                   ;; closing " → flush the last segment
        (if (= seg (- (cursor-pos reader) 1))
          acc
          (str acc (vs.reader/cursor-slice reader seg (- (cursor-pos reader) 1))))
        (= b 92)                                   ;; backslash → flush, decode the escape
        (let [pre (if (= seg (- (cursor-pos reader) 1))
                    acc
                    (str acc (vs.reader/cursor-slice reader seg (- (cursor-pos reader) 1))))
              esc (cursor-advance-byte reader)]
          (cond
            (= esc 110) (recur (str pre "\n") (cursor-pos reader))
            (= esc 116) (recur (str pre "\t") (cursor-pos reader))
            (= esc 114) (recur (str pre "\r") (cursor-pos reader))
            (= esc 92)  (recur (str pre "\\") (cursor-pos reader))
            (= esc 34)  (recur (str pre "\"") (cursor-pos reader))
            (= esc 98)  (recur (str pre "\b") (cursor-pos reader))
            (= esc 102) (recur (str pre "\f") (cursor-pos reader))
            (= esc 117) (recur (str pre (vs-read-string-unicode reader)) (cursor-pos reader))
            (if (>= esc 48) (<= esc 55) false) (recur (str pre (vs-read-octal-escape reader esc)) (cursor-pos reader))
            (< esc 0)   (vs.reader/reader-error! reader "EOF while reading string")
            :else       (recur (str pre (char esc)) (cursor-pos reader))))
        :else (recur acc seg)))))

;; #"…" reads to the own-props carrier {_type:'regex', source, flags}
;; (like the keyword rep) — built by the core vocab regex-literal.
;; Consumers read .source/.flags; the regex is compiled from that source
;; when it is used (re-find and friends), not at read time.
;;
(defn vs-read-regex [reader]
  (vs.reader/regex-literal (vs-read-regex-token reader)))

;; the regex literal's text, RAW (Clojure's reading): a backslash is kept with the byte after it, which it only keeps
;; from closing the literal — `#"\d+"` is the four bytes \ d + and the engine reads the escape. (Reading it through
;; `vs-read-string-token` would decode the escapes, so `(str #"a\.b")` would be "a.b" and no escape would reach a pattern.)
(defn vs-read-regex-token [reader]
  (cursor-advance-byte reader)                     ;; consume the opening "
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-advance-byte reader)]
        (cond
          (< b 0)  (vs.reader/reader-error! reader "EOF while reading regex")
          (= b 34) (vs.reader/cursor-slice reader start (- (cursor-pos reader) 1))
          (= b 92) (if (< (cursor-advance-byte reader) 0) (vs.reader/reader-error! reader "EOF while reading regex") (recur))
          :else    (recur))))))

;; ── Keywords, incl. ::auto-resolved ────────────────────────────────
;; a keyword. `::name` / `::alias/name` are AUTO-RESOLVED (UP1 finish unit 4): the reader keeps them unresolved with the
;; namespace ":" (the current one) or ":alias", and the namespace in force resolves them — the analyzer's
;; (resolve-auto-kw: the unit's namespace and its aliases, also inside a quote and a macro call's forms), or vs.core's
;; read rows' at run time (*ns*'s). MEASURED before: `::foo` read as the unqualified :foo, so (namespace ::foo) was nil
;; and (derive ::c ::p) failed its (namespace parent) assert (c2291–c2297 c4601 c5925 c5926)
(defn vs-token-slash [token]   ;; the index of the first '/' past index 0 that a name follows, else -1
  (let [n (count token)]
    (loop [i 1] (if (< i (- n 1)) (if (= (subs token i (+ i 1)) "/") i (recur (+ i 1))) -1))))
(defn vs-read-keyword [reader]
  (cursor-advance-byte reader)
  (if (= (cursor-peek-byte reader) 58)             ;; :: auto-resolved
    (do
      (cursor-advance-byte reader)
      (let [token (vs-read-token reader)
            slash (vs-token-slash token)]
        (if (>= slash 0)
          (reader-keyword (subs token (+ slash 1) (count token)) (str ":" (subs token 0 slash)))
          (reader-keyword token ":"))))
    (let [token (vs-read-token reader)
          slash (vs-token-slash token)]
      (if (>= slash 0)
        (reader-keyword (subs token (+ slash 1) (count token)) (subs token 0 slash))
        (reader-keyword token nil)))))

;; ── Symbols — nil/true/false/Inf/NaN, ns/name. ──────────────────────
(defn vs-read-symbol [reader]
  (let [token (vs-read-token reader)]
    (cond
      (= token "nil")   nil
      (= token "true")  true
      (= token "false") false
      (or (= token "Infinity") (= token "##Inf"))   (vs.reader/float-infinity)
      (or (= token "-Infinity") (= token "##-Inf")) (vs.reader/float-neg-infinity)
      (or (= token "##NaN") (= token "NaN"))        (vs.reader/float-nan)
      :else
      (let [slash (.indexOf token "/")]
        (if (and (>= slash 0) (> slash 0) (< slash (- (.-length token) 1)))
          (vs.reader/reader-symbol (.substring token (+ slash 1)) (.substring token 0 slash))
          (vs.reader/reader-symbol token nil))))))

;; ── Characters — named / \uXXXX / single ───────────────────────────
(defn vs-advance-n [reader n]
  (loop [i 0]
    (if (< i n)
      (do (cursor-advance-byte reader) (recur (+ i 1)))
      nil)))

;; startsWith-at-cursor via peek-bytes + a terminator/EOF check after —
;; no .-input/.-pos interop (the slab cursor carries no JS input string).
(defn vs-named-char-match? [reader name]
  (let [n (.-length name)]
    (if (loop [i 0]
          (if (< i n)
            (if (= (cursor-peek-byte reader i) (.charCodeAt name i))
              (recur (+ i 1))
              false)
            true))
      (let [a (cursor-peek-byte reader n)]
        (or (< a 0)                                ;; EOF after the name
            (= a 32) (= a 9) (= a 13) (= a 10) (= a 44)
            (= a 41) (= a 93) (= a 125) (= a 59) (= a 34)))
      false)))

(defn vs-named-char [reader name]
  (if (vs-named-char-match? reader name)
    (do (vs-advance-n reader (.-length name)) true)
    false))

(defn vs-unicode-char? [reader]
  (and (= (cursor-peek-byte reader) 117)           ;; u (a hit ⇒ not at end)
       (>= (cursor-peek-byte reader 4) 0)          ;; 4 more chars exist (pos+5 ≤ len)
       (vs-hex4? (vs.reader/cursor-slice reader (+ (cursor-pos reader) 1) (+ (cursor-pos reader) 5)))))

(defn vs-read-char-unicode [reader]
  (cursor-advance-byte reader)                     ;; consume the u
  (vs-read-unicode-escape reader))

;; a literal character past ASCII: the whole UTF-8 sequence its lead byte
;; announces (2-4 bytes, each continuation byte 0x80-0xBF), so `\é` is
;; (char 233), the string `first` / `seq` answer for it. A lead byte with no
;; valid sequence after it reads as itself, one byte. It read ONE byte always:
;; `\é` was the char 0xC3 and a stray 0xA9 token (FIXES-d2a.md D2a).
(defn vs-utf8-seq-len [b]
  (cond (< b 194) 1 (< b 224) 2 (< b 240) 3 (< b 245) 4 :else 1))

(defn vs-utf8-cont? [reader n]
  (loop [k 1]
    (if (< k n)
      (let [c (cursor-peek-byte reader k)]
        (if (and (>= c 128) (<= c 191)) (recur (+ k 1)) false))
      true)))

(defn vs-read-char-utf8 [reader]
  (let [n (vs-utf8-seq-len (cursor-peek-byte reader))]
    (if (and (> n 1) (vs-utf8-cont? reader n))
      (let [start (cursor-pos reader)]
        (vs-advance-n reader n)
        (vs.reader/cursor-slice reader start (cursor-pos reader)))
      (vs.reader/cursor-advance reader))))

(defn vs-read-char-uhex [reader]                  ;; \uXXXX — the char of the code point, a lone surrogate included
  (cursor-advance-byte reader)                     ;; consume the u
  (let [start (cursor-pos reader)]
    (vs-advance-n reader 4)
    (vs.core/rt-char-of-code (long (vs-parse-radix (vs.reader/cursor-slice reader start (cursor-pos reader)) 16)))))

;; \oNNN — an octal char, one to three octal digits up to 0377, as Clojure's reader reads it; `\o` with no digit after
;; it is the char o
(defn vs-octal-digit? [b] (and (>= b 48) (<= b 55)))
(defn vs-octal-char? [reader]
  (and (= (cursor-peek-byte reader) 111) (vs-octal-digit? (cursor-peek-byte reader 1))))
(defn vs-read-char-octal [reader]
  (cursor-advance-byte reader)                     ;; consume the o
  (loop [k 0 v 0]
    (if (if (< k 3) (vs-octal-digit? (cursor-peek-byte reader)) false)
      (let [d (- (cursor-peek-byte reader) 48)]
        (cursor-advance-byte reader)
        (recur (+ k 1) (+ (* v 8) d)))
      (if (> v 255)
        (vs.reader/reader-error! reader "Octal escape sequence must be in range [0, 377].")
        (vs.core/rt-char-of-code v)))))

;; a character literal is a CHAR (UP1 A1 — keywords, chars and strings are distinct types): the char block of
;; program-runtime.wat ('chlf'), never a one-character string, at read time and at run time (read-string) alike
(defn vs-read-char [reader]
  (cursor-advance-byte reader)
  (if (cursor-at-end? reader)
    (vs.reader/reader-error! reader "Unexpected EOF after \\")
    (cond
      (vs-named-char reader "newline") (vs.core/rt-char-of-code 10)
      (vs-named-char reader "return") (vs.core/rt-char-of-code 13)
      (vs-named-char reader "space") (vs.core/rt-char-of-code 32)
      (vs-named-char reader "tab") (vs.core/rt-char-of-code 9)
      (vs-named-char reader "backspace") (vs.core/rt-char-of-code 8)
      (vs-named-char reader "formfeed") (vs.core/rt-char-of-code 12)
      ;; a `\u` escape attempt that is not exactly four hex digits is a
      ;; reader error (register #42); a bare `\u` at a token end (next
      ;; byte a terminator or EOF) stays the char u
      (and (= (cursor-peek-byte reader) 117)
           (let [b (cursor-peek-byte reader 1)]
             (and (>= b 0)
                  (not (or (= b 32) (= b 9) (= b 13) (= b 10) (= b 44) (= b 41)
                           (= b 93) (= b 125) (= b 59) (= b 34)))
                  (not (vs-unicode-char? reader)))))
      (vs.reader/reader-error! reader
                     (str "Invalid unicode escape: " (char 92) "u"
                          (vs.reader/cursor-slice reader (+ (cursor-pos reader) 1)
                                        (+ (cursor-pos reader) 5))))
      (vs-unicode-char? reader) (vs-read-char-uhex reader)
      (vs-octal-char? reader) (vs-read-char-octal reader)
      :else (vs.core/rt-char-of-text (vs-read-char-utf8 reader)))))

;; ══════════════════════════════════════════════════════════════════
;; DISPATCH-LEAF HELPERS — the reader-macro tails: #(…) max-arg scan
;; and fn synthesis, the ##symbolic branch, tagged-literal application
;; (vs-apply-tag: #inst / #uuid / #js / custom readers), and the #?
;; reader-conditional pieces. The LOGIC is in .vs; construction,
;; rep-mutation and opts access are primitives.
;; ══════════════════════════════════════════════════════════════════

;; #(…) anonymous fn. vs-find-max-arg walks the body for the highest %N;
;; vs-read-anon-fn synthesizes the [%1 … %max] param vector inline — empty
;; when the body names no arg, `& %&` after it when the body names `%&`, as
;; Clojure's reader builds it — and ALIASES bare `%`.
;;
;; BARE-% BY ALIAS, NOT BY MUTATION (measured). Rewriting the body IN
;; PLACE (replacing `%` with `%1` via an array-set primitive) does not
;; work once this file's members are compiled into vs1: the write
;; crosses the wasm boundary, and a `_type`-BRANDED array (every reader
;; form) is marshalled BY VALUE, so wasm mutates a fresh slab COPY and
;; the caller's form is never written. Every `#(… % …)` then reads as
;; `(fn [%1] (… % …))` with `%` UNBOUND — a silent wrong answer
;; ((#(+ % 1) 10) => NaN). vs-find-max-arg only READS, which is why %2
;; and the param vectors were unaffected.
;;
;; So no write crosses the boundary at all: detect bare `%` with a
;; READ-only walk and emit `(fn [%1 …] (let [% %1] body))`. `%` and
;; `%1` both bind arg 1, which IS Clojure's contract for the two
;; spellings, so a body that mixes them stays correct. Nothing is
;; marshalled, nothing is mutated, and the body form is passed through
;; untouched — no rebuild, so list/vector/map/set brands and nested
;; sub-form offsets are preserved by construction. The reader therefore
;; has no array-set call site and no `aset` in its import surface.
;; NESTED #(…) (F3: bench/plb2/auto_bench.vs Bench 2, `#(->> data … (map #(* % %)) …)`). An inner #(…) is read first, into the
;; (fn [%1 …] …) below, and the enclosing #(…)'s walks then met ITS arg literals as the enclosing fn's own: the outer read as
;; (fn [%1] …), and a call of it with no argument threw ArityException "Wrong number of args (0) passed to a fn" (MEASURED at
;; c67d1de2e9: `(defn tm [f] (f)) (tm #(vec (map #(* % %) [1 2 3])))`). Clojure's reader refuses a nested #(…) outright
;; (IllegalStateException "Nested #()s are not allowed"); this reader keeps each one's arg literals its own: the walks below do not
;; descend into a form this reader synthesized — (fn [%1 … %n] …) with optional `& %&`, a non-empty param vector of exactly that
;; spelling. A written (fn [x] … % …) inside #(…) is no such form, so its % stays the enclosing #(…)'s, as Clojure reads it; an
;; inner #(…) that names no arg reads (fn [] …) and holds no arg literal, so it needs no skip.
(defn vs-anon-fn-form? [form]
  (if (form-list? form)
    (if (= (form-count form) 3)
      (let [h (form-nth form 0) v (form-nth form 1)]
        (if (and (reader-symbol? h) (= (reader-symbol-name h) "fn") (form-vector? v) (> (form-count v) 0))
          (let [n (form-count v)]
            (loop [i 0]
              (if (< i n)
                (let [p (form-nth v i)]
                  (if (if (reader-symbol? p)
                        (let [pn (reader-symbol-name p)]
                          (or (= pn (str "%" (+ i 1)))
                              (and (= pn "&") (= i (- n 2)))
                              (and (= pn "%&") (= i (- n 1)) (> i 0))))
                        false)
                    (recur (+ i 1))
                    false))
                true)))
          false))
      false)
    false))
(defn vs-find-max-arg [form]
  (cond
    (reader-symbol? form)
    (let [xn (reader-symbol-name form)]
      (cond
        (or (= xn "%") (= xn "%1")) 1
        (= xn "%&") 0
        (.startsWith xn "%")
        (let [n (long (vs-parse-radix (.substring xn 1) 10))]
          (if (js-nan? n) 0 n))
        :else 0))
    (vs-anon-fn-form? form) 0
    (reader-array? form)
    ;; a native loop over the reader's own form accessors (form-count / form-nth), NOT a `.reduce`:
    ;; the reduce is host computation (rule 16), and its capturing lambda cannot ride the u.r1 fold
    ;; arm, so it baked as an h.c2 host call and trapped on every #(...) literal — the same defect
    ;; vs-has-bare-percent? (below) documents for its own walk. With this loop the u.r1 leg has no
    ;; caller left in the corpus.
    (let [n (form-count form)]
      (loop [i 0 m 0]
        (if (< i n)
          (recur (inc i) (int-max m (vs-find-max-arg (form-nth form i))))
          m)))
    :else 0))

;; Read-only: does this form mention bare `%` anywhere? An explicit indexed
;; walk over the reader's own form accessors (form-count / form-nth, the
;; rep-polymorphic reads every other reader walk uses), short-circuiting on the
;; first hit.
;;   WHY NOT `.reduce` WITH A LAMBDA: the value-fn recognizer (jit_wasm.vs
;; w5-valuefn-scan) counts interop-arg closures, so this body is framed
;; ALONE as a compiled member — and a `.reduce` there would be a GENERIC
;; interop method call (only the non-capturing uni-reduce-kind shape rides
;; the u.r1 fold arm; a lambda that captures the recursion does not), i.e.
;; an h.c2 host call that the hostless artifact bakes as a trap. The
;; reader then traps on every `#(…)` literal at read time (measured:
;; `(println (#(+ %1 1) 41))` exits wasmtime rc 134 instead of printing
;; 42). A native loop needs no host call.
(defn vs-has-bare-percent? [form]
  (cond
    (reader-symbol? form) (= (reader-symbol-name form) "%")
    (vs-anon-fn-form? form) false
    (reader-array? form)
    (let [n (form-count form)]
      (loop [i 0]
        (if (< i n)
          (if (vs-has-bare-percent? (form-nth form i)) true (recur (inc i)))
          false)))
    :else false))

;; Read-only: does this form mention `%&` anywhere? The same native walk as
;; vs-has-bare-percent? (and for the same reason, no `.reduce`).
(defn vs-has-rest-arg? [form]
  (cond
    (reader-symbol? form) (= (reader-symbol-name form) "%&")
    (vs-anon-fn-form? form) false
    (reader-array? form)
    (let [n (form-count form)]
      (loop [i 0]
        (if (< i n)
          (if (vs-has-rest-arg? (form-nth form i)) true (recur (inc i)))
          false)))
    :else false))

;; an arg literal inside #(…) is %, %& or % and a positive integer with no leading zero — anything else after the % is
;; Clojure 1.12's IllegalStateException "arg literal must be %, %& or %integer" (LispReader.ArgReader; MEASURED on JVM
;; Clojure 1.12.0: #(%a), #(%0), #(%01) refuse — c6956). A native walk (form-count / form-nth), as vs-has-rest-arg? is
(defn vs-arg-literal-ok? [n]
  (let [k (count n)]
    (if (or (= n "%") (= n "%&"))
      true
      (if (< k 2)
        true
        (if (= (subs n 1 2) "0")
          false
          (loop [i 1]
            (if (< i k)
              (let [c (subs n i (+ i 1))]
                (if (or (= c "0") (= c "1") (= c "2") (= c "3") (= c "4") (= c "5") (= c "6") (= c "7") (= c "8") (= c "9"))
                  (recur (+ i 1))
                  false))
              true)))))))
(defn vs-check-arg-literals [form]
  (cond
    (reader-symbol? form)
      (let [n (reader-symbol-name form)]
        (if (and (nil? (reader-symbol-ns form)) (> (count n) 0) (= (subs n 0 1) "%") (not (vs-arg-literal-ok? n)))
          (throw (vs.core/prog-h-throwable "java.lang.IllegalStateException" "arg literal must be %, %& or %integer"))
          nil))
    (vs-anon-fn-form? form) nil
    (reader-array? form)
      (let [n (form-count form)]
        (loop [i 0] (if (< i n) (do (vs-check-arg-literals (form-nth form i)) (recur (inc i))) nil)))
    :else nil))
(defn vs-read-anon-fn [reader]
  ;; Slab-form decode: when slab forms are active, (vs-read-list reader) mints
  ;; a slab FORM block (a bare int offset) for the body. vs-find-max-arg
  ;; walks with reader-array? + .reduce — RAW form access that an offset
  ;; breaks (SILENT maxArg=0). Decode ONCE here (identity for a JS array);
  ;; the final make-list re-encodes to a slab form. Both walks are
  ;; READ-only, so nothing depends on a write surviving the marshal (see the
  ;; BARE-% note above).
  ;;
  ;; The [%1 … %max] param vector is built inline via the reader-accum pair
  ;; (push appends; consumed in read order), then `& %&` when the body names
  ;; `%&`. A body that names no arg reads `(fn [] body)`. (It read
  ;; `(fn [%1] body)` once: a closure with no arity-0 row, so `(#(+ 1 2))`
  ;; trapped ROW/miss-0 at the call — F17 — and `%&` was never bound.)
  (let [body    (__vs-toJsForm (vs-read-list reader))
        _       (vs-check-arg-literals body)
        max-arg (vs-find-max-arg body)
        fixed   (loop [i 1 arr (vs.reader/reader-accum-new)]
                  (if (<= i max-arg)
                    (recur (+ i 1) (vs.reader/reader-accum-push arr (vs.reader/reader-symbol (str "%" i) nil)))
                    arr))
        args    (vs.reader/make-vector
                  (if (vs-has-rest-arg? body)
                    (vs.reader/reader-accum-push (vs.reader/reader-accum-push fixed (vs.reader/reader-symbol "&" nil))
                                       (vs.reader/reader-symbol "%&" nil))
                    fixed))
        ;; bare `%` → wrap the body in `(let [% %1] …)` rather than rewriting
        ;; it in place (see the header): both spellings bind arg 1, and the
        ;; body form itself is passed through untouched.
        body2   (if (vs-has-bare-percent? body)
                  (vs.reader/make-list
                    (vs.reader/reader-accum-push
                      (vs.reader/reader-accum-push
                        (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "let" nil))
                        (vs.reader/make-vector
                          (vs.reader/reader-accum-push
                            (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "%" nil))
                            (vs.reader/reader-symbol "%1" nil))))
                      body))
                  body)]
    ;; forward push chain → (fn args body).
    (vs.reader/make-list
      (vs.reader/reader-accum-push
        (vs.reader/reader-accum-push
          (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "fn" nil))
          args)
        body2))))

;; ## symbolic values: ##Inf, ##-Inf, ##NaN.
(defn vs-read-symbolic [reader]
  (cursor-advance-byte reader)
  (let [token (vs-read-token reader)]
    (cond
      (= token "Inf")  (vs.reader/float-infinity)
      (= token "-Inf") (vs.reader/float-neg-infinity)
      (= token "NaN")  (vs.reader/float-nan)
      :else (vs.reader/reader-error! reader (str "Unknown symbolic value: ##" token)))))

;; ── #inst — RFC-3339-subset parse in .vs → {_type:'inst', ms} ─────
;; Grammar: YYYY-MM-DD(THH:MM(:SS(.f+)?)?(Z|[+-]HH:MM)?)? — absent offset
;; is UTC. The carrier is built by the core vocab inst-literal (like
;; regex-literal for #"…"). The parse lives in vs-apply-tag's #inst arm
;; (below) with small top-level helpers rather than as one standalone
;; member, and produces i32-safe (days, tod-ms) so vs-apply-tag still
;; compiles to a wasm frame — inst-literal does the f64 epoch multiply
;; (days*86400000 + tod).
;; Off-grammar (incl. out-of-range month/day/hh/mm/ss) is a reader error
;; (Clojure's #inst posture), never a silently invalid date.
;; Helpers (defn- instant-*):
;;   unsigned-divide  floor(m/b) for m>=0, b>0 — restoring binary division
;;        over i32, whose ops lower INLINE on the wasm target.
;;   divide  floor division for b>0, any sign of a — unsigned-divide under a sign fold.
;;   digits?  digit-run predicate over s[from,to).
;;   days Hinnant days-from-civil; year pre-shifted +800 (multiple of 400) so
;;        era-division truncates for every 4-digit year; the shift's 2*146097
;;        days fold into the constant 1011662 (= 719468 + 2*146097). i32-safe.
;;   field-end end index of the .fff digit run.  error  reader-error for off-grammar.

;; #tag application (custom readers / #inst / #uuid / #js /
;; tagged-literal). The dispatch is .vs; inst-literal is a native defn below;
;; makeList / keyword construction are substrate; #js is refused in-arm (no bridge).

;; The #inst helpers are top-level `defn-`s rather than a `letfn` (the
;; control-region typed walk has no IRLetfn arm); `form` / `reader` are
;; explicit params.
(defn- instant-unsigned-divide [m b]                      ;; floor(m/b): m >= 0 < 2^31, b > 0
                (loop [i 30 r 0 q 0]
                  (if (< i 0)
                    q
                    (let [r2 (+ (bit-shift-left r 1) (bit-and (bit-shift-right m i) 1))]
                      (if (>= r2 b)
                        (recur (- i 1) (- r2 b) (+ (bit-shift-left q 1) 1))
                        (recur (- i 1) r2 (bit-shift-left q 1)))))))
(defn- instant-divide [a b] (let [t (instant-unsigned-divide (if (< a 0) (- 0 a) a) b)
                                 q (if (< a 0) (- 0 t) t)]
                             (if (< (- a (* q b)) 0) (- q 1) q)))
(defn- instant-digits? [form from to] (vs-all-digits? (.substring form from to)))
(defn- instant-days [year month day]
                (let [y   (+ (if (<= month 2) (- year 1) year) 800)
                      era (instant-divide y 400)
                      yoe (- y (* era 400))
                      mp  (if (> month 2) (- month 3) (+ month 9))
                      doy (+ (instant-divide (+ (* 153 mp) 2) 5) (- day 1))
                      doe (+ (- (+ (* yoe 365) (instant-divide yoe 4)) (instant-divide yoe 100)) doy)]
                  (- (+ (* era 146097) doe) 1011662)))
(defn- instant-field-end [form i] (loop [j i] (if (and (< j (.-length form)) (instant-digits? form j (+ j 1))) (recur (+ j 1)) j)))
(defn- instant-error [reader form] (vs.reader/reader-error! reader (str "Invalid #inst: " form)))

;; ── #inst "…" read as Clojure reads it (UP1 D5) ─────────────────────────────────────────────────────────────────
;; Clojure's default reader for #inst is clojure.instant/read-instant-date. Its grammar, matched whole:
;;   (\d\d\d\d)(?:-(\d\d)(?:-(\d\d)(?:[T](\d\d)(?::(\d\d)(?::(\d\d)(?:[.](\d+))?)?)?)?)?)?(?:[Z]|([-+])(\d\d):(\d\d))?
;; Every field after the year is optional, each nested in the one before it, and a missing one takes its least
;; value: "2020" is 2020-01-01T00:00:00Z. The fields are then checked as clojure.instant/validated checks them:
;; month 1-12, day within that month of that year, hour 0-23, minute 0-59, second 0-59 (60 at minute 59), offset
;; 00-23:00-59. A fraction's first three digits are the milliseconds.
;; The value is the one Clojure's reader gives, a java.util.Date. Here that is the map the java.util.Date shim makes
;; (src/java/util/Date.vs), {:vs-type "java.util.Date" :millis <epoch ms>}, read as a map form. So an #inst in code,
;; in quoted data and from a program's read-string is that one value, = to (java.util.Date. ms) at the same instant.
;; The ms is a Long, as an integer token is one: past i32 through rt-int-token (a LONG box), never a FLOAT64 (which
;; a user namespace's analyzer reads as a Double literal).
;; Errors are clojure.instant's own messages, as reader errors: "Unrecognized date/time syntax: <s>" off the grammar,
;; "failed: <the check>" for a field out of range.
;; This code is reached from vs-read-tagged and makes no string-method call (count and subs only). vs-apply-tag makes
;; host calls, so THE LINK's DROP_HC rule keeps the frozen pair's body of it, whose #inst arm is the kernel's refusal
;; ("#inst is not supported"). MEASURED before (BASE 68844936c): every #inst literal stopped the compile (c1542 …).
;; the group at level k (1 -MM · 2 -DD · 3 THH · 4 :MM · 5 :SS · 6 .fraction) at p: [p-after value], or nil
(defn- inst-group [s n p k]
  (if (= k 6)
    (if (and (< (+ p 1) n) (= (vs.core/byte-subs s p (+ p 1)) ".") (instant-digits? s (+ p 1) (+ p 2)))
      (let [e (loop [j (+ p 2)] (if (and (< j n) (instant-digits? s j (+ j 1))) (recur (+ j 1)) j))]
        [e (vs-parse-digits (vs.core/byte-subs (str (vs.core/byte-subs s (+ p 1) e) "00") 0 3))])
      nil)
    (if (and (<= (+ p 3) n)
             (= (vs.core/byte-subs s p (+ p 1)) (cond (< k 3) "-" (= k 3) "T" :else ":"))
             (instant-digits? s (+ p 1) (+ p 3)))
      [(+ p 3) (vs-parse-digits (vs.core/byte-subs s (+ p 1) (+ p 3)))]
      nil)))
;; the zone at p, the text's end: nothing or Z [0 0 0], ±HH:MM [sign HH MM]; anything else nil
(defn- inst-zone [s n p]
  (cond
    (= p n) [0 0 0]
    (and (= (+ p 1) n) (= (vs.core/byte-subs s p n) "Z")) [0 0 0]
    (and (= (+ p 6) n)
         (or (= (vs.core/byte-subs s p (+ p 1)) "+") (= (vs.core/byte-subs s p (+ p 1)) "-"))
         (instant-digits? s (+ p 1) (+ p 3))
         (= (vs.core/byte-subs s (+ p 3) (+ p 4)) ":")
         (instant-digits? s (+ p 4) (+ p 6)))
    [(if (= (vs.core/byte-subs s p (+ p 1)) "-") -1 1)
     (vs-parse-digits (vs.core/byte-subs s (+ p 1) (+ p 3)))
     (vs-parse-digits (vs.core/byte-subs s (+ p 4) (+ p 6)))]
    :else nil))
;; the fields from level k at p, f the fields read so far: [fields zone], or nil. A group is taken when the text has it
;; and the rest then matches; otherwise it is left out and the zone must match at p (the regex's backtrack: in
;; "2020-01:00" the -01 is no month but the offset -01:00).
(defn- inst-scan [s n p k f]
  (let [g (if (< k 7) (inst-group s n p k) nil)
        deeper (if (nil? g) nil (inst-scan s n (nth g 0) (+ k 1) (conj f (nth g 1))))]
    (if (nil? deeper)
      (let [z (inst-zone s n p)] (if (nil? z) nil [f z]))
      deeper)))
(defn- inst-field [f i dflt] (if (< i (count f)) (nth f i) dflt))
(defn- inst-rem0? [y d] (= y (* d (instant-divide y d))))
(defn- inst-month-days [m y]
  (cond
    (= m 2) (if (and (inst-rem0? y 4) (or (not (inst-rem0? y 100)) (inst-rem0? y 400))) 29 28)
    (or (= m 4) (= m 6) (= m 9) (= m 11)) 30
    :else 31))
;; an integer the reader computed (the epoch ms; ratio-literal's integral answer, which the kernel gives as a number) as
;; a LONG. Type-system unit N: under one model a long is a long. The marked model's split, a raw int within i32 and a
;; Long past it through rt-int-token (str ms), gave a DOUBLE that held an integer its integer box; unmarked, `(bit-or ms
;; 0)` refuses a double and `(str ms)` of one past 10^7 prints its exponent (1.0E10)
(defn- inst-long [ms] (long ms))
(defn vs-read-inst [reader s]
  (if (or (not (js-string? s)) (reader-symbol? s) (reader-keyword? s))
    (vs.reader/reader-error! reader (str "#inst takes a string: " s))
    (let [n (vs.core/byte-count s)
          r (if (and (>= n 4) (instant-digits? s 0 4))
              (inst-scan s n 4 1 [(vs-parse-digits (vs.core/byte-subs s 0 4))])
              nil)]
      (if (nil? r)
        (vs.reader/reader-error! reader (str "Unrecognized date/time syntax: " s))
        (let [f  (nth r 0)
              z  (nth r 1)
              y  (nth f 0)
              mo (inst-field f 1 1)
              d  (inst-field f 2 1)
              h  (inst-field f 3 0)
              mi (inst-field f 4 0)
              sc (inst-field f 5 0)
              ms (inst-field f 6 0)
              zs (nth z 0)
              zh (nth z 1)
              zm (nth z 2)]
          (cond
            (or (< mo 1) (> mo 12)) (vs.reader/reader-error! reader "failed: (<= 1 months 12)")
            (or (< d 1) (> d (inst-month-days mo y)))
            (vs.reader/reader-error! reader "failed: (<= 1 days (days-in-month months (leap-year? years)))")
            (> h 23) (vs.reader/reader-error! reader "failed: (<= 0 hours 23)")
            (> mi 59) (vs.reader/reader-error! reader "failed: (<= 0 minutes 59)")
            (> sc (if (= mi 59) 60 59)) (vs.reader/reader-error! reader "failed: (<= 0 seconds (if (= minutes 59) 60 59))")
            (> zh 23) (vs.reader/reader-error! reader "failed: (<= 0 offset-hours 23)")
            (> zm 59) (vs.reader/reader-error! reader "failed: (<= 0 offset-minutes 59)")
            :else
            (let [local (+ (* (instant-days y mo d) 86400000)
                           (+ (* h 3600000) (+ (* mi 60000) (+ (* sc 1000) ms))))
                  utc   (- local (* zs (+ (* zh 3600000) (* zm 60000))))]
              (__vs-makeMap reader
                (vs.reader/reader-accum-push
                  (vs.reader/reader-accum-push
                    (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (reader-keyword "vs-type" nil))
                                       "java.util.Date")
                    (reader-keyword "millis" nil))
                  (inst-long utc))))))))))
;; inst-literal [reader dnum tod] — the #inst carrier, native (it was a declared host name, the
;; JS leg's c5_instLiteral): the same map vs-read-inst builds — {:vs-type "java.util.Date",
;; :millis <epoch ms>} — with the f64 epoch multiply here (days*86400000 + tod), so the arm's
;; i32-safe (days, tod-ms) pair becomes the epoch ms exactly once.
(defn- inst-literal [reader dnum tod]
  (__vs-makeMap reader
    (vs.reader/reader-accum-push
      (vs.reader/reader-accum-push
        (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (reader-keyword "vs-type" nil))
                           "java.util.Date")
        (reader-keyword "millis" nil))
      (inst-long (+ (* dnum 86400000) tod)))))

;; tag-reader [reader tag] — the custom data reader for tag, or nil (it was a declared host
;; name, the JS leg's c5_tagReader = idx(readers, tag)): readers ≡ {} on every mintable cursor
;; (the opts invariant, program_runtime.vs's u.f3 header), so no custom reader exists to answer
;; on this dialect and the lookup answers nil; the defn IS the lookup, and vs-apply-tag's custom
;; arm stays live for a reader whose opts grow a readers surface.
(defn- tag-reader [reader tag] nil)

(defn vs-apply-tag [reader tag form]
  (let [custom (tag-reader reader tag)]
    (cond
      custom         (custom form)
      (= tag "inst")
      ;; Parse order: a string form of at least 10 chars with
      ;; YYYY-MM-DD digits and dashes → (year, month, day) → day number
      ;; via instant-days; month/day ranges checked. Exactly 10 chars is
      ;; a date at midnight UTC. Otherwise THH:MM, optional :SS, optional
      ;; .f+ (first three digits are ms), then end / Z / ±HH:MM (the
      ;; offset is subtracted from tod). Anything else → instant-error.
      ;;
      ;; Floor division uses no `mod` and no Math.trunc interop:
      ;; `instant-unsigned-divide` is restoring binary division over
      ;; i32, and every operator it uses (bit-shift-left /
      ;; bit-shift-right / bit-and / + - < >=) lowers INLINE on the wasm
      ;; target (jit_wasm `w5-bitwise?` -> vs.jit.wasm-builder i32-shl /
      ;; i32-shr-s / i32-and), so the #inst arm reaches NO host name.
      ;; Integer arithmetic is native `.vs` work, not a host boundary.
      ;; Domain: every call site passes a >= 0 (y in [799,10799]; yoe in
      ;; [0,399]; 153*mp+2 in [2,1685]) and b > 0, so the 31-bit loop is
      ;; exact; the sign fold plus the negative-remainder step-down leave
      ;; `instant-divide` TOTAL (true floor division for b > 0).
      ;;
      (if (not (js-string? form))
          (instant-error reader form)
          (let [n (.-length form)]
            (if (or (< n 10)
                    (not (instant-digits? form 0 4)) (not (= (.charAt form 4) "-"))
                    (not (instant-digits? form 5 7)) (not (= (.charAt form 7) "-"))
                    (not (instant-digits? form 8 10)))
              (instant-error reader form)
              (let [year  (vs-parse-digits (.substring form 0 4))
                    month (vs-parse-digits (.substring form 5 7))
                    day   (vs-parse-digits (.substring form 8 10))
                    dnum  (instant-days year month day)]
                (if (or (< month 1) (> month 12) (< day 1) (> day 31))
                  (instant-error reader form)
                  (if (= n 10)
                    (inst-literal reader dnum 0)
                    (if (or (< n 16)
                            (not (= (.charAt form 10) "T"))
                            (not (instant-digits? form 11 13)) (not (= (.charAt form 13) ":"))
                            (not (instant-digits? form 14 16)))
                      (instant-error reader form)
                      (let [hh     (vs-parse-digits (.substring form 11 13))
                            mm     (vs-parse-digits (.substring form 14 16))
                            has-ss (and (> n 16) (= (.charAt form 16) ":"))
                            ss-ok  (and has-ss (>= n 19) (instant-digits? form 17 19))
                            ss     (if ss-ok (vs-parse-digits (.substring form 17 19)) 0)
                            p0     (if has-ss 19 16)]
                        (if (or (and has-ss (not ss-ok)) (> hh 23) (> mm 59) (> ss 59))
                          (instant-error reader form)
                          (let [has-frac (and has-ss (> n p0) (= (.charAt form p0) "."))
                                fe       (if has-frac (instant-field-end form (+ p0 1)) p0)
                                fdigits  (if has-frac (.substring form (+ p0 1) fe) "")
                                p1       fe]
                            (if (and has-frac (= fdigits ""))
                              (instant-error reader form)
                              (let [fff (if has-frac (vs-parse-digits (.substring (str fdigits "00") 0 3)) 0)
                                    zc  (if (< p1 n) (.charAt form p1) "")
                                    tod (+ (* hh 3600000) (* mm 60000) (* ss 1000) fff)]
                                (cond
                                  (= p1 n)                        (inst-literal reader dnum tod)
                                  (and (= zc "Z") (= (+ p1 1) n)) (inst-literal reader dnum tod)
                                  (and (or (= zc "+") (= zc "-"))
                                       (= (+ p1 6) n)
                                       (instant-digits? form (+ p1 1) (+ p1 3)) (= (.charAt form (+ p1 3)) ":")
                                       (instant-digits? form (+ p1 4) (+ p1 6)))
                                  (inst-literal reader dnum
                                    (- tod
                                       (* (if (= zc "-") -1 1)
                                          (+ (* (vs-parse-digits (.substring form (+ p1 1) (+ p1 3))) 3600000)
                                             (* (vs-parse-digits (.substring form (+ p1 4) (+ p1 6))) 60000)))))
                                  :else (instant-error reader form))))))))))))))
      (= tag "uuid")
      (if (js-string? form)
        ;; forward push chain → (uuid form).
        (vs.reader/make-list (vs.reader/reader-accum-push
                         (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "uuid" nil))
                         form))
        form)
      (= tag "js") (vs.reader/reader-error! reader "#js is not supported (no JavaScript host on this runtime)")
      :else
      ;; forward push chain → (tagged-literal :tag form).
      (vs.reader/make-list
        (vs.reader/reader-accum-push
          (vs.reader/reader-accum-push
            (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "tagged-literal" nil))
            (reader-keyword tag nil))
          form)))))

;; #!shebang — skip to end of line.
(defn vs-skip-to-eol [reader]
  (loop []
    (let [b (cursor-peek-byte reader)]
      (if (or (< b 0) (= b 10))
        nil
        (do (cursor-advance-byte reader) (recur))))))

;; #?(…) / #?@(…) reader conditional. The @ splice probe, the ( guard,
;; and the feature-select / :preserve finish are all .vs; construction
;; and opts/feature access are primitives; the splice marker is core
;; vocab (splice-wrap / splice-marker? / splice-unwrap, a slab wrapper
;; in the runtime).
(defn vs-cond-read-splice [reader]
  (if (= (cursor-peek-byte reader) 64)             ;; @
    (do (cursor-advance-byte reader) true)
    false))

(defn vs-cond-require-paren [reader]
  (if (not (= (cursor-peek-byte reader) 40))       ;; (
    (vs.reader/reader-error! reader "Reader conditional must be a list")
    (cursor-advance-byte reader)))

;; THE MODE of a reader conditional's read (UP1 finish unit 4). nil — the compiler's read of a source: the branch of the
;; file's dialect (rc-dialect, "clj" by default: a ValueScript file is Clojure source, so its #? reads as a .cljc file
;; read by Clojure does), else :default, else nothing; "throw" — clojure.core/read-string with no :read-cond option:
;; Clojure's "Conditional read not allowed"; "allow" — :read-cond :allow, the first branch whose feature rc-features (the
;; option's :features, names) holds, or :default; "preserve" — :read-cond :preserve, the reader conditional as data,
;; (vs.reader/--rc [feature form …] splicing?), which vs.core's read rows make a clojure.lang.ReaderConditional. The
;; core's read rows set it around their read (vs.core prog-h-read-mode); every other read is the compiler's.
;; MEASURED before: every #? in a source was preserved as a call of an unresolvable `reader-conditional` (c3018
;; c3070–c3075), and read-string read #? as that list whatever its options (c0083 c5756)
(defn rc-feature-in? [fs nm]
  (let [n (if (nil? fs) 0 (count fs))]
    (loop [i 0] (if (< i n) (if (= (nth fs i) nm) true (recur (+ i 1))) false))))
;; :vs is this platform's own feature, as :clj is Clojure's and :cljs ClojureScript's: it holds in every read, beside the
;; file's dialect, so a portable source reaches ValueScript-specific code with #?(:vs …) (cohost's host branches; the
;; branches are tried in the order written, as Clojure tries them). MEASURED before: no read selected :vs, and
;; cohost.adapter's :vs arm of :refer! fell to :default ("Unable to resolve symbol: refer", the boot program's compile).
(defn rc-feature? [nm]     ;; :allow — Clojure's platform feature :clj always, then the option's (LispReader.hasFeature)
  (or (= nm "default")
      (= nm "vs")
      (if (= (deref rc-mode) "allow")
        (or (= nm "clj") (rc-feature-in? (deref rc-features) nm))
        (= nm (let [d (deref rc-dialect)] (if (nil? d) "clj" d))))))
(defn vs-cond-select [reader pairs splicing i]
  (if (< (+ i 1) (form-count pairs))
    (let [feature (form-nth pairs i)
          form    (form-nth pairs (+ i 1))]
      (if (and (reader-keyword? feature) (rc-feature? (name feature)))
        (if splicing (vs.reader/splice-wrap form) form)
        (vs-cond-select reader pairs splicing (+ i 2))))
    (vs.reader/skip-sentinel)))

;; THE SELECTING READ (the compiler's read and :allow), Clojure's ConditionalReader: the pairs are read in turn, each
;; feature live and each form under rc-suppress unless it is the first branch selected, so an unselected branch's tags
;; are never applied. A #? inside an unselected branch reads all of its own branches suppressed (the outer value is
;; kept, and restored after each form). `#_` and comments count as no item, as in vs-read-until.
;; MEASURED before: every branch was read with its tags live and vs-cond-select picked after, so
;; `#?(:cljs #js [1 2] :default [1 2])` stopped the compile at the read, "#js is not supported"
;; (test-xfail/reader-analyzer/cond_unselected_tag_test.vs; eve's alloc.cljc and map.cljc)
(defn vs-cond-read-select [reader splicing]
  (let [outer (deref rc-suppress)]
    (loop [n 0 feature nil picked nil found false]
      (do
        (vs-skip-whitespace reader)
        (cond
          (cursor-at-end? reader) (vs.reader/eof-error! reader ")")
          (= (cursor-peek-byte reader) 41)                 ;; )
            (do (cursor-advance-byte reader)
                (if (= 1 (bit-and n 1))
                  (vs.reader/reader-error! reader "read-cond requires an even number of forms.")
                  (if found (if splicing (vs.reader/splice-wrap picked) picked) (vs.reader/skip-sentinel))))
          (= 0 (bit-and n 1))
            (let [f (vs-read-form reader)]
              (if (or (eof-sentinel? f) (skip-sentinel? f))
                (recur n feature picked found)
                (recur (+ n 1) f picked found)))
          :else
            (let [sel (and (not found) (reader-keyword? feature) (rc-feature? (name feature)))
                  f   (do (reset! rc-suppress (or outer (not sel))) (vs-read-form reader))]
              (do
                (reset! rc-suppress outer)
                (cond
                  (or (eof-sentinel? f) (skip-sentinel? f)) (recur n feature picked found)
                  sel   (recur (+ n 1) nil f true)
                  :else (recur (+ n 1) nil picked found)))))))))

(defn vs-cond-result [reader pairs0 splicing]
  (let [mode (deref rc-mode)
        pairs (vs.reader/make-list pairs0)]
    (if (= 1 (bit-and (form-count pairs) 1))
      (vs.reader/reader-error! reader "read-cond requires an even number of forms.")
      (cond
        (= mode "throw") (throw (vs.core/prog-h-throwable "java.lang.RuntimeException" "Conditional read not allowed"))
        (= mode "preserve")
          (vs.reader/make-list
            (vs.reader/reader-accum-push
              (vs.reader/reader-accum-push
                (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/reader-symbol "--rc" "vs.reader"))
                pairs)
              splicing))
        :else (vs-cond-select reader pairs splicing 0)))))

;; ── Named pure helpers ──────────────────────────────────────────
;; Small members the read spine and other namespaces call by name;
;; each is a plain .vs defn. ──────────────────────────────────────

;; Symbol and keyword construction goes through reader-symbol (a marker
;; string = slab STRING_LEAF) and reader-keyword (a slab KEYWORD block);
;; this namespace has no separate `sym` / `keyword` object constructors
;; and no is-list / is-vector / is-map / is-set / is-sym / is-keyword
;; shims — classification uses the polymorphic form accessors and the
;; core predicates directly. Reader opts are passed as given to
;; make-reader; this file does not normalize them.

;; ── Which constructors are .vs here and which stay primitives ─────
;; A name defined here as a plain `.vs` defn resolves to a local def
;; instead of a host call. The constructor names that remain
;; primitives, each for a reason in its own body:
;;   makeList / makeVector / agetSlab — form_runtime.vs bridges
;;     (installFormBridges) whose bodies branch on slab-form / accum-handle
;;     representation.
;;   makeMap — takes the READER as its first argument and raises through
;;     the reader error when the item count is odd; the internal one-arg
;;     map constructor it delegates to has a different arity, so it is
;;     not a plain forward.
;;   makeSet / sym / toJsForm — runtime constructors.
;;   attachMeta — walks a map form pairwise through the symbol/keyword
;;     predicates and attaches reader-symbol meta.
;;   varQuote — produces a JS-array 'list' form, while a .vs push chain
;;     through `make-list` routes to the flag-aware `produceList`,
;;     which mints a SLAB FORM OFFSET whenever slab forms are active and
;;     the items are encodable. Structurally equal, representationally
;;     NOT (measured, see below) — and slab forms are on in the compile
;;     pipeline — so `#'x` keeps calling __vs-varQuote.
;; meta-kw-true / meta-tag (below) ARE .vs: they build their map
;; through `__vs-makeMap` over the reader-accum push chain, and a map
;; form has the same representation either way (see below).

;; ── Representation equality of the .vs constructors (measured) ─────
;; Method: call-recording over the reader's runtime constructors, plus
;; a recomputation through the .vs accum-push spelling on the SAME
;; recorded arguments, with slab forms on/off and the vec-accum
;; producers on/off, over a corpus covering every construction path
;; (#'var, ^:kw, ^tag, ^{...}, #{}, {}, '(), [], nested, and a
;; non-encodable regex child), with positive and negative controls.
;;
;; Result: there is NO flag-aware MAP producer. `installFormBridges`
;; overrides only makeList/makeVector; `__vs-makeMap` normalises
;; through `itemsArray` and delegates to the internal map constructor,
;; so a map form is a plain `_type:'map'` JS array in every posture.
;;   metaKwTrue  equal in all four postures
;;   metaTag     equal in all four postures
;;   varQuote    differs whenever slab forms are on (`js-array:list` vs
;;               `slab-form-offset`); the vec-accum flag is not a factor.
;;
;; The `nil` first argument to `__vs-makeMap` in meta-kw-true /
;; meta-tag: that parameter is used ONLY to raise the reader error when
;; the item count is ODD, and each body pushes EXACTLY TWO items, so the
;; throw is structurally unreachable. (With an odd accum a nil reader
;; raises TypeError instead of the reader error — measured — which is
;; why the two-push shape is load-bearing.)
;; MAINTENANCE FENCE: if either body ever pushes a third item, pass the real
;; `reader` (in scope at both call sites) instead of nil.
;;
;; `reader-keyword` is the in-cluster keyword ctor and yields the keyword
;; rep (measured: reading `:foo` through `(reader-keyword token nil)`
;; decodes to `{_type:'keyword',name:'foo',ns:null}`). A probe must not
;; reach for the runtime's bare `keyword` key instead: the reader does
;; not resolve through it.

;; meta-kw-true — `:kw` metadata shorthand → the map {kw true}.
;; Two pushes ⇒ the odd-count throw is unreachable ⇒ the nil reader is
;; safe (see the fence above).
(defn meta-kw-true [kw]
  (__vs-makeMap nil
    (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) kw) true)))

;; meta-tag — `^Tag` metadata shorthand → the map {:tag Tag}. Same
;; two-push shape.
(defn meta-tag [tag]
  (__vs-makeMap nil
    (vs.reader/reader-accum-push
      (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (reader-keyword "tag" nil))
      tag)))

;; odd-len — is this array's length odd?
;; SAFE ON ITS CALL SITE: the only caller is vs-cond-result, which reads
;; `pairs` only AFTER the `(__vs-toJsForm pairs)` decode on the line above
;; it — so `arr` is a plain JS array, never an accum handle or a slab-form
;; offset. The neighbouring `(.-length pairs)` at that same site is the
;; established raw-interop idiom there, so `.-length` needs no new lowering.
;; An odd length is `(bit-and n 1)` being non-zero, which avoids a
;; `rem`/`mod` reference.
;;
(defn odd-len [arr]
  (not (= 0 (bit-and (.-length arr) 1))))

;; Bare `%` in #(…) is handled by an alias binding (see the
;; vs-read-anon-fn header), so this file has no in-place form write and
;; no `aset` call: an in-place write would cross the wasm boundary
;; against a by-value copy of the branded form and be lost.

;; form-list-of — the accumulator→'list'-form consume boundary as a
;; NAMED member. Cross-ns consumers call it (vs.ir/ir-refs-vec and the
;; map-result consumers in ir.vs, macros.vs, core_surface.vs): their own
;; namespace's `make-list` spelling has no mapping of its own, and
;; a qualified call to this member does. THIS file's `make-list`
;; spelling is grounded on both targets: in the JS runtime the reader's
;; produceList family; native, the `ml` WAT export (form_from_vec over a
;; T_VEC accumulator, 'list' typekey). A member wrapper makes that
;; grounding nameable from any ns — the qualified call compiles
;; member-to-member, and no new bridge or row is needed.
(defn form-list-of [items]
  (vs.reader/make-list items))

;; ── The reader's mint vocabulary as named members ─────────────────
;;
;; Other namespaces mint symbols and forms the way the reader does.
;; These members expose this file's own grounded spellings under
;; qualified names, so a cross-ns caller can call `vs.reader/sym-of`
;; or `vs.reader/form-vec-of` and compile member-to-member:
;;   (vs.reader/sym-of n ns)     — the marker-string symbol ctor
;;   (vs.reader/form-list-of x)  — a 'list' FORM from an accumulator
;;   (vs.reader/form-vec-of x)   — a 'vec ' FORM from an accumulator
;; `sym-of` takes both a plain and a qualified name (ns may be nil), so
;; callers need no separate one- and two-arg spellings.
;;
;; THE MEMBER NAMES ARE `-of`-SUFFIXED, AND THAT IS LOAD-BEARING — MEASURED,
;; NOT STYLE. A member may NOT take the name of the body that this
;; file's own `__vs-` spelling routes to: the route target for
;; `vs.reader/reader-symbol` IS `sym` and for `make-list` IS `makeList`,
;; so a `(defn sym …)` here whose body calls `(reader-symbol …)` resolves to
;; ITSELF. Measured by execution: `Maximum call stack size exceeded` on
;; every read that mints a symbol or a list.

;; `sym-of` — the reader's marker-string symbol ctor, both arities.
;; \x01name (unqualified) / \x01ns\x00name (qualified): slab-storable
;; and ===-comparable. Param is `nm`, not `name`, so this file does not
;; shadow core `name`.
;;
(defn sym-of [nm ns]
  (vs.reader/reader-symbol nm ns))

;; The 'list'-FORM member is `form-list-of` (above): one name for every
;; consumer.
;;

;; `form-vec-of` — the 'vec '-FORM children producer. This file's
;; `make-vector` mints the same FORM_VEC block `formVecCreate` does
;; (in the JS runtime via form_runtime.vs `produceVector`; native, the
;; `mv` WAT export), so the member IS "whatever reader.vs mints".
;; Note for callers: `make-vector` always brands its result, even
;; when no kernel ctx is live or a child is not an integer offset; a
;; caller that needs an unbranded array in that case must not use this
;; member. (ir.vs settles the same question for `ir-refs-vec`: the
;; children rep is the FORM block.)
(defn form-vec-of [items]
  (vs.reader/make-vector items))

;; There is no reader member for symbol interning. Interning is not
;; reader vocabulary — reader.vs interns nothing — and the body already
;; exists natively as `vs.core-surface/intern` (core_surface.vs). A
;; reader-side wrapper `(vs.core-surface/intern nm)` emits correctly but,
;; on the reader's runtime, that qualified lookup lands on the core-vocab
;; `intern` (Clojure's var intern, a different function sharing the
;; tail) and throws `intern: no namespace: …` (measured). Callers that
;; need interning use the core-surface function directly.

;; `cursor-peek` — the one-char STRING peek at `pos + off`, or nil
;; at/after end. It composes out of three primitives this file already
;; calls — `cursor-peek-byte`, `cursor-pos`, `cursor-slice` — so it
;; adds no host name at any arity. The WAT `$cpk` export in
;; program-runtime.wat is one-arg; this two-arg member is the one the
;; reader calls.
;;
;; How it matches a direct string/byte peek:
;;   * the END TEST. `cursor-peek-byte` computes the index `i = pos +
;;     off` and returns -1 exactly when `i >= length` (bytes: against the
;;     byte length; string: against the string length). A byte is 0..255
;;     and a UTF-16 code unit 0..65535, so `< 0` is reached ONLY at/after
;;     end.
;;   * the VALUE. On a byte input, `cursor-slice reader i (i+1)` decodes
;;     the one-byte subarray; on a string input it returns
;;     `input.substring(i, i+1)`; for `i < length` that is the same
;;     one-code-unit string a direct `input[i]` read gives.
;; So: a 1-char string, or nil at/after end.
;;
;; The call sites pass their offset EXPLICITLY (0 in the dispatch's
;; error branch and vs-read-token, 1 in vs-starts-number). The corpus
;; carries no multi-arity `defn`s, so a fixed 2-param member needs no
;; nil-coalesce on `off`.
(defn cursor-peek [reader off]
  (let [b (cursor-peek-byte reader off)]
    (if (< b 0)
      nil
      (let [i (+ (cursor-pos reader) off)]
        (vs.reader/cursor-slice reader i (+ i 1))))))
;; ── end cursor-peek ──
