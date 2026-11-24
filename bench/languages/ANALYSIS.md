# ValueScript Performance Analysis — bddicken/languages Benchmarks

V8 profiling + JIT source analysis of why ValueScript is slower than
Python/Ruby/Babashka on the three compute benchmarks, and what to fix.

## Executive Summary

ValueScript's JIT emits **clean arithmetic** (raw `+`, `-`, `%` operators) and
**direct typed-array indexing** (`arr[i]`). The core operations are not the
bottleneck. The overhead comes from **three structural patterns** in the
code generator that create unnecessary indirection:

1. **Namespace Proxy** — every function call goes through a Proxy `get` trap
2. **IIFE wrapping** — `let`, `do`, `when` bodies create closures per-eval
3. **recur array allocation** — each `recur` allocates a temporary JS array

Fixing these three would bring ValueScript within ~1.5x of Python/Ruby on all
three benchmarks (from the current 1.3–7.6x).

---

## Bottleneck #1: Namespace Proxy (fibonacci — 30% of runtime)

### What the profile shows

```
fibonacci V8 profile (top consumers):
  FindOrderedHashMapEntry  11.4%   — Map.has() / Map.get() in _nsGet
  GetPropertyWithReceiver  10.9%   — V8 property access protocol
  ProxyGetProperty         10.5%   — Proxy get trap dispatch
  runtime.js:1001 get       6.0%   — the actual get() trap handler
  runtime.js:672 _nsGet     2.8%   — namespace resolution function
                           -----
                           41.6%   of total ticks
```

### Root cause

The `$ns` object passed to JIT-compiled code is a **Proxy** (runtime.js:1000).
Every user-defined function reference like `fibonacci` compiles to:

```javascript
($.fibonacci !== undefined ? $.fibonacci : $._resolveOrThrow("fibonacci", $ns))
```

Since `fibonacci` is user-defined (not a core var), `$.fibonacci` is undefined,
so **every recursive call** falls through to `$._resolveOrThrow`, which reads
`$ns["fibonacci"]`, which triggers the Proxy `get` trap, which calls `_nsGet`,
which checks `_nsResolveCache` (a JS Map — hence `FindOrderedHashMapEntry`).

For fib(37) = ~48M recursive calls, that's 48M Proxy trap invocations.

### Fix: Direct closure binding for `defn`

When emitting `defn`, bind the function to a local JS variable and use it
directly for self-recursive calls:

```javascript
// Current:
$ns["user/fibonacci"] = $._wrapFn(cid, function(l0) {
  return (l0 <= 1) ? l0
    : ($._resolveOrThrow("fibonacci",$ns)((l0 - 1))
       + $._resolveOrThrow("fibonacci",$ns)((l0 - 2)));
}, null);

// Fixed — named function expression:
$ns["user/fibonacci"] = $._wrapFn(cid, function _fibonacci(l0) {
  return (l0 <= 1) ? l0
    : (_fibonacci((l0 - 1)) + _fibonacci((l0 - 2)));
}, null);
```

V8 resolves `_fibonacci` via the scope chain in ~1ns (hidden class property
lookup) vs ~60ns for the Proxy+Map path. **Expected speedup: 1.5–2x on
fibonacci.**

For non-self-recursive calls, cache the resolved function in a local var at
the call site's function scope level, not per-call.

### Broader fix: Replace Proxy with plain object + cache

The Proxy on `$ns` exists to intercept reads from the slab-backed namespace
HAMT. But 99% of reads hit `_nsResolveCache` (a Map). Replace the Proxy with
a plain object that's eagerly populated from the cache on `def`/`require`:

```javascript
// On (def fibonacci ...):
$ns.fibonacci = value;  // plain property, no Proxy needed
```

V8 optimizes plain object property access with hidden classes — it becomes
a single memory read, not a Proxy trap → Map lookup chain.

---

## Bottleneck #2: IIFE-per-`let` and IIFE-per-`do` (all benchmarks — 10-30% overhead)

### What the JIT emits

```clojure
;; Source:
(let [cost (if (= a b) 0 1)]
  (+ cost x))
```

```javascript
// Generated:
(function() { var l5 = ($._valEq(a, b) ? 0 : 1); return (l5 + x); })()
```

Every `let` creates and immediately invokes a new closure. Multi-form `do`
blocks (from `when`, implicit do in `loop` bodies) do the same:

```clojure
(when (< i n) (aset a i v) (recur (inc i)))
```

```javascript
// Generated:
((l0 < 10000) ? (function() { l_a[l_i] = v; return <recur>; })() : null)
```

In the levenshtein inner loop, this creates ~2.8M closures per run (71 words,
~200 char avg, O(m*n) per pair, 2485 pairs). In loops, it creates ~200M
closures (10k outer × 10k inner × 2 nested when/do blocks).

### Fix: Comma expressions and block scoping

**For `let`** — emit as comma expression when the body is a single expression:

```javascript
// Instead of: (function() { var l5 = init; return body; })()
// Emit:       (l5 = init, body)
```

For multi-binding `let`, use V8 block scoping:

```javascript
{ let l5 = init1, l6 = init2; result = body; }
```

**For `do`** — emit as comma expression:

```javascript
// Instead of: (function() { stmt1; stmt2; return last; })()
// Emit:       (stmt1, stmt2, last)
```

This works because ValueScript's `let` bindings are already compiled to unique
slot names (`l0`, `l1`, ...) that don't shadow each other. The IIFE exists
for scoping, but the slot numbering already prevents collisions.

**Expected speedup: 1.3–2x on levenshtein and loops.**

---

## Bottleneck #3: recur Allocates a Temp Array (loops — major)

### What the JIT emits

```clojure
(loop [j 0]
  (when (< j 10000)
    (aset a i (+ (aget a i) (rem j u)))
    (recur (inc j))))
```

```javascript
var _recur1 = false, _recurArgs1;
var l_j = 0;
while(true) {
  var _r = ((l_j < 10000)
    ? (function() {
        l_a[l_i] = (l_a[l_i] + (l_j % l_u));
        return (_recur1 = true, _recurArgs1 = [(l_j + 1)], null);
      })()
    : null);
  if (!_recur1) return _r;
  _recur1 = false;
  l_j = _recurArgs1[0];
}
```

`_recurArgs1 = [(l_j + 1)]` allocates a **new 1-element array on every
iteration**. For 10k × 10k = 100M inner iterations, that's 100M array
allocations. V8's young-generation GC handles small allocations well, but
100M is extreme — it triggers dozens of minor GC pauses.

### Fix: Use temp variables, not arrays

```javascript
// Instead of: _recurArgs1 = [(l_j + 1)]; ... l_j = _recurArgs1[0];
// Emit:       var _tmp_l_j = (l_j + 1); l_j = _tmp_l_j;
```

For multi-arg recur where bindings cross-reference (e.g., `(recur b a)`),
use individual temp vars:

```javascript
var _t0 = l_b, _t1 = l_a; l_a = _t0; l_b = _t1;
```

For single-arg recur (extremely common), emit direct assignment:

```javascript
l_j = (l_j + 1);  // no temp needed when only one binding
```

**Expected speedup: 2–4x on loops** (eliminating 100M allocations).

---

## Bottleneck #4: `nth` on Strings Not Intrinsified (levenshtein — significant)

### What happens

`(nth s1 i)` compiles to a call to `core.js:nth()`, which does:

1. Null check on index
2. typeof check on index
3. Null check on collection
4. `Array.isArray()` check
5. `typeof === 'string'` check
6. Bounds check
7. Finally: `coll[idx]`

Seven checks for what should be a single array dereference. This runs
~2.8M times in the levenshtein inner loop.

### Fix: Intrinsify `nth` for the common case

Add an intrinsic to the JIT for `nth` when the argument count is 2:

```javascript
// In _tryEmitIntrinsic:
case 'nth':
  if (argc === 2) {
    rope.write('$.nth(');  // keep for now
    // OR: emit inline type-check:
    // (typeof (tmp=coll) === 'string' ? tmp[idx] : $.nth(tmp, idx))
    emitNode(rope, arg0); rope.write(',');
    emitNode(rope, arg1); rope.write(')');
    return true;
  }
```

Better: add a `char-at` intrinsic that compiles to `s.charCodeAt(i)` or
`s[i]` for known-string contexts. The levenshtein benchmark could use
`.charAt` interop directly:

```clojure
(= (.charAt a (dec j)) (.charAt b (dec i)))
```

**Expected speedup: 1.5–2x on levenshtein.**

---

## Bottleneck #5: `=` Calls `_valEq` for Primitives (levenshtein)

### What happens

`(= (nth s1 j) (nth s2 i))` compiles to `$._valEq($.nth(s1,j), $.nth(s2,i))`.

`_valEq` (runtime.js:1108):

```javascript
function(a, b) {
  if (a === b) return true;
  if (a == null || b == null) return a == b;
  if (typeof a !== 'object') return false;
  return _equals(a, b);
}
```

For single-character strings, `a === b` is the fast path and hits on
most iterations. But the function call overhead itself (~5ns per call)
adds up over 2.8M iterations = ~14ms per run.

### Fix: Emit `===` when both operands are known primitives

The JIT already detects boolean-producing expressions for `if` optimization.
Extend this to detect when `=` operands are provably primitive (numbers,
string chars) and emit `===` directly:

```javascript
// For (= (nth s1 j) (nth s2 i)) where s1/s2 are strings:
($.nth(s1, j) === $.nth(s2, i))
```

---

## Bottleneck #6: NonNumberToNumeric Coercions (loops — 1.5%)

V8 profile shows `NonNumberToNumeric` builtins consuming 1.5% of ticks in
loops. This suggests the JIT-generated code sometimes passes non-Number
values to arithmetic operators.

Likely cause: `_recurArgs[0]` returns an untyped value from the array.
V8 can't prove it's always a number, so it inserts type guards.

**Fix**: Eliminating the recurArgs array (Bottleneck #3) fixes this too.

---

## Impact Estimates

| Fix                        | fibonacci  | loops      | levenshtein |
| -------------------------- | ---------- | ---------- | ----------- |
| #1 Direct closure binding  | **1.5–2x** | —          | minor       |
| #2 Eliminate IIFEs         | 1.1x       | **1.5–2x** | **1.3–2x**  |
| #3 Eliminate recur arrays  | —          | **2–4x**   | minor       |
| #4 Intrinsify nth/charAt   | —          | —          | **1.5–2x**  |
| #5 Emit === for primitives | —          | —          | 1.1x        |
| **Combined**               | **~2x**    | **~4–8x**  | **~3–4x**   |

### Projected numbers after fixes

| Benchmark   | Current  | Projected | Python   | Ruby    |
| ----------- | -------- | --------- | -------- | ------- |
| fibonacci   | 3,247ms  | ~1,600ms  | 2,508ms  | 2,142ms |
| loops       | 36,373ms | ~5,000ms  | 4,783ms  | 5,463ms |
| levenshtein | 36,005ms | ~10,000ms | 10,572ms | 5,690ms |

With all fixes applied, ValueScript would be **competitive with Python/Ruby**
on all three benchmarks — and faster than Python on loops.

---

## Implementation Priority

1. **Eliminate recur array allocation** — highest ROI, isolated change in
   `emitRecur` + `emitLoop`. Estimated: 2 hours.

2. **Replace IIFE let/do with comma expressions** — high ROI, touches
   `emitLet` + `emitDo`. Need to verify slot numbering prevents collisions.
   Estimated: 4 hours.

3. **Direct closure binding for defn self-recursion** — medium ROI, touches
   `emitFn` + `emitSymRef`. Named function expressions are well-supported
   in V8. Estimated: 2 hours.

4. **Replace namespace Proxy with plain object** — high ROI but broader
   blast radius. Affects all namespace operations. Estimated: 8 hours.

5. **Intrinsify nth for strings** — medium ROI, localized to
   `_tryEmitIntrinsic`. Estimated: 1 hour.

Total: ~17 hours for 4–8x improvement on compute benchmarks.
