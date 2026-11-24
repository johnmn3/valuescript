# Wasm-interop fixtures (W5 · W7 · W8)

Hand-written WAT, assembled by wabt 1.0.39. Data for `vs/test/vs/wasm_interop_test.vs` and for any work that
wires `:require-wasm`, `:require-wit` or `deflayout` through the wasm-leg compiler (docs/vs-wasm-interop/).

| file                                 | what                                                                                                                                                                                                                                     |
| ------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `counter.wat` → `counter.wasm`       | W5 / W8: `inc(i32)->i32` (adds n, answers the count), `reset()`, `count()->i32`; exported `memory` holding `struct counter_state` at the exported constant global `state` (= 16)                                                         |
| `math.wat` → `math.wasm`, `math.wit` | W7: `add(s32,s32)->s32`, `scale(f64,f64)->f64`, `positive(s32)->option<s32>`, `safe-div(s32,s32)->result<s32,s32>`; exported `memory`                                                                                                    |
| `imports.wat` → `imports.wasm`       | the refusal fixture: it imports `env.log`, so no program can merge it — the compiler refuses its :require-wasm clause and THE LINK would refuse the module                                                                               |
| `wide.wat` → `wide.wasm`             | W5 G6, the scalar boundary: `id64` / `add64` / `neg64` over i64, `big` (3000000000), `huge` (2^53 + 1), `max64`, `half32(f32)->f32`, the exported i64 global `g64` (2^32); no memory, no imports — `vs/test/vs/wasm_interop_i64_test.vs` |
| `check.wat`, `check`                 | the fixtures' own check, ValueScript not involved                                                                                                                                                                                        |

`struct counter_state` (sizeof 16, alignof 8): `+0 uint32 magic` = 0x52544e43 (`"CNTR"`), `+4 int32 count`
(mirrors `count()`), `+8 double last` (the n of the latest `inc`).

`option` / `result` answers follow the Component Model's Canonical ABI, as `vs.wasm.cabi` (`vs/src/vs/wasm/cabi.vs`)
reads them: their flat form is two values, past MAX_FLAT_RESULTS (1), so the export answers one i32 — a pointer to
its return area (math.wat uses the static 1024) — holding `disc:u8` at `+0` (option: 0 none, 1 some; result: 0 ok,
1 err) and the s32 payload at `+4`. (Until 2026-10-19 the fixture followed the Node-era arms' out-pointer convention.)

## Check

```
vs/test/vs/wasm/vectors/check        # wat2wasm + wasmtime on PATH
```

It proves the committed `.wasm` bytes are what each `.wat` assembles to, then calls every export through
`check.wat`, a driver that imports both fixtures by name and is linked by wasmtime itself, and every `wide.wasm` export by `--invoke`
(`wasmtime run -W multi-memory=y --preload counter=counter.wasm --preload math=math.wasm --invoke <export>
check.wasm`): 27 rows, all PASS. Rebuild after editing a `.wat`: `wat2wasm counter.wat -o counter.wasm`,
`wat2wasm math.wat -o math.wasm`, `wat2wasm imports.wat -o imports.wasm`, `wat2wasm wide.wat -o wide.wasm`.
