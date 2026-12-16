# Metering — the schedule σ and what it means

The cost schedule σ is data: `src/vs/meter/schedule.vs` (`vs.meter.schedule`). This page is its semantics: what a
metered run charges, when, and how it ends when the budget runs out. It is written the way finite-wasm writes its
amendment to the WebAssembly execution semantics ([`spec/runtime.mkd`](https://github.com/near/finite-wasm/blob/main/spec/runtime.mkd)):
it extends the execution model, and it does not prescribe how an implementation realizes the extension. The injector
that realizes it in a module is `vs.toolchain.meter` (metering brief unit MW-1). The plan, the evidence and the brief
are under `docs/metering/`:

- plan §2.1–2.2: the field;
- plan §4.1–4.2: the design;
- plan §7: the amendment that makes admission profiling the purpose.

## The schedule

σ has four tiers and an identity.

| tier                      | covers                                                                                                                                                              | σ v1                                                                                                                                                                  |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **S0** operators          | every operator σ defines: 278 rows, keyed by opcode (a prefixed operator is `prefix × 65536 + sub-opcode`)                                                          | wasmtime 45's default fuel weights: **0** for `nop drop block loop unreachable return else end`, **1** for every other operator                                       |
| **S1** variable operators | `memory.grow` per page; `memory.fill` / `memory.copy` / `memory.init` per byte; `table.init` / `table.copy` / `table.fill` / `table.grow` per element               | the count is the operand on top of the stack; rate **0** per unit (wasmtime 45 charges these flat)                                                                    |
| **S2** calls              | the entry fee; the frame rule of the logical stack                                                                                                                  | entry fee **1**; a frame is 64 activation bytes + its params' and locals' bytes + its maximum operand stack's bytes, at i32 / f32 4 B, i64 / f64 / ref 8 B, v128 16 B |
| **S3** host imports       | the 20 `wasi_snapshot_preview1` functions the shipped artifacts import (`scripts/check-imports`); the 13 op families the `vs.host` bridge writes (`src/vs/host.vs`) | each row names its unit and where its count comes from; every row `:uncalibrated`, `:charge nil`                                                                      |

**The operator set.**

- **What v1 covers.** The core instruction set of Wasm 3.0 less SIMD (`0xfd`) and GC (`0xfb`), plus threads (`0xfe`).
  - The legacy exception operators (`try catch catch_all delegate rethrow`) are not in it; the exnref ones (`throw`,
    `throw_ref`, `try_table`) are.
- **What it excludes.** An operator with no S0 row is outside σ. A module that carries one cannot be metered under σ,
  and the injector refuses it; it never guesses a weight.
- **Measured (2026-10-19, `wasm2wat --enable-all`):** `valuescript.wasm` and `valuescript-core.wasm` carry 144 distinct
  operators, and every one has an S0 row. The encoder `src/vs/wasm/encode.vs` can emit 120 opcodes, and every one has
  an S0 row (`test/vs/meter_schedule_test.vs` reads them off the encoder's source).

**The identity.** `schedule-id = "sha256:" ‖ hex(sha256(canonical(σ) ‖ "\n" ‖ injector-version))`.

- **Canonical text.** `canonical` writes each kind of value one way:
  - `nil`, `true`, `false`;
  - an integer in decimal;
  - a keyword as `:ns/name`, a string as `"…"`;
  - a vector in order;
  - a set or a map with its entries sorted by their own canonical text.

  Tokens are separated by one space. A float, or a character outside `[A-Za-z0-9_.\-/:]`, is refused, so the text is
  ASCII and its characters are the bytes hashed.
- **What makes a new id.** Any change to a row is a new id, and so is any change of the injector's version. Two
  injectors that place charges differently are two schedules, because the exhaustion point (below) depends on
  placement.
- **σ v1's id** (`injector-version` `vs.toolchain.meter/1`):

  `sha256:6500855638a58236895258a8f24ce0d7fa737e5be5a764a74cf8282b1fa597cf`

## The execution model, extended

### Module instances

The module instance is extended with:

- **`meter_left`**, a 64-bit integer: the budget not yet charged.
  - How it is held is the injector's. `vs.toolchain.meter/1` (`src/vs/toolchain/meter.vs`, 2026-12-14) holds it once a
    thread, not once a module: a linked image gives a host no handle on one module's global, so the word is kernel.wasm's
    `ThreadUnsafe_THW_METER`, which holds what is spent below 2^63−1 (meter_left = 2^63−1 − the word, so a thread no
    host gave a budget never exhausts). A metered block's charge is `i32.const <fee> · call k.mc · drop`; the host sets
    and reads the budget with `vs.core/rt-meter-set!` and `rt-meter-left` (`program_runtime.vs` THE METER). Every
    metered module a thread runs charges that one budget, which is what one instance a thread means for a linked image
    (type-system U7 §7 Q1).
  - Its initial value is the run's budget, a parameter of the run, not of σ.
- **`stack_height`** and **`stack_limit`**, 32-bit integers: the logical stack in use and its ceiling, in bytes.
  - `stack_height` is 0 before the instance's first entry.
  - `stack_limit` is a parameter of the run, like the budget. The determinism profile `:vs.meter/billing-v1` (brief
    unit MW-3) sets it, below every host's native stack limit.
  - **Why the limit is not set here.** The leg runs wasmtime with `max-wasm-stack=67108864` native bytes today. A
    logical byte is not a native byte, because a compiled frame also holds spills and return state. So the limit
    comes from a measured native-to-logical ratio, and no number is proposed here without it.

The instance's values are per instance. The mesh hosts run one instance set per thread over one shared memory, so
`meter_left` is per thread by construction (plan §4.4).

### Metered blocks and the pre-charge

**What a metered block is.** A function body is divided into metered blocks. A block starts at the function's first
instruction, and after every instruction that can transfer control or leave the frame:

- `block`, `loop`, `if`, `else`, `end`;
- `br`, `br_if`, `br_table`, `br_on_null`, `br_on_non_null`, `return`, `unreachable`;
- every call: `call`, `call_indirect`, `call_ref` and the `return_call` forms. A callee can throw.
- `throw`, `throw_ref`, `try_table`.

An implementation may merge blocks that every path runs together (wasm-instrument's merging). The injector's version
names the merging it does.

**What a block's fee is.** It is the sum of the S0 costs of its instructions. The function's first block adds the S2
entry fee.

**The pre-charge rule.** At each step, before the first instruction of a metered block is reduced, `meter_left` is
decreased by the block's fee. The fee is charged once for the whole block. If the block is left part-way (a trap, a
throw out of a callee), the fee already charged stays charged.

### Exhaustion

**When it happens.** Decreasing `meter_left` by a fee would take it below 0, or the fee itself overflows a signed
64-bit integer. Then:

- `meter_left` is set to 0;
- execution ends with exit code **`VS_METER_EXHAUSTED` = 96**;
- none of the block's instructions runs.

A fee that takes `meter_left` exactly to 0 is charged, and its block runs.

**Where it happens.** The exhaustion point is the first metered block whose pre-charge fails. It is a function of the
module (as injected), the input and the host's answers, so it is the same on every engine. wasmtime's fuel, by
contrast, is checked lazily (at function entry and loop headers) and overshoots.

**The exit code.** It is outside every code the leg and the kernel use (0 1 2 65 75 77 78 80 87 102 115 134). How the
module ends the run with it (`proc_exit`, or a trap the host maps to it) is the injector's realization.

### Variable operators

**The rule.** An S1 operator charges from its operand before it executes. Immediately before it is reduced:

1. The count _n_ is read from the operand stack at the row's `:operand` position (0, the top, for every v1 row).
2. `meter_left` is decreased by `per-unit × n`, under the exhaustion rule above.

The operator's S0 cost is already in its block's fee.

**Its total charge** is `S0 + per-unit × n` (`variable-charge`).

**When the operator traps or fails after the charge,** the charge stays. That covers an out-of-bounds `memory.fill`
and a refused `memory.grow`. finite-wasm's note applies: when a reduction leaves a shorter bulk operator behind (a
`memory.fill` reduces to a shorter `memory.fill`), the remainder is not charged again.

**In v1 every rate is 0.** wasmtime 45 charges these operators their flat operator cost whatever the count (plan §3.1:
a 600-page `memory.grow` and a 64 KiB `memory.fill` cost what a 1-page / 16-byte one does). v1 is defined to equal
wasmtime 45 fuel (below). So v1's variable charge is 0, and an injector writes no operand read for a 0 rate. A rate
other than 0 is a new schedule and a new id.

### Calls and frames

**The entry fee.** Each entry of a defined function charges the S2 entry fee (1 in v1) as part of its first block's
pre-charge. That covers an entry by `call`, `call_indirect`, `call_ref`, a `return_call` form, or the host invoking an
export. It is wasmtime's per-function minimum (`fuel_consumed: 1` at function entry, `func_environ.rs`).

**Calling an imported function** charges the call instruction's S0 cost and no entry fee. The host's work is S3's.

**Frames on the logical stack.** Each call charges the callee's static maximum stack, its frame.

**What a frame is.**

    frame(f) = activation-bytes + Σ value-bytes(t) over f's params and locals + max-operand-bytes(f)

- `max-operand-bytes(f)` is the most bytes f's operand stack holds at any point, by finite-wasm's abstract
  interpretation ([`spec/stack_size.mkd`](https://github.com/near/finite-wasm/blob/main/spec/stack_size.mkd)):
  - an `if`'s arms and a conditional branch's paths take the maximum;
  - after a stack-polymorphic instruction (`unreachable`, `br`, `br_table`, `return`, `throw`, `throw_ref`) the height
    is frozen to the end of its block.
- **v1's sizes are NEAR's instantiation of finite-wasm** (`nearcore` `prepare_v3.rs`):
  - i32 / f32 4 B; i64 / f64 / any reference 8 B; v128 16 B;
  - 64 B an activation: "Rough accounting for rip, rbp and some registers spilled. Not exact."
  - Labels are not counted.

**The rules for the stack:**

1. **Entry.** On entry to a defined function f, if `stack_height + frame(f) > stack_limit`, execution ends with exit
   code **`VS_METER_STACK_EXHAUSTED` = 97**, before f's first block is charged. Otherwise `stack_height` increases by
   `frame(f)`.
2. **Leaving.** Each way control leaves f's frame decreases `stack_height` by `frame(f)`: its `return`, its body's
   `end`, a branch to its outermost label, or an exception unwinding past it. A `try_table` that catches in a frame
   restores `stack_height` to that frame's own height plus its frame.
3. **Tail calls.** A `return_call` form releases the caller's frame before the callee's entry is checked.
4. **Exported entry.** An export invoked by the host starts at the `stack_height` the instance holds. That is 0, unless
   the host is itself inside an import a wasm frame called (a re-entrant call continues the height).

The logical stack is what makes stack overflow deterministic (plan §4.5 #5): the native stack differs by engine, host
and architecture, and the logical stack does not.

### Host imports

**v1 charges a host import nothing beyond its call instruction.** The host's work is not seen by the counter.

**S3 names what each import is measured by.** The unit is `:byte` or `:subscription`, or nil for a call measured by
its count alone. The source is one of:

- `[:param i]`: the _i_-th operand, read before the call;
- `[:u32-at i]`: the u32 the host wrote at the address in operand _i_, read when the call returns. That is the bytes
  `fd_read`, `fd_write` and `fd_readdir` actually moved.

A profile run reports, per row, the calls and the units counted (plan §7: S3 is reported as measured calls and bytes,
`charge: null`).

**`vs.host` frames.** Each family is measured in bytes:

- the frame on fd 1 and its answer line on fd 0;
- for `http` and `worker`, also each event line the host pushes.

These bytes also cross `fd_write` / `fd_read`. A family row attributes them and does not add to them; a price, when
there is one, goes on the one or the other, never both.

**No S3 price is proposed without its measurement** (rule 19). The rows stay `:uncalibrated` until a measured unit
prices them (brief MW-7, optional since plan §7).

## σ v1 and wasmtime 45 fuel

σ v1 is wasmtime 45's fuel definition, as data.

- **On a completed run,** the v1 counter equals wasmtime 45.0.x's default fuel consumed, to the unit. That counter is
  `budget − meter_left`, entry fees included.
- **The evidence.** It is plan §7's measured identity, `fuel = σ-v1 S0 counter + 1 per function entry`, exact on every
  program profiled (nqueen N = 11 and 12, the S-3 app's three profiles, hello). The entry fee is now named in σ, and
  the S1 rate is wasmtime 45's flat charge.
- **Where they part:**
  - **On an exhausted run.** σ traps at the first block whose pre-charge fails; fuel overshoots to its next check.
  - **On another wasmtime version.** Fuel's definition moved in 43, 46, 48, 49 and 50 (plan §2.1). 46 and later charge
    the variable operators per unit, and σ v1 does not.

The admission profile and its re-check rest on this identity (plan §7: `vs profile --check` compares fuel to the
profile). It is why v1 does not price the variable operators.

**Known limit of v1.** A 64 KiB `memory.fill` costs 1, the hole NEAR named when it rejected wasmtime fuel (plan §2.1).
Closing it means setting an S1 rate, which is a v2 schedule with its own id. It also gives up equality with wasmtime
45 fuel on any run that executes a variable operator.

## Using σ

```clojure
(require '[vs.meter.schedule :as s])
(s/cost 0x6a)                              ; 1 — i32.add
(s/cost (s/op-key 0xfe 0x48))              ; 1 — i32.atomic.rmw.cmpxchg
(s/cost (s/op-key 0xfd 0))                 ; nil — v128.load is outside σ v1
(s/variable-charge (s/op-key 0xfc 11) 65536) ; 1 — memory.fill, flat in v1
(s/frame-bytes [:i32 :i64] 16)             ; 92
(s/schedule-id)                            ; "sha256:6500…97cf"
```

**What the namespace provides:**

- `instructions` / `mnemonics`: the operator table and its text-format names.
- `sigma-v1`: σ itself.
- `canonical`: the text the id hashes.
- **The exit codes.** `VS_METER_EXHAUSTED` and `VS_METER_STACK_EXHAUSTED` are in σ (`:exit`), so the id covers them.

The gate is `VS_TEST_TIMEOUT=60 vs test -v 'test/vs/meter_schedule_test'`.
