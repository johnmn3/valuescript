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

The commit `33dd75ab6` was pushed before these checks finished, to bank the work. This section belongs to the next
commit.

- Tier 1 (the pre-commit hook on `33dd75ab6`): `TIER1: GREEN`, `check-dsl-backend-reuse` and `check-mesh-hooks`
  included.
- `timeout 1800 scripts/corpus-emit -j 1 --out <scratch>/ce-raw jit_wasm.vs jit/runtime_abi.vs wasm/backend.vs
  wasm/encode.vs`, alone, 6:29:05–6:33:57 AM ET, on the shipped pair `valuescript.wasm` (sha 95a011effe3a3f6b). Judged
  from each file's forms table: every form that is not a `declare` reported, 0 trips.
  - `jit_wasm.vs`: 1420/1479 (189 s). The 59 unreported forms are 59 `declare`s; 0 trips. That is 5 more than
    `992879b2c`'s 1415:
    - new: `w5-typed-raw-watch` 355 B, `w5-typed-raw-note!` 619, `w5-typed-raw-slots` 2614, `w5-typed-raw-watch!`
      526, `w5-typed-raw-noted?` 525;
    - edited: `windex` 635, `local-windex` 655.
  - `jit/runtime_abi.vs`: 191/197 (12 s). The 6 unreported forms are 6 `declare`s, one of them new
    (`typed-bodies-close`); 0 trips.
    - new: `typed-bodies-close` 619 B;
    - edited: `typed-bodies` 762.
  - `wasm/backend.vs`: 305/323 (62 s). The 18 unreported forms are 18 `declare`s (one of them edited); 0 trips. That
    is 4 more than piece 2's 301/319:
    - new: `d-guarded-parts` 1364 B, `d-guarded-if` 460, `d-typed-raw-slots` 605, `d-typed-raw` 2517;
    - edited: `d-guarded-body` 495, `uni-module` 24115.
  - `wasm/encode.vs`: 174/178 (29 s). The 4 unreported forms are 4 `declare`s; 0 trips. That is 3 more than piece 2's
    171/175:
    - new: `typed-param-kw` 541 B, `typed-raw-body!` 1544, `typed-bodies!` 1133;
    - edited: `write-uni-module!` 7321.
  - The tool's DIED verdict on each file (exit 1) is its known `declare` defect, not a form of this commit.
- The pin's red on the shipped pair: `VS_TEST_DIR=test/xfail/type-system/u2 timeout 300 bin/vs test -v
  u2_raw_instance`, alone, 6:33:57–6:34:27 AM ET.
  - Result: `WALLED(run: form 93 vs.jit-wasm/w5-typed-raw-slots)`, "unresolved callees: 23 in 1 file(s)",
    `VS-TEST: files=1 pass=0 fail=0 walled=1`.
  - `bin/vs compile` of the file lists them, all this commit's: `w5-typed-raw-slots` ×14, `w5-typed-raw-noted?` ×4,
    `w5-typed-raw-note!` ×3, `w5-typed-raw-watch!` ×2.
  - The pin stays in `test/xfail/` until a pair carries them.
- Not run: a probe pair or a link (both held), and the parity driver. No module has a raw instance until a def has
  signatures (unit 1's table), so a module's bytes cannot show it yet.
- Lost time: about 1 minute. I first launched these checks with a shell `&`, which detaches them, against the
  conduct rule. I stopped all five of its processes and relaunched as a tracked background task (6:28 → 6:29).
