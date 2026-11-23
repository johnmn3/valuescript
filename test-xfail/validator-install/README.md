# Validator install — red-first tests

The bug: `set-validator!` installs a validator over a value the validator
rejects, without throwing. Clojure's contract (`ARef.setValidator`:
`validate(vf, state)` before the install; VSv1 runtime.js:4753-4765) is that
the install-time check runs the new validator on the reference's CURRENT
value and throws `IllegalStateException` when it rejects it, installing
nothing. The write path (`swap!` / `reset!` / a won `compare-and-set!`)
already throws on a rejected candidate; only the install path was silent.

Masked until 2026-10-14 by the `retire_oracle_pins` slab OOM: once that
file could run to completion it reported the row "a validator in force when
another is installed over a value it rejects — step 2: set-validator!: the
atom ok, the model threw", reproduced at completely unscaled volume and in
seeded validators 501/502/503.

Producer: `vs/src/vs/core.vs` `prog--set-validator!--2` (the atom arm) and
`prog-h-var-set-validator` (the var arm). Refs and agents are atom blocks
whose aux map holds the validator, so they share the atom arm; volatiles
are the same seqlocked block shape.

Run from `vs/`:

```
VS_TEST_DIR=test-xfail/validator-install VS_TEST_TIMEOUT=900 bin/vs test
```

| file                              | what                                                                                                                                                                                                                                                                |
| --------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `validator_install_repro_test.vs` | the minimal cases: rejecting install throws and installs nothing (atom, `false` verdict, second-install-over-rejected — the pins row's shape), the accepting-install control with the existing `reset!` rejection shape, and the var / ref / volatile install paths |
| `pins_cb91_scratch_test.vs`       | `retire_oracle_pins_test.vs` as corrected on `fix-oracle-pins` @ `cb91bc500`; its named row must go green with no other row weakened (the file in `vs/test/vs/` is the same content at this base)                                                                   |

These files move to `vs/test/vs/` when green on the landed builder
(L16/L17 do the moves).

## Receipts — 4th dispatch (2026-10-14): the mechanism is a stale artifact, not stale source

Measured from primary state (git + the launcher's own contract), not from
any agent's say-so:

1. **The source at HEAD is already fixed.** `06c28f6f3` (L07 C13,
   2026-10-13 10:31 UTC) made `prog--set-validator!--2` throw
   `java.lang.IllegalStateException` "Validator rejected reference state"
   — the identical class + message `prog-h-state-validate` throws on the
   `swap!` / `reset!` write path — and install nothing. The var arm
   `prog-h-var-set-validator` throws `prog-h-invalid-state`
   (IllegalStateException "Invalid reference state"), identical to the
   var write path `prog-h-var-validate`. Refs and agents are atom blocks
   and share the atom arm; volatiles are the same block shape and share
   it too. The var arm was already correct before C13 (see 3).

2. **What `vs test` serves is the committed core, never the source.**
   Per `scripts/vs-wasm-leg`'s contract: a namespace the artifact already
   carries links by name, and programs link over
   `valuescript-core.wasm`, which links only when its manifest names the
   builder artifact's sha256. No test run can pick up a core.vs source
   change until a builder carrying it lands.

3. **The committed artifacts predate the fix by one hour.** The shipped
   `valuescript.wasm` + `valuescript-core.wasm` were landed by
   `d4528686a` (2026-10-13 09:26 UTC) from source `1572a3ec1`. At
   `1572a3ec1`, `prog--set-validator!--2` was the broken first cut: on
   rejection it ran `prog-h-state-validate` — the validator _in force_ —
   on the current value, then installed the new validator anyway. That
   is exactly the pins row's "the atom ok, the model threw". The var arm
   at `1572a3ec1` is byte-identical to HEAD's — the var case passes even
   on the committed artifact; only the atom-block paths (atom / ref /
   agent / volatile) are silent there.

4. **What closes this unit:** a builder baked from sources at or past
   `06c28f6f3` (the chain's fixed-point landing) carries the fixed core;
   the pins row and this directory then go green with no further source
   change. No producer change remains to make at HEAD — making one would
   be editing correct code to fit a stale artifact.

5. **Run evidence:** the pins unit's own verified baseline stands
   (`fix-oracle-pins` @ `cb91bc500`: FAIL 30 passed / 1 failed,
   the 1 = this row; seeded validators 501/502/503 likewise — measured
   through `vs test` on this tree's lineage). This dispatch's own repro
   attempt on the committed artifacts WALLED at form 2 and is NOT a
   verdict: the box was saturated the whole window (load 11–14, ~16
   concurrent wasmtime legs from other lanes; the heavy-leg lock was
   held by another work's long leg throughout and never freed). The
   clean before/after run belongs to the landed-builder verification
   pass: on the committed artifacts the repro's atom / ref / volatile
   cases are expected to fail exactly as the pins row does (and its var
   case to pass — see 3); on a builder at or past `06c28f6f3` all cases
   pass. Nothing in 1–4 depends on the run: the broken body, the fixing
   commit, and the artifact's provenance are all read from git.
