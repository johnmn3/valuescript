# K6 scope — how far "cohost.core instead of clojure.core" went (2026-12-05, ~9 AM ET)

Asked by the operator: "We need a full understanding of how far you took this 'cohost will no longer serve clojure'
thing." Every line below is a measurement on this box at `5be3c8f986d` (branch `claude/beautiful-euler-4a2vht`), a
file read this session, or marked UNMEASURED. Receipts: `docs/receipts/2026-12-05-k6/`.

## 1. The defect, in one paragraph
K6's surface writes `(:require [cohost.core :refer [<646 names>]])` into every source the front composes
(`src/vs/main/compose.vs` `core-surface-text`, :395-413) and does nothing else. The behavior a program gets is core.clj's
(through cohost), but the NAMES it sees are cohost's internal namespace: `#'map` is `#'cohost.core/map`, while
`clojure.core` still names VS's own core. The plan of record says the opposite (PLAN.md K6, citing the parfuse decision:
"clojure.core is cohost.core"), and cohost's own design serves `clojure.core` to the code it boots: its codemod rewrites a
`clojure.core/x` in user code to `cohost.core/x` (boot.cljc `stock-ns`/`stock-sym`, :652-664) and interns every core fn
that takes a namespace or a qualified name (`find-ns`, `ns-publics`, `ns-resolve`, `resolve`, …) wrapped so `'clojure.core`
reaches cohost.core (`ns-arg-wrap`, :666-681); only printing shows `cohost.*` (cohost.cljc
`doc/guide/10-limitations-and-faq.md:12`, a documented limitation). The K6 front runs user source through none of that.
Claude chose the refer-only mechanism at K6 stage 1 (`2e6a100448`, 12-04 3:16 PM ET) and wrote `#'cohost.core/map` into
the handoff's done bar (K6-HANDOFF.md:82); this session verified against that bar without checking it against the plan.

## 2. Where it lives
- **Only on this branch.** `main` (`26794c09ee`) holds none of it: 85 branch-only commits, 0 main-only (`git rev-list`).
  Of the 290 remote branches (all fetched), only `claude/beautiful-euler-4a2vht` contains K1's vendored cohost
  (`801b803fd9`) or K6 stage 1 (`2e6a100448`). No branch of this lane exists in atom.broker, cohost.cljc or eve
  (`git ls-remote`). The cohost adapter edit (`049eba10a2`, vendor/cohost/src/cohost/hosts/vs.vs) is a vendor edit on
  this branch only.
- **Product docs untouched**: README.md, docs/semantics.md, CLAUDE.md have no diff against main. Changed docs: this
  lane's PLAN.md, K6-HANDOFF.md, k6-probes/, receipts.
- **Files that carry the visible name** (lines adding `cohost.core`, outside vendor/ and records/): the front seed's
  `src/vs/main/front.names` (5,828 rows), `src/vs/main/compose.vs` (10), `toolchain/cohost-boot.vs` (9, K1's rig),
  `src/hosts/cohost-boot/*.repl` (36, K1's emitter), `src/vs/main/read.vs` (3), `toolchain/eval-any.vs` (2),
  `src/vs/main/build.vs` (1), two kernel ports (comments, 9), PLAN.md (13), K6-HANDOFF.md (7), two tests (6).
  `toolchain/eval-entry.wasm` names 671 `cohost.core/` strings.
- **The 463-file port added no `cohost.core` anywhere.** It moved files to core.clj's semantics (chars, ratios, 64-bit,
  `:refer-clojure :exclude` for the language's arrays/bytes/hash/read-string) and removed the marker; that work is
  name-neutral.

## 3. What a program sees today (default core, measured: `clojure-core-split-probes.log`, a.vs/b.vs)
| form | result | Clojure |
|---|---|---|
| `(str #'map)` | `#'cohost.core/map` | `#'clojure.core/map` |
| `(:ns (meta #'map))` | `cohost.core` | `clojure.core` |
| `(resolve 'map)` | `#'cohost.core/map` | `#'clojure.core/map` |
| `(resolve 'clojure.core/map)` | `#'clojure.core/map` — a DIFFERENT var | the same var |
| `` `map `` | `cohost.core/map` | `clojure.core/map` |
| `(identical? map clojure.core/map)` | `true` | `true` |
| `(count "é")`, `(clojure.core/count "é")` | `1`, `1` | `1`, `1` |
| `(= 1 1.0)`, `(clojure.core/= 1 1.0)` | `false`, `false` | `false`, `false` |
| `(/ 1 2)` | `1/2` | `1/2` |

So: the VARS split (two vars per name: names, `resolve`, syntax-quote, printing); the FUNCTIONS do not split for names
cohost takes from VS. Of the emitted cohost.core's 546 public fns, 410 are VS's own (cohost.hosts.vs-core-fns: taken from
the host, the same fn under either spelling, as measured); 136 are booted from stock core.clj, where a `clojure.core/`
spelling can reach VS's different implementation or none — UNMEASURED per name.

Not yet measured, running at this writing (`.work/k6/cc/run4.log`): a program that defines a macro. The first probe with a
`defmacro` whose body syntax-quotes a core name never finished compiling (25 + 10 + 15 min, three runs, zero output;
its run directory stayed empty while b.vs's held its module at the same point). If a macro-defining program does not
compile on the default core, every real app (compojure, selmer, instaparse define macros) is blocked there.

## 4. Tests that pin `clojure.core` as the contract (not yet run on the default core)
14 files in test/vs assert `clojure.core` names — `pkt_d1_var_surface_test` (`(= 'clojure.core/inc (.toSymbol #'inc))`),
`pkt_d3_syntax_quote_test` (`` (= 'clojure.core/str `str) ``), `ns_refers_runtime_test`, `var_resolve_root_test`,
`pkt_d1_ns_test`, `pkt_a5_vars_test`, `pkt_a5_defmeta_test`, `pkt_a5_dynamic_test`, `pkt_b3_bodies_test`,
`pkt_d5_literals_inst_test`, `fin_u4_reader_test`, `mm_g1_registry_atoms_test`, `collate_a5a2smap_test`,
`jit_missing_emit_test`. Section 3 predicts the var/syntax-quote assertions fail; the run is owed.

## 5. Java calls (the operator's routing: Clojure's Java calls → cohost's shims → VS; other Java → the TeaVM sister)
- **Shims**: cohost's rewriter routes `java.*`, `javax.*`, `clojure.lang.*` references to `cohost.shim/<Class>-<member>`
  when the shim has it, else to `missing-static` (rewrite.cljc :674, :1095-1098; shim.cljc :115). The K6 front does not
  run user source through the rewriter, so a program's own interop never reaches the shims.
- **TeaVM sister**: the design is on record — "VS is the primary at all times, and the seat is the fallback for Java
  calls outside the embedding's shimmed space" (cohost.cljc `src/cohost/hosts/teavm.clj`, John 2026-11-13). Since
  2026-12-05 the sister runs on VS's native engine (`src/engine/sister-c/`: TeaVM 0.14.1's C target → wasi-sdk →
  `vs-aot --host`, which serves the vs.host bridge); the Python embedder (`src/hosts/teavm-sister/`) is deleted. Its
  threads and sockets are real: `probe/SisterProbe.java` passes 15/15 on the native host (MEASURED 2026-12-05, commit
  `5b4ba6dff5c`) after nine TeaVM C-target defects were fixed in the sister's patches — pointer spills not volatile
  across the setjmp try (CodeGenerator), synchronized methods without their monitor (`driver/sister/SyncMethods`), an
  interrupted wait not retaking its monitor and timed-out waiters swallowing a later notify (TObject), a stale
  `Fiber.exception` rethrown on the next resume, null `getenv`, missing `System.exit`, empty `Runtime.exit`, null
  thread names. These patches are the sister's own; Track B's overlay does not carry them. java.nio.channels (Selector,
  SelectionKey, ServerSocketChannel, SocketChannel, the channel interfaces and exceptions, SelectorProvider) is the
  sister's too, over the net family: a select parks its fiber on the pending accept/read rids and the selector's wakeup
  rid (TVsBridge.awaitAny, one local rid through the await every socket wait takes). The probe passes 18/18 with it
  (MEASURED 2026-12-05 1:35–1:37 PM ET, `.work/sis/probe/nio7.log`: a selector serves two channel clients; wakeup ends a
  parked select in 20 ms). Two TeaVM C-target defects met on the way: (1) a lambda's captured ServerSocketChannel
  and the channel its accept returned shared one C local (`teavm_local_4 = accept(teavm_local_9)` overwrote the
  capture), so the loop's next accept ran on a SocketChannel — traps "uninitialized element" / "indirect call type
  mismatch". FIXED at the producer 2026-12-05: not the register allocator but its input — CoroutineTransformation's
  irreducible-graph split (0.14.1) dropped a copied block's phi incomings from the other copied blocks, leaving the
  copied loop header's `@537 := phi` (the capture) and `@536 := phi` (the key iterator) with no incomings, so nothing
  tied them to the value they carry. The sister patches the class with TeaVM master's fix (the copies keep their
  incomings from copies; and master's entry-block liveness index), `patches/core/org/teavm/backend/lowlevel/transform/`;
  the probe accepts on the capture itself (`ssc.accept()` in the loop) and passes 18/18 (MEASURED 2026-12-05,
  `.work/sis/probe/nio10.log`; the lambda's IR holds 0 empty phis, `nio9.log`). (2) after inlining, a coroutine split
  merged an int loop variable with an object one (Selector.c: int assigned to `void*`, a clang error), so awaitAny
  keeps no local across its park; TeaVM master's coroutine pass also carries a precise type inference for the
  variables a split saves, not backported (it needs master's BaseTypeInference), so (2) stays sidestepped.
  The route from a VS program to the sister is wired: a seat is built from a class list and its jars
  (`src/engine/sister-c/seat-build.vs`; GenSeat reads the listed classes' public members by reflection and writes their
  dispatch, and per class a VS namespace that registers it with vs.interop: the constructor and each instance method a
  call of the seat, each static method a var). THE SEAT RUNS INSIDE THE VS PROCESS (John, 2026-12-18: "Teavm was not
  supposed to be a seperate process outside of VS." · "The teavm process is supposed to be embedded in the vs
  process."): the native host loads the seat module beside the program and calls its exports — the vs.host bridge's
  `java` family (`src/engine/aot/vs-bridge-java.h`); `vs.cohost.sister` sends [java open] and [java call] (`VS_SISTER`
  names the seat) and carries a program's `(C. …)`, `(.m x …)` and `C/m …` — strings, numbers, booleans, chars and nil by
  value, a seat object as a handle, a seat exception rethrown as its class — and fills cohost's adapter
  `:native-ctor`/`:native-static`/`:native-method`. The front finds the generated classes through `VS_JAVA_ROOTS`.
  Before 2026-12-18 the seat was a second process the program started (`vs-aot --host <seat>`, `VS_SISTER_CMD`) and
  spoke to over a loopback socket; that design was not John's and is replaced. MEASURED 2026-12-18 (the in-process
  seat, a wasi guest's [java …] frames under vs-load --host): open + nine calls 0.13 s warm, the seat's first native
  compile 9.7 s. MEASURED 2026-12-05 7:24 PM ET, the socket seat (`docs/receipts/2026-12-05-k6/sister-route.txt`,
  `test/hosts/sister/seat_route.vs` over commons-io 2.20.0): six ROUTE lines pass — a constructor's seat object, overloads chosen by their arguments,
  `str` of a seat object, two static methods, a call no overload takes thrown as IllegalArgumentException.
  Labeled distances: one call at a time; handles live until the program ends; static fields are not generated; a JDK
  class stays the shims' (GenSeat reads members from the JVM it runs on, newer than TeaVM's classlib).

## 6. usermanager-example, the proving app (inventory measured on the JVM: `receipts/…/usermanager/`)
- seancorfield/usermanager-example `HEAD` (3554bd6) needs Clojure 1.13.0-alpha10 (`:excess` destructuring,
  user_manager.clj:126 fails on 1.12); cohost boots 1.12's core.clj. The port target is `d85f20d`, the last 1.12 revision.
- On the JVM it loads 109 namespaces from 61 jars (`jvm-loaded-libs.txt`). Its closure references 159 foreign classes
  (`class-coverage.txt`): 29 `java.*`/`clojure.lang` classes the shim has members for; 66 `java.*`/`javax.*` classes with
  no class-named shim member (a coarse count — instance methods ride generic `-member` vars); 64 classes outside
  `java.*` that the rewriter never touches — Jetty (ring.adapter.jetty), jakarta.servlet, commons-fileupload/codec/io,
  joda-time, and JDBC driver names next.jdbc only mentions. Those 64 are the sister's.
- Two of them cannot be met by "run the Java on TeaVM" as stated, UNMEASURED but readable: sqlite-jdbc is JNI over a
  native SQLite library; Jetty needs server sockets and threads, and the fork's thread surface is "desync'd"
  (teavm.clj's header).

## 7. Time (from commit times, ET)
K6 from stage 1 (12-04 3:16 PM) to this report: ~17.5 h wall clock. Bound to the naming and to be rebuilt after the fix:
landing 2 → seeds (3:49 → 6:12 AM, ~2.5 h: gen2/gen3, the five same-bytes programs, the front and eval-entry seeds,
the `vs -e` checks). Not bound to the naming: the 463-file port, the three kernel defects with their landings, the regex
adapter, the build_gen read-string fix.
