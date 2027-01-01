# A right run on several processors ended 1 (`VS_ENGINE=wasmtime`)

`scripts/vs-wasm-leg` runs the program with its stderr through `2> >(tee …)` and then waits for `$!`. Bash 5.2.21 does not set `$!` for that, and the script runs
under `set -u`, so it stopped there: `line 4465: $!: unbound variable`, exit code 1, after the program had printed the right answer. Main has the line too.

| `VS_ENGINE=wasmtime VS_MAX_THREADS=4 vs run` | before | with the patch |
| --- | --- | --- |
| `(println "hi")` | `hi`, then 1 | `hi`, 0 |
| a program that throws | not run | its error, 1 |
| 1,401 and 1,718 checks on four processors | not run | all pass, 0 |

`${!:-}` waits for the same process where bash names one. The native launcher (`src/engine/aot/out/vs`), which every verb uses by default, does not use this script.
Two lines changed, 3413 and 4465; only the second was seen to fail.
