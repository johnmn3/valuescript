# Release plan — ValueScript as a product (R0)

John's campaign order, 2026-11-30 9:19 AM ET. The Bazel build-out (Waves 0–7)
made VS buildable, capability-checked and relinkable; this campaign makes it
**releasable**: a person who has never seen the tree can install VS, run a
program from source in their editor, publish a library, and ship an app.

Rules for every unit:

- **.vs tools only.** No new bash/python pipeline tools; a disagreement
  between tools is a port defect, never a reason to run an old tool.
- Each unit works on its own branch `release/<unit>-<seat>` cut from main,
  and lands on main through stream 1 as a routine landing (built-in checks +
  the tests the change names; no landing ceremony).
- Each unit's gate is a **fresh-machine walkthrough with receipts**: a clean
  box (or clean container/VM), the documented commands typed as written, the
  outputs banked. A walkthrough that needs an undocumented step fails the
  gate until the doc or the tool is fixed.
- Capabilities are never ambient: every artifact a unit produces carries its
  `caps.edn` grants and budgets, and the capability map rules of the Bazel
  campaign (runtime reach ∩ spawn grant ⊆ declared needs) apply unchanged.

## The five stories

1. **Run quickly from source in an IDE.** Open a folder, press run: the
   program compiles from source, runs on the session (dynamic linking —
   records installed into the running image, per-edit relink in
   milliseconds), and a REPL is attached. No build step the user can see.
2. **Build and push a library.** From a library directory: build the
   artifact (records + compiled module + manifest), check its caps, and
   publish it where another project's `deps.edn` / `bazel.vs.edn` can name
   it by digest.
3. **Distribute an app.** Three shapes, one source: a **static binary**
   (native compile of the linked module), a **dynamic binary with a REPL**
   (the pair + the app's records, JIT-like: hot forms native-compiled at
   install or first run, the session image cached by basis), and **VS as
   the JVM-for-wasm**: the embedder that runs other wasm programs with
   VS's runtime services (threads, atoms, capabilities) under them.
4. **Installers.** The installer ships **everything precompiled to wasm**
   (the pair, the standard library records, the tools as wasm); native
   compilation is the installer's **last step**, per machine, into the
   basis-keyed cache — never a download of someone else's native code.
5. **Example projects.** `ex/` carries small complete projects, each with
   `deps.edn` + `bazel.vs.edn` and a `caps.edn` stating its grants and
   budgets, each one a walkthrough target: clone, run, build, ship.

## The verb surface (baseline; R1 settles it)

Today's `bin/vs` (every verb executes through the shipped pair,
`src/vs/kernel/wasm/valuescript.wasm`):

| verb                                 | what it does today                                                 |
| ------------------------------------ | ------------------------------------------------------------------ |
| `vs run <file.vs>` / `vs <file.vs>`  | compile + link through the pair, run                               |
| `vs eval`, `vs -e '<form>'`          | run and print the last value; inline eval                          |
| `vs compile <file.vs> -o <out.wasm>` | the artifact compile verb (contract: `scripts/vs-wasm-leg --help`) |
| `vs test [pattern…]`                 | the .vs suite under `test/`                                        |
| `vs mesh <file.vs>`                  | run on the worker mesh (embed / wasmtime / node hosts)             |
| `vs edit <file>`                     | Veil, the editor                                                   |
| `vs src …` / `vs src! …`             | read / rewrite defs structurally                                   |
| `vs detranspile`, `vs dwarf`         | read a compiled module back; DWARF from its source map             |
| `vs` / `vs -M …`                     | the REPL; the clj-grammar entry over the same machinery            |
| `vs -Sdescribe`, `vs -V`             | describe EDN (versions, caches, artifact); version                 |

Gaps R1 closes: there is **no `build` verb** (the shipped pair refuses it —
pair production is still the toolchain's linkstream → byform-link →
byform-land sequence), **no publish verb**, and **no install verb**. The
design of one `vs build` exists (`docs/build-as-library.md`, plan item G);
R1 settles the final surface — expected: `vs build`, `vs publish`,
`vs install` — and every later unit builds on the settled names only.

## Units

### R1 — CLI surface (eve-release)

Settle and implement the release verb surface on the shipped pair: `build`
(the §3 pair-production route as a verb over the records, digest-addressed),
`publish` (artifact + caps + manifest out, digest named), `install`
(fetch an artifact by digest, verify caps, native-compile as the last
step). Help text is the contract; `scripts/vs-wasm-leg --help` stays true.
**Gate:** fresh-machine walkthrough: install from the R5 prototype path is
_not_ required — the gate is the three verbs exercised end-to-end on a
clean checkout with receipts, plus `vs test` on the tests the change names.

### R2 — Run from source in an IDE (1brc)

The story-1 path as a product: `vs run` / the session from an editor
(Veil first, then the nREPL server for Calva jack-in), per-edit dynamic
linking (records installed, callers reached through their Vars), errors
with source locations in the editor. Builds on the session follow-on
(engine key fixes, `session_hook` tier labels, select-keys) landing first
as its own routine landing.
**Gate:** fresh-machine walkthrough: open `ex/` project in the IDE, run
it, edit a form, re-run and observe the new body without a restart —
receipts for each step, edit-to-run wall time printed.

### R3 — Build and publish a library (jolt-clj-body)

Story 2: a library template (sources, `deps.edn`, `bazel.vs.edn`,
`caps.edn`), `vs build` producing the library artifact (records, module,
manifest, caps), `vs publish` naming it by digest, and a consumer project
that depends on it by digest and runs. Jars ride this path: the W7-A jar
consumer (a must-land item from the pre-main audit) is R3's first
customer, not a side route.
**Gate:** fresh-machine walkthrough: build + publish the template library,
then build + run the consumer against the published digest only.

### R4 — Distribution: static, dynamic+REPL, VS-as-JVM (teavm-driver)

Story 3's three shapes from one source: (a) static binary via the AOT
route (`vs-aot` emit-C over the linked module, the C embedder as runtime);
(b) dynamic binary: pair + app records + REPL, with the endive pre-cache
(cache hit loads in 25–154 ms; the endive-JIT fixes are this unit's
intake, landed as their own landing first); (c) VS as JVM-for-wasm: the
embedder surface (`vs-embed-native`, `load-module` ABI per
`docs/dynamic-link-abi.md`) documented and exercised by a foreign wasm
guest. The in-VS execution point removed in Wave 7 returns here as R7,
under this unit.
**Gate:** one example app shipped all three ways on a fresh machine;
each shape's walkthrough banked with startup numbers.

### R5 — Installers (compiled-hosts)

Story 4: per-platform installer that lays down the precompiled wasm set
(pair, stdlib records, tools), the `vs` launcher, and the cache layout;
native compilation happens on the target machine as the final step
(basis-keyed cache, shared across apps, as the platform AOT law already
specifies for sisters). Upgrades are digest swaps of the wasm set, never
native re-downloads.
**Gate:** fresh-machine walkthrough per platform claimed: install,
`vs -V`, run an `ex/` project, uninstall — receipts for each.

### R6 — Example projects (ds-lanes)

Story 5: grow `ex/` from the one example (`ex/reagami_counter`) to a set
covering the stories: a CLI tool, a library + consumer pair (R3's
template, filled in), a mesh program, an app shipped the R4 way. Each
example: `deps.edn` + `bazel.vs.edn`, a `caps.edn` with least grants and
budgets, a README that is the walkthrough script.
**Gate:** every example passes its own README walkthrough on a fresh
machine, run by someone other than its author.

### R7 — The in-VS engine (cohost), under R4

Wave 7 landed with two execution points (wasmtime, JVM) after John
removed the in-VS stand-in (cohost 934cdc74e8 — no stand-ins). R7 lands
the third point when cohost's real engine lands: VS programs executing
in-VS, under R4's distribution shapes, with the same capability grants
enforced by the cohost harness.
**Gate:** the R4 example app runs on the in-VS point with receipts
matching the other two points' behaviour (same outputs, startup numbers
printed).

## Order

R1 first (every unit names its verbs). R2 and R3 in parallel after R1.
R4 after R3 (it ships what R3 builds) with R7 trailing it. R5 after R4's
shapes exist. R6 throughout, finishing last (its gate needs R2–R5
walkthroughs to point at). The pre-main audit's must-land items and the
session follow-on land as routine landings whenever they are ready —
they feed R2/R3 but gate nothing.

## What already exists (reconcile, don't rebuild)

- **Build graph:** `bazel.vs.edn` + `bazel/rules_vs` (native Bazel on a
  venue) and the in-tree generator; `bazel.lock.edn` pins it.
- **Pair production:** linkstream → byform-link → byform-land over the
  records in git (the artifact store until a dedicated artifact repo
  exists); proven end-to-end 2026-11-30 (speed gate 0.95, records 18,747 ·
  stale 0 · doubled 0) and landed on main the same day.
- **Capabilities:** `caps.edn` grants/budgets, caps-drift and build-lock
  checks, per-runtime capability maps with spawn-grant enforcement.
- **Dynamic linking:** the session (records installed into a running
  image) and the `load-module` ABI (`docs/dynamic-link-abi.md`); embedders
  in C (`vs/term/hosts/c/`) and JS; the Python hosts are precedents, never
  grown.
- **Native route:** `vs-aot` + the C embedder (`spike/chicory-selfhost/aot`
  is the working prototype; R4 promotes it), the mesh run cache, the
  endive pre-cache.
- **Host bridge:** `vs.host` (docs/architecture.md §Host capabilities) —
  the only surface embedders decide through.
