# GAP-COLL-4 — bloom / graft / HAMT tracking stay retired

**What was retired:** VSv1's networking debug infrastructure — `bloom.js` (bloom
filter), `graft.js` (tree graft), and HAMT read/freed tracking (exercised by
`vs/test/eve/hamt_read_tracking_test.js`) — deleted in `888f8730f` ("UNIT 2 —
THE DELETION: the twelve eve collection files are gone"). The gap doc
(§11, "MISSING (intentional)") rules that no re-port is wanted.

**What this guards:** that the retirement sticks — a future work reintroducing a
`bloom`/`graft` identifier into the kernel sources or stdlib, or a
`bloom`/`graft` export or `hamt-read-tracking`/`hamt-freed-tracking` row into the
kernel name table, fails this check.

## Check

```
vs/test/vs/wasm/retirement/check       # needs only grep; no wasmtime
```

1. Static: case-insensitive grep for `bloom`, `graft`, `read-track`,
   `freed-track` over `vs/src/vs/kernel/wasm/*.vs` and `vs/src/vs/stdlib/`
   (historical docs and the test plan itself are out of scope by design) —
   expects zero hits.
2. Surface: the same patterns (plus `hamt-read-tracking` /
   `hamt-freed-tracking`) against `valuescript.names` and
   `valuescript.manifest.json` — expects zero rows.

Exit 0 only when every row passes. Re-run on every kernel change touching
`vs/src/vs/kernel/wasm/`.
