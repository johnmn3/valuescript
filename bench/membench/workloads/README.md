# membench workloads — Lane C (Phase 3 ports)

Plan of record: `~/workspace/vs-memory-profile-impl-plan-2026-10-25.md`
§5 (suite definition) and §6 Phase 3 (this lane's contract).

## Layout

One directory per workload; inside it, one subdirectory per language
(`c/`, `rust/`, `go/`, `java/`, `node/`, `clojure/`, `vs/`). Each
workload directory carries a `README.md` with: the task spec summary,
the per-port rules-faithfulness checklist, the variant label of every
port, and the reference output checksums the ports were verified
against.

## Languages in the matrix

VS (two hosts — wasmtime and Node — always separate cells, never
merged), Rust, C, Go, Java, Node, Clojure/JVM.

## Correctness protocol

- Every cell is verified by **output checksum** (sha256 of stdout)
  against the reference implementation named in the workload's
  README, at the same parameters.
- Documented float tolerance only where the plan allows it
  (spectral-norm, n-body). pidigits is exact.
- A cell that cannot be made correct is **cut in writing** in the
  lane STATUS and the workload README — never silently absent.
- Bench input generators are deterministic and checksummed; the
  generator and its output checksum are committed beside the workload.

## Variant labels

Every port carries exactly one: `rules-faithful` (Track 1 discipline:
same algorithm as the published spec; binary-trees additionally: no
pools / arenas / free lists in any language, default GC settings
untuned), `idiomatic` (the language's natural style, algorithm
unchanged in substance), or `optimized` (algorithm-level shortcuts
allowed; Track 3 variants only, never Track 1 cells).

## Vehicles (correctness runs, hatch box)

- C: `gcc -O3`; Rust: `rustc -O`; Go: `go build` (Go 1.23.4, ~/opt/go);
  Java: `javac --release 21`, run on JDK 21; Node: system node;
  Clojure: Clojure CLI with the vendored local repo.
- VS: compile with the worktree toolchain (`node vs/bin/vs compile`),
  run on wasmtime (`-W threads=y -W shared-memory=y -W exceptions=y
  -W max-wasm-stack=67108864`) and on Node (`node vs/bin/vs run`).
  The installed `vs` on this box anchors to a different checkout and
  is a known-bad vehicle — never used.

Measurement is **not** this lane's job: all timing/memory numbers are
produced by the pilot/matrix lanes on j.slaa.us under clearance.

## Suite index (verification state)

| Workload                              | Track        | State                                                                                                             |
| ------------------------------------- | ------------ | ----------------------------------------------------------------------------------------------------------------- |
| binary-trees                          | 1            | 8/8 at N=10; N=21 per-cell state in its README (pilot gate)                                                       |
| sawtooth-churn                        | 3            | card executed; per-cell state in its README (pilot gate 2)                                                        |
| fasta                                 | 1            | 8/8 at n=1000                                                                                                     |
| reverse-complement                    | 1            | 8/8 on fasta n=1000 input                                                                                         |
| k-nucleotide                          | 1            | 8/8 on fasta n=1000 input                                                                                         |
| regex-redux                           | 1            | 8/8 on fasta n=1000 input                                                                                         |
| pidigits                              | 1            | 8/8 at n=1000 (exact)                                                                                             |
| spectral-norm                         | 1            | 8/8 at n=100; C reference matches the published value at n=5500                                                   |
| n-body                                | 1            | 8/8 at N=1000; C reference matches both published energies at 50M                                                 |
| kostya-base64                         | 2            | 8/8 at size=131072, reps=3                                                                                        |
| kostya-matmul                         | 2            | 8/8 at n=101; size-boundary notes in its README                                                                   |
| kostya-brainfuck                      | 2            | 5 cells full bench.b; Clojure + VS verified on bench-small.b (see its README)                                     |
| json (parse + canonical re-serialize) | 2            | 7 cells at N=20000; VS verified at N=2000 only, N=10000/20000 slab-OOM to pilot (see its README + STATUS erratum) |
| fannkuch-redux                        | 1 (optional) | 8/8 at n=9                                                                                                        |
| 1brc                                  | 3            | 5 references byte-identical at 200k rows; VS cell dispositioned in its README                                     |
| alloc-pattern                         | 3            | glibc/jemalloc/mimalloc MATCH at the full card; VS MATCH at reduced card (full card to pilot)                     |
| micro-ops                             | 3            | predictions banked pre-run; opcost2 executes; Java/Clojure/Node anchors cross-verified                            |
