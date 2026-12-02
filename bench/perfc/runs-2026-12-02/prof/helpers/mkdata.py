# bench seat analysis helper: compose the analysts' data brief from the receipts.
import re,os
P='/home/user/m/prof'
base={}
for l in open('/home/user/m/base1/rows.tsv'):
    t=l.rstrip('\n').split('\t')
    if t[0]=='row': continue
    base.setdefault(t[0],{})[t[1]]=(float(t[2]),float(t[5]))
fixed={'kw-lookup':(751.5,873.0,12.1),'alloc-vec2':(2106.7,2470.8,16.1),'alloc-map2':(8188.2,9115.4,12.2),'kw-eq':(24.7,26.2,1.14)}
prof={}
for l in open(P+'/batch.log'):
    m=re.match(r'^(\S+) \| PROF \S+ .* ns/op ([\d.eE+-]+)',l)
    if m: prof[m.group(1)]=float(m.group(2))
def gates(path):
    d={}; cur=None
    for l in open(path):
        if l.startswith('=='): cur=l.split()[1]
        elif l.startswith('ROW'): t=l.split(); d.setdefault(cur,{})[t[1]]=float(t[4])
    return d
gn=gates('/home/user/m/v1/q6-native.log')['native']; gw=gates('/home/user/m/v1/q6-wasmtime.log')['wasmtime']; gj=gates('/home/user/m/v1/q6-jvm.log')['jvm']
rows=[]
for r,d in base.items():
    if r in fixed: n,w,j=fixed[r]; note='FIXED row (probe, 1 process)'
    else: n=d['native'][0]; w=d['wasmtime'][0]; j=d['native'][1]; note=''
    rows.append((n/j,r,n,w,j,note))
rows.sort(reverse=True)
import math
geo=math.exp(sum(math.log(x[0]) for x in rows)/len(rows))
o=[]
o.append('# DATA — the scoreboard rows, the gates, and where the profiles are (bench seat, 2026-12-02)\n')
o.append('Tree: main 82d7f54737 (+ the bench files of branch bench/research). Box: 4-core Xeon 2.1 GHz VM, load 0.5-1.0.\n'
         'Engine: the NATIVE engine, warm (the program compiled to C by ModC, built -O2 by clang; kernel + core + program in ONE module).\n'
         'Numbers: ns per operation. JVM = Clojure 1.12.7 on openjdk 21 at n = 1e6 (C2). VS at n = 1e5, VS_MAX_THREADS=1.\n')
o.append(f'\n## 1. The 31 scoreboard rows (native geomean VS/JVM over these: x{geo:.1f})\n')
o.append('| row | native ns | leg (wasmtime) ns | JVM ns | native/JVM | prof ns/op (this batch) | note |\n|---|---|---|---|---|---|---|\n')
for ratio,r,n,w,j,note in rows:
    o.append(f"| {r} | {n:.4g} | {w:.4g} | {j:.3g} | x{ratio:.3g} | {prof.get(r,float('nan')):.4g} | {note} |\n")
o.append('\nThe target the operator set: geomean x0.81 or better, i.e. a 10-100x reduction across the board.\n')
o.append('\n## 2. Hand gates already measured (q6_gates.clj; native / leg / JVM, ns per op)\n')
o.append('| gate | native | leg | JVM | what it isolates |\n|---|---|---|---|---|\n')
what={'char-at-0':'.charAt at index 0','char-at-999':'.charAt at index 999','char-nth':'(nth s i), no .charAt receiver test','char-at-only':'.charAt, result only nil?-tested','char-eq-only':'(= c \\a) on two chars',
'kw-ident':'(identical? k :a), k a let constant','kw-eq-arg':'(= k :a), k an argument','bool-branch':'(if b (inc acc) acc), the loop shape of kw-eq with no call',
'list-next-only':'(next s) per element, counting','list-first-only':'(first l) per op','list-rest-walk':'(rest s)/(seq s) walk','vec-next-only':'next over (seq v)','vec-seq-only':'(seq v) of a 1,000-vector, per call',
'atom-swap-small':'(swap! a + (bit-and i 1)): value stays under 65,536 until late','atom-swap-zero':'(swap! a + 0)','atom-reset':'(reset! a i)','atom-reset-small':'(reset! a (bit-and i 1023))','atom-deref':'(+ acc @a)','volatile-swap':'(vswap! v + i)'}
for g in gn:
    if g in what: o.append(f"| {g} | {gn[g]:.4g} | {gw.get(g,float('nan')):.4g} | {gj.get(g,float('nan')):.3g} | {what[g]} |\n")
o.append('''
## 3. The profiles (perf, software clock 499 Hz, DWARF call graphs, ~2,000+ samples an op, warm native)

- `/home/user/m/prof/reports/<op>.txt` — per op: inclusive % and self % per function, named. `[file.vs:line]` is the
  function's definition in `/home/user/valuescript/src/vs/kernel/wasm/`. A name like `?program[a..b]` is an unnamed
  runtime function between the named functions a and b of program_runtime.vs (the line range is given).
- `/home/user/m/prof/q.py` — query the stacks (run `python3 /home/user/m/prof/q.py` with no arguments for usage):
  `q.py <op> any '<regex>'` = the share of the op's time with that function on the stack, i.e. what the op saves if it
  were free. USE IT for every number you state; a bound not produced by q.py or by a measurement cited from this file
  must be written "unknown until measured".
- `/home/user/m/prof/matrix.tsv` — every op x mechanism (inclusive %, overlapping).
- `/home/user/m/prof/emitted/<row>.calls.txt` — the runtime calls the compiled row function makes, in order (from the
  emitted C). The C itself: `/home/user/m/xdg2/vs/aot/73171ab2e01a0b05d2f77512189249b5fc55129376d0061b4b4fa5fa4fee1f16/c/`
  (`module.n.perfc_2eprof_2drows.*.c` hold the row functions; names are mangled: `_2e` is `.`, `_2f` `/`, `_2d` `-`).
- The rows' source: `/home/user/valuescript/bench/perfc/prof_rows.clj` (= prim_rows.clj's rows + q6_gates.clj's).
- The op names for q.py are the row / gate names of sections 1 and 2.

Legs seen in every profile (program_runtime.vs:31944-31970): `leg:r.so` = tally_scope_open, `leg:r.sc` =
tally_scope_close, `leg:r.cy` = tally_keep_set, `leg:r.hs` = tally_hold + k_ec_hold, `leg:r.ls` = tally_drop + release.
`ks_load32` (ks.vs:369) is the keystream shim every kernel data load goes through: a call that loads, tests the global
KS_ON_G and returns the raw word when encryption is off.

## 4. Sources

- Kernel (the tally, the allocator, HAMT, vectors, lists, strings, SHA): `/home/user/valuescript/src/vs/kernel/wasm/*.vs`
  (tally.vs, alloc.vs, hamt.vs, vec.vs, list.vs, string.vs, sha256.vs, ks.vs, atom.vs, retire.vs).
- The program runtime (rows `prog:*`, legs `leg:*`): `src/vs/kernel/wasm/program_runtime.vs` (94k lines: grep, never read whole).
- Core library: `src/vs/core.vs`. The emitter: `src/vs/jit_wasm.vs`. The analyzer: `src/vs/analyzer.vs`.
- The memory model: `docs/memory-model.md`. Perf-C's mechanisms M1-M8, plan P0-P5 and John's rulings: `docs/wave8-perf/PLAN.md`
  (read its section 0 and 0.1 before proposing anything about numbers, views or layouts). The research plan and what is
  built but not landed: `docs/perf-research/RESEARCH-PLAN.md` section 0.4; those branches are fetched as
  `origin/perfc/view-type`, `origin/perfc/view-door-land`, `origin/perfc/unshared-atom`, `origin/perfc/doseq-cursor`,
  `origin/perfc/vec-cursor`, `origin/perfc/p5-seal`, `origin/perfc/p4-scopes`, `origin/perfc/p3-numbers` (read with
  `git -C /home/user/valuescript show <ref>:<path>` or `git diff origin/main...<ref> --stat`).
- Bench validity (which rows were fixed and why): `docs/perf-research/BENCH-VALIDITY.md`.

## 5. Rules for every proposal

- READ-ONLY. Do not edit files, do not run `bin/vs`, builds, tests or benchmarks: the box is measuring. grep / read / git
  show / q.py only.
- A lever must respect the memory model (the conduct file's rule 12; docs/memory-model.md): the tally decides; no arena,
  no zeroing, no collector or reachability scan, free lists out of band; a per-thread scratch only under rule 12's four
  conditions. And John's rulings in PLAN.md section 0: zero boxing for numbers; a value is BUILT only where it is
  stored; the persistent types' layout does not change; REFUSED: a tagged-immediate handle, a per-thread stack that
  holds values. A lever that needs a ruling changed says so in `needs_ruling` and still gets listed.
- No estimate without a measurement (rule 19). A row's bound is `now x (1 - share)` with the share from q.py, or a
  number measured in this file. Anything else: "unknown until measured", plus a hand gate that would measure it.
''')
open(P+'/DATA.md','w').write(''.join(o))
print('rows',len(rows),'geo',round(geo,2))
