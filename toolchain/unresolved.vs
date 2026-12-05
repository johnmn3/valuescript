(ns vs.tool.unresolved
  "unresolved <module.wasm> <names> [<allow-file>] — the call sites a LINKED module binds to a name-throwing stub.

   THE LINK binds a direct call of a leaf `<ns>/<name>` it resolves nowhere — no program def, no override, no ground
   row, no member, no alias — to the shared adapter `DIRECT/throw-<n>` (boot.vs $lk_dres, its last arm): `local.get n ·
   throw 0`, the site's name const kept as the last argument, so the run reads `RUN-TRIP form <k> <name>` only when the
   call RUNS. The site is `global.get <leaf> · call <a DIRECT/throw-<n> function>`; the leaf's text is the data
   segment the module's init copies into it (`memory.init <seg> … global.set <leaf>`), the adapter functions are the
   names file's `DIRECT/throw-` rows. Read from the module's bytes and its names alone (post-silent-link). MEASURED on
   the builder of f1f3ca7: 391 sites over 61 names — the count an independent reading over `wasm-objdump -d` gave.

   The allow file (`vs/.unresolved-callees`: the declared names, each first on its line, `;` / `#` to the end of a line a
   comment) lists the names the module may carry. Prints one `UNRESOLVED <name> x<sites>: <callers>` per name outside
   the list, one `STALE <name>` per declared name no site is bound to any more (the list only shrinks), then
   `UNRESOLVED-CALLEES: sites=<s> names=<n> allowed=<a> stale=<t> -> CLEAN|<u> UNRESOLVED, <t> STALE`. Exit 0 CLEAN ·
   1 a name outside the list or a stale one · 2 usage · 3 the module is refused. With no allow file every name is
   outside the list and the exit is 1 when there is any."
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.symtab :as symtab]
            [vs.toolchain.bytes :as b]))

(b/init-bytes!)   ;; `needles` builds its byte strings with vs.toolchain.bytes

(def throw-prefix "DIRECT/throw-")

(defn- data-segments
  "the data section's segments -> [starts lens addrs] as int arrays (every flag form; addrs: an active segment's
   `i32.const` memory address, -1 for a passive one or another offset form), or [nil nil nil] when there is none"
  [m]
  (let [s (:bytes m) sec (wasm/section m 11)]
    (if (nil? sec)
      [nil nil nil]
      (let [n (wasm/uleb s (first sec)) starts (vs.core/int-array n) lens (vs.core/int-array n) addrs (vs.core/int-array n)]
        (loop [i 0 p (wasm/leb-end s (first sec))]
          (when (< i n)
            (let [fl (wasm/uleb s p)
                  p (wasm/leb-end s p)
                  p (if (= fl 2) (wasm/leb-end s p) p)
                  addr (if (and (not= fl 1) (= (.charCodeAt s p) 0x41)) (wasm/sleb s (+ p 1)) -1)
                  p (if (= fl 1) p (loop [q p] (if (= (.charCodeAt s q) 0x0b) (+ q 1) (recur (+ q 1)))))
                  ln (wasm/uleb s p)
                  q (wasm/leb-end s p)]
              (vs.core/aset starts i q) (vs.core/aset lens i ln) (vs.core/aset addrs i addr)
              (recur (+ i 1) (+ q ln)))))
        [starts lens addrs]))))

(def dispatch-prefix "DIRECT/dispatch-")

(defn- digits-value [s] (loop [i 0 v 0] (if (< i (.-length s)) (recur (+ i 1) (+ (* v 10) (- (.charCodeAt s i) 48))) v)))

(defn- adapter-functions
  "an int array over the function indices: 1 + n where the names file calls the function <prefix><n> (DIRECT/throw-<n>,
   DIRECT/dispatch-<n>: THE LINK's direct-call adapters, boot.vs $lk_dadapt), 0 elsewhere"
  [names nf prefix]
  (let [out (vs.core/int-array nf) b (:bytes names) pl (.-length prefix)]
    (loop [k 0]
      (when (< k nf) (vs.core/aset out k 0) (recur (+ k 1))))
    (loop [k 0]
      (when (< k (:n names))
        (let [a (vs.core/aget (:at names) k) e (vs.core/aget (:end names) k) f (vs.core/aget (:idx names) k)]
          (when (and (> (- e a) pl) (< f nf) (= (.slice b a (+ a pl)) prefix))
            (vs.core/aset out f (+ 1 (digits-value (.slice b (+ a pl) e))))))
        (recur (+ k 1))))
    out))

(defn- needles
  "the byte strings a body that matters to `scan-bodies` holds: `memory.init` (0xfc 8) and `call` (0x10) of each throw
   adapter"
  [throw]
  (loop [t 0 out [(b/bytes-of-ints [0xfc 8])]]
    (if (< t (vs.core/alength throw))
      (recur (+ t 1) (if (> (vs.core/aget throw t) 0) (conj out (b/bytes-of-ints (cons 0x10 (wasm/enc-u t)))) out))
      out)))

(defn- may-matter?
  "the body [a, e) of s holds one of the needles' bytes (`__vs-rt-str-find`, the kernel's byte search). A body that holds none
   sets no leaf and binds no site, so its instruction walk is skipped — the same leaf, sites and report (MEASURED, Act 4
   U4.1: the walk of every body was the read's cost). It also goes uncounted in `bad`, the bodies the walk could not
   finish: a module that has passed the link's VALID compile, the only one this tool reads there, has none"
  [s a e ndl]
  (let [b (.slice s a e)] (some (fn [x] (some? (__vs-rt-str-find b x 0))) ndl)))

(defn- scan-bodies
  "every defined function's walk: the leaf inits (global -> data segment: `memory.init <seg>` then the next
   `global.set <g>`) into leaf, and the sites (`global.get <g>` straight before `call <an adapter>`, throw marking the
   adapters with 1 + n; const?: `i32.const <leaf address>` in place of the global.get) as [g-or-address caller n]
   triples into sites -> [the site count, the number of bodies the walk could not
   finish]"
  [m throw leaf sites const?]
  (let [s (:bytes m) nimp (:nimp m) nf (+ nimp (:ndef m)) ns (vs.core/alength sites) ndl (needles throw)]
    (loop [f nimp n 0 bad 0]
      (if (and (< f nf) (not (may-matter? s (wasm/code-start m f) (wasm/body-end m f) ndl)))
        (recur (+ f 1) n bad)
      (if (< f nf)
        (let [e (wasm/body-end m f)
              r (loop [p (wasm/code-start m f) prev 0 imm 0 seg -1 n n]
                  (if (< p e)
                    (let [op (.charCodeAt s p) q (wasm/instr-end s p)]
                      (cond (< q 0) (- -1 n)
                            (= op 0xfc) (recur q 0xfc 0 (if (= (wasm/uleb s (+ p 1)) 8)
                                                          (wasm/uleb s (wasm/leb-end s (+ p 1)))
                                                          seg) n)
                            (= op 0x24) (do (when (>= seg 0) (vs.core/aset leaf (wasm/uleb s (+ p 1)) seg))
                                            (recur q 0x24 0 -1 n))
                            (= op 0x23) (recur q 0x23 (wasm/uleb s (+ p 1)) seg n)
                            (= op 0x41) (recur q 0x41 (wasm/sleb s (+ p 1)) seg n)
                            (= op 0x10) (let [t (wasm/uleb s (+ p 1))]
                                          (if (and (= prev (if const? 0x41 0x23)) (< t nf) (> (vs.core/aget throw t) 0) (< (* 3 n) ns))
                                            (do (vs.core/aset sites (* 3 n) imm) (vs.core/aset sites (+ (* 3 n) 1) f)
                                                (vs.core/aset sites (+ (* 3 n) 2) (- (vs.core/aget throw t) 1))
                                                (recur q 0x10 0 seg (+ n 1)))
                                            (recur q 0x10 0 seg n)))
                            :else (recur q op 0 seg n)))
                    (if (= p e) n (- -1 n))))]
          (if (< r 0) (recur (+ f 1) (- -1 r) (+ bad 1)) (recur (+ f 1) r bad)))
        [n bad])))))

(defn- allow-names
  "the names an allow file declares: the first token of every line, past `;` and `#` comments -> a set"
  [text]
  (let [n (.-length text)]
    (loop [i 0 out #{}]
      (if (>= i n)
        out
        (let [e (loop [j i] (if (and (< j n) (not= 10 (.charCodeAt text j))) (recur (+ j 1)) j))
              line (.slice text i e)
              cut (loop [j 0] (if (and (< j (.-length line)) (not= 59 (.charCodeAt line j)) (not= 35 (.charCodeAt line j))) (recur (+ j 1)) j))
              body (.slice line 0 cut)
              st (loop [j 0] (if (and (< j (.-length body)) (<= (.charCodeAt body j) 32)) (recur (+ j 1)) j))
              en (loop [j st] (if (and (< j (.-length body)) (> (.charCodeAt body j) 32)) (recur (+ j 1)) j))]
          (recur (+ e 1) (if (> en st) (conj out (.slice body st en)) out)))))))

(defn- usage []
  (println "usage: unresolved <module.wasm> <names> [<allow-file>] | unresolved arms <module.wasm> <names>")
  (System/exit 2))

(defn- read-sites
  "the module at path and its names: the sites bound to the adapters named <prefix><n> -> {:nsites :bad :name-of (site
   -> its name's text) :caller-of (site -> the caller's name) :n-of (site -> n)}; exits 3 (tag: the verb's report label)
   when the module or its names cannot be read"
  [tag path names-path prefix const?]
  (let [m (try (wasm/parse (slurp path))
               (catch Exception e
                 (println (str tag ": " path " refused: " (ex-message e)))
                 (System/exit 3)))
        names (symtab/read-names names-path)
        nf (+ (:nimp m) (:ndef m))
        s (:bytes m)]
    (when (nil? names)
      (println (str tag ": no names file " names-path))
      (System/exit 3))
    (let [marks (adapter-functions names nf prefix)
          leaf (vs.core/int-array (max 1 (:nglobals m)))
          sites (vs.core/int-array 98304)
          [starts lens addrs] (data-segments m)]
      (loop [g 0] (when (< g (vs.core/alength leaf)) (vs.core/aset leaf g -1) (recur (+ g 1))))
      (let [[nsites bad] (scan-bodies m marks leaf sites const?)
            text-of (fn [g]
                      (let [sg (vs.core/aget leaf g)]
                        (if (and (>= sg 0) (some? starts) (< sg (vs.core/alength starts)))
                          (.slice s (vs.core/aget starts sg) (+ (vs.core/aget starts sg) (vs.core/aget lens sg)))
                          (str "<global " g ">"))))
            ;; a STRING_LEAF at memory address a: its length at a+16, its bytes from a+24, read from the active segment
            ;; that holds them
            leaf-at (fn [a]
                      (let [k (if (nil? addrs) -1
                                  (loop [i 0] (cond (>= i (vs.core/alength addrs)) -1
                                                    (and (>= (vs.core/aget addrs i) 0) (>= a (vs.core/aget addrs i))
                                                         (<= (+ a 24) (+ (vs.core/aget addrs i) (vs.core/aget lens i)))) i
                                                    :else (recur (+ i 1)))))]
                        (if (< k 0)
                          (str "<address " a ">")
                          (let [o (+ (vs.core/aget starts k) (- a (vs.core/aget addrs k)))
                                ln (+ (.charCodeAt s (+ o 16)) (* 256 (.charCodeAt s (+ o 17))) (* 65536 (.charCodeAt s (+ o 18))))]
                            (if (<= (+ a 24 ln) (+ (vs.core/aget addrs k) (vs.core/aget lens k)))
                              (.slice s (+ o 24) (+ o 24 ln))
                              (str "<address " a ">"))))))]
        {:nsites nsites :bad bad
         :name-of (fn [i] (if const? (leaf-at (vs.core/aget sites (* 3 i))) (text-of (vs.core/aget sites (* 3 i)))))
         :caller-of (fn [i] (symtab/name-of names (vs.core/aget sites (+ (* 3 i) 1))))
         :n-of (fn [i] (vs.core/aget sites (+ (* 3 i) 2)))}))))

(defn- callees-main
  "the unresolved-callees read (the default verb)"
  [path names-path allow-path]
  (let [r (read-sites "UNRESOLVED-CALLEES" path names-path throw-prefix false)
        nsites (:nsites r) bad (:bad r)]
      (let [groups (loop [i 0 acc {}]
                     (if (< i nsites)
                       (let [nm ((:name-of r) i)
                             caller ((:caller-of r) i)
                             old (get acc nm [0 []])
                             callers (second old)]
                         (recur (+ i 1)
                                (assoc acc nm [(+ 1 (first old))
                                               (if (some #(= % caller) callers) callers (conj callers caller))])))
                       acc))
            allow (if (nil? allow-path) #{} (allow-names (slurp allow-path)))
            unresolved (filter (fn [nm] (not (contains? allow nm))) (sort (keys groups)))
            stale (filter (fn [nm] (not (contains? groups nm))) (sort allow))
            allowed (reduce + 0 (map (fn [nm] (first (get groups nm))) (filter (fn [nm] (contains? allow nm)) (keys groups))))
            nbad (reduce + 0 (map (fn [nm] (first (get groups nm))) unresolved))]
        (when (> bad 0) (println (str "UNRESOLVED-CALLEES: " bad " bodies the walk did not finish")))
        (doseq [nm unresolved]
          (let [[k callers] (get groups nm)]
            (println (str "UNRESOLVED " nm " x" k ": " (apply str (interpose ", " callers))))))
        (doseq [nm stale]
          (println (str "STALE " nm ": declared in the allow list, no site is bound to a throw stub for it — delete the line")))
        (println (str "UNRESOLVED-CALLEES: sites=" nsites " names=" (count groups) " allowed=" allowed " stale=" (count stale)
                      " -> " (if (and (= nbad 0) (empty? stale))
                               "CLEAN"
                               (str (count unresolved) " UNRESOLVED, " (count stale) " STALE"))))
        (System/exit (if (and (= nbad 0) (empty? stale)) 0 1)))))

(defn- c2-tail-of?
  "t is `-c2-<nm>` followed by digits only (the arity variants' spelling, bake.vs alias-spans)"
  [t nm]
  (let [p (str "-c2-" nm) pl (.-length p) n (.-length t)]
    (and (>= n pl) (= (.slice t 0 pl) p)
         (loop [i pl] (cond (= i n) true
                            (let [ch (.charCodeAt t i)] (and (>= ch 48) (<= ch 57))) (recur (+ i 1))
                            :else false)))))

(defn- arms-main
  "THE ARM CHECK (D9-32, the link's rot check; D6-112). A direct call THE LINK bound to DIRECT/dispatch-<n> (boot.vs
   $lk_dadapt) goes BY NAME through the u.f<n> dispatcher's arms — the site is `i32.const <the name's leaf address> ·
   call <DIRECT/dispatch-n>`, the leaf read from the active data segment that holds it — and a name no arm takes falls
   to the leg's host stub. The check reads the module's own sealed table (<stem>.symtab, vs.toolchain.symtab):
     ARM-MISSING <name>/<n>  a member could serve the name at n — a plain member of n params whose tail is <name>,
                             `vs-<name>` or `-c2-<name><digits>` (the bake's bare-alias candidates), or the qualified
                             member <name> itself, other than the sites' own callers — and the table has NO kind-6 arm for it: the bake's alias pass
                             dropped it (MEASURED 2026-11-02, pair 2ff082634c6f8410: `nth` at n 2 had two fitting
                             candidates, vs-nth and -c2-nth2, so no arm; `(str 1)` stopped at `X 2 0 1361 nth`). FAILS.
     ARM-DOUBLE <name>/<n>   more than one arm of the name at n. FAILS.
     ARM-UNSERVED <name>/<n> no arm and no fitting member: served, if at all, past the arms (reported with its site count;
                             the shipped pair carries such names, so they do not fail the link).
   Then `ARM-CHECK: sites=<s> names=<n> arms=<a> unserved=<u> -> CLEAN|<m> MISSING, <d> DOUBLE`.
   Exit 0 CLEAN · 1 a MISSING or DOUBLE · 2 usage · 3 the module, its names or its table cannot be read"
  [path names-path]
  (let [r (read-sites "ARM-CHECK" path names-path dispatch-prefix true)
        nsites (:nsites r)
        t (try (symtab/read-table (symtab/sidecar-path path))
               (catch Exception e (println (str "ARM-CHECK: " (ex-message e))) (System/exit 3)))
        nrows (:nrows t)
        arms (loop [i 0 acc {}]
               (if (< i nrows)
                 (recur (+ i 1) (if (= (symtab/row-kind t i) 6)
                                  (let [k (str (symtab/row-key t i) "/" (symtab/row-n t i))] (assoc acc k (+ 1 (get acc k 0))))
                                  acc))
                 acc))
        ;; the plain members, by key and by tail -> [params …]
        members (loop [i 0 by-key {} by-tail {}]
                  (if (< i nrows)
                    (if (and (= (symtab/row-kind t i) 1) (= (symtab/row-sig t i) 0))
                      (let [k (symtab/row-key t i) tl (subs k (+ 1 (.lastIndexOf k "/"))) p (symtab/row-params t i)]
                        (recur (+ i 1) (assoc by-key k (conj (get by-key k []) [p k])) (assoc by-tail tl (conj (get by-tail tl []) [p k]))))
                      (recur (+ i 1) by-key by-tail))
                    {:by-key by-key :by-tail by-tail}))
        c2-tails (filter (fn [tl] (= (subs tl 0 (min 4 (count tl))) "-c2-")) (keys (:by-tail members)))
        ;; a fitting member other than the sites' own callers: a member whose body is the by-name call itself (a wrapper,
        ;; `(defn vs-chunk-append [b v] (chunk-append b v))`, delegating to the leg) is no server of its name — an arm to it
        ;; would make it call itself (MEASURED: the shipped builder binds those two sites to the leg, call-by-name-2/-1)
        fits? (fn [ps n callers] (some (fn [e] (and (= (first e) n) (not (some #(= % (second e)) callers)))) ps))
        candidate? (fn [nm n callers]
                     (if (>= (.indexOf nm "/") 0)
                       (fits? (get (:by-key members) nm []) n callers)
                       (or (fits? (get (:by-tail members) nm []) n callers)
                           (fits? (get (:by-tail members) (str "vs-" nm) []) n callers)
                           (some (fn [tl] (and (c2-tail-of? tl nm) (fits? (get (:by-tail members) tl) n callers))) c2-tails))))
        groups (loop [i 0 acc {}]
                 (if (< i nsites)
                   (let [nm ((:name-of r) i) n ((:n-of r) i) k (str nm "/" n)
                         caller ((:caller-of r) i)
                         old (get acc k [0 [] nm n])
                         callers (second old)]
                     (recur (+ i 1) (assoc acc k [(+ 1 (first old)) (if (some #(= % caller) callers) callers (conj callers caller)) nm n])))
                   acc))
        ks (sort (keys groups))
        armless (filter (fn [k] (= 0 (get arms k 0))) ks)
        missing (filter (fn [k] (let [g (get groups k)] (candidate? (nth g 2) (nth g 3) (nth g 1)))) armless)
        unserved (filter (fn [k] (let [g (get groups k)] (not (candidate? (nth g 2) (nth g 3) (nth g 1))))) armless)
        dbl (filter (fn [k] (> (get arms k 0) 1)) ks)
        line (fn [tag k]
               (let [[c callers] (get groups k)]
                 (println (str tag " " k " x" c ": " (apply str (interpose ", " (take 4 callers)))
                               (if (> (count callers) 4) (str ", … (" (count callers) " callers)") "")))))]
    (when (> (:bad r) 0) (println (str "ARM-CHECK: " (:bad r) " bodies the walk did not finish")))
    (doseq [k missing] (line "ARM-MISSING" k))
    (doseq [k dbl] (println (str "ARM-DOUBLE " k " (" (get arms k) " arms)")))
    (doseq [k unserved] (line "ARM-UNSERVED" k))
    (println (str "ARM-CHECK: sites=" nsites " names=" (count ks) " arms=" (count arms) " unserved=" (count unserved) " -> "
                  (if (and (empty? missing) (empty? dbl)) "CLEAN" (str (count missing) " MISSING, " (count dbl) " DOUBLE"))))
    (System/exit (if (and (empty? missing) (empty? dbl)) 0 1))))

(let [args (vec *command-line-args*)]
  (if (= (get args 0) "arms")
    (do (when (not= (count args) 3) (usage)) (arms-main (get args 1) (get args 2)))
    (do (when (or (nil? (get args 0)) (nil? (get args 1)) (> (count args) 3)) (usage))
        (callees-main (get args 0) (get args 1) (get args 2)))))
