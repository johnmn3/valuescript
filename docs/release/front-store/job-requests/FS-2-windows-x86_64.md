# JOB REQUEST FS-2 — the front-store objects for windows_x86_64 (compiled-hosts) — FILED, BLOCKED ON THE WINDOWS ENGINE

To: Toby. Receipt request; the lane does not wait.

Re-derived on main 77056c3806: `spike/chicory-selfhost/aot/vs-aot.c` has no Windows branch — HOST is
`VS_OS "-" VS_ARCH` with VS_OS `darwin`/`linux`/else `unix` (vs-aot.c:69–84), the loader is POSIX (mmap windows,
pthreads; vs-aot.c:52), children are fork/exec. The Windows engine is teavm-driver's port (coordinator 7:53 PM ET plan:
"port them behind a platform header, and add a native vs.exe launcher"). So there is no Windows vs-aot to produce or
read a store with yet. This job runs once that port lands; it is the same as FS-1 with:

1. **What runs** (Windows x86_64, the ported engine; `$SHA` = this branch merged with teavm-driver's port):
   the FS-1 steps with `cc` the port's compiler, the store directory `fs-store\<key>\<HOST>.<recipe8>\module.<dll|so>`
   as the port names it, `vs-aot --law` recorded first, and the gate run with `JAVA` / `JAVAC` set to a failing program
   and no JDK on PATH.
2. **Staged from**: johnmn3/valuescript `bazel-grok/compiled-hosts-front-store` + teavm-driver's Windows engine branch
   (shas named when the port is pushed).
3. **Needs**: a Windows x86_64 machine John names (coordinator 7:53 PM ET: "Windows needs a machine John names").
4. **Outputs**: as FS-1.
