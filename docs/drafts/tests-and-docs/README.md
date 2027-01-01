# Tests and documents only (drafts)

- `02-xfail-auto-parallel-retired-parts.patch`: takes the retired `auto-par>>` out of three expected-failure files. Its change to
  `c17` alters an expected value: compare it with `docs/semantics.md` before it is applied.
- `04-paths-status.patch`: the status lines of `docs/perf-research/impl/PATHS.md`, as read in the source at `958fa00a9e2`.
