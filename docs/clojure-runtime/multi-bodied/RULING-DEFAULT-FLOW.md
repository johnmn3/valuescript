# Operator intent — the default flow is the JVM body

Operator, 2026-11-09 ~19:10 ET, given to the buildout lane with its
charter. Recorded by the buildout lane. This is a delta to
`../MULTI-BODY-PLAN.md` and `IMPL-PLAN.md`; where it conflicts with
either, it wins.

## The words, verbatim

> The idea here is that, through javabox, we'll make the :jvm (or
> whatever) the default flow through cohost. And `#?(:vs ...` will
> take you to the raw vs host hosting the javabox. But going with
> `#?(:lpy ...` will send it to the basilisp runtime.

## What it says

1. **The default body is the JVM body on JavaBox.** Code with no
   reader conditional, and the `:jvm` branch, run on the JavaBox JVM
   with stock JVM Clojure. The plan of record had the VS body as the
   top level ("build on `:vs`"); that is replaced.
2. **`#?(:vs …)` reaches the host itself.** The VS host is the
   program that hosts the JavaBox. A `:vs` branch is evaluated by
   that host, not by the JVM inside it.
3. **`#?(:lpy …)` reaches the basilisp body.** A separate runtime,
   called across the body boundary.

## What it changes in the plan

- **Phase 3 (resolver lowering) is re-pointed.** The resolver that
  lowers another body's branch to a `cohost.bodies/call` runs on the
  JVM body, and its targets are `:vs` (the host it lives in) and
  `:lpy` / `:lg` (bodies outside it). The demo reads: run on the
  default JVM flow, branch to `:vs` and `:lpy`, same domain, digests
  equal.
- **Route 1's host is the VS host.** Today's Route 1 host is a Node
  program (`multi-bodied/route1/host.mjs`) with a ClojureScript
  participant as the second body. Under this intent the second body
  in the host is VS, and the host is the VS host.
- **IMPL-PLAN §6 "the Route 1 body's seat key" is answered:** the
  JavaBox body takes the default key (`:jvm`).
- **`:lpy` from the JVM body is a two-topology call.** The JavaBox
  body's region is a window in the host's memory; a native basilisp
  process cannot map it. Either the host serves the region to the
  basilisp process, or the basilisp body shares a file domain with a
  body that can (Route 2's shape). Which one is design work, below.

## What is not settled by the words, and is measured or owed

- **What "the raw vs host" is, concretely.** JavaBox is an
  Emscripten build: 98 function imports supplied by its JavaScript
  glue, plus one shared memory (JAVABOX-NODE-PROBE.md). A VS host
  running under Node can co-reside with it in one process today. A
  VS host under wasmtime cannot instantiate it without those 98
  imports implemented natively; that has not been measured or priced.
- **The thread wall now sits under the default flow.** On JavaBox,
  `Thread.start()` returns and the runnable never runs
  (JAVABOX-NODE-PROBE.md). With the JVM body as the default,
  `future`, `agent`, `pmap` and anything else that starts a thread
  would stall silently on the default path. This was a named cost of
  a side body; it is now a property of the main one.
- **Memory ceiling.** One 256→512 MB shared memory holds the JVM
  heap (123 MB as deployed), the 75.6 MB image and the domain.

The lane builds toward this intent and reports these three with
measurements; it does not decide them.

---

## Operator intent, 2026-11-09 ~22:10 ET — one cohost, many runtimes

Given to the buildout lane while it was booting cohost inside the
JavaBox hosts. Verbatim:

> Yeah, cohost on java goes near 1.1x stock java. So we should be
> able to run clojure/cohost/clojure/javabox/wasm, and just use the
> cohost reference jvm target for the javabox example.
>
> I also want to explore ways to make that go faster... That's stupid
> slow. We should have a pre-compile precache step.

> Well... All the sister runtimes will have their cohosts...
> And the main cohost will have its cohost runtime.
> And this jvm runtime will just be another sister runtime.
> And when the jvm is acting as the main runtime, it still has a
> cohost around it...
> But, one of the things we want to achieve with this... Make it a
> multi-hosted cohosted runtime...
> If somehow the code between all those runtime's could be the same
> cohost version and code, so that part is isomorphic between threads
> and procs and nodes.
> Especially in single threaded mode, when multiple runtimes must
> share the same thread, they might as well somehow be in the one
> cohost program, with shared cohost facilities between them, rather
> than separate instances in memory.

What it says, as the lane reads it:

1. **Every runtime wears cohost.** Each sister runtime has a cohost
   around it; the main runtime has one too; the JVM is one more
   sister, and when it is the main runtime it is still inside a
   cohost. The JavaBox example uses cohost's reference JVM target
   as it is.
2. **One cohost, the same everywhere.** The cohost layer is the same
   version and the same code on every runtime, so that the part of
   the system that is cohost behaves identically whether runtimes
   are threads of one process, separate processes, or separate
   machines.
3. **Sharing a thread means sharing a cohost.** When several
   runtimes must share one thread, they should live in one cohost
   program with shared cohost facilities, not as separate cohost
   instances each holding its own copy in memory.
4. **Start-up must get much faster**, with a pre-compile / pre-cache
   step.

Where the build stands against it (measured, STATUS bank 20): (1)
cohost's JVM target boots and passes its battery inside a JavaBox
host; (4) a pre-compile step exists and cut time-to-ready about
4.5x. (2) and (3) are not built: today each host loads its own copy
of cohost from its own jar into its own JVM, and nothing shares
cohost facilities across runtimes on one thread.

---

## Operator intent, 2026-11-10 ~09:30 ET — jolt as a sister body under VS; its JVM serves the `:clj` branch

Given to the buildout lane after TeaVM Stage 1 (TEAVM-STAGE1.md) and
while jolt-on-wasm and champaca were being measured. Verbatim:

> Okay that's pretty awesome... We'll probably go with that.
>
> But we want to compare the perf of that with a version of jolt
> targeting wasm with champaca built in.

> We already have a cohost jolt target

> We'll want to bring in jolt under valuescript in wasm, as a sister
> backend in the multibody setup in VS. But the JVM impl in the jolt
> sister backend will be the `:clj` branch of the cljc flow from the
> head.

What it says, as the lane reads it:

1. **The head is stock `clojure/core.clj`** — that is what cohost is:
   the same core, booted on every runtime. **VS is the neck**: the host
   that runs cohost itself. (Corrected by the operator, 2026-11-10
   ~09:40 ET, verbatim: "Clojure core.clj is the head. That's the thing
   about cohost. You could say VS is the neck in this version, hosting
   the cohost itself. But the head is core.clj". The lane had first
   written "VS is the head".)
2. **jolt joins as a sister body, in wasm, under VS** — through
   cohost's existing jolt target.
3. **The jolt body carries a JVM implementation (champaca, a JVM
   bytecode runtime inside jolt), and that JVM serves the `#?(:clj …)`
   branches of the cljc flow.** So a `:clj` branch no longer needs a
   separate JVM body: it runs on the JVM inside the jolt sister.
4. **TeaVM stays the measured candidate it was** ("we'll probably go
   with that"); jolt + champaca in wasm is to be compared against it
   on the same benchmark before the choice is final.

Owed by the lane, measured: the comparison (TeaVM vs jolt native vs
jolt in wasm vs champaca running the JVM build of the same program),
and whether champaca can run inside the wasm jolt at all (it compiles
translated bytecode with Chez's `eval` at run time and reads the JDK's
`lib/modules`).
