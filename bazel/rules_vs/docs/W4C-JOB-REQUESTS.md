# W4-C (Go + jank rules) — JOB REQUESTs (format: toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md)

Receipt requests only: every gate below already runs on the box off-Bazel (see the lane's REPORT.md); the venue
numbers fold in when they come back. Staged from johnmn3/valuescript branch `claude/bazel-w4c-go-jank` @ `e34ea028b4fec9a8e9c6b4d3e9bd9eb8a2fa6700`
(RE-FILING 2026-11-30 00:13 ET — **W4C-E2 only, at 5339c11556b579b51f22bae0cf4d005b1c2d3647** (fix 5339c11556: JankCpp gets its own writable HOME, receipt 6671020442 'Permission denied [/.cache/jank/…]'; W4C-A/D/E have PASSED: 8faabaeaae, 533d4d7c97, 4e02937e02 — the D checker nit is fixed too). VENUE: J, bilbo or frodo, whichever runs first (John t212u/t213u/t215u). Previous: RE-FILING 22:20 ET at e34ea028b4fec9a8e9c6b4d3e9bd9eb8a2fa6700 — W4C-D, W4C-E and W4C-E2 only (W4C-A PASSED at 21476d9450, receipt 8faabaeaae; it need not re-run, though D still needs its glojure CAS staging — run A's staging lines first if the venue's CAS lacks 3150d5b9…). Fixes in e34ea028b4 against the 21:27/21:29/21:34 ET receipts: D files the cquery as one expression (6c89d30326); E adds -isystem for the wasm32-wasip1 libc++ (a675c911b4); E2 extracts the deb's data.tar.zst in the sister extension (a256135440). John t214u 21:59 ET; Coordinator 10:00 PM c66e6f4 lists D/E/E2 as wanted venue jobs. VENUE: J, bilbo or frodo, whichever runs first (John t212u/t213u). Previous: RE-FILING 21:20 ET at 21476d9450938481e6c09e30237663652e575231 — after the venue-failure fixes: 2caee1d22d re-pins sister_glojure to the reproducible linux/amd64 static build 3150d5b9… (W4C-A/D) and commits the jank deb into the CAS stand-in (W4C-E/E2); 21476d9450 makes the cc route fetch only llvm (W4C-E). VENUE: J, bilbo or frodo, whichever runs first — John t212u 21:12 ET "bilbo and frodo are back up", t213u 21:14 ET "use them only for the longest jobs" (these are Bazel builds, venue-only). Earlier: FOLLOW-UP FILING 18:04 ET at c037da7de03c0f4915e92bb60dfc946c4fb30c46 — the lane tip after the vocabulary corrections 3c163e7d3a and the lane REPORT c037da7de0; first re-filing 2026-11-29 17:41 ET at c3606e2cc949bee280d2b2fc834f7134f7b22b37 (e787705b35) after the integration merge ae99ee3df7. ls-remote verified; supersedes the 2c8fa5d1a3 staging — receipt requests, Toby runs them per the Coordinator's 5:45 PM ET reply)
(ls-remote verified at filing). `<R>` = the venue checkout of that sha. One heavy leg at a time, in the order
W4C-A, W4C-D, W4C-E, W4C-E2. Venue: W3-A's (Bazelisk + Bazel 8.x, output base on the big disk), the W3C-2 precedent.

Common needs: Bazel 8.x via Bazelisk; network at fetch (BCR: rules_go 0.65.0, rules_java 8.6.1; go.dev: the
go1.27.3 SDK for rules_go; github.com: wasi-sdk-24 tarball, sha256-pinned); on PATH: **go 1.27.3** (the glojure
runtime digest 3150d5b9… is go1.27.3's reproducible linux/amd64 static build, GOOS/GOARCH/CGO_ENABLED pinned in the command; any go ≥ 1.21 on PATH works — the job pins GOTOOLCHAIN=go1.27.3, which fetches that toolchain; J has Go 1.27.4 per the W3-D-3 receipt), wasmtime 45.0.1, gcc, git, sha256sum. 2+ cores, 4 GB.

---

## JOB REQUEST W4C-A — gates (a) (b) (c): the miniature's Go dep builds under host Bazel; os/exec finding fires; proven ⊆ inferred

1. **What runs**
   ```
   cd <R> && export VS_ENGINE=wasmtime && E=$PWD/bazel/rules_vs/docs/evidence/venue-w4c && mkdir -p $E
   CAS=$HOME/.cache/vs-build && mkdir -p $CAS/cas
   # stage the glojure sister runtime into the tier-2 CAS by digest (W3-D pin, reproducible build)
   rm -rf /tmp/w4c-glj && git clone -q --depth 1 --branch v0.7.22 https://github.com/glojurelang/glojure.git /tmp/w4c-glj
   test "$(git -C /tmp/w4c-glj rev-parse HEAD)" = 28890e905f38cb8f136e681b920b09abbc5ba1f2
   (cd /tmp/w4c-glj && env GOOS=linux GOARCH=amd64 GOAMD64=v1 CGO_ENABLED=0 GOEXPERIMENT= GOTOOLCHAIN=go1.27.3 GOFLAGS=-buildvcs=false go build -trimpath -o glj ./cmd/glj)   # pin toolchain, platform and cgo off: the digest depends on each
   file /tmp/w4c-glj/glj >> $E/glj.file   # expect: ELF 64-bit LSB executable, x86-64, statically linked
   D=$(sha256sum /tmp/w4c-glj/glj | cut -d' ' -f1); echo "$D" > $E/glj.sha256; GOTOOLCHAIN=go1.27.3 go version >> $E/glj.sha256; GOTOOLCHAIN=go1.27.3 go env GOOS GOARCH GOAMD64 CGO_ENABLED GOFLAGS >> $E/glj.sha256
   cp /tmp/w4c-glj/glj $CAS/cas/$D
   bin/vs run bazel/rules_vs/tools/key_harness.vs --check      # warm-up: builds term/hosts/c/vs-embed BEFORE Bazel hashes the tree
   cd bazel/rules_vs/examples/w4c
   F="--repo_env=VS_CAS_ROOT=$CAS --action_env=HOME --action_env=PATH --output_groups=+caps,+native_records,+modules"
   bazel build $F --execution_log_json_file=$E/exec-a.json //:minihttp //:miniprobe //:execer 2>&1 | tee $E/build-a.log
   cp -L bazel-bin/minihttp.caps.edn bazel-bin/miniprobe.caps.edn bazel-bin/miniprobe.proof.edn bazel-bin/execer.caps.edn $E/
   cp -rL bazel-bin/minihttp.legjar bazel-bin/miniprobe.legjar $E/
   ```
2. **Staged from**: johnmn3/valuescript, `claude/bazel-w4c-go-jank` @ `e34ea028b4fec9a8e9c6b4d3e9bd9eb8a2fa6700`.
3. **Needs**: the common needs above; ~10–20 min first build (rules_go SDK fetch, @vs tree hash, VS tool compiles ~30 s each).
4. **Outputs** (committed back to `claude/bazel-w4c-go-jank` under `bazel/rules_vs/docs/evidence/venue-w4c/`):
   glj.sha256 + glj.file (expect 3150d5b90430aef5387bddeb43abf9cd2932698eb3e4fa99ca82319803640c1e, a static x86-64 ELF — re-pinned
   2026-11-29 21:10 ET from c1ba8325…, which was a wasip1/wasm build, see MODULE.bazel; a different value means the
   venue's Go differs and the sister fetch fails by digest — report it, that is the measurement), build-a.log, exec-a.json,
   the caps/proof EDN files. Expected (box, off-Bazel): miniprobe.proof.edn `:over []`, proven 14 ⊆ inferred 21;
   execer.caps.edn one finding `{:finding :process-spawn :package "os/exec" :site {… :line 8}}` and no exec-derived cap.

---

## JOB REQUEST W4C-D — gate (d): Go build-twice — two checkouts, two output bases, reversed target order, digests equal

1. **What runs** (after W4C-A, which stages the glojure blob into the CAS)
   ```
   cd <R> && export VS_ENGINE=wasmtime && E=$PWD/bazel/rules_vs/docs/evidence/venue-w4c/twice && mkdir -p $E/a $E/b
   CAS=$HOME/.cache/vs-build
   rm -rf /tmp/w4c-twice-b && git worktree add --detach /tmp/w4c-twice-b e34ea028b4fec9a8e9c6b4d3e9bd9eb8a2fa6700
   F="--repo_env=VS_CAS_ROOT=$CAS --action_env=HOME --action_env=PATH --output_groups=native_records,modules"
   (cd bazel/rules_vs/examples/w4c && bazel --output_base=$HOME/.cache/w4c-ob-a build $F //:minihttp //:miniprobe 2>&1 | tee $E/a/build.log \
     && L=$(bazel --output_base=$HOME/.cache/w4c-ob-a cquery $F --output=files '//:minihttp + //:miniprobe' 2>$E/cquery-a.log) \
     && test -n "$L" && cp -L $L $E/a/)
   (cd /tmp/w4c-twice-b/bazel/rules_vs/examples/w4c && bazel --output_base=$HOME/.cache/w4c-ob-b build $F //:miniprobe //:minihttp 2>&1 | tee $E/b/build.log \
     && L=$(bazel --output_base=$HOME/.cache/w4c-ob-b cquery $F --output=files '//:miniprobe + //:minihttp' 2>$E/cquery-b.log) \
     && test -n "$L" && cp -L $L $E/b/)
   ls -la $E/a $E/b > $E/files.txt
   ER=bazel/rules_vs/docs/evidence/venue-w4c/twice   # tree-relative: the vs-run guest mounts the tree root (W4C-D receipt 533d4d7c97)
   bin/vs run toolchain/check-build-twice.vs $(for f in $(ls $E/a | grep -v build.log); do echo $ER/a/$f $ER/b/$f; done) 2>&1 | tee $E/check-build-twice.log
   git worktree remove --force /tmp/w4c-twice-b
   ```
2. **Staged from**: johnmn3/valuescript, `claude/bazel-w4c-go-jank` @ `e34ea028b4fec9a8e9c6b4d3e9bd9eb8a2fa6700`.
3. **Needs**: the common needs; two output bases (~2× W4C-A's disk); ~20–30 min (two cold builds).
4. **Outputs** under `bazel/rules_vs/docs/evidence/venue-w4c/twice/`: a/ and b/ (the export data + wasip1 module of each
   build), build logs, files.txt, check-build-twice.log. Expected: `check-build-twice: PASS 2/2 equal · tier 3 admitted`
   (box, off-Bazel, go1.27.3: module ac048643…, export data eb541b98…). A FAIL is the §7 answer: tier-2-only for the
   Go sister until fixed — report the differing pair.

---

## JOB REQUEST W4C-E — gate (e): jank target with declared caps + Layer-2 proof only; over-declared-import fixture fails naming the capability

1. **What runs**
   ```
   cd <R> && export VS_ENGINE=wasmtime && E=$PWD/bazel/rules_vs/docs/evidence/venue-w4c && mkdir -p $E
   CAS=$HOME/.cache/vs-build
   # W4C-E receipt fixes: (1) jank_declared_ok is a cc_srcs target and, since jank_library became a macro, fetches only
   # llvm (wasi-sdk 24) — no jank deb, jank wasm runtime or binaryen; (2) the jank deb is committed in the CAS stand-in
   # (absent on J; the PPA URL now serves other bytes) — staged here too so E and E2 run in either order
   J=lanes/sister-runtimes/cas-standin/cas/ca6bf45367dfa3dfef0c65ef88f78f9e22d078235f9187c14e8911d25c47a0df
   test "$(sha256sum $J | cut -d' ' -f1)" = ca6bf45367dfa3dfef0c65ef88f78f9e22d078235f9187c14e8911d25c47a0df && mkdir -p $CAS/cas && cp $J $CAS/cas/
   cd bazel/rules_vs/examples/w4c
   F="--repo_env=VS_CAS_ROOT=$CAS --action_env=HOME --action_env=PATH --output_groups=+caps,+modules"
   bazel build $F //:jank_declared_ok 2>&1 | tee $E/build-e-ok.log
   cp -L bazel-bin/jank_declared_ok.wasm bazel-bin/jank_declared_ok.declared.edn bazel-bin/jank_declared_ok.proof.edn $E/
   cp -rL bazel-bin/jank_declared_ok.legjar $E/
   bazel build $F //:jank_over_import > $E/build-e-over.log 2>&1; echo "exit $?" >> $E/build-e-over.log
   bazel query 'kind(".*_leg|GlojureTags", deps(//:jank_declared_ok))' > $E/jank-no-tagger.txt 2>&1 || true
   bazel aquery 'mnemonic("GlojureTags", deps(//:jank_declared_ok))' >> $E/jank-no-tagger.txt 2>&1 || true
   ```
2. **Staged from**: johnmn3/valuescript, `claude/bazel-w4c-go-jank` @ `e34ea028b4fec9a8e9c6b4d3e9bd9eb8a2fa6700`.
3. **Needs**: the common needs (the wasi-sdk-24 tarball is fetched by sha256 c6c38aab…, ~119 MB); ~10 min.
4. **Outputs** under `bazel/rules_vs/docs/evidence/venue-w4c/`: build-e-ok.log, the module + declared + proof EDN,
   build-e-over.log, jank-no-tagger.txt. Expected (box, off-Bazel, same clang): declared_ok proof `:over []`, proven 6 ⊆
   declared 8, `:tagger :none` (22:03 ET box hand-run of the rule's exact flags in a Bazel-style file-symlink forest of the
   pinned wasi-sdk, -isystem included; without it the venue's `'cstdio' file not found` reproduces); over_import build
   FAILS (exit 1) with `build-proof-leg: DRIFT //:jank_over_import jank wasi:random/random not declared — proved by
   wasi_snapshot_preview1/random_get` (proven 8 ⊆ declared 8 over 1); jank-no-tagger.txt shows no
   GlojureTags action in the jank target's graph.

---

## JOB REQUEST W4C-E2 — gate (e'): jank SOURCE → wasm32-wasip1 under host Bazel (jank_library srcs route)

Box measurement first (2026-11-29 15:33 ET, off-Bazel, the exact actions the rule runs): w4c.hello → hello.wasm
sha256 61a367e9127021db8561ef214b8bb1ee70b2d5db42fadd4917b2f976d1bfe890, `wasmtime run -W exceptions=y` →
"jank on wasm: 42"; build-proof-leg PASS 12 ⊆ 12; w4c.over-import FAIL naming wasi:sockets/tcp + udp
(evidence: `bazel/rules_vs/docs/evidence/venue-w4c/jank-src/`; recipe: `bazel/rules_vs/jank/wasm/README.md`).

1. **What runs**
   ```
   cd <R> && export VS_ENGINE=wasmtime && E=$PWD/bazel/rules_vs/docs/evidence/venue-w4c/jank-src-venue && mkdir -p $E
   CAS=$HOME/.cache/vs-build && mkdir -p $CAS/cas
   # stage the two CAS-only sister runtimes by digest (binaryen + wasi-sdk come from their upstream URLs)
   B=bazel/rules_vs/jank/wasm/blobs/jank-wasm-runtime-0.1-f3d82d65-wasm32-wasip1.tar.gz
   test "$(sha256sum $B | cut -d' ' -f1)" = 0a48220297ae93bf4ed6de91ae0b52f1bc32ec14c0221099d26ba02aba7da725
   cp $B $CAS/cas/0a48220297ae93bf4ed6de91ae0b52f1bc32ec14c0221099d26ba02aba7da725
   # the jank 0.1-alpha deb (jank_0.1-noble_amd64.deb), committed in the CAS stand-in at <R> — sha256 must be ca6bf453…a0df
   J=lanes/sister-runtimes/cas-standin/cas/ca6bf45367dfa3dfef0c65ef88f78f9e22d078235f9187c14e8911d25c47a0df
   test "$(sha256sum $J | cut -d' ' -f1)" = ca6bf45367dfa3dfef0c65ef88f78f9e22d078235f9187c14e8911d25c47a0df && cp $J $CAS/cas/
   cd bazel/rules_vs/examples/w4c
   F="--repo_env=VS_CAS_ROOT=$CAS --action_env=HOME --action_env=PATH --output_groups=+caps,+modules"
   bazel build $F --execution_log_json_file=$E/exec-e2.json //:jank_src_hello 2>&1 | tee $E/build-e2-ok.log
   cp -L bazel-bin/jank_src_hello.wasm bazel-bin/jank_src_hello.declared.edn bazel-bin/jank_src_hello.proof.edn $E/
   cp -rL bazel-bin/jank_src_hello.legjar $E/
   sha256sum $E/jank_src_hello.wasm > $E/SHA256SUMS
   wasmtime run -W exceptions=y $E/jank_src_hello.wasm > $E/run-hello.log 2>&1; echo "exit $?" >> $E/run-hello.log
   bazel build $F //:jank_src_over_import > $E/build-e2-over.log 2>&1; echo "exit $?" >> $E/build-e2-over.log
   ```
2. **Staged from**: johnmn3/valuescript, `claude/bazel-w4c-go-jank` @ `5339c11556b579b51f22bae0cf4d005b1c2d3647`.
3. **Needs**: the common needs + binaryen version_120 tarball (fetched by sha256 ddb097af…, ~96 MB) + the jank deb
   (72.6 MB, committed at lanes/sister-runtimes/cas-standin/cas/, CAS-staged) + host libstdc++ dev headers for jank's bundled clang (Ubuntu: libstdc++-14-dev); ~10 min.
4. **Outputs** under `bazel/rules_vs/docs/evidence/venue-w4c/jank-src-venue/`. Expected: run-hello.log "jank on wasm: 42"
   exit 0; proof `:over []` proven 12 ⊆ declared 12 `:tagger :none`; bazel-bin/jank_src_hello.jank_home/.cache/jank/…/incremental.pch exists (the PCH, ~54 MB); build-e2-over FAILS (exit 1) with
   `build-proof-leg: DRIFT //:jank_src_over_import jank wasi:sockets/tcp not declared — proved by
   wasi_snapshot_preview1/sock_accept` (and the same for wasi:sockets/udp). Box hand-run 22:14 ET of all four actions in a file-symlink forest (deb extracted ar → data.tar.zst as the
   fixed extension does; usr/local/bin/jank present): "jank on wasm: 42", PASS 12 ⊆ 12, module 393ff4f7…. The module digest may differ from the box's
   61a367e9… (15:33 run, other paths) only if the venue's jank emits different C++ for the same source (the C++ embeds no paths for user
   namespaces' code; the runtime archive is fixed by digest) — report it either way.
