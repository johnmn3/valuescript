#!/usr/bin/env python3
"""apply_zh.py <vs-tree> — ZH (zero-heap item 4): splice zh_block.vs into src/vs/analyzer.vs before auto-walk-eligible?,
let auto-walk-eligible? take a root form ZH can rewrite, and run ZH between F5 and F1 in auto-walk-analyze. Idempotent."""
import os, sys
V = sys.argv[1]; p = os.path.join(V, 'src/vs/analyzer.vs'); s = open(p).read()
def analyzer(s):
  blk = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'zh_block.vs')).read()
  anchor = '(defn auto-walk-eligible? [form scope ns opts]\n'
  assert s.count(anchor) == 1, 'auto-walk-eligible? anchor'
  s = s.replace(anchor, blk + anchor)
  old = '(if (or (auto-walk-has? form) (if (f1-on?) (f1-has? form) false)\n'
  assert s.count(old) == 1, 'eligible gate'
  s = s.replace(old, '(if (or (auto-walk-has? form) (if (f1-on?) (f1-has? form) false) (if (zh-on?) (zh-has? form) false)\n')
  old = ('        f5 (if f5w (agg-walk-top form ns) form)\n'
         '        f1 (if (if (f1-on?) (f1-has? f5) false) (f1-walk-top f5 ns) f5)\n')
  new = ('        f5 (if f5w (agg-walk-top form ns) form)\n'
         '        ;; ZH (zero-heap item 4): an owned accumulator updated in place, after F5, before F1; its NAME__zh copies\n'
         '        ;; go before what F1 makes of the form\n'
         '        zh (if (zh-on?) (zh-walk-top f5 ns) f5)\n'
         '        zhh (deref zh-helpers)\n'
         '        _ (reset! zh-helpers nil)\n'
         '        f1z (if (if (f1-on?) (f1-has? zh) false) (f1-walk-top zh ns) zh)\n'
         '        f1 (zh-splice zhh f1z)\n')
  assert s.count(old) == 1, 'auto-walk-analyze dispatch'
  s = s.replace(old, new)
  return s
if 'GOOSE OWNERSHIP: THE OWNED ACCUMULATOR' not in s:
    open(p, 'w').write(analyzer(s))
# VS_ZH reaches the guest only through vs-wasm-leg's GUEST_SWITCHES (pair 13's VS_ROW_TRACE fix, the same producer)
lp = os.path.join(V, 'scripts/vs-wasm-leg'); l = open(lp).read()
if 'GUEST_SWITCHES=(VS_ZH ' not in l:
    assert l.count('GUEST_SWITCHES=(VS_ROW_TRACE ') == 1, 'GUEST_SWITCHES line'
    l = l.replace('GUEST_SWITCHES=(VS_ROW_TRACE ', 'GUEST_SWITCHES=(VS_ZH VS_ROW_TRACE ')
    open(lp, 'w').write(l)
print('ZH applied')
