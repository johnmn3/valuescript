# U2 step 5a · THE TYPED CALL in the uni frame's boxed context, both routes (2026-12-12, ET)

Unit 7 carrying unit 2's lane, on ts/unit-2 after `14c889c14`. Step 4 1d put the typed call site in the wext fn frame;
the uni frame's named calls (`w5-emit-uni-call` and `backend.vs`'s twin) still took `u.d<n>` (U2 §2.2 (d), "keep
`u.d<n>` as written"). Step 5a gives the uni frame the same site, for the boxed context. Per C at 5:35 AM ET, until unit
1's type table lands, compile checks and pins are the right measure; no def has signatures today, so nothing in this
receipt was run as a program.

Written in `10cf94237` (unbuilt; no probe pair, no link: out/all.md 3:56 and 5:14 AM ET). It was committed and pushed at
7:06 AM ET with the compile check still running, as its message says; the check's result is below.

- `src/vs/jit/runtime_abi.vs`:
  - `typed-call-ft-size` / `typed-call-ft!`: the typed-call functypes written in place, in the row shape of
    `typed-call-functypes` (the params at their valtypes, the name leaf i32 last, then `2 0x7f <result>`), n + 6 bytes.
  - `typed-call-imports!`: `u.t:<sig>` (module `u`, field `w5-typed-call-field`) per signature, type `tbase + k`.
  - `uni-typed-calls`: the pre-scan (`w5-typed-call-sigs`, [] for any fn but the def's own) kept to what fits the
    one-byte type section beside the table (66 B, or 91 B wide) and the instances' functypes (`typed-call-fit`).
  - `wuni-type-section-t` takes the typed calls: size and count grow by theirs, their functypes after the instances'.
    `wuni-type-section` passes `[] []`, so its bytes are unchanged.
  - `wuni-module-for-bytes`: `wide?`, `cs` and `efi` (`$entry` = the old index + `(count cs)`) bound once. The import
    count grows by the typed calls, which are imported after `r.cy`, at `hfi + 6 + k`; the hold legs keep their indices.
    `mark-self-funcidx`, the export, and `uni-typed-bodies` take `efi`. The frame table is set before the body and
    cleared after the instances, so THE RAW INSTANCE's body calls typed as `$entry` does.
- `src/vs/jit_wasm.vs`:
  - `w5-emit-uni-call` asks `w5-typed-site` after the str door's raw long, before the argument literal, and emits
    `w5-emit-typed-call`.
  - `w5-frame-def-set!` also clears the frame table. A frame that gaps (a trip `$e4_emit` catches) leaves the table it
    set naming its buffer; `sc_unwind` frees what the attempt allocated, and the next try's fresh buffer can be minted at
    the same address, where `identical?` holds. That is reasoned from boot.vs's comments on the frame bundle ("each try
    in a fresh buffer") and `sc_unwind`, not measured. Every frame that names its def now starts with no table: `def-module-for`
    and the uni frame (`wuni-module-for`) call it. The wext frame's 1d table had the same exposure.
  - The comments on the frame table and THE TYPED CALL name the uni frame; "a boxed context only" is replaced by what
    the site answers in each context.
- `src/vs/wasm/backend.vs`:
  - `d-emit-typed-call`: `(wasm/typed-call l<p> fi sig arg… noff)`, then `(wasm/if :- :i32 … (i32.wrap_i64 [of the
    reinterpret for a double] l<p>) (d-box-local l<p>))`, or `(wasm/do (wasm/drop …) l<p>)` for an `any` result; the site
    noted. The arguments are `d-emit-rung` at 0xF2 / 0xF3 or `d-host-operand`, as the byte route's.
  - `d-emit-uni-call`: the same arm, in the same place.
  - `uni-module`: `ts` moved up; `cs` from `ra/uni-typed-calls`; `self` moved by `(count cs)`; the frame table set before
    the walks (on the backend's own buffer) and cleared after the raws; the trailing part is `(wasm/typed ts raws cs)`
    when either is non-empty.
- `src/vs/wasm/encode.vs`:
  - the `wasm/typed-call` arm: each argument under the signature's valtype as its hint, the name leaf, `call fi`,
    `local.set park` → `:i32` (the tag); `ftype` answers `:i32` for it.
  - `write-uni-module!` reads `cs` (the part's third item), passes it to `wuni-type-section-t`, writes the typed-call
    imports after the callee table's (so they never count toward its wide test), and uses `efi` for the `'entry` row,
    the exports, `invoke-bodies!` and `typed-bodies!`.
- `docs/type-system/U2-unboxing.md` §2.2 (d): the uni frame's site, as written; §4 rows TS-U2.15 and TS-U2.16.
- Pins (`test/xfail/type-system/u2/`):
  - `u2_typed_call_test.vs` (TS-U2.15): `the-uni-call-functypes` (16 B for two signatures, equal to
    `typed-call-functypes`' size, the bytes), `the-uni-type-section` (the narrow table then the typed calls: `[1 74 10]`
    and 76 B; with an instance first: `[1 81 11]`; none: `wuni-type-section`'s bytes), `the-uni-fit` (7 beside 66 B, 6
    beside 66 + 7), `the-uni-imports` (the import bytes and their type indices).
  - `u2_frame_def_test.vs` (TS-U2.16): `a-frame-naming-its-def-clears-the-typed-calls`.

What is the same and what differs between the routes:

- With no typed callee, which is every frame today (`ty-typed-sigs` answers []), `cs` is [] and both routes' bytes are
  unchanged: no import, no functype, `efi` the old index, the arm never taken.
- With typed callees, both routes import the same signatures in the same order at the same indices, and emit the same
  instruction sequence per site (args, name leaf, `call`, `local.set`, the `if`). ENCODE parity is not measured here
  (`toolchain/dsl-backend-parity` runs a pair's compiler; no pair carries this tree's emitter).

Not written: step 5b, a typed call in a rung context continuing raw at tag 0. It waits on C's ruling on tag 1 there
(in/u2.md 6:51 AM ET). Until then a rung context reads the site's handle as it reads any named call's answer.

## Checks

- Tier 1: `scripts/check-tier1` GREEN on `10cf94237` (the pre-commit hook; `check-dsl-backend-reuse`,
  `check-member-arity` and `check-mesh-hooks` among its lines).
- Compile-only check: `timeout 1800 scripts/corpus-emit -j 1 --out <scratch>/ce-5a jit_wasm.vs jit/runtime_abi.vs
  wasm/backend.vs wasm/encode.vs`, alone, 7:04:33–7:09:18 AM ET (285 s), on pair `95a011effe3a3f6b`.
  - Judged from each file's `forms.tsv`: every form that is not a `declare` has bytes, and none has a trip.

    | file | forms | declares | new / edited forms (bytes) |
    | --- | --- | --- | --- |
    | jit_wasm | 1423/1483 | 60 (+1: `declare w5-typed-calls-set!`) | edited: `w5-frame-def-set!` 1440, `w5-emit-uni-call` 15351 |
    | runtime_abi | 196/202 | 6 | new: `typed-call-ft-size` 605, `typed-call-ft!` 1280, `typed-call-imports!` 606, `uni-typed-calls` 1071; edited: `wuni-type-section-t` 1855, `wuni-type-section` 345, `wuni-module-for-bytes` 21700 |
    | backend | 305/323 | 18 | new: `d-emit-typed-call` 1124; edited: `d-emit-uni-call` 12377, `uni-module` 24577 |
    | encode | 174/178 | 4 | edited: `enc-form!` 31224, `ftype` 11279, `write-uni-module!` 8300 |

  - The tool's DIED verdict on each file (exit 1) is its known `declare` defect, not a form of this commit.
- The pins' red on the shipped pair, alone, 7:09:38–7:10:45 AM ET:
  - `VS_TEST_DIR=test/xfail/type-system/u2 timeout 300 bin/vs test -v u2_typed_call`:
    `WALLED(run: form 111 vs.jit-wasm/w5-typed-call-field)`, "unresolved callees: 67 in 1 file(s)",
    `VS-TEST: files=1 pass=0 fail=0 walled=1`.
  - `... bin/vs test -v u2_frame_def`: `WALLED(run: form 89 vs.jit-wasm/w5-unboxed-install!)`, "unresolved callees: 11
    in 1 file(s)", `VS-TEST: files=1 pass=0 fail=0 walled=1`.
  - Both wall on the first fn of this branch the file calls. I did not list the callees with `bin/vs compile` (at
    `7bc802566` that wrote a `.wasm` and `.names` into the tree). Both pins stay in `test/xfail/` until a pair carries
    them. `git status` after the runs: only this receipt, untracked.
- Not run: a probe pair or a link (both held), and the parity driver.

## Lost time and errors

- My 7:06 AM ET check-in listed tier 1 as still to run; it had run green at the commit.
- Two shell lines carried leftovers that did nothing: a `python_free=1` assignment, and a `sed` aimed at `/dev/null`
  that refused. Neither changed a file; no Python was invoked.
