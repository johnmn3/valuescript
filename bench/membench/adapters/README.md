# membench adapters (Lane B)

One allocation-counter adapter per language, per the plan of record
(`vs-memory-profile-impl-plan-2026-10-25.md`, Phase 2 / §4.2). Lane A owns the
runner and the final JSONL record schema; until that lands, adapters here emit
the interim §4.4 shape: one JSON object per measurement carrying `adapter`,
`language`, `adapter_quality` (`exact|estimate|none`), `alloc_bytes`,
`alloc_count`, `live_bytes`, and a conformance block.

Every adapter ships with a conformance test: an analytically known allocation
pattern whose byte total is predicted from first principles; the adapter's
reported bytes must land inside the tolerance stated in that adapter's README.
An adapter that fails conformance is recorded `adapter_quality: none` with the
reason — there is no silent middle state.

| Directory | Language | Counter source                                         | Quality                 |
| --------- | -------- | ------------------------------------------------------ | ----------------------- |
| `vs/`     | VS       | `vs.memstat` laps + class census                       | exact                   |
| `java/`   | Java     | JMH `-prof gc` + JFR allocation events (cross-checked) | exact (cross-validated) |
| `go/`     | Go       | `runtime/metrics`                                      | exact                   |
| `rust/`   | Rust     | counting `GlobalAlloc`                                 | exact                   |
| `c/`      | C        | counting allocator (LD_PRELOAD interposition)          | exact                   |
| `node/`   | Node     | heap delta across forced GC                            | **estimate**            |
