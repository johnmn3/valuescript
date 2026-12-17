(ns vs.toolchain.build-tags-py
  "vs.toolchain.build-tags-py — the Python Layer-1 capability tagger (Bazel build-out
   IMPL-PLAN §3.6, lane W4-B). Reads the checked-in stdlib import/call table
   src/vs/toolchain/build_tags_py.edn as data and maps the Python surface a
   module touches to capability names taken only from vs.cap/capabilities.
   Inferred :caps are emitted in the §3.1 per-sister budget-map shape
   {:caps {:lpy #{…}}} (the Basilisp/Python leg).

   Families → protocols were derived from vs.cap and from
   vs.toolchain.build-proof/frame-caps (capability plan §8.1 as landed in
   W1-D). The wasi-capability-mapping IMPL-PLAN (§1.3 / §8.1) is not
   reachable on this box.

   subprocess (and the other :ungrantable process-spawn surfaces) is a
   FINDING — a named, build-visible record that this surface is not a
   capability the graph grants — never a tag in the inferred set. There is
   no registry name that covers process-spawn. A surface the table does
   not know is a table-gap finding naming the module or call, never
   silently tagged nothing. New namespace: no records (D11 / W0-B)."
  (:require [clojure.string :as str]
            [vs.cap :as cap]))

(def table-path "src/vs/toolchain/build_tags_py.edn")

(defn- read-text
  "the file at p as a string, or nil if it is missing"
  [p]
  (let [r (wasi/path-read p)]
    (if (number? r) nil r)))

(defn- registry-name?
  "true when n is a key of vs.cap/capabilities"
  [n]
  (contains? cap/capabilities n))

(defn- check-cap-set
  "every name in s must be a registry key; throws otherwise"
  [s where]
  (doseq [n s]
    (when (not (registry-name? n))
      (throw (ex-info (str "build-tags-py: unknown capability " n " in " where)
                      {:type :build-tags-py/unknown-capability :name n :where where}))))
  s)

(defn load-table
  "the checked-in analysis table (or the table at path). Validates that every
   :caps name is in vs.cap/capabilities."
  ([] (load-table table-path))
  ([path]
   (let [text (read-text path)]
     (when (nil? text)
       (throw (ex-info (str "build-tags-py: missing table " path)
                       {:type :build-tags-py/missing-table :path path})))
     (let [t (read-string text)]
       (doseq [[mod rec] (:modules t)]
         (check-cap-set (or (:caps rec) #{}) (str ":modules " mod)))
       (doseq [[call rec] (:calls t)]
         (check-cap-set (or (:caps rec) #{}) (str ":calls " call)))
       t))))

;; ── Python surface scanner (imports, aliases, annotations, calls) ──────────


(defn- split-dot
  "s split on literal '.' (never a regex)"
  [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 start 0 out []]
      (cond (>= i n) (conj out (vs.core/byte-subs s start n))
            (= (.charCodeAt s i) 46) (recur (+ i 1) (+ i 1) (conj out (vs.core/byte-subs s start i)))
            :else (recur (+ i 1) start out)))))

(defn- last-dot
  "index of the last '.' in s, or nil"
  [s]
  (loop [i (- (vs.core/byte-count s) 1)]
    (cond (< i 0) nil
          (= (.charCodeAt s i) 46) i
          :else (recur (- i 1)))))

(defn- ch [s i] (.charCodeAt s i))

(defn- ident-start? [c] (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (= c 95)))
(defn- ident-cont?  [c] (or (ident-start? c) (and (>= c 48) (<= c 57))))

(defn- skip-string
  "index just after a Python string starting at i (quote code q). Handles
   prefixes already consumed; supports '', \"\", triples, and backslash escapes."
  [s i q n]
  (let [triple (and (< (+ i 2) n) (= (ch s (+ i 1)) q) (= (ch s (+ i 2)) q))]
    (if triple
      (loop [j (+ i 3)]
        (cond (>= j n) n
              (and (< (+ j 2) n) (= (ch s j) q) (= (ch s (+ j 1)) q) (= (ch s (+ j 2)) q)) (+ j 3)
              (= (ch s j) 92) (recur (+ j 2))
              :else (recur (+ j 1))))
      (loop [j (+ i 1)]
        (cond (>= j n) n
              (= (ch s j) q) (+ j 1)
              (= (ch s j) 92) (recur (+ j 2))
              (= (ch s j) 10) j
              :else (recur (+ j 1)))))))

(defn- tokenize
  "Python source s -> tokens {:t :ident|:dot|:lparen|:rparen|:comma|:colon|:newline|:other
   :s :line :col}. Strings and # comments are dropped. Import keywords stay :ident."
  [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 line 1 col 1 out []]
      (if (>= i n)
        out
        (let [c (ch s i)]
          (cond
            (= c 10) (recur (+ i 1) (+ line 1) 1 (conj out {:t :newline :s "\n" :line line :col col}))
            (= c 13) (recur (+ i 1) line col out)
            (or (= c 32) (= c 9)) (recur (+ i 1) line (+ col 1) out)
            (= c 35) (recur (loop [j (+ i 1)] (if (or (>= j n) (= (ch s j) 10)) j (recur (+ j 1))))
                            line col out)
            (or (= c 34) (= c 39))
            (let [j (skip-string s i c n)]
              (recur j line (+ col (- j i)) out))
            (ident-start? c)
            (let [j (loop [j (+ i 1)] (if (and (< j n) (ident-cont? (ch s j))) (recur (+ j 1)) j))
                  tok (vs.core/byte-subs s i j)
                  q (when (< j n) (ch s j))
                  pref? (and (or (= q 34) (= q 39))
                             (or (= tok "r") (= tok "R") (= tok "u") (= tok "U")
                                 (= tok "f") (= tok "F") (= tok "b") (= tok "B")
                                 (= tok "fr") (= tok "Fr") (= tok "fR") (= tok "FR")
                                 (= tok "rf") (= tok "Rf") (= tok "rF") (= tok "RF")
                                 (= tok "br") (= tok "Br") (= tok "bR") (= tok "BR")
                                 (= tok "rb") (= tok "Rb") (= tok "rB") (= tok "RB")))]
              (if pref?
                (let [k (skip-string s j q n)]
                  (recur k line (+ col (- k i)) out))
                (recur j line (+ col (- j i)) (conj out {:t :ident :s tok :line line :col col}))))
            (= c 46) (recur (+ i 1) line (+ col 1) (conj out {:t :dot :s "." :line line :col col}))
            (= c 40) (recur (+ i 1) line (+ col 1) (conj out {:t :lparen :s "(" :line line :col col}))
            (= c 41) (recur (+ i 1) line (+ col 1) (conj out {:t :rparen :s ")" :line line :col col}))
            (= c 44) (recur (+ i 1) line (+ col 1) (conj out {:t :comma :s "," :line line :col col}))
            (= c 58) (recur (+ i 1) line (+ col 1) (conj out {:t :colon :s ":" :line line :col col}))
            :else (recur (+ i 1) line (+ col 1) (conj out {:t :other :s (vs.core/byte-subs s i (+ i 1)) :line line :col col}))))))))

(defn- ident? [tk] (and tk (= (:t tk) :ident)))
(defn- tok= [tk s] (and (ident? tk) (= (:s tk) s)))

(defn- dotted-from
  "read ident (. ident)* starting at index i of toks; -> {:name :end :tok}"
  [toks i]
  (if (not (ident? (nth toks i nil)))
    nil
    (loop [j i parts [(:s (nth toks i))] start (nth toks i)]
      (if (and (= :dot (:t (nth toks (+ j 1) nil))) (ident? (nth toks (+ j 2) nil)))
        (recur (+ j 2) (conj parts (:s (nth toks (+ j 2)))) start)
        {:name (str/join "." parts) :end j :tok start}))))

(defn- skip-newlines [toks i]
  (loop [j i]
    (if (= :newline (:t (nth toks j nil))) (recur (+ j 1)) j)))

(defn- parse-import-list
  "idents (optionally `as` alias) separated by commas, possibly in parens, from i.
   A non-paren list ends at newline (so the next line's `import` is not swallowed).
   -> {:end :binds [{:name :alias :tok}]}"
  [toks i]
  (let [i0 (if (= :newline (:t (nth toks i nil))) i (skip-newlines toks i))
        paren? (= :lparen (:t (nth toks i0 nil)))
        i1 (if paren? (skip-newlines toks (+ i0 1)) i0)]
    (loop [j i1 binds []]
      (let [j (if paren? (skip-newlines toks j) j)
            tk (nth toks j nil)]
        (cond
          (nil? tk) {:end j :binds binds}
          (and paren? (= :rparen (:t tk))) {:end (+ j 1) :binds binds}
          (= :newline (:t tk)) (if paren? (recur (+ j 1) binds) {:end j :binds binds})
          (and (ident? tk) (or paren? (not (or (tok= tk "import") (tok= tk "from")
                                               (tok= tk "def") (tok= tk "class")
                                               (tok= tk "return") (tok= tk "if")))))
          (let [nm (:s tk)
                as? (tok= (nth toks (+ j 1) nil) "as")
                al (if as? (nth toks (+ j 2) nil) nil)
                alias (if (ident? al) (:s al) nm)
                j2 (if (ident? al) (+ j 3) (+ j 1))
                j3 (let [k (skip-newlines toks j2)] (if (= :comma (:t (nth toks k nil))) (+ k 1) k))]
            (recur j3 (conj binds {:name nm :alias alias :tok tk})))
          (= :comma (:t tk)) (recur (+ j 1) binds)
          :else {:end j :binds binds})))))


(def py-stmt-kw
  "statement keywords; an ident immediately after these is a definition, not a call"
  #{"def" "class" "async"})

(def py-ignore-ident
  "keywords and unimported builtins that are not a Python stdlib surface"
  #{"def" "class" "return" "if" "elif" "else" "for" "while" "with" "try" "except"
    "finally" "raise" "pass" "break" "continue" "lambda" "yield" "await" "async"
    "and" "or" "not" "in" "is" "from" "import" "as" "assert" "del" "global"
    "nonlocal" "True" "False" "None" "str" "int" "float" "bool" "list" "dict"
    "set" "tuple" "len" "print" "range" "type" "isinstance" "issubclass" "bytes"
    "bytearray" "chr" "ord" "hex" "bin" "oct" "format" "repr" "ascii" "input"
    "iter" "next" "map" "filter" "zip" "enumerate" "reversed" "sorted" "min"
    "max" "sum" "all" "any" "abs" "round" "pow" "divmod" "id" "hash" "object"
    "super" "property" "staticmethod" "classmethod" "getattr" "setattr" "hasattr"
    "delattr" "vars" "dir" "globals" "locals" "callable" "compile" "help"
    "memoryview" "slice" "object"})

(defn- scan-surfaces
  "token stream -> {:modules [{{:module :site}}] :aliases {alias resolved} :calls [{{:call :site}}]}"
  [toks]
  (let [n (count toks)]
    (loop [i 0 mods [] aliases {} calls [] anns {}]
      (if (>= i n)
        {:modules mods :aliases aliases :calls calls}
        (let [tk (nth toks i)]
          (cond
            (tok= tk "import")
            (let [d (dotted-from toks (+ i 1))]
              (if (nil? d)
                (recur (+ i 1) mods aliases calls anns)
                (let [as? (tok= (nth toks (+ (:end d) 1) nil) "as")
                      al (if as? (nth toks (+ (:end d) 2) nil) nil)
                      alias (if (ident? al) (:s al) (:name d))
                      site {:line (:line (:tok d)) :col (:col (:tok d))}
                      root (first (split-dot (:name d)))]
                  (recur (if (ident? al) (+ (:end d) 3) (+ (:end d) 1))
                         (conj mods {:module (:name d) :root root :site site})
                         (assoc aliases alias (:name d))
                         calls anns))))

            (tok= tk "from")
            (let [d (dotted-from toks (+ i 1))]
              (if (or (nil? d) (not (tok= (nth toks (+ (:end d) 1) nil) "import")))
                (recur (+ i 1) mods aliases calls anns)
                (let [mod (:name d)
                      root (first (split-dot mod))
                      site {:line (:line (:tok d)) :col (:col (:tok d))}
                      lst (parse-import-list toks (+ (:end d) 2))
                      als (reduce (fn [m b]
                                    (assoc m (:alias b) (str mod "." (:name b))))
                                  aliases (:binds lst))]
                  (recur (:end lst)
                         (conj mods {:module mod :root root :site site})
                         als calls anns))))

            ;; annotation: ident : ident  (binds the name to the type alias if known)
            (and (ident? tk)
                 (= :colon (:t (nth toks (+ i 1) nil)))
                 (ident? (nth toks (+ i 2) nil)))
            (let [ty (:s (nth toks (+ i 2)))]
              (recur (+ i 3) mods aliases calls (assoc anns (:s tk) ty)))

            ;; call or attribute use, only when the head is an imported alias/module
            (ident? tk)
            (let [prev (nth toks (- i 1) nil)
                  d (dotted-from toks i)]
              (if (or (nil? d)
                      (contains? py-ignore-ident (:name d))
                      (and prev (ident? prev) (contains? py-stmt-kw (:s prev))))
                (recur (+ i 1) mods aliases calls anns)
                (let [raw (:name d)
                      parts (split-dot raw)
                      head (first parts)
                      resolved-head (or (get aliases head)
                                        (let [ty (get anns head)] (get aliases ty ty))
                                        head)
                      resolved (if (= resolved-head head)
                                 raw
                                 (if (= 1 (count parts))
                                   resolved-head
                                   (str resolved-head "." (str/join "." (rest parts)))))
                      imported? (or (contains? aliases head)
                                    (contains? anns head)
                                    (some (fn [m] (or (= (:module m) head) (= (:root m) head)
                                                      (= (:module m) resolved-head)))
                                          mods))
                      call? (= :lparen (:t (nth toks (+ (:end d) 1) nil)))
                      attr? (> (count parts) 1)
                      site {:line (:line (:tok d)) :col (:col (:tok d))}]
                  (if (and imported? (or call? attr?))
                    (recur (+ (:end d) 1) mods aliases (conj calls {:call resolved :site site}) anns)
                    (recur (+ (:end d) 1) mods aliases calls anns)))))

            :else (recur (+ i 1) mods aliases calls anns)))))))

(defn- module-of
  "the leading module of a dotted name"
  [name]
  (let [i (str/index-of name ".")]
    (if (nil? i) name (subs name 0 i))))

(defn- ungrantable-of
  "the :ungrantable entry for a dotted name, walking prefixes (subprocess.run → subprocess)"
  [table name]
  (loop [s name]
    (let [hit (get (:ungrantable table) s)]
      (cond (some? hit) [s hit]
            (nil? (str/index-of s ".")) nil
            :else (let [i (last-dot s)]
                    (recur (vs.core/byte-subs s 0 i)))))))

(defn- table-caps
  "caps the table assigns to a known surface, or nil if the surface is unknown.
   Call entries win over module entries; package prefixes are tried for modules."
  [table name]
  (let [call (get (:calls table) name)]
    (if (some? call)
      (:caps call)
      (loop [s name]
        (let [mod (get (:modules table) s)]
          (cond (some? mod) (:caps mod)
                (nil? (str/index-of s ".")) nil
                :else (let [i (last-dot s)]
                        (recur (vs.core/byte-subs s 0 i)))))))))

(defn finding
  "a build-visible finding record: kind is :process-spawn or :table-gap;
   names the module, the call (or nil), and the call/import site."
  [kind module call site]
  {:type :build-tags-py/finding
   :kind kind
   :module module
   :call call
   :site site})

(defn- classify-surface
  "one touched surface (a module or a call name) -> {:caps #{…} :finding f-or-nil}"
  [table name site]
  (let [ug (ungrantable-of table name)]
    (if (some? ug)
      (let [[ug-name rec] ug]
        {:caps #{}
         :finding (finding (or (:kind rec) :process-spawn)
                           (module-of ug-name)
                           name
                           site)})
      (let [caps (table-caps table name)]
        (if (some? caps)
          {:caps (or caps #{}) :finding nil}
          {:caps #{}
           :finding (finding :table-gap (module-of name) name site)})))))

(defn tag-source
  "tag Python source text. opts: :path, :table (already loaded), :sister (default :lpy).
   -> {:caps {sister #{registry names}} :findings [finding …] :surfaces […]}
   Findings are unique by [kind module call]; caps never include a name derived
   from an ungrantable surface."
  [src opts]
  (let [table (or (:table opts) (load-table))
        path (or (:path opts) "")
        sister (or (:sister opts) :lpy)
        toks (tokenize (or src ""))
        sc (scan-surfaces toks)
        with-path (fn [site] (assoc (or site {}) :path path))
        evts (vec (concat
                   (map (fn [m] {:name (:module m) :site (with-path (:site m))}) (:modules sc))
                   (map (fn [c] {:name (:call c) :site (with-path (:site c))}) (:calls sc))))
        classified (mapv (fn [e] (assoc (classify-surface table (:name e) (:site e)) :name (:name e) :site (:site e))) evts)
        caps (reduce (fn [s c] (into s (or (:caps c) #{}))) #{} classified)
        findings (vec (distinct (filter some? (map :finding classified))))]
    {:caps {sister caps}
     :findings findings
     :surfaces (mapv (fn [c] {:name (:name c) :site (:site c) :caps (:caps c)}) classified)}))

(defn tag-file
  "tag the Python file at path (opts as in tag-source)"
  ([path] (tag-file path {}))
  ([path opts]
   (let [src (read-text path)]
     (when (nil? src)
       (throw (ex-info (str "build-tags-py: missing source " path)
                       {:type :build-tags-py/missing-source :path path})))
     (tag-source src (assoc opts :path path)))))
