# Lane N addendum — cohost resolver family (parity rows P8, P9, P10, P12, P13, P14, P16, P17, P26, P32, P33, P34, P35)

Implementation record for the cohost-side resolver family of
VS-CLJ-PARITY-SPEC.md, measured and landed 2026-11-13/14. All work is in
johnmn3/cohost.cljc `main` (the marriage rule); nothing here is a vs fork.

## Pins and provenance

- Base pin: cohost.cljc main `51684c42` (the C2 census pin), blob-verified
  file by file before any edit.
- Landings on main, each read-back verified: `d390c00a` (P9),
  `dfb06280` (P8/P13/P14), `adfa096b` (P10/P17), `b50a1c98` (P12/P32 legs),
  `70473bd6` (P34), `e9ae1bbc` (battery cases + doc dispositions:
  dev/cli-demo/check.clj, dev/cli-demo/extra-deps.edn, doc/CLI.md).
  Other lanes landed on main in the same window; every bank was built
  on the then-current main tree and re-verified, and the two files
  other lanes could have touched (check.clj, doc/CLI.md) were diffed
  against main immediately before the final bank — no drift.
- Tools on the actual PATHs: hatch — bb 1.3.190, Clojure CLI 1.12.6.1673,
  jolt 0.8.23, hosts lg/cljw/jank/basilisp present; J — bb 1.3.190,
  jolt 0.8.23, Clojure CLI + JDK 21 in /usr/local/bin.
- Proof routes: hatch native hosts via `:lg` (let-go); the JVM seat via
  cohost's own routing on J — `bin/cohost :jvm` with the body forced to
  jolt/champaca (COHOST_CLJ_BUNDLE=/home/john/lane1b-probe/bundle, and for
  attribution runs a PATH with no `clojure` at all, so only jolt's path
  can serve). Direct-CLI runs appear only as the reference side of a
  comparison, never as the proof of a cohost behavior.

## Per-row verdicts

- **P9 -Sverbose — FIXED** (`d390c00a`). The flag was parsed into
  `:verbose?` and read nowhere; the boot report answered only to
  COHOST_VERBOSE. One line: the native launch config's `:verbose` is now
  flag OR env. Baseline at the pin (:lg): flag → 0 report lines, env → 1
  ("cohost.boot on lg: 791 top-level forms"); fixed: flag → 1. On the
  champaca leg the flag is consumed by the launcher (there is no cohost
  boot on that leg to report); on the :jvm-via-CLI leg it delegates.
- **P8 -Sdeps — FIXED on the self-parsing consumers; faithful at pin on
  the CLI route** (`dfb06280`). The real CLI gets every -Sdeps verbatim,
  file form included (measured: the file's aliases merge). But jolt
  0.8.23 dies on the file form (its merge-edns crashes on the path
  symbol), and cohost's own alias reader (merged-aliases) and the -T
  template merge parsed the path as EDN data — the alias was silently
  dropped with an "undeclared aliases" warning. New `sdeps-text`: a
  -Sdeps value that names an existing file is read as that file's text
  by jolt-alias-args, merged-aliases and with-templates; the CLI route is
  unchanged. J part 2, champaca: before — exit 1 (warning + jolt crash);
  after — the file's alias runs its :main-opts (-M:fa prints its marker),
  and the :jolt resolver prints the file alias's extra-path.
- **P13 -Sthreads / P14 -Sforce — FAITHFUL on the CLI route at pin;
  FIXED on the jolt paths** (`dfb06280`). Both already rode `:resolve`
  into `clojure -Sverbose -Spath …`. The jolt resolver command dropped
  them; jolt accepts both (measured direct), so `jolt-resolve-args` now
  forwards them (-Sforce, -Sthreads with its value) into every jolt
  -Spath invocation. Native proofs: `-Sthreads 2 -Spath` output identical
  to plain; `-Sforce` rewrites the .cpcache .cp/.basis (mtimes bump)
  where a cached run rewrites nothing.
- **P16 -Srepro — FAITHFUL at pin.** Forwarded on the CLI route;
  hardcoded as the jolt command head on jolt paths. HOME-fixture proof:
  a user deps.edn alias's extra-path appears in -Spath without -Srepro
  and is absent with it.
- **P10 -Stree — FIXED: native answer over the delegated basis**
  (`adfa096b`). At the pin it died in main-config, exit 2 "unknown
  option". Now: parse-args takes `-Stree`; resolution returns the whole
  basis; `print-dep-tree` renders roots (the basis's top-level deps, in
  order) and children (libs whose `:parents` contain the chain from the
  root). Measured against `clojure -Stree` on a 11-lib graph: line sets
  identical, roots order exact; sibling order is basis order, which
  differs from stock's POM declaration order in some subtrees — the
  basis does not keep declaration order, and that caveat is recorded in
  the function and in doc/CLI.md. On legs that write no basis
  (jolt/champaca; the no-`clojure` jolt resolver) -Stree refuses
  explicitly, exit 1, naming the reason; :jvm via the real CLI delegates
  and prints the CLI's own tree.
- **P12 -Spath — FAITHFUL on native hosts (roots-of, per C2); FIXED on
  the champaca leg** (`b50a1c98`). There, clojure.main read "-Spath" as
  a script path (FileNotFoundException, exit 1). -Spath and -P on the
  :jvm target are now answered by the leg's own resolver when the body
  is jolt: jolt's classpath entries printed; -P resolves and exits 0
  silently, stock's shape.
- **P26 -P — FAITHFUL at pin** (native: resolve + extract, "cohost:
  prepared N source roots" on stderr); the champaca shape is P12's fix.
- **P17 -Strace — FIXED: was ABSENT** (`adfa096b`). No parse case at the
  pin. Now parsed into `:resolve`, so the delegated CLI resolution
  writes trace.edn in the project directory (measured: 7,754 bytes,
  same as the direct CLI's on the same fixture). jolt ignores -Strace
  (measured: no trace.edn) — it is not forwarded on the jolt paths, and
  doc/CLI.md says so.
- **P32 -X:deps — census complete; verdicts by leg.**
  - :jvm via the real CLI (delegated verbatim): all eleven FAITHFUL —
    list, tree, aliases, help/doc, help/dir, find-versions, prep, basis,
    mvn-pom, git-resolve-tags produced stdout identical to the direct
    CLI with equal exit codes; mvn-install behaved identically in both
    routes, including stock's own arg strictness.
  - Native hosts: the machinery is faithful — the basis argmap supplies
    the programs' exec config and the roots include the extracted
    tools.deps.cli sources — but on :lg (the measured native host) the
    programs stop at `clojure.java.io`, which the pinned stock sources
    do not carry (see cross-cutting finding 2). The failure is in the
    host stock surface, not the resolver: a plain
    `(require 'clojure.java.io)` on :lg fails identically with no -X
    involved. (:lpy unmeasured: its first-build snapshot exceeded a
    25-minute window on the loaded box; the snapshot's own boot log was
    clean — 791 forms, 0 errors.)
  - Legs that read aliases themselves (champaca; the no-`clojure` jolt
    resolver): the programs are the CLI's own tools and no CLI supplies
    them; they now refuse by name, exit 1 (`b50a1c98`), instead of the
    unqualified-function error.
- **P33 -T — FAITHFUL delegation; the template merge is cohost's own
  divergence, kept and documented.** -T (and -Sdescribe) delegate to the
  real CLI on every host string and refuse without it. The merge of
  cohost's template lib into the call's single -Sdeps is the divergence;
  its file-form -Sdeps case was broken at the pin (ClassCastException in
  with-templates) and is fixed by sdeps-text. End-to-end on J: creating
  an app from the cohost/app template with a file-form -Sdeps succeeds
  through cohost's routing.
- **P34 combine-aliases — DEFECT FOUND AND FIXED** (`70473bd6`).
  Cohost's merge concatenated `:main-opts`; the CLI replaces — the last
  alias that sets them wins. Discriminator: the basis argmap for
  `-M:a:b` is `{:main-opts [-e (println :B)]}`, stock executes only :B;
  cohost's champaca leg executed :A and :B. After the fix it executes
  only :B (and only :A for `-M:b:a`). The other keys already matched the
  CLI's rules (:exec-fn/:ns-default last-wins; :exec-args/:ns-aliases
  merge, later keys winning — the -X basis argmap and the champaca run
  agree exactly). The wrong rule was also stated in doc/CLI.md and in
  two clj-body battery cases; all three are corrected, and the battery
  is back to its pin-identical result (362 assertions, the one
  pre-existing boot-analysis failure).
- **P35 — two ACCEPTED DIVERGENCES, recorded in doc/CLI.md.**
  (i) Fetch policy: cohost's resolver fetches, because resolution IS
  tools.deps (the design's first principle). That stands as the family
  policy; a surface that must not fetch (the vs REPL) refuses at its own
  layer, not by crippling the shared resolver. (ii) Basis exposure:
  refused, with reason. Stock `clojure.java.basis` works today exactly
  where the real CLI launches (measured: the `clojure.basis` property
  set, current-basis complete). On native hosts the stock namespace
  chain (clojure.java.basis → impl → clojure.java.io) cannot load —
  clojure.java.io is absent from the pinned stock sources; on the jolt
  paths no basis artifact exists to expose. The launcher still consumes
  the basis itself for the argmap. When the stock sources gain
  clojure.java.io, exposure is: vendor the two stock basis files with
  the rest of the pinned root and pass the basis path in the boot
  config — named here as the follow-up shape, not implemented.

## Cross-cutting findings

1. **combine-aliases' :main-opts rule was wrong in code, doc, and
   battery alike** (P34) — the battery encoded the implementation's
   claim, so it could not catch it. Only the basis-argmap comparison
   discriminated. The corrected cases now assert stock's rule.
2. **The pinned stock root has no `clojure/java/` subtree at all** —
   no io.clj, no basis.clj, anywhere in the tree. This one gap blocks
   the -X:deps programs on native hosts (P32) and stock basis exposure
   (P35-ii). It is a host stock-surface gap, owned outside the resolver
   family; both rows record it as their blocker with the plain-require
   discriminator.
3. **Hatch's JVM cannot reach Maven Central** (the standing egress
   disease), so hatch-side -X:deps measurements first needed the
   tools.deps.cli closure seeded into /home/hatch/m2repo via curl
   (tools.deps.cli 0.31.162, tools.deps 0.31.1646, mima context + parent,
   the cognitect aws transporter set, clojure 1.12.5). J measurements
   needed no seeding. The `:cljw` host also fails to boot cohost at
   this pin (boot.cljc: unresolved clojure.core.protocols under its
   analyzer) — pre-existing, visible identically in the clj-body
   battery at the pin, and not a resolver-family surface.

## Battery

`bb cli:check` gains cases for -Stree (root order + line-multiset
comparator: sibling order is basis order by design), -Strace -Spath,
-Sthreads -Spath, -Sforce -Spath and -Sdeps(file) -Spath, all under the
existing -Spath transform; dev/cli-demo gains extra-deps.edn for the
file-form case. Results at the landed tree: `bb cli:check lg` 12/12
SAME and `bb cli:check jvm` 12/12 SAME — the seven standing cases plus
the five new ones, on a native host and on the delegated target.
`bb clj-body:test` after the P34 correction: 362 assertions, the one
failure identical to the pin's (a boot-analysis leg, pre-existing).
