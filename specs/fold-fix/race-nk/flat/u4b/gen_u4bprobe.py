#!/usr/bin/env python3
"""gen_u4bprobe.py — race-nk flat lane U4b's probe (lanes/README.md rule 3: a VS lane tests through program-level probes
on the installed pair; the U1 brief's "How to test without a landing"; r7/gen_r7probe.py's route). It builds ONE program
from the APPLIED sources of <src/vs> (this worktree) that

  1. makes the ROW fold's answer over a real input file with the ROW helpers exactly as the analyzer emits them for a
     flat site (rd-row-prelude + rd-tpl-vsf + rd-tpl-0..22, the helpers let-bound inside one def, as gen_r7probe.py;
     R7 is landed, so the real vs.core/rt-xxh3-128! hashes the keys) — in mode rec for a RECORD row
     (defrecord Stats [mn sm mx ct], its prelude (def __row-tk "u4bprobe/Stats") (def __row-mk ->Stats)), in mode vec for
     the slot vector (the prelude rd-row-prelude writes for vanilla);
  2. reads it through core's FlatMap forms as edited here, compiled as PROGRAM defns x-<name> (every other core name they
     call reached as vs.core/<name>, which the installed pair serves);
  3. instantiates vanilla's format form and its MAIN rows reduce as the analyzer's cursor templates read them
     (rd-fc-tpl-mapv / rd-fc-tpl-reduce under rd-fc-geo; each field read a load guarded by nt__fc, rd-fc-loads), prints
     the answer (its hash = cfast's), the per-phase times, and the checks:
       U4BCHECK  flat?, the row type the geometry reads, cursor order = (keys forced), every get, a miss, a keyword key;
       U4BREF    (mode rec, arg 2 "ref") the record HAMT the as-written fold builds (vanilla_record.vs's defns) against
                 the flat answer's rows: =, hash, class, pr-str, seq, keys, (:mn r), (.-mn r), record?, instance?,
                 assoc, into — per row, every row;
       T*/F*     (arg 2 "twins") flatsem's lines, the cursor twin (T: the sites as the analyzer reads them, the replicas
                 for count / get / keys / = / pr-str / hash) and the forced twin (F: the same expressions over
                 (x-flat-map->map M) through the pair's own ops).

   python3 gen_u4bprobe.py rec|vec <src/vs dir> > probe.vs
   vs mesh probe.vs --workers 1 -- <input.txt> [ref|twins|dump <file>|lean|micro <R>|-]
   (dump: the chunk leaf, for chunkcheck.py; lean: the answer alone; micro: the cursor's four-field read over every row,
   R times, against the HAMT's — ns a row)"""
import re, sys, os
MODE, S = sys.argv[1], sys.argv[2]
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'u1'))
from u1_extract import top_forms, defname, walk_body, pat_syms, Coll, SPECIAL   # noqa: E402

an = open(f'{S}/analyzer.vs', encoding='utf-8').read()
core = open(f'{S}/core.vs', encoding='utf-8').read()
NS = 'u4bprobe'
TK = NS + '/Stats'
FIELDS = ['mn', 'sm', 'mx', 'ct']


def cljstr(name):
    m = re.search(r'^\(def ' + re.escape(name) + r' "((?:[^"\\]|\\.)*)"\)$', an, re.M | re.S)
    assert m, name
    s, out, i = m.group(1), [], 0
    while i < len(s):
        if s[i] == '\\': out.append(s[i + 1]); i += 2
        else: out.append(s[i]); i += 1
    return ''.join(out)


def forms(t):
    res, depth, start, i = [], 0, None, 0
    while i < len(t):
        c = t[i]
        if c == '"':
            i += 1
            while t[i] != '"': i += 2 if t[i] == '\\' else 1
        elif c == '\\': i += 1
        elif c == ';':
            while i < len(t) and t[i] != '\n': i += 1
            continue
        elif c in '([{':
            if depth == 0: start = i
            depth += 1
        elif c in ')]}':
            depth -= 1
            assert depth >= 0, ('unbalanced helper text', t[max(0, i - 80):i + 1])
            if depth == 0: res.append(t[start:i + 1])
        i += 1
    assert depth == 0, 'unclosed helper text'
    return res


# ── the helper text, as rd-helper-forms reads it (rd-row-prelude first) ────────────────────────────────────────────────
prelude = (f'(def __row-tk "{TK}") (def __row-mk ->Stats) ' if MODE == 'rec'
           else '(def __row-tk nil) (def __row-mk (fn [a b c d] [a b c d])) ')
m = re.search(r'\(defn rd-row-prelude \[rt\]\n  \(if \(nil\? rt\)\n    "((?:[^"\\]|\\.)*)"', an)
assert m and m.group(1) == '(def __row-tk nil) (def __row-mk (fn [a b c d] [a b c d])) ', 'rd-row-prelude drifted from the probe'
helper = prelude + cljstr('rd-tpl-vsf') + cljstr('rd-tpl-vsf2') + ''.join(cljstr(f'rd-tpl-{i}') for i in range(23))
hf = forms(helper)

# ── core's FlatMap forms, as edited here, as program defns x-<name> ───────────────────────────────────────────────────
KEEP_CORE = {'flat-map-qname', 'flat-map-shape', 'flat-map?', 'flat-map-hooks!', 'flat-map', 'flat-promote'}
sec_a = core.index(';; ── RACE-NK VSF: THE FLAT MAP')
sec_b = core.index('(defn flat-promote')
sec = core[sec_a:sec_b]
fs_all = top_forms(core)
core_names = set()
for f in fs_all:
    nm = defname(f)
    if nm: core_names.add(nm)
    elif isinstance(f, Coll) and f.items and getattr(f.items[0], 'name', None) == 'declare':
        for s in f.items[1:]:
            if hasattr(s, 'name'): core_names.add(s.name)
sec_forms = [f for f in top_forms(sec) if defname(f)]
REP = [defname(f) for f in sec_forms if defname(f) not in KEEP_CORE]
reps_set = set(REP)
replica = []
for f in sec_forms:
    n = defname(f)
    if n not in reps_set: continue
    txt = sec[f.a:f.b]
    assert not re.search(r'(?<![\w.-])(__vs[\w-]*|vs--[\w-]*)', txt), n
    rp = []

    def on_sym(s, rp=rp):
        nm = s.name
        if nm in reps_set: rp.append((s.a, s.b, 'x-' + nm)); return
        if '/' in nm or nm.startswith(':') or nm in SPECIAL: return
        if re.match(r'^[-+]?\d', nm): return
        if nm in core_names and not re.match(r'^[=<>+*-]+$', nm):
            rp.append((s.a, s.b, 'vs.core/' + nm))
    rp.append((f.items[1].a, f.items[1].b, 'x-' + n))
    body = f.items[2:]
    walk_body(body[1:], pat_syms(body[0], set()), on_sym)
    out = txt
    for a, b, r in sorted(rp, key=lambda z: -z[0]):
        out = out[:a - f.a] + r + out[b - f.a:]
    replica.append(out)


def tpl(name):
    mm = re.search(r'^\(defn ' + re.escape(name) + r' \[\]\n  \(str (.*?)\)\)$', an, re.M | re.S)
    assert mm, name
    parts = re.findall(r'"((?:[^"\\]|\\.)*)"|(\(rd-fc-geo\)|rd-fc-tpl-row)', mm.group(1))
    return ''.join(a if a else (GEO if b == '(rd-fc-geo)' else cljstr(b)) for a, b in parts)


GEO = cljstr('rd-fc-tpl-geo') + (f' nt__fc (if (= (nth g__fc 8) "{TK}") nc__fc 0)' if MODE == 'rec' else '')
G = 'nt__fc' if MODE == 'rec' else 'nc__fc'
assert ' nt__fc (if (= (nth g__fc 8) \\"" (form-nth rt 0) "\\") nc__fc 0)' in an, 'rd-fc-geo drifted'


def xcore(t):
    for nm in ('flat-map-geom', 'flat-map-row-g', 'flat-map-count', 'flat-map-get'):
        t = t.replace(f'vs.core/{nm} ', f'x-{nm} ')
    return t


def load(f):
    """rd-fc-loads' text for a field read: the record's field f (mode rec), the slot of the same index (mode vec)"""
    j = FIELDS.index(f)
    fb = f'(:{f} (x-flat-map-row-g i__fc g__fc))' if MODE == 'rec' else f'(nth (x-flat-map-row-g i__fc g__fc) {j})'
    return f'(if (< {j} {G}) (mmap/i64 (unchecked-add d__fc {8 * j})) {fb})'


ROW = '(x-flat-map-row-g i__fc g__fc)'
FLD = (lambda f, v: f'(:{f} {v})') if MODE == 'rec' else (lambda f, v: f'(nth {v} {FIELDS.index(f)})')


def mapv(M, F, K, V, row, body):
    return xcore(tpl('rd-fc-tpl-mapv')).replace('M__fc', M).replace('F__fc', F).replace('K__fc', K) \
        .replace('V__fc', V).replace('ROW__fc', row).replace('BODY__fc', body)


def reduce_(F, INIT, M, V, row, X, COLL):
    return xcore(tpl('rd-fc-tpl-reduce')).replace('F__fc', F).replace('INIT__fc', INIT).replace('M__fc', M) \
        .replace('V__fc', V).replace('ROW__fc', row).replace('X__fc', X).replace('COLL__fc', COLL)


fmt_body = (f'(str name "=" (fmt-tenths {load("mn")}) "/" (fmt-tenths (round-div {load("sm")} {load("ct")})) "/" '
            f'(fmt-tenths {load("mx")}))')
fmt_F = f'(fn [[name s]] (str name "=" (fmt-tenths {FLD("mn", "s")}) "/" (fmt-tenths (round-div {FLD("sm", "s")} {FLD("ct", "s")})) "/" (fmt-tenths {FLD("mx", "s")})))'
fmt_site = mapv('stats', fmt_F, 'name', 's', 'false', fmt_body)
rows_site = reduce_('+', '0', 'stats', '%', 'false', load('ct'), f'(map (fn [%1] (let [% %1] {FLD("ct", "%")})) (vals c__fc))')

# MICRO (arg 2 "micro"): the load measured — a cursor reduce reading all four fields of every row (rd-fc-tpl-reduce over
# (vals stats), G a #(…) of four field reads: four loads a row), R times; against the same expression over the forced HAMT
# through the pair's own ops (a record's / a vector's field reads). ns a row = elapsed / (R * rows).
sum4 = f'(+ (+ (+ {load("mn")} {load("sm")}) {load("mx")}) {load("ct")})'
g4 = f'(+ (+ (+ {FLD("mn", "%")} {FLD("sm", "%")}) {FLD("mx", "%")}) {FLD("ct", "%")})'
micro_site = reduce_('+', '0', 'stats', '%', 'false', sum4, f'(map (fn [%1] (let [% %1] {g4})) (vals c__fc))')
MICRO = f'''
(when (= what "micro")
  (let [R (parse-long (nth args 2 "2000"))
        n (x-flat-map-count stats)
        t1 (System/nanoTime)
        a (loop [i 0 acc 0] (if (< i R) (recur (inc i) (+ acc {micro_site})) acc))
        t2 (System/nanoTime)
        H (x-flat-map->map stats)
        Rh (quot R 20)
        t3 (System/nanoTime)
        b (loop [i 0 acc 0] (if (< i Rh) (recur (inc i) (+ acc (reduce + 0 (map (fn [%1] (let [% %1] {g4})) (vals H))))) acc))
        t4 (System/nanoTime)]
    (println "U4BMICRO {MODE} rows" n "R" R "sum" a "cursor-ns/row" (quot (- t2 t1) (* R n)) "hamt-ns/row" (quot (- t4 t3) (* Rh n)) "check" (= (quot a R) (quot b Rh)))))
'''
HEAD = f''';; GENERATED by race-nk/flat/u4b/gen_u4bprobe.py {MODE} — U4b's probe (race-nk 2026-11-17); not a source file
(ns {NS} (:require [clojure.string :as str]))
(defrecord Stats [mn sm mx ct])
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def what (nth args 1 "-"))
(defn fmt-tenths [v] (let [neg (neg? v) a (if neg (- v) v)] (str (if neg "-" "") (quot a 10) "." (rem a 10))))
(defn round-div [a b] (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)] (if neg (- q) q)))
'''
out = [HEAD, ';; core.vs FlatMap forms as edited by U4b, as program defns\n',
       '(declare ' + ' '.join('x-' + n for n in REP) + ')\n', '\n'.join(replica), '\n']
binds = []
for f in hf:
    nm = re.match(r'\((?:defn|def) (\S+)', f).group(1)
    if nm == '__row-pool':
        out.append(f + '\n'); continue
    if f.startswith('(defn '): binds.append(f'{nm} (fn {f[len("(defn ") + len(nm) + 1:-1]})')
    else: binds.append(f'{nm} {f[len("(def ") + len(nm) + 1:-1]}')
out.append('(def t0 (System/nanoTime))\n(def fr (vs.core/file-range-of file))\n')
out.append('(def stats (let [' + '\n  '.join(binds) +
           ']\n  (let [m (__row-run fr {})] (if (nil? m) (throw (ex-info "u4bprobe: the ROW path refused" {})) m))))\n')
out.append('(def t-fold (System/nanoTime))\n')
out.append(f'(def entries (sort {fmt_site}))\n')
out.append('(println (str "{" (str/join ", " entries) "}"))\n(println (str "stations=" (count entries)))\n')
out.append(f'(def rows-cursor {rows_site})\n(def t-fmt (System/nanoTime))\n')
out.append(MICRO)
out.append(r'''
;; lean / micro: the answer (and the micro) alone — the checks below cost nothing then
(def lean (contains? #{"lean" "micro"} what))
;; a ROW answer of n <= 8 stations is the HAMT (__row-flat answers nil): the checks then read it as it is (the replicas
;; stand where core's arms do, so each is asked only of a flat map — as core's flat-map? arms ask)
(def flat (vs.core/flat-map? stats))
(def g (if (if flat (not lean) false) (x-flat-map-geom stats) [0 0 0 0 0 0 0 0 nil nil nil]))
(def forced (if (if flat (not lean) false) (x-flat-map->map stats) stats))
(defn xget [m k nf] (if (vs.core/flat-map? m) (x-flat-map-get m k nf) (get m k nf)))
(def cursor-keys (if (if flat (not lean) false) (let [n (nth g 1) ob (nth g 6)] (mapv (fn [j] (x-flat-map-key stats (mmap/i32 (+ ob (* 4 j))) g)) (range n))) (vec (keys stats))))
(when (not lean) (println "U4BCHECK flat?" flat "type" (pr-str (nth g 8)) (pr-str (nth g 9)) "width" (nth g 7) "count" (count forced)
         "order=" (= cursor-keys (vec (keys forced)))
         "gets=" (every? (fn [k] (= (xget stats k :nf) (get forced k))) (keys forced))
         "miss=" (= :nf (xget stats "no such station" :nf)) "nonstr=" (= :nf (xget stats :kw :nf))
         "rows=" rows-cursor (reduce + 0 (map (fn [r] (if (map? r) (:ct r) (nth r 3))) (vals forced)))
         "fold-ms" (quot (- t-fold t0) 1000000) "fmt-ms" (quot (- t-fmt t-fold) 1000000))
(println "U4BROW" (pr-str (first forced)) (pr-str (class (val (first forced))))))
(when lean (println "U4BLEAN" "fold-ms" (quot (- t-fold t0) 1000000) "fmt-ms" (quot (- t-fmt t-fold) 1000000)))
''')
if MODE == 'rec':
    # the as-written fold (vanilla_record.vs's defns) and the comparisons; only when asked (30 s on v500k on R8)
    out.append(r'''
(defn parse-tenths [s]
  (let [neg (= (first s) \-) s (if neg (subs s 1) s) dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
(defn parse-line [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name (->Stats (min t (:mn s)) (+ (:sm s) t) (max t (:mx s)) (inc (:ct s))))
    (assoc! acc name (->Stats t t t 1))))
(defn fold-chunk [lines] (persistent! (reduce add-row (transient {}) (map parse-line lines))))
(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name (->Stats (min (:mn s1) (:mn s2)) (+ (:sm s1) (:sm s2)) (max (:mx s1) (:mx s2)) (+ (:ct s1) (:ct s2))))
                 (assoc m name s2)))
             m1 m2))
(defn rowcmp [a b]
  [(= a b) (= (hash a) (hash b)) (= (class a) (class b)) (= (pr-str a) (pr-str b)) (= (str a) (str b)) (= (seq a) (seq b))
   (= (keys a) (keys b)) (= (vals a) (vals b)) (= (:mn a) (:mn b)) (= (.-mn a) (.-mn b)) (= (get a :ct) (get b :ct))
   (record? a) (instance? Stats a) (= (map? a) (map? b)) (= (count a) (count b)) (= (assoc a :mn 0) (assoc b :mn 0))
   (= (into {} a) (into {} b)) (= (meta a) (meta b)) (= (dissoc a :sm) (dissoc b :sm)) (= (type a) (type b))
   (= (->Stats (:mn a) (:sm a) (:mx a) (:ct a)) b)])
(when (= what "ref")
  (let [t1 (System/nanoTime)
        ref (reduce merge-stats {} (map fold-chunk (partition-all 250000 (str/split-lines (slurp file)))))
        t2 (System/nanoTime)
        ks (keys ref)
        bad (filter (fn [k] (not (every? true? (rowcmp (get forced k) (get ref k))))) ks)
        k0 (first ks)]
    (println "U4BREF rows" (count ks) "all-checks-pass" (empty? bad) "bad" (count bad) (pr-str (take 2 bad))
             "map=" (= forced ref) "hash=" (= (hash forced) (hash ref)) "pr-str=" (= (pr-str forced) (pr-str ref))
             "ref-fold-ms" (quot (- t2 t1) 1000000))
    (println "U4BREF row" (pr-str k0) "flat" (pr-str (get forced k0)) "ref" (pr-str (get ref k0))
             "class" (pr-str (class (get forced k0))) (pr-str (class (get ref k0))) "checks" (pr-str (rowcmp (get forced k0) (get ref k0))))))
''')
# the twins: flatsem's lines over the cursor (T) and over the forced HAMT (F)
a1_body = f'(str name "=" {load("mn")} "/" {load("sm")} "/" {load("mx")} "/" {load("ct")})'
a1_F = f'(fn [[name s]] (str name "=" {FLD("mn", "s")} "/" {FLD("sm", "s")} "/" {FLD("mx", "s")} "/" {FLD("ct", "s")}))'
a7_row = f'(vec (concat [k] {"(vals v)" if MODE == "rec" else "v"}))'
out.append(f'''
(when (= what "twins")
  (let [M stats
        a1 (sort {mapv("M", a1_F, "name", "s", "false", a1_body)})
        a2 {mapv("M", "(fn [[k v]] k)", "k", "v", "false", "k")}
        a3 {reduce_('+', '0', 'M', '%', 'false', load('ct'), f'(map (fn [%1] (let [% %1] {FLD("ct", "%")})) (vals c__fc))')}
        a4 {reduce_(f'(fn [acc v] (if (> (count acc) 5) (reduced acc) (conj acc {FLD("mn", "v")})))', '[]', 'M', 'v__fc', ROW, 'v__fc', '(vals c__fc)')}
        a5 (if flat (x-flat-map-count M) (count M))
        a6 [(xget M (first a2) nil) (xget M "nope" nil) (xget M "nope" :d) (xget M :kw :d)]
        a7 {mapv("M", f"(fn [[k v]] {a7_row})", "k", "v", ROW, a7_row)}
        a8 {reduce_('max', '-100000', 'M', '%', 'false', load('mx'), f'(map (fn [%1] (let [% %1] {FLD("mx", "%")})) (vals c__fc))')}
        b1 (vec (if flat (x-flat-map-kv-v M 0) (keys M)))
        H forced
        f1 (sort (map {a1_F} H))
        f2 (mapv (fn [[k v]] k) H)
        f3 (reduce + 0 (map #{FLD("ct", "%")} (vals H)))
        f4 (reduce (fn [acc v] (if (> (count acc) 5) (reduced acc) (conj acc {FLD("mn", "v")}))) [] (vals H))
        f5 (count H)
        f6 [(get H (first f2)) (get H "nope") (get H "nope" :d) (get H :kw :d)]
        f7 (mapv (fn [[k v]] {a7_row}) H)
        f8 (reduce max -100000 (map #{FLD("mx", "%")} (vals H)))
        g1 (vec (keys H))]
    (println "T1" (count a1) (first a1) (last a1))
    (println "F1" (count f1) (first f1) (last f1))
    (println "T2" (count a2) (take 3 a2) (hash a2))
    (println "F2" (count f2) (take 3 f2) (hash f2))
    (println "T3" a3 "A4" a4 "A5" a5)
    (println "F3" f3 "A4" f4 "A5" f5)
    (println "T6" (pr-str a6))
    (println "F6" (pr-str f6))
    (println "T7" (count a7) (first a7) (hash a7) "A8" a8)
    (println "F7" (count f7) (first f7) (hash f7) "A8" f8)
    (println "TB" (= a2 b1) (= (mapv first a7) b1) (hash b1) (if flat (x-flat-map-n M) (count (seq M))) (if flat (x-flat-map-pr M false) (pr-str M)) (if flat (x-flat-map-hash M) (hash M)))
    (println "FB" (= f2 g1) (= (mapv first f7) g1) (hash g1) (count (seq H)) (pr-str H) (hash H))
    (println "TC" (if flat (x-flat-map-equiv M H false) (= M H)) (if flat (x-flat-map-equiv M (into {{}} (map (fn [[k v]] [k v]) H)) true) (= M (into {{}} (map (fn [[k v]] [k v]) H)))) (pr-str (if flat (x-flat-map-first M) (first M))) (pr-str (if flat (x-flat-map-find M (first a2)) (find M (first a2)))) (if flat (x-flat-map-contains? M (first a2)) (contains? M (first a2))) (pr-str (take 2 (if flat (x-flat-map-items M) (seq M)))))
    (println "FC" (= H H) (= H (into {{}} (map (fn [[k v]] [k v]) H))) (pr-str (first H)) (pr-str (find H (first f2))) (contains? H (first f2)) (pr-str (take 2 (seq H))))))
(when (= what "dump") (spit (nth args 2) (vs.core/rt-struct-get stats 0)) (println "U4BDUMP" (nth args 2)))
(println "DONE")
''')
sys.stdout.write(''.join(out))
