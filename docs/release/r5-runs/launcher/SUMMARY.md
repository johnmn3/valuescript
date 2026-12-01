# R5 on the universal C launcher: walkthrough receipts (2026-11-30, ET)

`git clean -xdf` clone of bazel-grok/jolt-clj-body-r5-installer @ ddc1c673a8 (/workspace/r5-walk/vs), the R3
consumer app, a new XDG_CACHE_HOME and GITLIBS for the build, and the user side
`env -i HOME=<new> PATH=/usr/bin:/bin JAVA=/nonexistent JAVAC=/nonexistent`. Box load average 12 to 40.

| File | Step | Wall | Result |
|---|---|---|---|
| 01-build-installer.txt | native toolchain · tool compile · `vs-install build` · `check` | 409.3 s (43.6 + 280.2 + 85.0 + 0.4) | BUILT, CHECK PASS, greet-app.tar.gz 3.77 MB |
| 02-install.txt | untar | 0.24 s | no wasmtime on PATH |
| 03-first-run.txt | `$I/bin/greet-app` (tier 2: 528 C files by cc, no JVM) | 25.0 s | Hello, VS!; module.so 4.8 MB, objects 12 MB |
| 04-second-run.txt | `$I/bin/greet-app` (tier 1) | 0.028 s (then 0.031 / 0.037 / 0.048) | Hello, VS! |
| 05-cache-invalidation.txt | tampered module · v2 upgrade in place · v2 fresh | refused rc 72 · 5.0 s then 0.020 s · 16.3 s then 0.020 s | never the old object; 3 of 528 files recompiled on upgrade |
| 06-compare-wasmtime-cache.txt | wasmtime code cache, same module | 0.537 s, then 0.051 / 0.050 s | Hello, R5! |
| checks.txt | quick checks @ ddc1c673a8 | | gen-fresh PASS · caps-drift GREEN 379 · build-lock GREEN 2 · records 18745 stale 0 doubled 0 |

An earlier attempt is not committed. It stopped twice on the walkthrough's own setup: no `aot/out/` before
`cc -o out/build`, and a stale `.cpcache` in the app directory. Both are noted in INSTALLERS.md gaps; the run above
is the clean re-run.
