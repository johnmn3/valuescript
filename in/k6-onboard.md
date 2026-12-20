# Onboarding: the K6 lane (ValueScript runs Clojure's own core; usermanager-example as the proof)

You are joining the K6 lane on johnmn3/valuescript. Do the work yourself; never hand steps to the customer (John).
Report in short, plain sentences, times in ET (`TZ=America/New_York date`). Measure before you claim anything.

## What the pieces are

- **ValueScript (VS)** is a Clojure-dialect language that compiles to WebAssembly. The compiler, the runtime kernel
  (`src/vs/kernel/wasm/*.vs`, written in VS's wasm DSL) and the CLI front (`src/vs/main/*.vs`) are all VS. The CLI
  is `bin/vs` (a stub that starts the native launcher `src/engine/aot/out/vs`, built from `src/engine/aot/vs.c`).
  Programs compile to wasm and then to native code through C (`emit-c` + gcc). Compiled forms are stored as
  **records** (`records/`), keyed by definition; the shipped compiler is the **pair** in `src/vs/kernel/wasm/`.
  Memory is reclaimed by THE TALLY (reference counts + epochs; `docs/memory-model.md`). Read `CLAUDE.md` first; it
  holds the standing rulings (no bash/Python in the pipeline, one heavy job at a time, the `vs -e` speed gate, etc.).
- **cohost** (`vendor/cohost/`, from johnmn3/cohost.cljc) is Clojure's real `clojure/core.clj` made portable: a
  shim (`vendor/cohost/src/cohost/shim.cljc`) supplies what core.clj gets from the JVM (classes, interfaces,
  `instance?`, deref, Java interop), and a host adapter per platform (`hosts/vs.vs` for VS). It is compiled by VS
  into `cohost.core` and served from records (the "cohost family"). `vendor/cohost-core/src/cohost/core.vs` is
  generated: never hand-edit it.
- **K6** (`docs/cohost-in-vs/PLAN.md`, K1–K5 done): a program run by `bin/vs` runs on Clojure's own core.clj
  semantics (cohost.core compiled in, served from records), and it lands on main as ONE landing carrying the family
  records, the front and the `{:vs/lang true}` markers together.
- **usermanager-example** (github.com/seancorfield/usermanager-example @ d85f20d) is the acceptance program: a real
  Ring/Compojure/Component/next.jdbc/Selmer web app with ~60 Maven dependencies (instaparse, hiccup, ring, …). It
  proves that unmodified Clojure libraries load and run on VS + cohost. VS's host leaves (`vs.cohost.leaves`) stand in
  for Jetty (`:http-serve`) and the JDBC driver (`:sql-exec`).

## The scoreboard (report it before and after each unit)

1. usermanager's 4 probes on :8080 — GET `/`, `/user/list`, `/user/form`, POST `/user/save`. **Now 4/4.**
2. First `vs run` under 5 min (**now 1,965 s**); second launch under 1 s (**now 27.3 s, clean**).
3. PLAN K6's done bar (not met yet).
4. No regressions: the first `vs -e '(+ 1 2 3)'` prints 6 in ≤ 50 ms with no build (**41–46 ms**); the land's
   SPEED-GATE passes.

## Where the work is

- Branch `claude/dreamy-meitner-3h03ct` (push only there). HEAD **2b5c954aef5** = the next landing's change list:
  - `program_runtime.vs` THE CANONICAL KEY CACHE (a map lookup keyed by a collection re-canonicalized and copied the
    key every time: 86 µs–1.9 ms per lookup with instaparse-shaped keys; now cached per root, per thread).
  - `program_runtime.vs` THE REDEF SITE CACHE (each cross-form call looked its Var up by name: ~31% of compile).
  - `boot.vs` THE RELOCATION CHUNKS (33,175 leaf relocations were inlined in `_start` and copied into `vs_boot`:
    two 336k/372k-line C functions gcc builds at -O0, serially, for EVERY program — ~11 min of a first launch).
  - `vendor/cohost` `-deref` / `:deref?` take a host atom first (deref was 21% of the second launch).
- A landing of 2b5c954aef5 was started 11:36 AM ET (`/home/user/k6img/land172`, log `/home/user/k6logs/land172.log`).
  If it did not finish, rerun it (below). Mailbox: branch `ts/mailbox`, write `in/k6.md`; Agent C answers in
  `out/k6.md` (read `out/k6.md` for the original brief, and `in/k6.md` for the whole history).
- Another agent posted as `k6-sql-insert` in `in/k6.md` (var-registry flush, session memory). Read their posts.

## Get your box to where we are

```bash
git clone https://github.com/johnmn3/valuescript && cd valuescript
git fetch origin claude/dreamy-meitner-3h03ct && git checkout claude/dreamy-meitner-3h03ct
scripts/install-git-hooks
export VS_HOST_CC=1 VS_AOT_STALL_S=0      # always, on this kind of box
bin/vs -e '(+ 1 2 3)'                      # fetches/uses the engine; must print 6
```

If the pinned engine pack is stale for the tree (`bin/vs upgrade` exits 69), rebuild the engine and the front locally:

```bash
VS_HOST_CC=1 VS_ENGINE_CC=/usr/bin/clang src/engine/aot/out/build
```

```bash
VS_UPGRADE=1 src/engine/aot/out/vs --version
```

(the front rebuild takes ~14 min). The `vs -e` snapshot is keyed by the environment: measure with the same
`VS_HOST_CC=1` it was built under.

usermanager and its dependencies (outside the repo):

```bash
git clone https://github.com/seancorfield/usermanager-example /home/user/um && git -C /home/user/um checkout d85f20d
```

Fetch its Maven deps (the `pom.xml` from its `deps.edn`) into `/home/user/um-deps/jars`, unzip each jar into
`/home/user/um-deps/roots/<artifact-version>/`, and write `/home/user/um-deps/roots-k6.txt`: the roots joined by `:`,
**without** the jetty-* jars (VS's leaves serve HTTP). Never edit library sources under `roots/`. Then create
`/home/user/um/um_run.vs`:

```clojure
(ns um-run
  (:require [vs.cohost.leaves]
            [usermanager.main :as m]))
(m/-main (or (System/getenv "PORT") "8080"))
```

Run it (in the background, with a log; the first launch takes ~30 min today):

```bash
cd /home/user/um && VS_HOST_CC=1 VS_TYPES=0 VS_CLJ_ROOTS="$(cat /home/user/um-deps/roots-k6.txt)" /home/user/valuescript/bin/vs run um_run.vs > /home/user/k6logs/um.log 2>&1
```

Probe with curl: GET `/`, `/user/list`, `/user/form` → 200; POST `/user/save` with
`first_name=Ada&last_name=Lovelace&email=ada@example.com&department_id=1` → 200/302/303. Stop the app by its pid
(pattern `um_run[.]vs`, never the literal in a pkill you run from a script that contains it).

## The landing (how a kernel or cohost change ships)

Kernel ports (`program_runtime.vs`, `boot.vs`, `vars.vs`, …) and cohost changes are not on the fast loop; they need
a landing. Commit first (`git commit -F msg -- <paths>` in the background; the log must read `TIER1: GREEN`), push,
then:

```bash
cd ~/valuescript && C=$(git rev-parse HEAD) && env -u VS_CLI_SESSION_IMAGE VS_TYPES=0 VS_EMBED=$PWD/src/term/hosts/c/vs-embed bin/vs build --land /home/user/k6img/land172 $C > /home/user/k6logs/land172.log 2>&1
```

It runs harvest (a stale kernel port re-encodes whole: program_runtime ≈ 27 min) → link (6 min) → land (5 min,
SPEED-GATE) → install (dev image, 9 min) → re-stamp. The re-stamp exceeds the 2-hour background limit: when the log
says `re-stamp: the universe minted`, stop it and run the rest by hand, with
`VS_CORE=vs VS_TYPES=0 VS_CLI_SESSION_IMAGE=$PWD/src/vs/kernel/wasm/valuescript-dev.wasm VS_EMBED=$PWD/src/term/hosts/c/vs-embed`:
`bin/vs build eve-mint-par $PWD $PWD toolchain/eve-closure.txt $PWD/records <W>/restamp-eve --sessions-only`, then
`… --write-only`, then the cohost family `bin/vs build eve-mint $PWD $PWD/toolchain/cohost-closure.txt $PWD/records <W>/restamp-cohost`
(22 min; absolute out-root; never delete family records by hand first), then `bin/vs build` (without VS_CORE and
VS_CLI_SESSION_IMAGE) must end `stale 0 · doubled 0`. Commit pair + records + dev image, then rebuild the front
(`VS_UPGRADE=1 src/engine/aot/out/vs --version`) and re-seed it: copy `front.wasm`, `front.names`, `front.sources`
from `~/.cache/vs/aot/front/<tree>/` into `src/vs/main/` and commit. Then re-measure all four scoreboard rows.
Packs, pins, `check-pin` and main are Agent C's.

## How to attack the remaining problems

Measure, then fix the producer. The tool that found every fix above is sampling with gdb on the running program
(the native module's frames are named after VS functions; dev-image frames `fN` map through
`<dev-image>.names`), then a small standalone `.vs` benchmark of the suspect operation, then the fix.

- **Second launch (27.3 s → < 1 s).** THE LAUNCH already reuses the linked program (the mesh starts 1 s in). The 26 s
  is the libraries' top-level code: instaparse parses its ABNF/EBNF grammars at load (67% of busy samples), its GLL
  loop doing map/set lookups by composite keys, `swap!`, `deref`, `instance?`. Re-profile after the landing; next
  suspects: record `instance?` doing per-call type-key string work (`core.vs` `prog-h-type-key`, `macros.vs`
  `expand-typepred-leg`), cohost `instance-of?`'s predicate chain, `r.sc` (THE TALLY's scope close).
- **First launch (1,965 s → < 5 min).** ~16 min session compile (~100 ms a form; the redef cache cuts ~31%), ~4 min
  link + sourcemap, ~11 min gcc on the start functions (the relocation chunks target this; check whether the chunks'
  C is identical across programs so the object cache hits). John's rule: programs get compiled once, then run; a
  launch compiles nothing but the user's own code.
- Keep CLAUDE.md's rules: commits through the hooks; no force-push, PRs, tags or `--no-verify`; never push main;
  never delete anything that isn't identifiably your own build/probe output; one heavy job at a time, in the
  background with a log, never detached; no `vs test` file runs that take an hour when 5 minutes proves it; don't
  ask John how to manage disk — clean your own leftovers.
