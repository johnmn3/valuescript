# JOB REQUEST — addressed to Toby  (DRAFT — file after W3-D-3; one heavy leg at a time)
# Lane: W3-D PREP (sister runtimes)
# Job id to assign: W3-D-4 (TeaVM fork runtime)
# Do not open or copy CLAUDE.md from this tree.

1. What runs — the sister's own smoke, which also builds the fork jars, from the tree root after checkout:

```
set -eu
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
echo "TOOLS java=$(java -version 2>&1 | head -1) node=$(node --version 2>/dev/null || true)"
START=$(date +%s)
bash multi-bodied/teavm/test/fork-hello.sh
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ART=multi-bodied/teavm/fork/core/build/libs/core-0.14.1-c1.jar
ls -l "$ART"
sha256sum "$ART"
sha256sum multi-bodied/teavm/fork/classlib/build/libs/classlib-0.14.1-c1.jar \
          multi-bodied/teavm/fork/tools/core/build/libs/core-0.14.1-c1.jar
```

`fork-hello.sh` (FORK.md "Smoke" at this pin) builds the relocated module jars, compiles `test/hello/Hello.java` with TeaVMRunner `-t wasm-gc`, and runs `classes.wasm` on Node. The expected printed line starts with `c1-fork-ok`. That is the smoke. The runtime artifact to hash is the fork's `core-0.14.1-c1.jar` (plus the classlib and tools jars).

2. Staged from: repo `johnmn3/atom.broker`, branch `lane-m/teavm-c1-j6`, sha `8023e82aecacd98294399a468c15c6644a58dce9`.
   Verified 2026-11-29 5:38 AM ET: `git ls-remote … refs/heads/lane-m/teavm-c1-j6` → that sha.

3. Needs: venue, not hatch. Java 21, Node on PATH (`teavm.localNodeJS=true` — the fork must not download Node), the tree's `gradlew`. Heap: `org.gradle.jvmargs=-Xmx2g`. First run may need `multi-bodied/teavm/fetch-fork-upstream.sh` if upstream test/wrapper bits are required; prefer the sister's own scripts and report that script's output if it fails. This is a heavy Gradle leg — file only after W3-D-3 returns.

4. Outputs: WALL-SEC, LOAD-START/END, sizes and sha256 of the 0.14.1-c1 jars named above, and the `c1-fork-ok` smoke line (or the script's failing output). Do not commit jars to atom.broker. Do not open CLAUDE.md.
