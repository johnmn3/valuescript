# Lane Q — cohost stock-tree census: what else is missing, and why

Measured 2026-11-14 (Lane Q). Question from John via the parent agent:
Lane N found the vendored stock tree has no `clojure/java/` subtree —
what OTHER files are missing, and WHY are they missing?

## Provenance of this census

- Vendored tree: johnmn3/cohost.cljc @ main **e9ae1bbc233759b493cf9ed6ebd13e7063e93546**
  (fetched fresh via the GitHub API tarball route this lane; tree at
  `resources/cohost/clojure-1.12.0/`). This is the ONLY stock tree in the
  repo (find for `core.clj` / `walk.clj` / `protocols.clj` outside it: none).
- Stock reference: `/home/hatch/m2repo/org/clojure/clojure/1.12.0/clojure-1.12.0.jar`
  `.clj` sources (49 files), cross-checked against the clojure/clojure
  GitHub tree at tag `clojure-1.12.0` (`src/clj/**`, recursive tree API):
  **the GitHub set and the jar set are the same 49 files** — the jar is
  not a filtered subset.
- Companion artifacts the tree also draws on: spec.alpha 0.5.238 and
  core.specs.alpha 0.4.74 (the versions Clojure 1.12.0 depends on; the
  same pins named in cohost's own `dev/build-clj-bundle.sh`), jars from
  `/home/hatch/m2repo`.
- Method: file-set comparison (comm) + byte comparison (cmp) of every
  shared file; reference census by grep over the vendored tree and over
  cohost's `src/`, `bin/`, `dev/`; history via the GitHub commits API
  scoped to the stock-root path; assembly evidence from the repo's own
  NOTICE.md, README.md, doc/ROADMAP.md, doc/guide/10-limitations-and-faq.md,
  founding commit message, and `src/cohost/boot.cljc` / `cli.cljc`.

## Headline numbers

- Stock Clojure 1.12.0 sources: **49 files**.
- Vendored from the clojure jar: **15 files — every one byte-identical**
  to the jar (cmp-verified, 15/15).
- **Missing from the clojure jar's set: 34 files** (list below).
- Vendored files with no clojure-jar counterpart: **2** —
  `clojure/spec/alpha.clj`, `clojure/spec/gen/alpha.clj` — both genuine
  stock from spec.alpha 0.5.238 and **byte-identical** to that jar
  (cmp-verified, 2/2). Plus `LICENSE-EPL-v10.html` (license text, not a
  source file).
- Companion-artifact gaps: of spec.alpha 0.5.238's 3 sources, 1 is
  missing (`clojure/spec/test/alpha.clj`); of core.specs.alpha 0.4.74's
  1 source, it is missing (`clojure/core/specs/alpha.clj`). Total
  missing source files across the three artifacts: **36**.
- Files whose content DIFFERS from stock: **none.** The vendored tree
  is a pure subset — cohost edits no vendored file (its codemod rewrites
  forms in memory at load; NOTICE.md states the same and the byte
  comparison confirms it).

## (a) The missing 34, by family

### clojure/java/* — the whole subtree, 8 files

| file | what breaks without it |
|---|---|
| `clojure/java/io.clj` | `clojure.java.io`. The deepest cut: vendored `clojure/core.clj` requires it at top level (line 7079, `(require '[clojure.java.io :as jio])`) to define `slurp`/`spit`; Lane N measured it blocking the `-X:deps` programs on native hosts (P32) and basis exposure (P35-ii). Partially substituted today — see Why. |
| `clojure/java/basis.clj` | `clojure.java.basis` — the basis API stock programs read. Its impl (below) needs io + tools.deps.interop, both missing. |
| `clojure/java/basis/impl.clj` | `clojure.java.basis.impl` — basis implementation; requires the two other missing files. |
| `clojure/java/browse.clj` | `clojure.java.browse` (`browse-url`). No vendored file references it. |
| `clojure/java/browse_ui.clj` | `clojure.java.browse-ui` — Swing tree browser; JVM-desktop in substance. |
| `clojure/java/javadoc.clj` | `clojure.java.javadoc` — the `javadoc` helper stock REPL users call. Vendored `repl.clj` contains no javadoc/browse reference (grep-verified). |
| `clojure/java/process.clj` | `clojure.java.process` — 1.12's process/shell API for user programs. |
| `clojure/java/shell.clj` | `clojure.java.shell` (`sh`). Referenced by cohost's own build tooling (`src/cohost/build.clj`, `build_jank.clj`, `dev/eve_http_seats.clj`) — which runs on hosts where the real jar supplies it. |

### clojure/pprint/* — the whole family, 8 files

`clojure/pprint.clj` + `pprint/cl_format.clj`, `column_writer.clj`,
`dispatch.clj`, `pprint_base.clj`, `pretty_writer.clj`,
`print_table.clj`, `utilities.clj`. `clojure.pprint` (pprint,
print-table, cl-format) is unavailable to any program booted from this
tree on a native host — one of the most commonly required stock
libraries. No vendored file references it; cohost-side references are
only in dev research scripts (`dev/research/a6/*.sh`, JVM-side).

### clojure/core/* additions, 2 files

| file | what breaks |
|---|---|
| `clojure/core/reducers.clj` | `clojure.core.reducers` (`r/fold`, `r/map`…) unavailable to programs on native hosts. Mentioned in `src/cohost/boot.cljc`. |
| `clojure/core/server.clj` | `clojure.core.server` — socket REPL + prepl. Parity rows P40/P41 (Lane K's spec): "ABSENT — vendored stock tree has no `core/server.clj`". |

### clojure/test/* additions, 2 files

`clojure/test/junit.clj` (JUnit-XML reporter) and
`clojure/test/tap.clj` (TAP reporter). `clojure.test` itself IS
vendored; its two reporter namespaces are not, so test runs that select
them fail on native hosts.

### Top-level singles, 14 files

| file | note |
|---|---|
| `clojure/main.clj` | **Substituted, not merely absent** — cohost replaces it with its own port: `src/cohost/cli.cljc` header states it "runs as clojure.main does — clojure.run.exec for -X" (the parity census likewise records cohost re-implementing `clojure.main`/`clojure.run.exec`). |
| `clojure/instant.clj` | Named inside vendored `core.clj`: the default data-readers map (lines 7992–7994) binds `#inst` to `clojure.instant/read-instant-date` and `#uuid` to `clojure.uuid/default-uuid-reader`. Those Vars resolve lazily when the literals are read; absent the files, resolution depends on the host supplying its own. |
| `clojure/uuid.clj` | See above (`#uuid` default reader). |
| `clojure/datafy.clj` | `clojure.datafy`. No vendored file references it — string count of `datafy` in vendored `core.clj` is 0 (grep + python, measured), so only direct program/library use breaks. |
| `clojure/reflect.clj`, `clojure/reflect/java.clj` | `clojure.reflect` + its Java implementation. Reflection over JVM classes; no vendored or cohost-src references. |
| `clojure/repl/deps.clj` | `clojure.repl.deps` — the add-lib family namespace of this Clojure generation. |
| `clojure/tools/deps/interop.clj` | `clojure.tools.deps.interop` — required by `clojure.java.basis.impl` (chain of absences). |
| `clojure/xml.clj` | `clojure.xml`. No references from the vendored tree. |
| `clojure/inspector.clj` | `clojure.inspector` — Swing inspection UI. |
| `clojure/genclass.clj` | `gen-class` machinery (JVM AOT class generation). |
| `clojure/core_proxy.clj` | `proxy` machinery (JVM class generation). |
| `clojure/gvec.clj` | Primitive vector-of implementation stock core loads on the JVM. |
| `clojure/parallel.clj` | `clojure.parallel` — legacy fork/join helpers. |

### Companion artifacts, 2 more files

| file | home artifact | note |
|---|---|---|
| `clojure/spec/test/alpha.clj` | spec.alpha 0.5.238 | `clojure.spec.test.alpha` — `stest/check`, `instrument`'s runner. Vendored `spec/alpha.clj` names it in its own docs (line 730: "tested by the runner clojure.spec.test.alpha/check"). |
| `clojure/core/specs/alpha.clj` | core.specs.alpha 0.4.74 | `clojure.core.specs.alpha` — the fn-spec specs. Nothing in the vendored tree references it by name (measured: 0 occurrences in `core.clj`), and cohost's bundle script pins the artifact for the jar route; the source-boot route simply never carried it. |

## (b) Extras (vendored, no clojure-jar counterpart)

- `clojure/spec/alpha.clj` — genuine stock, from spec.alpha 0.5.238,
  byte-identical.
- `clojure/spec/gen/alpha.clj` — genuine stock, from spec.alpha
  0.5.238, byte-identical.
- `LICENSE-EPL-v10.html` — the EPL-1.0 text NOTICE.md says is "vendored
  beside them".

No other extras. There are no cohost-authored files hiding inside the
stock tree.

## (c) Differing files

**None.** All 17 shared source files are byte-identical to their home
release jars (15 vs clojure-1.12.0.jar, 2 vs spec.alpha-0.5.238.jar).

## Step 2 — WHY each family is missing (evidence-classified)

### The tree's shape was fixed in one deliberate, documented act

The stock root has been touched by exactly **one commit in the repo's
entire history** (commits API, path-scoped): **73135157e1,
2026-10-30, "cohost: a stock clojure.core on clojure-like hosts"**,
which added all 18 files (17 sources + license) at once. No file has
been added to or removed from the tree since. The commit message
describes the set as "Clojure 1.12.0's core and eleven of its
libraries, and clojure.spec.alpha 0.5.238".

`NOTICE.md` (the repo's provenance document) enumerates the vendored
set explicitly and exhaustively:

> "From the Clojure 1.12.0 release jar …: `clojure/core.clj`,
> `clojure/core/protocols.clj`, `clojure/core_deftype.clj`,
> `clojure/core_print.clj`, and the libraries `clojure/walk.clj`,
> `set.clj`, `string.clj`, `zip.clj`, `data.clj`, `edn.clj`,
> `template.clj`, `test.clj`, `math.clj`, `stacktrace.clj` and
> `repl.clj`. From the clojure.spec.alpha 0.5.238 release jar …:
> `clojure/spec/alpha.clj` and `clojure/spec/gen/alpha.clj`."

README.md repeats the same list ("core.clj and its companions, and
walk, set, string, zip, data, edn, template, test, math, stacktrace,
repl"). The set is: **stock core (4 files) + the eleven libraries the
founding boot + battery work exercised + spec's two runtime files**.
There is no assembly script in the repo that produces this tree and no
exclusion list; the files were copied in as that enumerated set, and
the docs keep the enumeration current. So the general answer to "why
is X missing" is uniform: **X was never on the founding inclusion
list.** Per family, the evidence supports finer classes:

### DELIBERATE — substitution (1 file)

- `clojure/main.clj`: cohost's own `src/cohost/cli.cljc` is its
  replacement (header: "It boots the stock core against :stock-root …
  and runs as clojure.main does — clojure.run.exec for -X"). Vendoring
  stock main would collide with the port. Class: DELIBERATE (design
  substitution, evidenced in code + doc/CLI.md).

### DELIBERATE — named deferral in the project's own ROADMAP

- `clojure/core/server.clj`: doc/ROADMAP.md §3 — "Socket REPL:
  `clojure.core.server` is small; it needs `java.net.ServerSocket`
  and threads — an adapter capability (`:accept-connections!`) per
  host". Named future work with its prerequisite stated.
- `clojure/pprint` family: doc/ROADMAP.md §2 tiers the ecosystem shim
  work and names "`clojure.pprint`'s `cl-format`" as T2 shim-tier
  work ("the shim's job — java.lang.String methods, StringBuilder,
  java.util.regex, java.io.Writer/PushbackReader…"). Named as
  ecosystem-phase work, not part of the founding core+libs set.
- `clojure/java/io.clj`: ROADMAP §3's dev-host item names
  "`clojure.java.io` over the adapter's file IO" as planned work; and
  guide 10 (2026-11-02) states the interim position: "`java.io`
  streams are the JVM's; their forms in `core.clj` are skipped off the
  JVM." Meanwhile a **partial in-code substitute exists**:
  `src/cohost/boot.cljc` documents `lib-fill` — "Hosts with their own
  slurp (the JVM, where clojure.java.io [is the host's]) … cohost.http
  fills clojure.java.io when Eve's HTTP leaves are in" — and
  `src/cohost/http.cljc` implements a `clojure.java.io` fill
  (as-url / input-stream / reader / output-stream / writer over HTTP
  leaves) "where the host has none". So: the stock file is absent
  (a) because hosts with a java surface keep their own io, and
  (b) the file surface over the adapter is named, unbuilt roadmap
  work; the HTTP-leaf fill covers a slice in the meantime. Class:
  DELIBERATE (deferral + partial substitution, both quoted).

### NEVER VENDORED (no decision evidence exists)

Everything else — `clojure/java/{basis,basis/impl,browse,browse_ui,
javadoc,process,shell}`, `clojure/core/reducers`,
`clojure/core_proxy`, `clojure/datafy`, `clojure/genclass`,
`clojure/gvec`, `clojure/inspector`, `clojure/instant`,
`clojure/parallel`, `clojure/reflect{,/java}`, `clojure/repl/deps`,
`clojure/test/{junit,tap}`, `clojure/tools/deps/interop`,
`clojure/uuid`, `clojure/xml`, `clojure/spec/test/alpha`,
`clojure/core/specs/alpha`. Searched for a decision: NOTICE.md (only
the inclusion list + the conformance corpus's "Not included" note),
README.md, doc/ROADMAP.md, doc/guide/10, the founding commit message,
git history of the path (one commit), cohost src comments, and the
parent agent's memory (which records the founding shape as "stock
Clojure 1.12.0 core.clj + 12 stock libraries", 2026-11-08). No
exclusion list, ruling, or commit names any of these families. They
were simply outside the founding set of core + eleven libraries, and
the tree has never been revisited. Several are JVM-machinery in
substance (genclass, core_proxy, gvec, reflect/java, browse_ui,
inspector) — that is an observation about their content, NOT a
recorded reason, and is not classified as one.

### UNKNOWN

None. Every family's classification above rests on a quoted source or
on the demonstrated absence of one after the searches listed.

## Step 3 — Consequence map (what is blocked today)

| missing family | user-visible consequence today |
|---|---|
| `clojure.java.io` | Native hosts: `clojure.java.io` unloadable → Lane N's P32 (`-X:deps` programs that need io) blocked on native hosts and P35 basis exposure refused; stock `slurp`/`spit` ride this namespace (core.clj requires it at line 7079) and depend on the host's own io or cohost.http's partial fill; any library requiring `clojure.java.io` fails on a native host with no fill. JVM/jolt legs unaffected (real jar / host's own). |
| `clojure.java.basis` (+impl, +tools.deps.interop) | Basis exposure (parity P35-ii) refused on native hosts; stock programs reading `clojure.java.basis` fail there. |
| `clojure.core.server` | Parity P40 (socket REPL) + P41 (prepl): absent together; Lane K's spec already assigns the fix to cohost (vendor the file + adapter start path). |
| `clojure.pprint` (8) | `pprint`/`print-table`/`cl-format` unavailable to programs on native hosts — breaks the many libraries that require `clojure.pprint`. |
| `clojure.core.reducers` | Reducers library unavailable to programs on native hosts. |
| `clojure.test` reporters (junit, tap) | Test runs selecting the JUnit-XML or TAP reporters fail on native hosts; `clojure.test` itself works. |
| `clojure.instant` + `clojure.uuid` | `#inst`/`#uuid` literal reading via core's default data-readers names Vars in these namespaces; on a native host that does not supply its own, reading those literals has nothing to resolve to. |
| `clojure.spec.test.alpha` | `stest/check` / spec test runner unavailable on native hosts. |
| `clojure.core.specs.alpha` | No measured breakage in-tree (nothing vendored references it); spec-checking of fn specs against core specs has no source to load on native hosts. |
| `clojure.main` | None — substituted by cohost.cli's port (parity measured it row by row). |
| The NEVER-VENDORED singles (datafy, xml, reflect, genclass, core_proxy, gvec, parallel, inspector, repl/deps, java.browse/browse_ui/javadoc/process/shell) | Any program or library requiring one of these namespaces fails to load it on a native host. No in-tree breakage: nothing in the vendored tree or (except the JVM-side build tooling's use of `clojure.java.shell`, satisfied by the real jar) in cohost's own src requires them. |

## Machine-readable lists

Missing from clojure-1.12.0.jar's source set (34):

```
clojure/core/reducers.clj
clojure/core/server.clj
clojure/core_proxy.clj
clojure/datafy.clj
clojure/genclass.clj
clojure/gvec.clj
clojure/inspector.clj
clojure/instant.clj
clojure/java/basis.clj
clojure/java/basis/impl.clj
clojure/java/browse.clj
clojure/java/browse_ui.clj
clojure/java/io.clj
clojure/java/javadoc.clj
clojure/java/process.clj
clojure/java/shell.clj
clojure/main.clj
clojure/parallel.clj
clojure/pprint.clj
clojure/pprint/cl_format.clj
clojure/pprint/column_writer.clj
clojure/pprint/dispatch.clj
clojure/pprint/pprint_base.clj
clojure/pprint/pretty_writer.clj
clojure/pprint/print_table.clj
clojure/pprint/utilities.clj
clojure/reflect.clj
clojure/reflect/java.clj
clojure/repl/deps.clj
clojure/test/junit.clj
clojure/test/tap.clj
clojure/tools/deps/interop.clj
clojure/uuid.clj
clojure/xml.clj
```

Missing from the companion artifacts (2):

```
clojure/core/specs/alpha.clj
clojure/spec/test/alpha.clj
```

Extras vs the clojure jar (genuine stock from spec.alpha 0.5.238):

```
clojure/spec/alpha.clj
clojure/spec/gen/alpha.clj
```

Differing from stock: (none — 17/17 shared files byte-identical)
