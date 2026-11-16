#!/usr/bin/env python3
"""FRRANGE (box 2026-11-15): core.vs FileRange reads become ranged preads (see core_frrange.vs head comment).
usage: apply_frrange.py <vs-dir>   — anchor-checked; refuses a tree already carrying FRRANGE."""
import sys, os, re, hashlib
here = os.path.dirname(os.path.abspath(__file__))
p = os.path.join(sys.argv[1], 'src/vs/core.vs')
s = open(p).read()
before = hashlib.sha256(s.encode()).hexdigest()[:16]
if ';; ══ FRRANGE' in s: sys.exit('FRRANGE already applied')

def form_end(s, i):
    d = 0; j = i; n = len(s)
    while j < n:
        c = s[j]
        if c == '"':
            j += 1
            while s[j] != '"':
                j += 2 if s[j] == '\\' else 1
        elif c == ';':
            while j < n and s[j] != '\n': j += 1
            continue
        elif c == '\\': j += 2; continue
        elif c in '([{': d += 1
        elif c in ')]}':
            d -= 1
            if d == 0: return j + 1
        j += 1
    raise SystemExit('unbalanced form at %d' % i)

def replace_defn(s, name, new):
    pat = '\n(defn %s [' % name
    assert s.count(pat) == 1, ('anchor', name, s.count(pat))
    i = s.index(pat) + 1
    return s[:i] + new.strip('\n') + s[form_end(s, i):]

def sub1(s, old, new):
    assert s.count(old) == 1, ('anchor', old[:80], s.count(old))
    return s.replace(old, new)

# 1. the new functions, right after fr-restamp! (before fr-materialise-text)
body = open(os.path.join(here, 'core_frrange.vs')).read()
s = sub1(s, '\n;; the range\'s bytes as a string, inside the bracket: read, length-checked',
         '\n' + body + ';; the range\'s bytes as a string, inside the bracket: read, length-checked')
# 2. whole-file readers replaced
for chunk in open(os.path.join(here, 'repl_core.vs')).read().split('@@@ ')[1:]:
    name, new = chunk.split('\n', 1)
    s = replace_defn(s, name.strip(), new)
# 3. declares at the head
s = sub1(s, '(declare file-range? deferred-text? file-range file-range-of file-range-shape\n',
         '(declare file-range? deferred-text? file-range file-range-of file-range-shape\n'
         '         fr-range-lines fr-range-count fr-range-first fr-reduce fr-partition-lines fr-walk fr-win line-view\n')
# 4. the hooks
s = sub1(s, '(rt-var-set! " vs-file-range-first" (fn [r] (let [ls (fr-materialise-lines r)] (if (= (rt-vcount ls) 0) (rt-nil) (prog--nth--2 ls 0)))))',
            '(rt-var-set! " vs-file-range-first" (fn [r] (fr-range-first r)))')
s = sub1(s, '(rt-var-set! " vs-file-range-lines" (fn [r] (fr-materialise-lines r)))',
            '(rt-var-set! " vs-file-range-lines" (fn [r] (fr-range-lines r)))')
s = sub1(s, '(rt-var-set! " vs-file-range-count" (fn [r] (rt-vcount (fr-materialise-lines r))))',
            '(rt-var-set! " vs-file-range-count" (fn [r] (fr-range-count r)))')
s = sub1(s, '(rt-var-set! " vs-file-range-reduce" (fn [f init r] (prog--reduce--3 f init (fr-materialise-lines r))))',
            '(rt-var-set! " vs-file-range-reduce" (fn [f init r] (prog--reduce--3 f init (fr-range-lines r))))')
# 5. partition-all over a range: newline-aligned sub-ranges (each worker reads only its own)
s = sub1(s, '''    (if (if (rt-vec? c) (if (= k j) (< 0 k) false) false)
      (prog-h-lzpartvec k c 0 (rt-vcount c))
      (prog-h-lzpartition k j c true))))''',
'''    (if (if (rt-vec? c) (if (= k j) (< 0 k) false) false)
      (prog-h-lzpartvec k c 0 (rt-vcount c))
      (let [fp (if (if (file-range? c) (if (= k j) (< 0 k) false) false) (fr-partition-lines c k) (rt-nil))]
        (if (rt-nil? fp)
          (prog-h-lzpartition k j c true)
          (prog--seq fp))))))''')
# 6. the A' fold site over a deferred text: the chunks are sub-ranges, the text is never materialised
s = sub1(s, '''    (if (< 0 k)
      (let [s (if (deferred-text? t) (materialise-text! t) t)]
        (if (line-range-leaf? s)''',
'''    (if (< 0 k)
      (let [s (if (deferred-text? t)
                (let [fp (fr-partition-lines (deferred-text-range t) k)] (if (rt-nil? fp) (materialise-text! t) fp))
                t)]
        (if (rt-vec? s)
          s
        (if (line-range-leaf? s)''')
s = sub1(s, '''              (prog-h-line-chunks (line-range s 0 len (line-range-lim s len)) k)
              (rt-nil)))
          (rt-nil)))
      (rt-nil))))''',
'''              (prog-h-line-chunks (line-range s 0 len (line-range-lim s len)) k)
              (rt-nil)))
          (rt-nil))))
      (rt-nil))))''')
# 6b. the seq arm: a range's lines are a line view (its items are the view itself, as a line view's are)
s = sub1(s, '''        (if (file-range? s)
          (rt-items (prog-h-struct-call " vs-file-range-lines" s))''', '''        (if (file-range? s)
          (let [ls (prog-h-struct-call " vs-file-range-lines" s)] (if (line-view? ls) ls (rt-items ls)))''')
# 7. the fold cache's unit key: a range is content-addressed by its file's identity (stamp: dev ino size mtim) + range
k0 = '(defn- prog-h-fold-slice-key [step slice]\n  (if (line-range? slice)'
assert s.count(k0) == 1
i = s.index(k0); j = form_end(s, i)
s = s[:j] + '))' + s[j:]
s = sub1(s, k0, '''(defn- prog-h-fold-slice-key [step slice]
  (if (file-range? slice)
    [step :file-range (rt-struct-get slice 0) (rt-struct-get slice 1) (rt-struct-get slice 2) (rt-struct-get slice 3)]
  (if (file-slice-desc? slice)
    (let [r (prog--nth--2 slice 0)]
      [step :file-range (rt-struct-get r 0) (rt-struct-get r 1) (prog--nth--2 slice 1) (prog--nth--2 slice 2)])
  (if (line-range? slice)''')
open(p, 'w').write(s)
print('core.vs %s -> %s' % (before, hashlib.sha256(s.encode()).hexdigest()[:16]))
