# W4-A → W4-D hand-off: the TeaVM leg's inferred caps and shim index (seat cohost, 2026-11-29)

Branch: `claude/bazel-w4-teavm-b` (johnmn3/valuescript). Everything named below is at 9f4429d023dc6287c8f9de42f0e06be0bca6b82a
or later on that branch. Status: the W4-A gate is venue-green (W4A-1 RAN / PASS on J; REPORT.md §6). The shapes below are stable. The digests are box
digests; J’s are appended under §3.

## 1. What a teavm_library target exposes
`load("@rules_vs//teavm:defs.bzl", "teavm_library")`. The providers are in `bazel/rules_vs/teavm/providers.bzl`.

`TeavmInfo` (one per teavm_library target):
| field | type | meaning |
|---|---|---|
| `label` | string | `//<package>:<name>`. The package is relative to the module that defines the target (no repo prefix; the miniature's is `//:mini_java_teavm`). |
| `unit` | string | `ns` (default) / `record` / `lib`, the §3.3 granularity dial |
| `wasm` | File | `<name>.teavm/classes.wasm`, the wasm-gc module (the input to Layer-2 `build_proof`) |
| `shim_index` | File | `<name>.teavm.shim.edn`, the crossing surface (ships in the Wave-7 jar, §3.7) |
| `caps` | File | `<name>.teavm.caps.edn`, the Layer-1 **inferred** set plus findings |
| `tier3` | bool | `_TIER3_ADMITTED` in defs.bzl. True means build-twice was proven (box now, J via W4A-1); False means tier-2-only |

Also on each target:
- `DefaultInfo.files` = {wasm, shim, caps}.
- `OutputGroupInfo`: `teavm_shim` = {shim}, `teavm_caps` = {caps}. From the CLI:
  `bazel build --output_groups=+teavm_caps //:mini_java_teavm`.
- The budget attribute `caps` (`attr.string_list_dict`, the §3.1 per-sister map, e.g. `{"teavm": ["wasi:cli/stdout"]}`)
  is accepted and passed through, **not enforced**. Enforcement is W4-D's (D2: a hard error in libraries, a caps.edn
  lockfile gate for programs).

## 2. File formats (canonical EDN, byte-stable: `vs.toolchain.build-keys/canonical-edn` + "\n")
Shim index (`vs.toolchain.build-tags-java/shim-index`):
```
{:crossing [{:api "<JDK API>" :import "<module>/<name>"} …]   ; sorted by :import, function imports only (kind 0)
 :label "//…" :shim-index/version 1 :sister :teavm
 :unattributed ["<module>/<name>" …]}                         ; imports the table cannot attribute (each is a finding)
```
Caps (`infer` + `{:label :leg :teavm}`). The real fixture's file, verbatim:
```
{:by-api {"java.lang.String" #{} "java.lang.System#currentTimeMillis" #{"wasi:clocks/wall-clock"} "java.lang.System#out" #{"wasi:cli/stdout"} "java.lang.Throwable" #{} "java.lang.Throwable#getStackTrace" #{} "org.teavm.jso" #{"vsx:host"}} :caps {:teavm #{"vsx:host" "wasi:cli/stdout" "wasi:clocks/wall-clock"}} :findings [] :label "//:mini_java_teavm" :leg :teavm}
```
- `:caps {:teavm #{…}}` is the inferred set, in the §3.1 per-sister budget-map shape. Every name is a frozen
  `vs.cap/capabilities` key (`read-table` refuses any other).
- `:by-api` maps each crossing JDK API to its capability set. `#{}` means "crosses, needs nothing".
- `:findings` holds `{:finding :unattributed-import :import …}`, `{:finding :table-gap :api …}` or
  `{:finding :no-capability :api … :reason …}`. A non-empty findings list makes teavm_shim.vs exit 1, which fails
  the build. The rule never emits a silently empty tag.

## 3. Digests (box, fork 0068983c; W4A-1 on J pending)
| target | classes.wasm | shim.edn | caps.edn | inferred = proven |
|---|---|---|---|---|
| examples/miniature `//:mini_java_teavm` (fixture TimeFiles) | da4e62f8de42aca49fd49aec2aa7e484f3e1e979ba196dbbac082f9a9270f822 (122,848 B) | 46f3087f5c8c130ea255b23eb66cbf00be25bb645ea1d6ef073306453e6efb99 | 7ea8a0ac1d4feace99ac106e30000947f649f5ce82e26f03df406735729465cd | {vsx:host, wasi:cli/stdout, wasi:clocks/wall-clock} |
| `@rules_vs//teavm/testdata/probe:probe` | 7e4901403cb0794fad81dcc6996868a377d8a6629c073dd67be473aa641a0f73 (124,454 B) | d984f1e369ad53e75db34dcaf4511a6468aa73579d83193a870092469a31ac0a | 9cb750a898f2f519301d59220b943825502a83e6772df5dbfdeabec3693ce936 | same 3 |

Venue (J, W4A-1, receipt toby/coordinator-updates @ fc007cc9a7e61a3b69a2cea2986931fb1247fa66): the shim and caps for both targets are
**byte-equal** to the table above (BOX-EQUAL ×4). classes.wasm under Bazel is mini 79a355237819057b697415def6f9a613a610f0a961d8227b73dde327d111d953
(122,857 B) and probe a675e0ba80f9969cce9a4f13488d0693ab9d17a962555786b354ced24f68c40f (124,463 B), TWICE-EQUAL across two output bases
(Bazel’s javac; +9 B vs the box). GATE-B and GATE-C PASS on the venue module. `tier3` stays True.

Checked-in references:
- `bazel/rules_vs/examples/miniature/expected/mini_java_teavm.teavm.{shim,caps}.edn`
- `bazel/rules_vs/teavm/testdata/probe/expected/probe.teavm.{shim,caps}.edn`
- `toolchain/fixtures/teavm-{timefiles,probe}.wasm`

The table is `src/vs/toolchain/build_tags_java.edn` (sha256 2fdc6e19fa448b2f0bffa08de79b2258f889c7d72cfd2c45f4acc3bc6d87fe5b
at 9f4429d023). Tools: `bazel/rules_vs/tools/teavm_shim.vs` (8fd205ea…) and `teavm_gate.vs` (8f46e976…).

## 4. How to consume
**Starlark (a W4-D budget/drift rule or aspect):**
```
load("@rules_vs//teavm:providers.bzl", "TeavmInfo")
def _impl(ctx):
    t = ctx.attr.dep[TeavmInfo]
    # inputs to a VS-tool action: t.caps (inferred), t.wasm (prove with build_proof), t.shim_index
    # declared budget: the dep target's `caps` attr (string_list_dict), or the program's caps.edn
```
Use the files as action inputs. Don't parse EDN in Starlark; the checks are `.vs` tools (pure-VS rule). If a VS
launcher action reads them, give the guest real-file copies (defs.bzl `_guest_copy`, because Bazel's input symlinks
leave the WASI preopen).

**VS (`vs.toolchain.build-tags-java`, pure, no host interop):**
- `(read-table (slurp "src/vs/toolchain/build_tags_java.edn"))`
- `(module-imports bytes)` → sorted "module/name" function imports
- `(shim-index label imports table)`, `(infer index table)`
- `(check-index index imports)` → `{:missing :extra :exact?}`, i.e. gate (b)
- `(check-superset inferred proven)` → `{:ok? :missing :headroom}`. **`:missing` non-empty (proven ⊄ inferred) is
  W4-D's drift failure.** `:headroom` is budget, not an error (§3.6).
- Layer-2: `(vs.toolchain.build-proof/prove-module bytes)` → `{:imports :proven :unknown}`; `prove-module!` throws on
  an unknown import.

**Ready-made check (box or venue):**
`bin/vs run bazel/rules_vs/tools/teavm_gate.vs <classes.wasm> <shim.edn> <caps.edn>` prints GATE-B / GATE-C and
exits 0 only when (b) is exact and (c) holds. W4-D can reuse it as its drift probe for the TeaVM leg, or call
`check-superset` directly against the declared budget.

## 5. Things W4-D should know
- `java.nio.file` does **not** cross on TeaVM (an in-memory VFS), so the fixture infers no `wasi:filesystem`. A budget
  that grants filesystem to the TeaVM leg is headroom, not drift.
- `org.teavm.jso` imports map to `vsx:host` (the JS host bridge), and `wasm:js-string/*` maps to `java.lang.String` →
  #{}.
- The miniature's label is `//:mini_java_teavm`. The probe's is `//teavm/testdata/probe:probe` (fixed at 9f4429d023;
  it used to say `//bazel/rules_vs/…`). Labels carry no repo prefix, so key on `(label, leg)`.
- If W4A-1 shows a TWICE-DIFF on J, `tier3` goes False and the TeaVM actions carry no-remote-cache. The caps and shim
  outputs are still produced, so W4-D's checks don't depend on tier 3.
