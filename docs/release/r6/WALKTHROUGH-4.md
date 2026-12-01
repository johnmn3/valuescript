# R6 walkthrough 4: the R4/R5 examples on the box, fresh clone of main 14ce15ef8e (2026-12-01 ET)

The box was reset at about 2:08 AM ET: no ~/.cache/vs, no aot/out, no earlier clone. The tree is a fresh clone of main =
release 14ce15ef8e (which contains release/r6-examples 7b355d978b), then this branch's commits. Box: 8 cores, load 12–30
from other seats during the runs, /workspace 59G free. The native front was built as the README says (`mkdir -p … && cc
-o …/build …/build.c && …/build`): 26 s, after reinstalling libsqlite3-dev, which the reset had dropped.

## ex/app-static

| run                                                                         | result                                                                                                 |
| --------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| hand walk, attempt 1 (cold: no object cache), `nice timeout 900`            | **timeout, rc 124 at 900 s**. vs-aot compiled 1147 of 1336 C files in 498.6 s at load 27–30           |
| hand walk, attempt 2 (warm vs-aot objects), the README's commands verbatim  | `vs dist static` rc 0, 337 s, 7854968 B (527 objects); `./hello` → `hello from ex/app-static 499500` |
| check-examples on 14ce15ef8e's checker, after `git clean` of ex/app-static  | **2/4 FAIL**: `vs: unknown verb 'dist'` (the checker forced VS_ENGINE=wasmtime, sending `vs` to the leg) |
| check-examples after the fix (f1714a4fd4), after `git clean`                | **4/4 PASS**, 55 s total; the slowest step was `vs dist static` at 22 s, under the 180 s cap            |

`hello`: ELF 64-bit x86-64, statically linked (`ldd`: not a dynamic executable), sha256
e13c4fe295d962f8f059c5978927d6d6af41d48de9da32bf27b64301d211640f (attempt 2's build).

The checker fix: toolchain/check-examples.vs started every README with VS_ENGINE=wasmtime on top of the host's
environment. A reader sets no such variable, and bin/vs sends `vs` to scripts/vs-wasm-leg whenever VS_ENGINE=wasmtime,
and the leg has no `dist` verb. The checker now adds nothing to the host's environment. Logs (as .txt, since .gitignore drops *.log): [walkthrough-4/](walkthrough-4/).

Still open on a fresh machine: the first cold `vs dist static` takes longer than 900 s at load 30 (the 36 min
DISTRIBUTION.md records at load 16–20 still applies). The README says so and does not claim otherwise.
