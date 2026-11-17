#!/usr/bin/env python3
"""apply_vsf.py — RACE-NK pair R7 = VSF, the flat map (change list frozen in race-nk/LOG.md 2026-11-16, "change list
FROZEN"). Applies, with every anchor asserted exactly once:
  program_runtime.vs  P1  rt-xxh3-128! (r7/vsf_rt.vs), after rt-blob-off
  core.vs             C0  (declare rt-xxh3-128!) beside rt-row-map's declare
                      C1-C6 the FlatMap forms (r7/vsf_core.vs), after deferred-text-range
  analyzer.vs         H1  (def rd-tpl-vsf …) the __row-flat helper text (r7/vsf_helper.vs), rd-tpl-vsf-off, rd-fc-on,
                          before rd-cat4
                      H2  rd-helper-text: the flat builder (or its nil twin) first
                      R1  rd-tpl-19 __row-map: (__row-flat w) before rt-row-map; R2 its (map? r) takes a FlatMap
                      R3  rd-tpl-21 __row-run: (map? c) takes a FlatMap
                      A1  rd-names-free?: __row-flat
                      A3  rd-force-form: the flat arm
                      A5  rd-aware-index: a flat def is no lines def's text
                      A4  the cursor sites (r7/vsf_an.vs), after rd-eager-root
                      A2  rd-rewrite: flat defs recorded at a ROW site; cursor-read flat defs not forced
   python3 apply_vsf.py <src/vs dir>"""
import os, re, sys
D = sys.argv[1]
H = os.path.dirname(os.path.abspath(__file__))
def rd(p): return open(p, encoding='utf-8').read()
def one(s, old, new, what):
    n = s.count(old)
    assert n == 1, f'{what}: anchor found {n} times'
    return s.replace(old, new)

# ── program_runtime.vs ──
p = f'{D}/kernel/wasm/program_runtime.vs'; s = rd(p)
assert 'rt-xxh3-128!' not in s, 'program_runtime: already applied'
a = '     (wasm/defn rk_ablob {:export "prog:vs.core/rt-blob-off"} [s]\n       (cbox_i32 (kernel/string_bytes_off (uzp s))))\n'
s = one(s, a, a + rd(f'{H}/vsf_rt.vs'), 'P1')
open(p, 'w', encoding='utf-8').write(s)

# ── core.vs ──
p = f'{D}/core.vs'; s = rd(p)
assert 'flat-map-geom' not in s, 'core: already applied'
a = '(declare rt-row-map)   ;; RACE-NK-ROWMAP (box 2026-11-16): the ROW helpers\' result map (race-nk/r1)\n'
s = one(s, a, a + '(declare rt-xxh3-128!)   ;; RACE-NK VSF (box 2026-11-16): the ROW helpers\' key hash for the flat map\'s order (race-nk/r7)\n', 'C0')
m = re.search(r'^\(defn deferred-text-range \[dt\]\n.*?\n\n', s, re.M | re.S)
assert m and s.count('(defn deferred-text-range [dt]') == 1, 'C1 anchor'
s = s[:m.end()] + rd(f'{H}/vsf_core.vs') + '\n' + s[m.end():]
open(p, 'w', encoding='utf-8').write(s)

# ── analyzer.vs ──
p = f'{D}/analyzer.vs'; s = rd(p)
assert 'rd-fc-' not in s, 'analyzer: already applied'
helper = rd(f'{H}/vsf_helper.vs')
helper = re.sub(r'\(unchecked-dec ([A-Za-z0-9_]+)\)', r'(unchecked-subtract \1 1)', helper)
assert 'unchecked-dec' not in helper and '"' not in helper and '\\' not in helper, 'helper text'
# the self-check: the CHAMP walk placed every row, else the HAMT path (nil)
helper = one(helper, "        b (long (vs.core/rt-blob-off chunk))]\n", "        b (long (vs.core/rt-blob-off chunk))]\n   (if (= _o n) (do\n", 'H1 check open')
helper = one(helper, "    (vs.core/flat-map chunk order)))))\n", "    (vs.core/flat-map chunk order)) nil)))))\n", 'H1 check close')
H1 = (';; RACE-NK VSF (box 2026-11-16, race-nk/r7): the flat builder — the merged window as ONE eve EVS1 chunk leaf and an\n'
      ';; order leaf (the HAMT\'s iteration order: kernel xxh3_128 over [0x01][key], the CHAMP walk on an explicit stack) →\n'
      ';; a vs.core/FlatMap; nil for n <= 8 (an array map keeps its insertion order on the HAMT path) or when the walk does\n'
      ';; not place every row. Scratch: the window\'s pread region (the fold\'s own per-thread scratch, rule 12: written\n'
      ';; before it is read, never a value, given back with the window). Given to a site only when its def is flat\n'
      ';; (rd-fc-record!); every other site gets rd-tpl-vsf-off, whose __row-flat answers nil.\n'
      '(def rd-tpl-vsf "' + helper.rstrip('\n') + ' ")\n'
      '(def rd-tpl-vsf-off "(defn __row-flat [w0] nil) ")\n'
      '(def rd-fc-on (atom false))\n')
a = '(defn rd-cat4 [a b c d] (str a b c d))\n'
s = one(s, a, H1 + a, 'H1')
a = '(defn rd-helper-text [] (rd-cat4 '
s = one(s, a, '(defn rd-helper-text [] (str (if (deref rd-fc-on) rd-tpl-vsf rd-tpl-vsf-off) (rd-cat4 ', 'H2 open')
a = '(rd-cat4 rd-tpl-20 rd-tpl-21 rd-tpl-22 "") "" "") "" ""))\n'
s = one(s, a, '(rd-cat4 rd-tpl-20 rd-tpl-21 rd-tpl-22 "") "" "") "" "")))\n', 'H2 close')
s = one(s, '(defn __row-map [w m0] (let [r (if (= (count m0) 0) (vs.core/rt-row-map w) nil)] (if (map? r) r ',
        '(defn __row-map [w m0] (let [r (if (= (count m0) 0) (let [f (__row-flat w)] (if (nil? f) (vs.core/rt-row-map w) f)) nil)] (if (if (map? r) true (vs.core/flat-map? r)) r ', 'R1/R2')
s = one(s, '(let [c (__row-cget fr m0)] (if (map? c) c ', '(let [c (__row-cget fr m0)] (if (if (map? c) true (vs.core/flat-map? c)) c ', 'R3')
s = one(s, '(rd-ok4? ns "__row-dbop" "__row-cget" "__row-mapc" "__row-pool")', '(rd-ok4? ns "__row-dbop" "__row-cget" "__row-mapc" "__row-flat")', 'A1')
s = one(s, '''                                                            (f6-direct-l2 (f6-direct-core "fr-materialise-lines") x)
                                                            x))))))''',
        '''                                                            (f6-direct-l2 (f6-direct-core "fr-materialise-lines") x)
                                                            (f6-direct-l4 if-sym
                                                                          (f6-direct-l2 (f6-direct-core "flat-map?") x)
                                                                          (f6-direct-l2 (f6-direct-core "flat-map->map") x)
                                                                          x)))))))''', 'A3')
s = one(s, '''          (if (= (form-nth e 1) "text")
            (if (rd-lines-def? form ns nm) i (recur (+ i 1)))''',
        '''          (if (= (form-nth e 1) "flat")
            (recur (+ i 1))   ;; RACE-NK VSF: a flat def is read by cursor sites or forced, never a lines def's text
          (if (= (form-nth e 1) "text")
            (if (rd-lines-def? form ns nm) i (recur (+ i 1)))''', 'A5 open')
s = one(s, '''            (if (if (rd-def-head? form) (= (rd-count form nm) 1) false) i (recur (+ i 1)))))
        -1))))''', '''            (if (if (rd-def-head? form) (= (rd-count form nm) 1) false) i (recur (+ i 1))))))
        -1))))''', 'A5 close')
m = re.search(r'^\(defn rd-eager-root \[form ns\]\n.*?\n\n', s, re.M | re.S)
assert m, 'A4 anchor'
s = s[:m.end()] + rd(f'{H}/vsf_an.vs').replace('(def rd-fc-on (atom false))\n', '').replace('(def rd-tpl-vsf-off "(defn __row-flat [w0] nil) ")\n', '') + '\n' + s[m.end():]
old_rw = s[s.index('(defn rd-rewrite [form scope ns]\n'):s.index('\n\n', s.index('(defn rd-rewrite [form scope ns]\n'))]
assert '(rd-eager-root form ns))]' in old_rw and old_rw.count('(rd-reads? form') == 2, 'A2 shape'
new_rw = '''(defn rd-rewrite [form scope ns]
  (let [vars (rd-vars-vec)
        nv (form-count vars)
        nsn (vs.analyzer-scope/nsc-name ns)
        dyn (if (< 0 nv) (rd-dyn? form) false)
        ai0 (if (if (< 0 nv) (not dyn) false) (rd-aware-index form ns vars) -1)
        lines? (if (< ai0 0) false (= (form-nth (form-nth vars ai0) 1) "lines"))
        plan (if lines? (rd-site-plan form ns (form-nth (form-nth vars ai0) 0)) nil)
        ai (if lines? (if (nil? plan) -1 ai0) ai0)
        ;; RACE-NK VSF: a form that is none of the three shapes reads its flat defs by cursor where every read is a site
        plain (if (< ai 0) (if (nil? plan) (not (rd-text-def? form scope ns)) false) false)
        em (if plain (rd-eager-root form ns) nil)
        fa (if (if plain (not dyn) false) (rd-fc-aware (if (nil? em) form em) ns vars) nil)
        fix (if (nil? fa) (make-vector (reader-accum-new)) (form-nth fa 0))
        nf (loop [i 0 k 0]
             (if (< i nv)
               (recur (+ i 1)
                      (if (= i ai)
                        k
                        (if (rd-fc-in? fix i)
                          k
                          (if (if dyn true (rd-reads? form (form-nth (form-nth vars i) 0) false)) (+ k 1) k))))
               k))
        base (cond
               (not (nil? plan)) (do (rd-fc-record! form plan nsn) (rd-site-form form plan ns (form-nth (form-nth vars ai) 0)))
               (< -1 ai) (do (rd-record! (reader-symbol-name (form-nth form 1)) "lines" nsn)
                             (rd-trace! (str "lines def " (reader-symbol-name (form-nth form 1)) ": the file-range of " (form-nth (form-nth vars ai) 0)))
                             form)
               (rd-text-def? form scope ns) (rd-text-rewrite form ns)
               :else (if (< 0 (form-count fix)) (form-nth fa 1) em))]
    (if (= nf 0)
      base
      (let [fa2 (loop [i 0 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
                  (if (< i nv)
                    (let [e (form-nth vars i)]
                      (recur (+ i 1)
                             (if (= i ai)
                               a
                               (if (rd-fc-in? fix i)
                                 a
                                 (if (if dyn true (rd-reads? form (form-nth e 0) false))
                                   (do (rd-trace! (str "force " (form-nth e 2) "/" (form-nth e 0) " before a form that may read it"))
                                       (reader-accum-push a (rd-force-form (form-nth e 0) (form-nth e 2))))
                                   a)))))
                    a))]
        (make-list (reader-accum-push fa2 (if (nil? base) form base)))))))'''
s = s.replace(old_rw, new_rw)
open(p, 'w', encoding='utf-8').write(s)
print('VSF applied: program_runtime P1, core C0-C6, analyzer H1 H2 R1-R3 A1-A5')
