# JOB REQUEST — addressed to Toby
# Lane: W3-D PREP (sister runtimes)
# Job id to assign: W3-D-1 (endive vs-interp)
# Status: FILE NOW (coordinator 2026-11-29 5:33 AM ET: venue sister-runtime builds are this lane's prep gate and do not wait on Wave 1)

1. What runs — from the tree root after checkout of the sha below:

```
set -eu
AOT=spike/chicory-selfhost/aot
mkdir -p "$AOT/out"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
echo "TOOLS cc=$(command -v cc) $(cc --version | head -1)"
echo "TOOLS java=$(command -v java) $(java -version 2>&1 | head -1)"
echo "TOOLS javac=$(command -v javac) $(javac -version 2>&1)"
START=$(date +%s)
cc -o "$AOT/out/build" "$AOT/build.c"
"$AOT/out/build"
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ART="$AOT/out/vs-interp"
ls -l "$ART"
sha256sum "$ART"
set +e
"$ART" >/dev/null 2>"$AOT/out/vs-interp-smoke.err"
echo "SMOKE-EXIT $?"
set -e
grep -F 'usage: vs-interp' "$AOT/out/vs-interp-smoke.err"
```

That is the sister's own entry (`aot/build.c` header at this pin): `cc -o aot/out/build aot/build.c && aot/out/build`, which writes `vs-interp`. The smoke is that the binary starts and prints its usage line (no module is required for this probe).

2. Staged from: repo `johnmn3/valuescript`, branch `spike/chicory-selfhost`, sha `c73d7fe773d1354953ec681ee9e0d90331bcfbc7`.
   Verified 2026-11-29 5:38 AM ET: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/spike/chicory-selfhost` → `c73d7fe773d1354953ec681ee9e0d90331bcfbc7`.

3. Needs: a venue (J or bilbo/frodo, not hatch). Java 21 (`java` and `javac` on PATH), a C compiler (`cc`), network on the first run if `aot/out/build` fetches the pinned Endive jar. A few GB RAM (JNI headers + javac). STATUS.md at this pin recorded warm `aot/build` runs of about 12–24 s on a 4-core box; please budget 15 minutes to cover a cold jar fetch. One heavy leg: this job only.

4. Outputs: return in the job log, and (if you can) as a short RESULT note:
   - WALL-SEC (and the LOAD-START / LOAD-END lines)
   - `ls -l` size of `spike/chicory-selfhost/aot/out/vs-interp`
   - sha256 of that binary
   - SMOKE-EXIT and the `usage: vs-interp` line
   Do not commit the binary to valuescript. The digest and log come back through this mailbox so the lane can put the blob in the §3.3 CAS stand-in later.
