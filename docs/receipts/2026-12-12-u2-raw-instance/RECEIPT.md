# U2 step 4 · THE RAW INSTANCE in the uni frame, DSL route (2026-12-12, ET)

Unit 7 carrying unit 2's lane, on ts/unit-2 after `18bf6b613`. This is the next step in the order C approved at 5:35 AM ET
("the boxing adapter first, then the raw rung body, wext first"), with a correction posted in the 6:20 AM ET check-in:
"wext first" was my own wording at 5:32, written before 1d showed that wext is no rung frame. The rung body is the uni
frame's, so the raw body goes there. Its default route is backend.vs; the bytes emitter is its twin. Per C at 5:35 AM ET,
until unit 1's type table lands, compile checks and pins are the right measure. Nothing in this receipt was run as a
program.

Written (unbuilt; no probe pair, no link — out/all.md 3:56 and 5:14 AM ET):

- `src/vs/jit_wasm.vs`:
  - THE RAW INSTANCE'S WATCH: `w5-typed-raw-watch`, `w5-typed-raw-note!` (called by `windex` and `local-windex`),
    `w5-typed-raw-watch!`, `w5-typed-raw-noted?`.
    - Every read of a parameter as its boxed argument goes through those two fns. A guarded parameter's read at a rung
      target is its i64 alias (`w5-rung-local-index`). The other in-body reads take their index from `local-windex`
      or are scratch locals (read: `backend.vs` 1218 / 1253, 1290-1309, 1401, 1555, 1768-1789, 1906-1930).
    - The watch only notes; no output changes.
  - `w5-typed-raw-slots env sig` is the eligibility test. It answers the slots of the sig's long params when they are
    exactly the frame's guarded longs, there is no string or array edge, there is no double param, and n ≤ 8.
    Otherwise it answers nil.
- `src/vs/wasm/backend.vs`:
  - `d-guarded-body` is split into `d-guarded-parts`, which returns [sets rung boxed noted?] with the rung walk under
    the watch, and `d-guarded-if`. The forms and their order are the same as before.
  - `d-typed-raw-slots` and `d-typed-raw` build each signature's [body tag] or 0:
    - the prologue sets each guarded long's alias from its raw param;
    - tag 0 when the sig's result is long and the body's `w5-rung-mt` is 0xF2: the body is walked again at 0xF2 under
      the watch;
    - otherwise tag 1, reusing `$entry`'s rung form;
    - both are wrapped by the scope wrapper `$entry` uses.
  - `uni-module`:
    - `ts`, `rs` and `gp` are computed before `body0`;
    - the scope wrapper is a local fn, `wrap`. `$entry`'s body is `(wrap body0 host-type)`, the same forms as before.
      `wrap` answers nil for a raw value with no park, and then the instance falls back to tag 1;
    - the trailing part is `(wasm/typed sigs raws)`.
  - New fns are declared at the namespace's `declare`.
- `src/vs/wasm/encode.vs`:
  - `write-uni-module!` reads `raws`, and its declared local types are bound once as `dt`.
  - `typed-bodies!` writes each instance: the raw one with `typed-raw-body!`, else the adapter. Each is noted as a
    typed row, then the section is closed.
  - `typed-raw-body!` writes, in order: `$entry`'s local declarations; `i32.const tag`; the body, encoded with params
    at the sig's valtypes; for tag 1, the adapter's conversion; `end`.
  - `typed-param-kw`.
- `src/vs/jit/runtime_abi.vs`: `typed-bodies-close`, the code section's count and size patch, shared by `typed-bodies`
  and the encoder. `typed-bodies`' bytes are unchanged.
- `docs/type-system/U2-unboxing.md` §2.2 (c): THE RAW INSTANCE as written, its limits and the correction; §4 row
  TS-U2.17.
- `test/xfail/type-system/u2/u2_raw_instance_test.vs` (TS-U2.17):
  - `the-qualifying-signatures` (over envs built with the guard keys);
  - `the-watch`.

  A pin that frames a real def needs a rung, which a user namespace's arithmetic does not form today: its `+` is the
  numeric tower's call (UP1 A2, as `test/vs/wasm/backend_uni_module_test.vs` says). That test gets a rung only by
  marking its analysis context a language namespace, which a new file does not do.

Not written, named in U2:
- The bytes twin: `wuni-module-for-bytes` still writes the adapter for every instance. `toolchain/dsl-backend-parity`
  will read a def with a raw instance as DIFFERS / ENCODE-DIFFERS until the twin is written. No def has signatures
  until unit 1's table lands, so nothing diverges today.
- The instance's own self-calls go through `$entry`, boxed. Raw calls from a rung context are step 5 (§2.2 (d)).
- If the second walk at 0xF2 gaps, the uni frame gaps for that def. Only defs with signatures take that walk.

Checks:
