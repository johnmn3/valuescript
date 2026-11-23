# reverse-complement — Track 1 (rules-faithful)

Benchmarks Game task, re-derived from the published spec: read
FASTA sections (from stdin; input = the fasta row's output,
checksummed there), print each description line unchanged, then
the section's reverse complement wrapped at 60 bases per line.
Complement is the game's IUPAC table; lowercase input complements
to the UPPERCASE complement.

## Rules-faithfulness checklist (every port)

- [x] Same section handling, table, wrap width, line order
- [x] Whole-section processing (no streaming tricks that change bytes)
- [x] Description lines passed through byte-identical

## Ports

All eight columns `rules-faithful`. **VS vehicle difference
(documented, bytes identical):** a compiled VS program cannot slurp
`*in*` (RUN-TRIP in `vs.interop/-slurp`, probed 2026-10-25), so the
VS port takes the input file path as argv and slurps the file —
relative path under a wasmtime `--dir .::/` preopen, absolute host
path under the Node mesh host. Every other port reads stdin per the
game's convention. The pilot harness feeds the VS cells the same
checksummed file by path.

## Verification (sha256 of stdout)

| input                                       | result                                                                                        |
| ------------------------------------------- | --------------------------------------------------------------------------------------------- |
| fasta n=1000 output (`62d1e8d0…`, 10,245 B) | **all 8 cells identical:** `3d3780f31103056ce386f0637dce6c80b1e43fa085aced0e5ca297b80765667e` |
