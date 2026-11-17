# TeaVM-in-TeaVM — run-time class experiments E1 and E2 (2026-11-10)

Two experiments from TEAVM-PLAN.md Stage 2, run by subagents on this box; each claim tagged by its author. Working files: /home/user/w/teavm-e/ on the box that ran them.

---

## E1

KEY e1 — report. Work dir: /home/user/w/teavm-e/e1/ (wtypes.py and closure.py parse the type section; run/bench.mjs times the playground compiler; jvm/ holds a JVM driver comparing SIMPLE and ADVANCED; logs bench.log, bench2.log, jvm/jvm.log; generated modules in out/). Box: 4 cores. The tvm1 build was running at the same time, so all timings are on a shared box.

VERDICT on the kill criterion:
- **Type groups do not kill it.** The rec group holding Object is 37 types / 440 bytes in the Clojure build, not thousands.
- **Compile time does kill per-fn TeaVM-in-TeaVM as it ships.** A warm one-class TeaVM compile takes about 0.62–0.87 s in wasm, with a median of about 0.67 s. That is under a second per compile, but per class.
- **The cost is whole-program work, not the class.** A trivial hello and a one-class AbstractList subclass cost the same: TeaVM re-analyses and re-emits the reachable classlib every time.
- **Scale:** for N fn classes it is about 0.67 s × N. For clojure.core-sized code, with thousands of fn classes, that is many minutes, against the microseconds the late-link step itself costs (24 µs per module in the prior wasm-linking work).
- **Fix needed:** emitting only the new class's delta against a frozen base (a TeaVM fork). That was already the fallback the teavm-internals report named.

## (A) Type-group sizes

Method: my own parser of the type section and the name section's type-names subsection (wtypes.py). Note: wasminfo.py's "count=4129" is the number of rec groups, not the number of types. Objects were identified by name and checked by structure: Object is the root struct whose field 0 refs VT<java.lang.Object>, and that struct's field 0 refs the class-info struct. All ran it.

| | clj-gc-stubbed/classes.wasm (TeaVM 0.14.1, 2,271,875 B) | hello-wasm-gc/classes.wasm (0.14.1, 36,244 B) |
|---|---|---|
| Types | 4,529 (3,384 func, 1,126 struct, 19 array) | 197 (140 func, 50 struct, 7 array) |
| Type section size | 89,385 B | 1,898 B |
| Rec groups | 4,129 | 174 |
| Group-size histogram (size:count) | 1:4049, 2:45, 3:9, 4:9, 5:5, 6:3, 9:2, 13:2, 19:1, 28:1, 34:1, 37:1, 122:1 | 1:170, 2:1, 4:1, 9:1, 12:1 |
| Group holding Object, VT<java.lang.Object> and org.teavm.runtime.reflect.ClassInfo | all three in one group: 37 types (15 struct, 15 func, 7 array), 440 B | all three in one group: 12 types, 157 B |
| Object's transitive type closure (groups it references) | 3 groups, 39 types, 446 B | 2 groups, 13 types, 160 B |
| Object's direct subtypes | 306 | 23 |

- **Biggest group in the Clojure build (ran it):** 122 types / 1,222 B. Its members are clojure.lang.AFn, java.lang.Number, AbstractCollection, Numbers$LongOps, Compiler$BodyExpr$Parser, OutputStream, Reference and so on. These look like structurally identical structs that the "nominal" grouping forces together; that reading is mine, not checked.
- **What a late fn module would actually redeclare (ran it, closure.py)** — the transitive closure of the classes it touches:

| Class | Closure (groups / types / bytes) |
|---|---|
| clojure.lang.AFunction struct (own group: 34 types) | 5 / 195 / 2,010 B |
| RestFn | 6 / 196 / 2,021 B |
| VT<clojure.lang.AFn> | 39 / 196 / 3,405 B |
| VT<PersistentVector> | 57 / 215 / 4,724 B |
| VT<IFn> | 32 / 68 / 1,428 B |

So a typical fn module carries about 2–5 KB of redeclared types. That is cheap.
- **Threat: the group layout is not stable across builds (ran it).** The playground compiler's own outputs use a newer TeaVM. Its Object group has 8 types / 107 B, and its class info is java.lang.Class, not reflect.ClassInfo. The 0.14.1 hello has 12 types and the Clojure build has 37. Group membership depends on the whole program, so a late module must be generated against the exact base build's type section. Nothing in TeaVM does that today (read in TEAVM-SPIKE-REPORTS.md, teavm-internals section).

## (B) Compile time in wasm

- **Setup (ran it):** the playground compiler.wasm from teavm-internals/dl/ under node v22.23.4, flag --max-old-space-size=2048, one compiler instance, compiles run back to back.
- **One-time costs (ran it):** load compiler.wasm 195–272 ms; createCompiler 5 ms; setSdk + setTeaVMClasslib 159–172 ms.
- **Classes compiled:**
  - hello: `class Main { main → println("hello") }`
  - sub: `class Main extends java.util.AbstractList<String>`, overriding get and size, with a main
- **Optimisation level:** ADVANCED. The compiler's JS API has no level option. Compiler.java never calls setOptimizationLevel, and TeaVMBootstrapCompiler defaults to ADVANCED (read in teavm-javac/compiler/.../Compiler.java lines 235–264 and TeaVMBootstrapCompiler.java line 77). Defaults otherwise: strict=true, obfuscated=true, async=true.

| Step | Cold (first compile) | Warm, same instance (ran it, bench2.log) |
|---|---|---|
| javac, hello | 61 / 89 ms (two runs) | 7–16 ms |
| javac, sub | — | 18–42 ms |
| TeaVM generateWebAssembly, hello | 845 / 1,061 ms | 11 runs: min 624, median 668, max 767 ms |
| TeaVM generateWebAssembly, sub | — | 630, 650, 758, 872 ms; bench.log also 777, 937, 853 ms |

- **No steady-state speedup:** warm runs settle about 25–35% below cold (median 668 ms vs 845/1,061 ms) and then stay flat.
- **Output size (ran it):** hello app.wasm is 14,906 B; sub is 17,954 B. Each is a complete standalone program with its own classlib copy, and both ran correctly ("hello", "x2"). Loading them took 1.4–26 ms.
- **The generated module's interface (ran it), identical for hello and sub:**
  - 17 imports, all JS runtime glue: teavmJso.{createClass, getProperty, defineFunction, defineStaticMethod, unwrapInt, wrapInt, unwrapJavaObject, wrapObject, javaObjectToJS, createFunction1, callFunction1, isPrimitive, isUndefined, stringBuiltinsSupported}, teavmConsole.putcharStdout, teavm.takeStackTrace, teavm.decorateException.
  - 9 exports: teavm.js.{wrapException, extractException, throwException}, teavm.jso.createWrapper, teavm.{getJsException, setJsException}, teavm.javaException (tag), main (global), teavm.memory (memory).
  - It imports nothing from any base program and exports no types, functions or vtables for linking.
- **SIMPLE level:** I could not run it in wasm without rebuilding compiler.wasm (a fork of teavm-javac). I did not do that: it is a heavy Gradle build and tvm1 needs the memory.
  - Stand-in (ran it): the same hello on the JVM with TeaVM 0.14.1, -Xmx2g, one shared PreOptimizingClassHolderSource, alternating levels, 20 builds (jvm/jvm.log).
  - Cold ADVANCED: 2,611 ms.
  - Warm ADVANCED: 160–476 ms, typically about 190 ms; output 11,156 B.
  - Warm SIMPLE: 108–541 ms, typically 130–220 ms; output 15,501 B.
  - So SIMPLE saves about 20–35%, and the JVM is about 3–4× faster than the wasm build.
  - Inference, unverified: SIMPLE in wasm would land around 0.45–0.55 s per class. That is still hundreds of milliseconds of whole-program work per class.

## Kill criterion, settled
- **Object's group: passes.** It is 37 types / 440 B; a fn module's full closure is about 200 types / 2–5 KB. "Thousands of types" does not happen; the largest group anywhere is 122 types.
- **Warm compile: fails on scaling, not on the letter.** About 0.67 s median is not "seconds" (0.62–0.87 s, about 0.5 s projected at SIMPLE), but it is roughly 25,000× the 24 µs per-module link cost.
  - Clojure loads thousands of fn classes, so per-fn compiles through this path add up to minutes.
  - The time is spent on whole-program dependency analysis and emitting the classlib again: the class body does not matter (hello ≈ sub), and the output is a self-contained program.
  - Per-fn TeaVM-in-TeaVM as it ships is dead. What survives is a fork mode: one long-lived compiler with the base's analysis frozen, emitting only the new class plus the base's type section, imports instead of a classlib copy, and no re-analysis.
  - The cost of that mode is unmeasured. The JVM's 108–190 ms for a whole hello program is an upper bound for such a delta compile on the JVM, not for wasm.

---

## E2

KEY e2: does a late-linked subclass pass instanceof and interface dispatch in TeaVM's Wasm GC output?

Short answer: yes, with one condition. In a SIMPLE (-O 1) build of TeaVM 0.14.1, a hand-written late module defining `class B extends A` linked into the running instance under node 22.23.4.
- Virtual calls and interface calls reach B's overrides.
- `instanceof <class>` passes, because TeaVM emits plain wasm `ref.test` for classes.
- Only `instanceof <interface>`, plus the reflective `Class.isInstance` / `isAssignableFrom`, use tag ranges. Those fail for B unless B's class-info reuses A's tag. With the tag reused they all pass, and `getName` and class equality still work.

At -O 2 (ADVANCED), interface dispatch to B is lost: `callF` is devirtualised to the constant 10.

All work is in /home/user/w/teavm-e/e2/.

## 1. Build
- **Source** (/home/user/w/teavm-e/e2/src/e2/): `I`, `Base`, `A`, and `Main`. Main's static methods carry `@org.teavm.interop.Export(name=...)`: isI, isA, isBase, callF, callG, castA, newA, newBase, className, sameClass, classEq, assignable, iAssignable, aIsInstance, str.
  - Ran it: Export works for the wasm-gc target in 0.14.1. Each method becomes a raw wasm export, so `teavm.instance.exports.isA` etc. take and return GC refs.
  - Read in teavm HEAD WasmGCExportDependencyListener.java / WasmGCMethodGenerator.java:230: `@Export` methods are linked as used and given an export name.
- **Command:** `java -Xmx2g -cp "smoke/lib/*:classes" org.teavm.cli.TeaVMRunner -t wasm-gc -O {1,2} -d out-O{1,2} e2.Main`. The CLI exposes only `-O 1..3`.
  - Ran it: -O 1 took 3.4 s and produced a 39,980 B module; -O 2 took 3.6 s and produced 27,063 B.
  - Inference, not checked in the CLI source: -O 1 = SIMPLE and -O 2 = ADVANCED. The behaviour below (devirtualisation only at -O 2) fits that.

## 2. Disassembly (binaryen wasm-dis; ran it; read in out-O1/classes.wat and out-O2/classes.wat)
- **isA:** `(ref.test (ref $e2.A) x)`. This is native wasm subtyping, not a tag check.
  - Read in teavm HEAD WasmCodeGenerator.java:1730 `canCastNatively`: every non-interface class uses `ref.test`/`ref.cast`, and so do primitive arrays and `Object[]`.
  - Interfaces and other reference arrays (e.g. `IFn[]`) go through `<T>@isSupertypes(classInfo)`.
- **isI:** loads `obj.vt.class` (the ClassInfo), then calls `$e2.I@isSupertypes`. That function tests the ClassInfo `$tag` field against hard-coded ranges, `tag < 32 → 0; tag >= 34 → 0; else 1`. Tag(A) is 32 at -O 1 and 84 at -O 2.
  - Ran it: in the -O 1 build, `ClassInfo.$tag` is read only by `I@isSupertypes` and the three `teavm@fill*Class` init functions.
- **callG:** `call_ref` on `(struct.get $VT<e2.Base> $g (ref.cast (ref $VT<e2.Base>) obj.vt))`.
- **callF at -O 1:** `call_ref` on `struct.get $VT<e2.I> $f` after `ref.cast (ref $VT<e2.I>)`. The receiver is cast to `$e2.Base`. The interface is folded into the class vtable chain: `VT<Object>` → `VT<e2.Base>(+g)` → `VT<e2.I>(+f)` → `VT<e2.A>`. There are no itables, as teavm-internals reported.
- **callF at -O 2:** the body is just `(i32.const 10)`. Devirtualised and inlined, with no dispatch at all.
- **Type layout:**
  - At -O 1 there are 4 rec groups (14, 10, 4 and 2 members) plus 176 singleton types.
  - `$java.lang.Object`, `$java.lang.Class`, `ClassInfo`, `VT<java.lang.Object>` and `String` sit in the 14-member group.
  - `$e2.A`, `$VT<e2.A>` and `$VT<e2.I>` are singletons declared `sub` (open, not final).
- **TeaVM defect at -O 2 (ran it):** `castA(new A())`, i.e. `((A)o).f()` through `VT<e2.A>.$f`, traps "dereferencing a null pointer" on a real A.
  - `$e2.A@vt` is `struct.new_default` and `$f` is never set.
  - A::f was dropped because the only other call site was devirtualised.

## 3. Late module (ran it)
- **Generator:** /home/user/w/teavm-e/e2/gen/mklate.py.
  - It copies the base's whole type section verbatim from the wasm-dis output, so it reproduces the same rec groups rather than retyping them.
  - It then appends `$e2.B (sub $e2.A ...)` and `$VT<e2.B> (sub $VT<e2.A> ...)`. Field and function types are derived from the `VT<e2.A>` line.
  - It adds `B.f` (returns 20) and `B.g` (returns 3).
  - `defineB(tag)` builds B's ClassInfo with `struct.new`: fields are copied from A's ClassInfo, which is reached via `newA().vt.class`. The new name String "e2.B" is built in wasm. The vtable is built from A's slots, with g and f replaced by B's funcs, then `ClassInfo.vtable` is patched.
  - `newB()` returns `struct.new $e2.B`. A variant, `newBasA()`, puts B's vtable in a plain `$e2.A` struct.
- **Assembly:** `wasm-as --enable-gc --enable-reference-types --enable-bulk-memory --enable-mutable-globals --enable-exception-handling`. binaryen emits only the rec groups the module uses, giving 42 types.
- **Result:** late-O1.wasm is 765 B and late-O2.wasm 677 B. Compile plus instantiate took 0.26–0.50 ms in node. The only import is base `newA`. It linked with no type mismatch.
- **Runner:** /home/user/w/teavm-e/e2/gen/run.js. Logs: run-O1.log, run-O2.log.

## 4. Results vs. expectation (ran it)

-O 1 (SIMPLE), B as a struct subtype of A. Columns are B's tag.

| check | expected | tag 100000 (outside ranges) | tag 32 (= A's tag) |
|---|---|---|---|
| callF (interface) | 20 | 20 | 20 |
| callG (virtual) | 3 | 3 | 3 |
| castA → f | 20 | 20 | 20 |
| isA (class instanceof) | false | **1** (ref.test passes) | 1 |
| isBase | – | 1 | 1 |
| isI (interface instanceof) | false | 0 | **1** |
| `A.class.isInstance(b)` | – | **0** (disagrees with instanceof) | 1 |
| `A.class.isAssignableFrom(B)` | – | 0 | 1 |
| `I.class.isAssignableFrom(B)` | – | 0 | 1 |
| getClass().getName() | – | "e2.B" | "e2.B" |
| getSimpleName | – | "B" | "B" |
| b.getClass() == a.getClass(), equals | – | 0, 0 | 0, 0 (correct) |

- **Expectation wrong for isA:** "isA false" was mistaken. Class instanceof never looks at tags.
- **Reflective checks use tags even for classes.** With an outside tag, `A.class.isInstance(b)` = 0 while `b instanceof A` = 1. That is an inconsistency inside the base.
- **Effects of a duplicated tag** in this program:
  - None visible: getName, Class identity and equals all work, because they key on the ClassInfo / Class object, not the tag.
  - What does break: `B.class.isAssignableFrom(A.class)` returns 1, which is wrong. The B ClassInfo copied A's `isSuperTypeOf` funcref. A proper B would need its own function, or a range that is just [tagB, tagB+1), and with an aliased tag no such range exists.
  - Inference: anything else keyed on the tag (TeaVM's `fill*Class` init, any tag-indexed table) would treat A and B as the same class.
- **Variant with no new struct type** (B's vtable in a plain `$e2.A` struct): results identical in every column.
- **-O 2 (ADVANCED):** callF returns **10** for B, and for a plain Base too, since there is no cast either. The interface call is devirtualised away. callG is 3 and castA_f is 20 (that path stays virtual). isA, isI and the tag behaviour are the same as at -O 1. So the base must be built SIMPLE, or with `addVirtualMethods(m->true)` (teavm-internals report).

## 5. Sizing for Clojure

**The interface set (javap of clojure-1.12.0.jar, ran it):**
- `AFunction extends AFn implements IObj, Comparator, Fn, Serializable`
- `AFn implements IFn`
- `IFn extends Callable, Runnable`
- `IObj extends IMeta`
- `RestFn extends AFunction`

So a plain fn object answers to 8 interfaces (IFn, Callable, Runnable, IObj, IMeta, Comparator, Fn, Serializable) and 3–4 classes (Object, AFn, AFunction, RestFn).

**Inference from the facts above:**
- The class checks need nothing: they are `ref.test`, and a late struct subtype passes them.
- The 8 interface checks are tag-range tests.

**The stubbed Clojure hello base** (/home/user/w/teavm-spike/smoke/out2/clj-gc-stubbed/classes.wasm; ran it, from wasm-dis output):
- 360 `ref.test` and 169 `@isSupertypes` call sites in total.
- Biggest users: ISeq 16, IPersistentVector 15, IPersistentMap 12, IPersistentCollection 11, IObj 8, IMeta 2.
- There are no `IFn@isSupertypes` call sites in that build, though the function exists. clojure.core is not in that build, so the count will grow.
- The type layout:
  - Rec groups: 79 groups (the largest are 122, 37 and 34 members) plus 3,927 singleton types.
  - The 37-member group holds `ClassInfo` and `VT<Object>`.
  - `AFn` sits in a 122-member group and `AFunction` in a 34-member group. These are TeaVM's grouping of structurally identical structs, so a late fn class must redeclare at least those three groups, about 190 types.
  - AFunction and RestFn have no vtable struct of their own; they share `VT<AFn>` (73 fields).

**Is tag aliasing a viable rescue for plain fn classes?** Yes, as inference supported by the ran-it toy:
- A compiled fn class that only extends AFunction or RestFn and implements nothing new has exactly the interface set of its base class.
- Giving its ClassInfo the tag of AFunction (or RestFn) makes every interface `instanceof` answer correctly.
- `ref.test` handles the class checks.
- getName and Class equality keep working.

What remains wrong:
- `X.class.isAssignableFrom` with the new class as the target.
- Anything keyed on the tag.
- Two late classes that alias the same tag are indistinguishable to tag-based reflective checks. They remain distinct for `ref.test`, as long as their struct types are not canonically identical.
- General knowledge, unverified: two late modules that each declare an identical singleton `(sub $AFunction (struct ...same fields))` get the same canonical type, so `ref.test` could not tell those apart either. They would need distinct rec-group branding, which is what TeaVM's nominal grouping does.
- Also general knowledge, unverified: a fn with primitive type hints implements `IFn$LO`-style interfaces, which is a new combination, so aliasing does not cover it.

**Why it cannot work for deftype, reify or proxy:**
- They implement new interface combinations, often interfaces or protocols defined at run time.
- No existing tag lies in the right intersection of ranges, and a new interface has no `@isSupertypes` function and no ranges in the base at all.
- Their methods also need vtable slots. TeaVM folds interfaces into a single-inheritance vtable chain decided by the whole program (`VT<e2.I>` sits between `VT<Base>` and `VT<A>` here), so a new interface has no slot position that base code would ever `call_ref` through.

The fix for those cases is a change to the base build, inference only: interface instanceof done as a runtime lookup (per-ClassInfo interface set) instead of baked ranges, and interface dispatch done by itable or method-id lookup like the C incremental mode does. That means a TeaVM fork.

## Files
- /home/user/w/teavm-e/e2/src/e2/*.java
- /home/user/w/teavm-e/e2/out-O1/classes.{wasm,wat}
- /home/user/w/teavm-e/e2/out-O2/classes.{wasm,wat}
- /home/user/w/teavm-e/e2/gen/mklate.py
- /home/user/w/teavm-e/e2/gen/run.js
- /home/user/w/teavm-e/e2/late-O1.{wat,wasm}
- /home/user/w/teavm-e/e2/late-O2.{wat,wasm}
- /home/user/w/teavm-e/e2/run-O1.log
- /home/user/w/teavm-e/e2/run-O2.log
- /home/user/w/teavm-e/e2/build-O{1,2}.log
- /home/user/w/teavm-e/e2/clj.wat (disassembly of the smoke Clojure build)
