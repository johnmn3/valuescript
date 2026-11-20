#!/usr/bin/env python3
"""apply_rowdefer.py <vs-root> — splice ROW v2 + DEFER (the race lane, 2026-11-15) into a tree's analyzer.vs.

BASE: pair 6's analyzer.vs with the HINTS splice (apply_hints.py) and nothing else of pair 7's analyzer lanes:
no ROW v1 (apply_row.py), no SLURP / LITERAL (apply_slurp_fix.py). The run refuses any other base.

What it writes (analyzer.vs only; anchors counted, nothing written when one is missing or ambiguous):
  1. the fragment — the helper defns' text (row2_helpers.vs beside this script, comments dropped, cut into string
     pieces the reader reads back at the site) and analyzer_rowdefer.vs — before f6-direct-emit-a;
  2. a (declare …) line at the fragment's head for every name it calls that the file defines below the splice and
     declares nowhere above it;
  3. vs-analyze's arm: (rd-hook? form scope ns opts) (rd-analyze scope ns opts), ahead of the whole-program walk;
     java-io-form's string branch asks rd-slurp-head, java-io-call? lowers an armed literal path;
  4. f6-pb-subst: EVERY source-level hinted reduce of a root form is fused, not the first one only (the fold_par red
     measured on pairs 6 and 7: (pos? 0) at fold_par_test.vs:273 — the fifth hinted reduce of its deftest stayed
     serial); f6-subst-hinted-all is the new defn;
  5. HINTS' Route U: off unless VS_F6_ROUTE_U=1 (it has never fired under test; its emission called vs.core/split
     with one argument of two), and its emission corrected for when it is switched on: fold's own slice plan
     (prog-h-fold-slices-of), the combine started from the init's empty literal with the answer made transient
     again, a slice parameter no user name collides with, clojure.core/sequence.
Prints analyzer.vs's sha256 before and after.
"""
import hashlib, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
root = sys.argv[1]


def sha(b): return hashlib.sha256(b).hexdigest()[:16]


def one(text, needle, what):
    n = text.count(needle)
    if n != 1:
        sys.exit(f"ANCHOR {what}: {n} occurrences of {needle[:70]!r} (want 1)")
    return text.index(needle)


def strip_comments(t):
    out = []
    for line in t.split("\n"):
        i = line.find(";")
        out.append(line if i < 0 else line[:i])
    return "\n".join(out)


p = os.path.join(root, "src/vs/analyzer.vs")
a0 = open(p).read()
a = a0

if "ROW v2 + DEFER" in a:
    sys.exit("already spliced (ROW v2 + DEFER present): start from the base analyzer")
if "ARM R — THE ROW" in a:
    sys.exit("BASE: ROW v1 is spliced in this analyzer.vs — restore pair 6's analyzer and apply HINTS only")
if "SLURP LANE 2026-11-14: the string branch calls core's" in a:
    sys.exit("BASE: the SLURP lane is spliced in this analyzer.vs — restore pair 6's analyzer and apply HINTS only")
one(a, ";; the lowered form: (let [java-io-f__ f] (if (string? java-io-f__) (slurp java-io-f__) (vs.interop/-slurp java-io-f__))),\n",
    "pair 6's java-io-form (eager slurp)")

# ── 1. the helper text as string pieces ──
helpers = open(os.path.join(HERE, "row2_helpers.vs")).read()
flat = " ".join(strip_comments(helpers).split())
if '"' in flat or "\\" in flat:
    sys.exit("row2_helpers.vs holds a string or a char literal: the text pieces would need escaping")
if flat.count("(") != flat.count(")") or flat.count("[") != flat.count("]"):
    sys.exit("row2_helpers.vs: unbalanced")
pieces = []
while flat:
    if len(flat) <= 600:
        pieces.append(flat)
        break
    cut = flat.rfind(" ", 0, 600)
    pieces.append(flat[:cut + 1])
    flat = flat[cut + 1:]
tpl = [";; the streamed fold's helper defns as text (specs/fold-fix/race/rowdefer/row2_helpers.vs, comments dropped):",
       f";; {len(pieces)} pieces, read back whole by vs.reader/read-string-all at the site (rd-helper-forms)"]
for i, s in enumerate(pieces):
    tpl.append(f'(def rd-tpl-{i} "{s}")')
tpl.append("(defn rd-cat4 [a b c d] (str a b c d))")
level = [f"rd-tpl-{i}" for i in range(len(pieces))]
while len(level) > 1:
    nxt = []
    for i in range(0, len(level), 4):
        g = level[i:i + 4]
        while len(g) < 4:
            g.append('""')
        nxt.append("(rd-cat4 " + " ".join(g) + ")")
    level = nxt
tpl.append(f"(defn rd-helper-text [] {level[0]})")
tpl_text = "\n".join(tpl) + "\n\n"

code = open(os.path.join(HERE, "analyzer_rowdefer.vs")).read()

# ── 2. forward declares ──
ins_anchor = "(defn f6-direct-emit-a [site cx]\n"
s = one(a, ins_anchor, "f6-direct-emit-a (insert point)")
above, below = a[:s], a[s:]
SYM = r"[A-Za-z_*!?<>=+\-][\w*!?<>=+\-']*"
defined_below = set(re.findall(r"^\(defn-? (" + SYM + r")", below, flags=re.M))
defined_above = set(re.findall(r"^\(defn-? (" + SYM + r")", above, flags=re.M))
declared_above = set()
for m in re.finditer(r"\(declare\s+([^()]*)\)", above):
    declared_above.update(m.group(1).split())
own = set(re.findall(r"^\(defn-? (" + SYM + r")", code + tpl_text, flags=re.M))
used = set(re.findall(r"(?<![\w/.*!?<>=+\-'])(" + SYM + r")(?![\w/.*!?<>=+\-'])", strip_comments(code)))
need = sorted(n for n in used if n in defined_below and n not in defined_above and n not in declared_above and n not in own)
decl = ""
if need:
    decl = ";; called here, defined below this splice and declared nowhere above it\n(declare " + " ".join(need) + ")\n"
head_end = code.index("(declare rd-reads?)")
fragment = code[:head_end] + decl + code[head_end:]
# the pieces stand right after the fragment's header comment and declares, before its first def
first_def = fragment.index("(def rd-vars (atom nil))")
fragment = fragment[:first_def] + tpl_text + fragment[first_def:]
a = above + fragment.rstrip("\n") + "\n\n" + below
one(a, "ROW v2 + DEFER — THE STREAMED ROW FOLD", "fragment present")

# ── 3. vs-analyze's arm ──
walk_arm = "      (auto-walk-eligible? form scope ns opts) (auto-walk-analyze form scope ns opts)\n"
one(a, walk_arm, "vs-analyze whole-program arm")
a = a.replace(walk_arm,
              "      ;; ROW v2 + DEFER: a root form that defines, names as its aware reader, or may read a deferred file var\n"
              "      (rd-hook? form scope ns opts) (rd-analyze scope ns opts)\n" + walk_arm)

# ── 3b. slurp's lowering: the deferred arm for the armed text def only ──
call_old = """            (not (and (nil? (reader-symbol-ns src)) (= (reader-symbol-name src) "java-io-f__")))
            (not (and plain (string-form? src)))))
        false))
    false))
"""
call_new = """            (not (and (nil? (reader-symbol-ns src)) (= (reader-symbol-name src) "java-io-f__")))
            ;; ROW v2 + DEFER: the armed text def's slurp is lowered whatever its source (a literal path too)
            (if (if (= nm "slurp") (deref rd-slurp-arm) false) true (not (and plain (string-form? src))))))
        false))
    false))
"""
one(a, call_old, "java-io-call? literal arm")
a = a.replace(call_old, call_new)
form_old = "                                                          (make-list (if (= nm \"slurp\") (accumulator-2 head f) (accumulator-3 head f c)))\n"
form_new = "                                                          (make-list (if (= nm \"slurp\") (accumulator-2 (rd-slurp-head head) f) (accumulator-3 head f c)))\n"
one(a, form_old, "java-io-form string branch")
a = a.replace(form_old, form_new)

# ── 4. every hinted source reduce of a root form ──
pb_old = """(defn f6-pb-subst [form w]
  (if (not (vs.macros/f6-on?))
    w
    (let [node (f6-find-reduce w)]
      (if (nil? node)
        (let [h (f6-find-hinted-reduce w)]
          (if (nil? h)
            w
            (let [out (vs.macros/f6-source-reduce-fused h)]
              (if (nil? out)
                w
                (f6-subst-first w h out)))))
        (if (and (identical? node w) (not (nil? (vs.macros/f6-site-rf form))))
          w
          (let [out (vs.macros/f6-walk-top node)]
            (if (identical? out node)
              w
              (f6-subst-first w node out))))))))
"""
pb_new = """;; every SOURCE-level hinted (reduce rf init src) of form, each replaced by its fused form
;; (vs.macros/f6-source-reduce-fused); a refused site stays as written. A fused output is not walked again (its rerun
;; thunk carries the written site), and quote / comment subtrees are not descended — f6-find-hinted-reduce's guards.
;; BEFORE (measured on pairs 6 and 7, 2026-11-15): only the FIRST hinted reduce of a root form was fused, so the fifth
;; one of fold_par_test's s2-hints-and-the-lattice ran serial and its dispatch counters read 0.
(defn f6-subst-hinted-all [form]
  (cond
    (form-list? form)
    (let [h (if (> (form-count form) 0) (form-nth form 0) nil)]
      (cond
        (and (reader-symbol? h)
             (or (= (reader-symbol-name h) "quote") (= (reader-symbol-name h) "comment")))
        form
        (and (f6-hinted-head? h) (= (form-count form) 4)
             (not (nil? (vs.macros/f6-hint (form-nth form 1)))))
        (let [out (vs.macros/f6-source-reduce-fused form)] (if (nil? out) form out))
        :else
        (make-list (loop [i 0 a (reader-accum-new)]
                     (if (< i (form-count form))
                       (recur (+ i 1) (reader-accum-push a (f6-subst-hinted-all (form-nth form i))))
                       a)))))
    (form-vector? form)
    (make-vector (loop [i 0 a (reader-accum-new)]
                   (if (< i (form-count form))
                     (recur (+ i 1) (reader-accum-push a (f6-subst-hinted-all (form-nth form i))))
                     a)))
    :else form))

;; w with its hinted source reduces fused, w itself when it holds none (the form keeps its own object)
(defn f6-pb-hinted [w]
  (if (nil? (f6-find-hinted-reduce w)) w (f6-subst-hinted-all w)))

(defn f6-pb-subst [form w]
  (if (not (vs.macros/f6-on?))
    w
    (let [node (f6-find-reduce w)]
      (if (nil? node)
        (f6-pb-hinted w)
        (if (and (identical? node w) (not (nil? (vs.macros/f6-site-rf form))))
          (f6-pb-hinted w)
          (let [out (vs.macros/f6-walk-top node)]
            (if (identical? out node)
              (f6-pb-hinted w)
              (f6-pb-hinted (f6-subst-first w node out)))))))))
"""
one(a, pb_old, "f6-pb-subst")
a = a.replace(pb_old, pb_new)

# ── 5. Route U ──
ru_gate_old = "        hint (if (reader-symbol? f) (vs.macros/f6-hint f) nil)]\n    (if (or (nil? hint) (not (reader-symbol? hint))\n"
ru_gate_new = ("        ;; OFF unless VS_F6_ROUTE_U=1 (the race lane, 2026-11-15): no test has reached this route\n"
               "        hint (if (= (System/getenv \"VS_F6_ROUTE_U\") \"1\")\n"
               "               (if (reader-symbol? f) (vs.macros/f6-hint f) nil)\n"
               "               nil)]\n    (if (or (nil? hint) (not (reader-symbol? hint))\n")
one(a, ru_gate_old, "Route U hint read")
a = a.replace(ru_gate_old, ru_gate_new)
ru_c_old = '              (let [c (vs.reader-host/sym "c" nil)\n'
one(a, ru_c_old, "Route U slice parameter")
a = a.replace(ru_c_old, '              (let [c (vs.reader-host/sym "c--vs-u" nil)\n')
ru_seq_old = '                           (f6u-l3 (vs.reader-host/sym "sequence" "vs.core") xf c))\n'
one(a, ru_seq_old, "Route U sequence")
a = a.replace(ru_seq_old, '                           (f6u-l3 (vs.reader-host/sym "sequence" "clojure.core") xf c))\n')
ru_em_old = """                (f6u-l6 (vs.reader-host/sym "prog-h-fold-site" "vs.core")
                        hint slice-fn
                        (f6u-l2 (vs.reader-host/sym "split" "vs.core") x)
                        init
                        (f6u-l3 (vs.reader-host/sym "fn" nil)
                                (make-vector (reader-accum-new))
                                orig))))))))))
"""
ru_em_new = """                ;; the slices are fold's own plan (prog-h-fold-slices-of, n nil: the measured K); the combine starts
                ;; from the init's empty literal, so the hint only ever merges persistent partials, and the answer is
                ;; made transient again — the written reduce's result type; the rerun's answer is made persistent first
                (f6u-l2 (vs.reader-host/sym "transient" "clojure.core")
                        (f6u-l6 (vs.reader-host/sym "prog-h-fold-site" "vs.core")
                                hint slice-fn
                                (f6u-l3 (vs.reader-host/sym "prog-h-fold-slices-of" "vs.core") nil x)
                                (form-nth init 1)
                                (f6u-l3 (vs.reader-host/sym "fn" nil)
                                        (make-vector (reader-accum-new))
                                        (f6u-l2 (vs.reader-host/sym "persistent!" "clojure.core") orig))))))))))))
"""
one(a, ru_em_old, "Route U emission")
a = a.replace(ru_em_old, ru_em_new)

open(p, "w").write(a)
print(f"src/vs/analyzer.vs: {sha(a0.encode())} -> {sha(a.encode())} ({len(a) - len(a0):+d} B) · "
      f"{len(pieces)} helper text pieces · declares: {' '.join(need) if need else '(none)'}")
