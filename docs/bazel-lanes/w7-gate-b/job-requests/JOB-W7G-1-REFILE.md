# FILED 2026-11-30 7:54 AM ET — John approved 7:42 AM ET ("Yes, file both Wave 7 jobs now"). To Toby, per toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md @ bd9325cd0a (same route as W4-D-STANDING-GATES-2026-11-29). Run this one first; W7-PREVIEW-BATTERY-1 after (one heavy leg per lane).
# Pin re-checked at filing (fresh fetch 7:54 AM ET): claude/bazel-w7-gate still b687ca58a0, no integration move -> pin unchanged 0557ea0a29 (gate-b code tip). Per Toby, W7G-1 does not hold the code landing. Rebase onto integration when Wave 6 lands, then re-pin.
# Re-filing of JOB-W7G-1 for the W7 gate, owned by jolt-clj-body since the coordinator's 5:15 AM ET reply (cohost silent).
# REBASE PENDING: Wave 6 is HELD (Toby 4:15 AM ET, W6-A (2)). Once Wave 6 lands on integration, this branch is rebased
# onto it (new merge, fresh checks) and the pin below is replaced. Until then the pin is the gate-b code tip.
#
# Pin: johnmn3/valuescript bazel-grok/jolt-clj-body-w7-gate-b @ 0557ea0a294fdbaee5c8f660d647036d0770be5a (code tip)
#   = claude/bazel-w7-gate @ b687ca58a0 (cohost amended tip; code identical to 6ceb44920d + JOB file)
#   + 0557ea0a29 census fix picked from bazel-grok/jolt-clj-body-w7-preview 875073c168 (build/proof.edn +6 proven sets).
#   W7 gate's own generators re-run on gate-b: build-gen 543 · build-starlark 55 (stamp 367ae25f37) · build-proof --tree
#   383 / 0 unknown — no further change. Later commits on the branch are docs only.
#   The pushed name is bazel-grok/*; a claude/bazel-w7-gate-b name is not pushed by this lane without John's approval.
#
# Box green counts on 0557ea0a294fdbaee5c8f660d647036d0770be5a (2026-11-30 5:22–5:25 AM ET, wasmtime 45.0.1; docs/bazel-lanes/w7-gate-b/runs/):
#   W7 census RED x6 BEFORE (b687ca58a0 proof.edn): check-caps-drift exit 1 -> AFTER: GREEN 379 artifacts, all proven
#   check-build-gen-fresh PASS both halves · check-build-lock GREEN 2 lockfiles · records stale 0 · doubled 0 (18634)
#   build-proof --tree 383 / 0 unknown / 23 refused · build-proof --package mini PACKAGED 8/8 (:lpy PROVEN; out/ staged)
#   The job's own legs (in-VS / wasmtime / JVM) were NOT re-run on the box for gate-b; the census fix touches only
#   build/proof.edn, so every input sha256 in (5) below is unchanged.
#
# --- original JOB-W7G-1 text follows, re-pinned (SHA= line) to the gate-b code tip ---

# JOB REQUEST — addressed to Toby
# Lane: WAVE 7 GATE (W7-A jar caps · W7-B JIT cache + JVM runner · W7-C one jar, three execution points) — seat cohost
# Job id: W7G-1 (the Wave 7 gate battery on a venue, from one fresh checkout of claude/bazel-w7-gate)
# Authority: coordinator reply 2026-11-30 1:16 AM ET (bazel-grok/cohost 3ef7ac5044): "assemble the WAVE 7 GATE as one
#   venue JOB REQUEST on a branch claude/bazel-w7-gate cut from integration 9c8cd10153"; John approved 1:20 AM ET.
# (ORIGINAL cohost W7G-1 status, kept for history — NOT this re-filing) FILED 2026-11-30 1:49 AM ET (cd42f74ce2); AMENDED 2026-11-30 ~2:35 AM ET — W7-A jar caps merged, the tree
#   below is complete: READY TO RUN. A receipt request; the lane does not wait on it.
# Format: toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md. One heavy leg (the in-VS compiled run, ~16–20 min at load ~6).
# Venue: J (or bilbo/frodo if Toby routes it there — it is this lane's longest job). Not hatch, not a seat's box.
# No Bazel. Never write under /home/john/j or any protected J path (docker, rescued, atom.broker, tatwd-*,
# collation-*, job-agent-runs, j-queue, /home/john/.local, ~/bn). Nothing is pushed by the job.

1. What runs — on the venue, the block below in one bash shell, stdout+stderr logged to `$VA/w7g-1.log`.

```
set -uo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-w7/w7g-1}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA (protected J path)"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
SHA=0557ea0a294fdbaee5c8f660d647036d0770be5a          # johnmn3/valuescript bazel-grok/jolt-clj-body-w7-gate-b (code tip; filed pin)
echo "TOOLS java=$(java -version 2>&1 | grep -v 'Picked up' | head -1) clojure=$(clojure --version 2>&1 | grep -v 'Picked up' | head -1) wasmtime=$(wasmtime --version) gcc=$(gcc --version | head -1)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"

# --- stage ---
rm -rf valuescript && git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git valuescript
git -C valuescript checkout -q "$SHA" && test "$(git -C valuescript rev-parse HEAD)" = "$SHA" || { echo "STAGE-FAIL"; exit 8; }
R=$VA/valuescript; E=$VA/evidence; rm -rf "$E"; mkdir -p "$E"; cd "$R"
export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=900
F=test-fixtures/build/w7-invs
(sha256sum $F/mini-core-compiled.wasm $F/mini-core-compiled.jar $F/mini-core-compiled.capmap.edn \
           $F/mini-core-print-42.jar $F/mini-core-sockets.jar test-fixtures/build/jit/mini.core.jar) | tee "$E/inputs.sha256"
POL="wasi:cli/environment,wasi:cli/exit,wasi:cli/stderr,wasi:cli/stdin,wasi:cli/stdout,wasi:clocks/monotonic-clock,wasi:clocks/wall-clock,wasi:filesystem/preopens,wasi:filesystem/types,wasi:io/poll,wasi:io/streams"
#   POL = caps.edn's :vs grant for //src/mini:mini.core minus wasi:random/random (the leg imports random_get)

# --- (1) the gate battery in VS: the in-VS point RUNS the compiled leg here; wasmtime/JVM receipts are re-checked ---
S=$(date +%s)
bin/vs test -v -j 3 'invs_(compiled|three_point|jvm|wasmtime|runner)_test|build_(jit|jar)_test' 2>&1 | tee "$E/tests.log"
echo "TESTS-WALL-SEC $(( $(date +%s)-S ))"

# --- (1b) W7-A: the miniature jars packed twice from the landed lock — byte-equal packs, the digests below ---
bin/vs run toolchain/print-jar-digests.vs 2>&1 | tee "$E/jar-digests.txt"; echo "DIGEST-EXIT ${PIPESTATUS[0]}"

# --- (2) wasmtime point, LIVE on the venue: the same admission prints the argv; run it as printed ---
mkdir -p "$E/wt" "$E/wt-refused"
bin/vs compile toolchain/invs-wasmtime.vs -o "$VA/invs-wasmtime.wasm"; echo "CLI-COMPILE-EXIT $?"
WT="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ --env PWD=$R $VA/invs-wasmtime.wasm"
$WT --jar $F/mini-core-compiled.jar --leg vs -o "$E/wt/mini.core.vs.wasm" 2>&1 | tee "$E/wt/admit.txt"
ARGV=$(grep '^wasmtime run ' "$E/wt/admit.txt" | tail -1)
echo "WT-ARGV $ARGV"
(cd "$E/wt" && $ARGV </dev/null > out.txt 2> err.txt; echo "WT-EXIT $?")
$WT --jar $F/mini-core-compiled.jar --leg vs -o "$E/wt-refused/mini.core.vs.wasm" \
  --policy "$POL" 2>&1 | tee "$E/wt-refused/admit.txt"; echo "WT-REFUSED-EXIT ${PIPESTATUS[0]}"
test -e "$E/wt-refused/mini.core.vs.wasm" && echo "WT-REFUSED-LEG-WRITTEN (FAIL)" || echo "WT-REFUSED-NO-LEG"

# --- (3) JVM + endive point, LIVE: fresh JIT cache, run twice (miss, then hit), then refused by its OWN check ---
cd "$R/hosts/jvm"; J=../../$F; C=$VA/jit-cache; rm -rf "$C"
for N in 1 2; do
  clojure -M:endive-point $J/mini-core-compiled.jar --cache "$C" --leg vs --capmap $J/mini-core-compiled.capmap.edn \
    --receipt "$E/jvm-run$N.edn" </dev/null > "$E/jvm-out$N.txt" 2> "$E/jvm-err$N.txt"; echo "JVM$N-EXIT $?"
  grep 'endive-point:' "$E/jvm-err$N.txt"; done
clojure -M:endive-point $J/mini-core-compiled.jar --cache "$C" --leg vs --capmap $J/mini-core-compiled.capmap.edn \
  --policy "$POL" </dev/null > "$E/jvm-outR.txt" 2> "$E/jvm-errR.txt"; echo "JVMR-EXIT $?"
grep 'endive-point:' "$E/jvm-errR.txt" | cut -c1-160; echo "JVMR-STDOUT-BYTES $(wc -c < "$E/jvm-outR.txt")"

# --- (4) W7-B: the miniature jar on a machine that never built it, from the committed tier-2 cache + JIT only ---
rm -rf "$VA/w7b-cache"; cp -r ../../test-fixtures/build/jit/endive-gate/cache "$VA/w7b-cache"
clojure -M:endive-jit ../../test-fixtures/build/jit/mini.core.jar --cache "$VA/w7b-cache" --input argv \
  --receipt "$E/w7b-run.edn" > "$E/w7b-out.txt" 2> "$E/w7b-err.txt"; echo "W7B-EXIT $?"
grep 'endive-jit:' "$E/w7b-err.txt"
cmp "$E/w7b-out.txt" ../../test-fixtures/build/jit/endive-gate/out1.txt && echo "W7B-OUTPUT-IDENTICAL" || echo "W7B-OUTPUT-DIFF"

# --- (5) identical output across the points (in-VS is asserted byte-equal inside invs_compiled_test) ---
cd "$E"
printf ':mini.core/ok\n' > expect.txt
for f in wt/out.txt jvm-out1.txt jvm-out2.txt; do cmp expect.txt "$f" && echo "SAME $f" || echo "DIFF $f"; done
sha256sum wt/out.txt jvm-out1.txt jvm-out2.txt w7b-out.txt
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
```

2. Staged from:
   - johnmn3/valuescript, branch `claude/bazel-w7-gate`, sha `6ceb44920d66a3eb3e40f3d616d65eb799aeacd2` (the code tip;
     the amending filing commit on top changes only this file). Cut from integration `claude/zealous-lamport-t99phl` @
     `9c8cd101530a7775335d9b72e726eb58833d9148` (Wave 4 landing), then:
     - c711d85cbd merge `claude/bazel-w7-invs-runner` @ `a6b4f236b5` (W7-C; carries teavm-driver's JVM runner @ d5b6daf7b7
       and 1brc's -b tip 6ac949290c). The 13 W4-D files it carried as pre-landing copies resolve to integration's landed
       versions (supersets); mini.core's `:vs` caps are unchanged, so every jar sha256 below holds.
     - 9b0ff85ae2 merge `claude/bazel-w7-jvm-runner` @ `e2a6e87a95` (W7-B; deterministic JIT artifact; W7B-1 RESULT #19
       PASS on bilbo, atom.broker lane-m/bilbo-mailbox 54f8875).
     - 99a0c39bb7 regenerate: build-gen 543 targets, build-starlark 55 files (tree stamp 367ae25f37…);
       `check-build-gen-fresh.vs /` PASS both halves.
     - 6ceb44920d merge `claude/bazel-w7-jar-caps` @ `d466e2883d95c761ac980a56df1277eddb13ad99` (W7-A; 1brc GREEN 72/0,
       bazel-grok/1brc @ 818ae6f669; carries integration 9c8cd10153 via 1c5a59a515). Clean merge; `check-build-gen-fresh.vs /`
       PASS both halves with no regeneration. Every jar sha256 below is unchanged by it.

3. Needs: 4 cores, 8 GB, about 25–35 min (the in-VS run of the compiled leg alone is ~16 min at load ~6 on a 10-core
   box). On PATH: git, gcc (bin/vs builds term/hosts/c/vs-embed on first use), wasmtime 45.0.1, JDK 21, Clojure CLI.
   Network: github.com (clone), Maven Central (run.endive 1.2.0 compiler/runtime/wasm/wasi + ASM on first resolve).
   No Bazel. If the venue's JVM prints `Picked up JAVA_TOOL_OPTIONS` (bilbo does), the TOOLS line already filters it.

4. Outputs: `$VA/w7g-1.log` and `$VA/evidence/` (inputs.sha256, tests.log, jar-digests.txt, wt/{admit.txt,out.txt,err.txt},
   wt-refused/admit.txt, jvm-run{1,2}.edn, jvm-{out,err}{1,2,R}.txt, w7b-run.edn, w7b-{out,err}.txt). Return them through
   Toby; if pushed, push only to `bazel-grok/jolt-clj-body-w7gate` under `docs/bazel-lanes/w7-gate-b/venue-w7g-1/`, never force (re-filing: this lane owns the W7 gate and does not push claude/*).

5. Expected (box re-derivation on this tree, 2026-11-30 2:05–2:30 AM ET on 6ceb44920d, wasmtime 45.0.1, OpenJDK 21.0.13.1; a reference,
   not the receipt):
   - inputs.sha256: mini-core-compiled.wasm 1,842,479 B `45d2534d02f1e49cccfacf382715f68d133a5eb192ae095e94921386ae1eee41`;
     mini-core-compiled.jar `c5a680ca0298460f7b03f2570ee7af3f8dd51da5509a8a6a039866f3d91e8cae`;
     mini-core-compiled.capmap.edn `764a91e92f7e8cc146d3c54b20b2b19e5b012e4172f6534b965ea833a27f24ce`;
     mini-core-print-42.jar `b9e5326c18e79b82ef4cece4be16b19a63bb4aad69e7ae7d8b45c8bcd71b1fe4`;
     mini-core-sockets.jar `9ae72b668b40354dad1b0995cd32acb499d87178d171760fae33bf1ebb19fd0e`;
     jit/mini.core.jar `43f9acb5ecd597c21e5575e30f00ef8195cb15ab8d81f775d647fe9c89bcc1c4`.
   - (1) tests.log: invs_compiled_test 39/0 · invs_three_point_test 44/0 · invs_jvm_test 40/0 · invs_wasmtime_test 41/0 ·
     invs_runner_test 39/0 · build_jit_test 35/0 · build_jar_test 72/0 · `VS-TEST: files=7 pass=7 fail=0 walled=0` (box: 1,372 s wall, `-j 3`, load ~10–17).
     (invs_compiled_test carries `;; vs-test-timeout: 5400`; a walled run under heavy load is a load receipt, not a fail.)
   - (1b) jar-digests.txt, DIGEST-EXIT 0, then `OK`:
     `//src/mini:mini.core bytes=1188 sha=5e5617ce28db05700fcf5b067331240d1c4729e7b70402ee5f53a0e207c5e675 … equal=true`;
     `//src/mini:mini.app bytes=1183 sha=fcc95d738cb53d150662d2f3a5363d2fadfa732a306270b008557fb4a5ed7d90 … equal=true`;
     `//:mini_paths bytes=754 sha=b526720b49fe70c8cd99e589867b1b9178114d835fc1acbdbe1e1d6c02b4ba12 … equal=true`.
   - (2) admit.txt CLI-COMPILE-EXIT 0; `ADMITTED //src/mini:mini.core leg :vs jar sha256 c5a680ca… leg sha256 45d2534d…` and the argv
     `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 -S cli=y -S inherit-network=n
     -S tcp=n -S udp=n -S allow-ip-name-lookup=n -S http=n -S keyvalue=n -S inherit-env=n -S inherit-stdin=y
     -S inherit-stdout=y -S inherit-stderr=y --dir .::/ $E/wt/mini.core.vs.wasm`; WT-EXIT 0; wt-refused:
     `REFUSED wasi:random/random :invs-runner/refused: …`, WT-REFUSED-EXIT 1, WT-REFUSED-NO-LEG.
   - (3) JVM1-EXIT 0 `endive-point: miss 6500913798bd432e9629568823c51ef2f028f88b4043b42c1c34034c735c1556`; JVM2-EXIT 0
     `endive-point: hit 65009137…1556`; JVMR-EXIT 3 `endive-point: REFUSED wasi:random/random instantiation refused:
     //src/mini:mini.core leg :vs (sha256 45d2534d…)`, JVMR-STDOUT-BYTES 0. A different key on the venue (platform/JVM in
     the key) is legal; report it.
   - (4) W7B-EXIT 0, `endive-jit: hit 7b68c41270644c1cfa50371da70beb9352f247665d8eaa72e2308c870d89a1ce`,
     W7B-OUTPUT-IDENTICAL, stdout sha256 `0e2861244001f9d60fe2159b93ee4ee2abc4ff22c637d870f41d6873a89cfe0c`.
   - (5) three `SAME` lines; wt/out.txt, jvm-out1.txt, jvm-out2.txt sha256 all
     `65830eae5329be66dde22ba61aaae8e6d3029b970236205f57e37b17507d21cc` (= sha256 of `:mini.core/ok\n`).

   **Gate criteria (all must hold):**
   - W7-A jar caps: build_jar_test 72/0 — each miniature jar's META-INF/vs/caps.edn :caps is edn-equal (and render-edn
     byte-equal) to the landed lockfile's proven :caps; print-jar-digests packs each jar twice, `equal=true` ×3.
   - In-VS: invs_compiled_test 39/0 — the in-VS engine runs the compiled leg to `:mini.core/ok\n`, exit 0, equal to both
     receipts; under POL it refuses `wasi:random/random` at admission (nothing run) and at the per-call gate.
   - wasmtime: the live run prints `:mini.core/ok\n`, exit 0, from the argv the VS admission printed; under POL the
     admission refuses `wasi:random/random` by name, writes no leg, starts no wasmtime (exit 1).
   - JVM + endive: live runs print `:mini.core/ok\n`, exit 0, miss then hit on one key; under POL the JVM point's own check
     refuses `wasi:random/random` by name, exit 3, no output. W7-B: never-built hit on 7b68c412…, output identical.
   - Identical output: wasmtime and both JVM runs byte-equal `:mini.core/ok\n` (in-VS is asserted equal in the test).
   - The miniature-jar three-point battery (print-42 `42\n` at all three; `wasi:sockets/tcp` refused by name) stays green.

6. Receipt fields (the venue fills these; do not copy the box numbers):
   - TOOLS / LOAD-START / LOAD-END:
   - inputs.sha256 (6 lines):
   - tests.log per-file counts + VS-TEST line; TESTS-WALL-SEC:
   - jar-digests.txt (3 lines + OK) / DIGEST-EXIT:
   - WT-ARGV / WT-EXIT / wt/out.txt / WT-REFUSED line + exit + NO-LEG:
   - JVM1/JVM2 exit + miss/hit key; JVMR exit + REFUSED line + stdout bytes:
   - W7B exit + hit key + IDENTICAL:
   - SAME|DIFF ×3 and the sha256 lines:
FILED 7:54 AM ET — John approved 7:42 AM ET.
