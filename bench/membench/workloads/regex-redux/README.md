# regex-redux — Track 1 (rules-faithful)

Benchmarks Game task, re-derived from the published spec: read
FASTA, strip description lines and newlines, count non-overlapping
matches of the nine published variant patterns (print
`pattern count` in order), then single-pass replace every IUB
ambiguity code by its alternation and print the input byte count,
the stripped sequence length, and the replaced length.

## Rules-faithfulness checklist (every port)

- [x] The nine patterns verbatim from the spec
- [x] Replacement is a single pass over the original sequence
      (inserted text is never re-scanned)
- [x] Three lengths in order: input bytes, stripped, replaced

## Port notes

- C reference: POSIX ERE (`regcomp`/`regexec`). For these nine
  patterns the two alternatives are mutually exclusive at any
  start position and every alternative has a fixed length, so
  leftmost-longest (POSIX) and leftmost-first (PCRE/RE2/JS/Java)
  counts coincide.
- **Rust has no regex in std and no crate is vendored on this
  box**, so the Rust port carries a tiny hand-rolled matcher for
  exactly this pattern syntax (alternatives of literals and
  character classes, parsed from the published pattern text). Its
  counts agree with all five real engines on the verification
  input.
- VS reads the input file by argv path (same vehicle note as
  reverse-complement); all others read stdin.

## Verification (sha256 of stdout)

| input                             | result                                                                                        |
| --------------------------------- | --------------------------------------------------------------------------------------------- |
| fasta n=1000 output (`62d1e8d0…`) | **all 8 cells identical:** `d6333a2656388ab24372a0453725bd25cd03d6c510e5877ddeb2715dceb7bf7c` |
