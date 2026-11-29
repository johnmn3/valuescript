# JOB PROMPT (DRAFT — do not file) — W3-A fixture on J

Addressed to Toby. Lane: W3-A PREP (venue Bazel), seat jolt-clj-body.
This is a **draft**. It has not been posted as a JOB REQUEST and is not a
second filing of W3-A-VENUE-INSTALL-2026-11-29 (that job stays queued).
One heavy leg. Venue: J (`j.slaa.us`) preferred, or a bilbo/frodo lane.
Never hatch. Operator commands, not pipeline tooling.

## What this job is

Install (or reuse) Bazelisk v1.31.0 + Bazel 8.9.0 on J, put the output
base at `/home/john/j/bazel-out/ob-vs-mini` with the W3-A policy
fragments, check out the miniature fixture and this lane's workspace
skeleton, get `rules_vs` onto J from its already-pushed branch, then:

1. `bazel version`
2. the hello build
3. `bazel build //bazel/gen/src/mini:mini.core //bazel/gen/src/mini:mini.app`
   with `--incompatible_strict_action_env` and `--disk_cache`, writing an
   execution log
4. `bazel clean` and rebuild the same two targets (expect all disk-cache
   hits)
5. a **fresh output base**, same disk cache, rebuild again (expect all
   disk-cache hits)
6. return the summary lines and the engine-A keys

## Pins (verify sha256 on the venue before use)

- Bazelisk v1.31.0 linux-amd64
  sha256 `37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1`
  (`https://github.com/bazelbuild/bazelisk/releases/download/v1.31.0/bazelisk-linux-amd64`)
- Bazel 8.9.0 linux-x86_64
  sha256 `bc4b5efbaf8b1d85913fb0e6873e40e4d9b33244d30cbbbbcd1b7835d940f8fa`
  (via Bazelisk + `.bazelversion` `8.9.0`; Bazelisk will fetch the
  binary — check the downloaded file with `sha256sum`)

## J layout and protected paths

Output base (do not put this under `/` or under a protected tree):

- `/home/john/j/bazel-out/ob-vs-mini`

Also create, on the same big disk behind `/home/john/j`:

- `/home/john/j/bazel-out/user-root`
- `/home/john/j/bazel-out/disk-cache`
- `/home/john/j/bazel-out/repo-cache`
- `/home/john/j/bazel-out/bazelisk-home`
- `/home/john/j/w3a-fixture`      (checkout A)
- `/home/john/j/w3a-rules-vs`     (checkout B)
- `/home/john/j/w3a-skeleton`     (checkout C, or a worktree of C)

**Protected — never delete or move:** `/home/john/j/docker`, `rescued`,
`load-bb`, `cohost-jank-aot`, `atom.broker`, `tatwd-*`, `d15/d23/d24`,
`collation-*`, `clje-tally-verify`, `job-agent-runs`, `j-queue`,
`/home/john/.local`, `~/bn`.

## Checkouts

All three are `johnmn3/valuescript`. Do not force-push anything. Do not
push `rules_vs` from this job (it is already on origin).

A. **Fixture** (workspace sources + `bazel/gen/`):
   - branch `claude/bazel-w3-fixture`
   - sha `773b899840df003b7b93ebabad780344fab10043`
   - workspace root: `<A>/test-fixtures/build/mini`
   - Read that directory's `README.md`. Do not hand-edit `bazel/gen/`.

B. **rules_vs** (and the valuescript tree that provides `bin/vs`):
   - branch `bazel-grok/compiled-hosts-rules-vs`
   - sha `18af9626e387b4b222ee45bc14eb3bd9ead9fba4`
   - package: `<B>/bazel/rules_vs`  (file `vs/defs.bzl`)
   - Owner of this branch is the W3-C / compiled-hosts seat. Confirm
     with `git ls-remote origin refs/heads/bazel-grok/compiled-hosts-rules-vs`
     that origin still has this sha (or a descendant; if it has moved,
     use this exact sha as a detached checkout and say so in the receipt).
   - After checkout, **warm up the embedder before Bazel hashes the
     tree** (it is a tool input of `@vs`):

         cd /home/john/j/w3a-rules-vs
         export VS_ENGINE=wasmtime
         # If term/hosts/c/vs-embed is not already a built binary:
         ( cd term/hosts/c && ./build )    # or:
         bin/vs run bazel/rules_vs/tools/key_harness.vs --check

C. **W3-A skeleton + policy** (this lane):
   - branch `bazel-grok/jolt-clj-body`
   - sha: the commit that added `docs/w3a-venue-prep/jobs/J-FIXTURE-JOB.md`
     (the sha this prompt is staged from; see the mailbox UPDATES entry).
   - Copy:
     - `docs/w3a-venue-prep/fixture-skeleton/{MODULE.bazel,BUILD.bazel,.bazelrc,.bazelversion}`
       onto `<A>/test-fixtures/build/mini/`
     - `docs/w3a-venue-prep/policy/bazelrc.venue.fragment`
       → `<A>/test-fixtures/build/mini/.bazelrc.venue`
     - `docs/w3a-venue-prep/policy/POLICY.md`
       beside the output base:
       `/home/john/j/bazel-out/ob-vs-mini/POLICY.md`

   In `MODULE.bazel` replace the placeholders:

         RULES_VS_DIR  →  /home/john/j/w3a-rules-vs/bazel/rules_vs
         VS_TREE_DIR   →  /home/john/j/w3a-rules-vs

   In `.bazelrc` replace `WASMTIME_DIR` with
   `dirname "$(which wasmtime)"` (keep `/usr/local/bin:/usr/bin:/bin`
   after it). Leave `--action_env=HOME=/home/john` and
   `--action_env=TMPDIR=/tmp`. The file already has
   `--incompatible_strict_action_env` and `try-import %workspace%/.bazelrc.venue`.

   `.bazelrc.venue` (from the policy fragment) already pins:

         startup --output_user_root=/home/john/j/bazel-out/user-root
         startup --output_base=/home/john/j/bazel-out/ob-vs-mini
         startup --max_idle_secs=10800
         startup --host_jvm_args=-Xmx2g
         common  --repository_cache=/home/john/j/bazel-out/repo-cache
         build   --disk_cache=/home/john/j/bazel-out/disk-cache
         build   --experimental_disk_cache_gc_max_size=20G
         build   --experimental_disk_cache_gc_max_age=14d
         build   --experimental_disk_cache_gc_idle_delay=5m

   Confirm those paths exist (`mkdir -p` the bazel-out children listed
   above) and that `POLICY.md` sits beside `ob-vs-mini`.

## Preconditions (do these first, and quote the output)

    date; nproc; uptime
    df -h / /home /home/john/j /home/john/j/bazel-out
    which wasmtime; wasmtime --version
    # Proceed only if load is sane for `--jobs=4` / 4 CPUs in the venue
    # fragment; if load is high, wait or drop to --jobs=2 and say so.
    # Need a few GB free on the disk that holds /home/john/j/bazel-out.

Install Bazelisk into `/home/john/j/bazel-out/bin` (or `$HOME/.local/bin`
if that is already on PATH and is not a protected tree you would have to
rearrange). `export BAZELISK_HOME=/home/john/j/bazel-out/bazelisk-home`
and put Bazelisk first on `PATH`. The workspace `.bazelversion` is
`8.9.0`.

## Exact commands

Set:

    export PATH="/home/john/j/bazel-out/bin:$PATH"   # or wherever bazelisk is
    export BAZELISK_HOME=/home/john/j/bazel-out/bazelisk-home
    export VS_ENGINE=wasmtime
    WS=/home/john/j/w3a-fixture/test-fixtures/build/mini
    LOG=/home/john/j/bazel-out/w3a-fixture-logs
    mkdir -p "$LOG" /home/john/j/bazel-out/{ob-vs-mini,user-root,disk-cache,repo-cache,bazelisk-home}
    cd "$WS"

### 1. bazel version

    bazel version 2>&1 | tee "$LOG/bazel-version.txt"

Expect `Bazelisk version: v1.31.0` and `Build label: 8.9.0`.

### 2. Hello build

If a hello workspace is not already on J from W3-A-VENUE-INSTALL, a
minimal one is enough (scratch dir, not under a protected path):

    mkdir -p /tmp/w3a-hello && cd /tmp/w3a-hello
    printf '8.9.0\n' > .bazelversion
    printf 'module(name = "hello", version = "0.0.0")\n' > MODULE.bazel
    cat > BUILD.bazel <<'B'
    genrule(name = "hello", outs = ["hello.txt"], cmd = "echo hello > $@")
    B
    bazel --output_user_root=/home/john/j/bazel-out/user-root \
          --output_base=/home/john/j/bazel-out/ob-hello \
          --host_jvm_args=-Xmx2g \
          build --disk_cache=/home/john/j/bazel-out/disk-cache \
                --repository_cache=/home/john/j/bazel-out/repo-cache \
                --jobs=2 //:hello \
          2>&1 | tee "$LOG/hello-build.txt"
    cat bazel-bin/hello.txt | tee "$LOG/hello.txt"
    bazel --output_user_root=/home/john/j/bazel-out/user-root \
          --output_base=/home/john/j/bazel-out/ob-hello \
          --host_jvm_args=-Xmx2g shutdown

Expect `Build completed successfully` and `hello.txt` contents `hello`.
Then `cd "$WS"` again for the fixture.

### 3. Fixture first build (execution log on)

    cd "$WS"
    bazel build --announce_rc \
      --execution_log_json_file="$LOG/fixture-build1.json" \
      //bazel/gen/src/mini:mini.core //bazel/gen/src/mini:mini.app \
      2>&1 | tee "$LOG/fixture-build1.txt"

`--disk_cache`, `--incompatible_strict_action_env`, and the output base
come from `.bazelrc` / `.bazelrc.venue`. First build is expected to
execute the VsLibrary actions (not cache hits).

If this fails with `HOME: unbound variable`, the `.bazelrc` HOME pin was
not applied — stop and return the log. If it fails with
`ERROR src/mini/core.cljc (No such file or directory)` (the grok-box
rehearsal failed this way twice: multiplex worker, then
`--strategy=VsLibrary=standalone`; a manual run from the execroot
failed the same way because wasmtime preopens the execroot as
`/vs1-cwd`, not `/`), **do not retry a third time with the same
command**. Optionally try once with
`--experimental_worker_multiplex_sandboxing` and/or capture
`wasmtime` `--dir` lines. Return the logs and stop; do not claim cache
hits or engine-A execution-log keys. See
`docs/w3a-venue-prep/FIXTURE-REHEARSAL.md`.

### 4. Clean rebuild (must be all disk-cache hits)

    bazel clean 2>&1 | tee "$LOG/fixture-clean.txt"
    # disk-cache dir must still exist and must NOT be under the output base
    bazel build \
      --execution_log_json_file="$LOG/fixture-build2.json" \
      //bazel/gen/src/mini:mini.core //bazel/gen/src/mini:mini.app \
      2>&1 | tee "$LOG/fixture-build2.txt"

Expect a summary line of the form
`INFO: N processes: M disk cache hit, 1 internal`
with `M` covering both VsLibrary actions (and any other cacheable
actions in the build). A mere `1 process: 1 internal` on a *no-clean*
incremental rebuild is the local action cache, not the disk-cache proof.

### 5. Fresh output-base rebuild (same disk cache; must be all disk-cache hits)

    bazel shutdown
    # keep the same disk-cache; use a new output base
    bazel --output_base=/home/john/j/bazel-out/ob-vs-mini-fresh \
      build \
      --disk_cache=/home/john/j/bazel-out/disk-cache \
      --execution_log_json_file="$LOG/fixture-build3.json" \
      //bazel/gen/src/mini:mini.core //bazel/gen/src/mini:mini.app \
      2>&1 | tee "$LOG/fixture-build3.txt"
    bazel --output_base=/home/john/j/bazel-out/ob-vs-mini-fresh shutdown
    # shut down the original server too
    bazel shutdown

Command-line `--output_base` must actually win over `.bazelrc.venue`
(on the box, it did). If it does not, pass it as a startup flag before
`build` and confirm with `bazel info output_base`.

## Receipts to return

Quote these in the mailbox / job result, and keep the files under
`/home/john/j/bazel-out/w3a-fixture-logs` (or attach them):

- `df -h` and `uptime` from the start (and a second `df` after the
  builds if the cache grew a lot).
- `bazel version` key lines (Bazelisk + `Build label`).
- Hello summary line and `hello.txt` contents.
- Fixture build 1, 2, and 3 **summary lines** (the `INFO: N processes: …`
  lines). Build 2 and 3 should show disk cache hits covering the
  VsLibrary actions.
- **Engine A, column 1 — vs-leg action keys** (apples-to-apples with
  engine B). After a successful build, the worker writes
  `bazel-bin/bazel/gen/src/mini/mini.core.vs.key.edn` and
  `mini.app.vs.key.edn` (`{:label :leg :key}`). Return those `:key`
  values in full. They should be:

        mini.core  685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379
        mini.app   4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970

  Those are `vs.toolchain.build-keys/action-key` of the vs-leg-1 map
  over the real source bytes (`:cmd ["vs-leg" "src/mini/<file>"]`,
  `:env {}`, `:rule :vs.build/vs-leg-1`, unit digests
  `448f3ed0…` / `82b63ef7…`). They match engine B's published table
  (ds-lanes / W3-C `engine_b_keys.vs` over this fixture).

- **Engine A, column 2 — host Bazel spawn digests** from the execution
  log (`--execution_log_json_file`, field `digest.hash` on the
  `VsLibrary` spawns for those two labels). These will **not** equal
  the vs-leg keys above. Return them anyway, labelled as spawn digests.

- Do **not** expect the fixture-test numbers
  `54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb`
  (mini.core) and
  `82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0`
  (mini.app) to match either column. Those are engine B keys of a
  *synthetic* `eng/edit` whose unit digests are the literal strings
  `"core-1"` / `"app-1"` and whose action fields were never set
  (`:cmd []`, `:tool {:id nil :digest nil}`, `:env {}`, `:rule nil`).
  Full explanation: `docs/w3a-venue-prep/FIXTURE-REHEARSAL.md`.

- `bazel shutdown` confirmation (`pgrep` of the Bazel server should be
  0, or show only unrelated jobs). Confirm the disk cache was not
  deleted by `bazel clean` (it must not live under the output base).

## Box rehearsal (do not treat as venue proof)

On the grok box, 2026-11-29 11:49–11:55 ET, analysis succeeded but the
VsLibrary action failed twice with
`ERROR src/mini/core.cljc (No such file or directory)` after HOME was
pinned. Root cause: wasmtime preopens the execroot as `/vs1-cwd`, so
the worker's relative `slurp` misses the file. The skeleton, the key
comparison, and this prompt are on `bazel-grok/jolt-clj-body` under
`docs/w3a-venue-prep/`. rules_vs was not modified.
