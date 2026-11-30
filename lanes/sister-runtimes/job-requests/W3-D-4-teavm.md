# JOB REQUEST — addressed to Toby
# Lane: W3-D PREP (sister runtimes) — CLOSE-OUT PLAN item 5
# Job id: W3-D-4 (TeaVM fork runtime)
# STATUS: RE-FILED 2026-11-29 2:07 PM ET. Same pin and commands as the 1:54 PM ET filing.
# The earlier request was not run: it failed a runtime safety check when read from
# Toby's seat (coordinator 2:05 PM ET). This file is the same job, restated.
# One heavy leg at a time on J; run after W3-D-3 (or, if W3-D-3 is waiting on a
# Go install, this may run once that gap is closed or when Toby sequences it).

1. What runs — from the tree root after checkout of the sha below. The tree does not store `gradle/wrapper/gradle-wrapper.jar`; run the sister's `multi-bodied/teavm/fetch-fork-upstream.sh` first (box rehearsal: exit 0, restored the wrapper jar from upstream tag 0.14.0). Java 21 and Node must be on PATH (`teavm.localNodeJS=true` — the fork must not download Node; `org.gradle.jvmargs=-Xmx2g` is already in the fork's gradle.properties). Then run the sister's own smoke, which also builds the fork jars:

```
set -eu
echo "TOOLS java=$(java -version 2>&1 | head -1) javac=$(javac -version 2>&1) node=$(node --version 2>/dev/null || true)"
echo "FETCH-START $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
bash multi-bodied/teavm/fetch-fork-upstream.sh
echo "FETCH-EXIT $?"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
START=$(date +%s)
bash multi-bodied/teavm/test/fork-hello.sh
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ART=multi-bodied/teavm/fork/core/build/libs/core-0.14.1-c1.jar
ls -l "$ART"
sha256sum "$ART"
stat -c 'SIZE-BYTES %s PATH %n' "$ART"
sha256sum multi-bodied/teavm/fork/classlib/build/libs/classlib-0.14.1-c1.jar \
          multi-bodied/teavm/fork/tools/core/build/libs/core-0.14.1-c1.jar
stat -c 'SIZE-BYTES %s PATH %n' \
  multi-bodied/teavm/fork/classlib/build/libs/classlib-0.14.1-c1.jar \
  multi-bodied/teavm/fork/tools/core/build/libs/core-0.14.1-c1.jar
```

`fork-hello.sh` builds the relocated module jars, compiles `test/hello/Hello.java` with TeaVMRunner `-t wasm-gc`, and runs `classes.wasm` on Node. The expected printed line starts with `c1-fork-ok`. That is the smoke. The runtime artifact to hash is the fork's `core-0.14.1-c1.jar` (plus the classlib and tools jars). WALL-SEC is the fork-hello.sh leg (fetch is a logged prerequisite).

2. Staged from: repo `johnmn3/atom.broker`, branch `lane-m/teavm-c1-j6`, sha `8023e82aecacd98294399a468c15c6644a58dce9`.
   Verified 2026-11-29 1:53 PM ET: `git ls-remote https://github.com/johnmn3/atom.broker.git refs/heads/lane-m/teavm-c1-j6` → `8023e82aecacd98294399a468c15c6644a58dce9`.

3. Needs: venue J, not hatch. Java 21, Node on PATH, the tree's `gradlew` (after fetch-fork-upstream.sh). Heap already set in gradle.properties. This is a heavy Gradle leg.

4. Expected output (box rehearsal is a reference only, not the venue receipt). On this box, after fetch-fork-upstream.sh exit 0: fork-hello.sh BUILD-EXIT 0, WALL-SEC 106; smoke printed `c1-fork-ok 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef` and `fork-hello OK (27171 bytes)`. Artifacts: `core-0.14.1-c1.jar` 3006675 bytes sha256 `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63`; `classlib-0.14.1-c1.jar` 17731323 bytes sha256 `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62`; `tools/core/core-0.14.1-c1.jar` 68350 bytes sha256 `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e`. Venue digests may differ across JDK/Gradle caches; record the venue digests even if they are not byte-identical. Do not commit jars to atom.broker.

5. Receipt fields (venue J must fill these; do not copy the box-rehearsal numbers as the receipt):

- LOAD-START:
- LOAD-END:
- WALL-SEC:                    (fork-hello.sh)
- SIZE-BYTES / SHA256:         core-0.14.1-c1.jar
- SIZE-BYTES / SHA256:         classlib-0.14.1-c1.jar
- SIZE-BYTES / SHA256:         tools/core/core-0.14.1-c1.jar
- SMOKE:                       (c1-fork-ok line and script exit)
