# Verifying a release

`toolchain/release-accept.vs` (branch `release/accept` @ `e74e23396b`, not on main) runs the release acceptance
check on a fresh clone, with empty caches, and prints one table.

## Run it

```sh
VS=<a valuescript checkout>          # the release/accept branch
A=$VS/src/engine/aot                 # the pack's engine (INSTALLERS.md writes $VS/spike/chicory-selfhost/aot)
VS_ENGINE=wasmtime $VS/bin/vs compile $VS/toolchain/release-accept.vs -o release-accept.wasm
$A/out/vs-aot --host --inherit-env --dir /::/ release-accept.wasm <fresh clone> [options]
```

The tool needs a host that serves `vs.host`'s process calls (the native launcher with `--host`), and `clojure`,
`git`, `tar`, `ln` and `/usr/bin/timeout`. It creates its own temp directory and puts its own
`XDG_CACHE_HOME`, `VS_RELEASE_STORE`, `TMPDIR` and `GITLIBS` inside it, so no cache of the machine counts; it
deletes it at the end unless `--keep`.

## The steps, in order

| step | what runs | target |
| --- | --- | --- |
| 1 | `bin/vs hydrate` | no target found |
| 2 | the first `vs -e '(+ 1 2)'` right after hydrate | ≤ 50 ms (`docs/release/vs-first-run-native.md:179`, the gate on the second `-e`) |
| 3 | a never-seen `vs -e`: `(+ N (* N 2))` with N a nonce made per run; the answer is checked | no target found |
| 4 | `bin/vs release check` | no target found |
| 5a | build the greet-app installer with `acme.greet.jar` (johnmn3/vs-lib-demo @ `03f646b77a`, fetched by `clojure -Spath`), run the ship gate, unpack it | no target found |
| 5b | run the installed app with a PATH that has no `cc`, `gcc` or `clang` (proven with `command -v`) | no target found |

Every command runs under `timeout` at `--cap` seconds (default 180). Only step 1, the cold hydrate, gets
`--warmup-cap` (default 900). A step over its cap fails and says so.

## Flags

| flag | meaning |
| --- | --- |
| `--keep` | keep the temp directory (its path is printed) |
| `--installer DIR` | skip building the installer: copy the unpacked installer DIR and run 5b on the copy (the 5a row says PREBUILT) |
| `--cap SECONDS` | the cap for every step but hydrate (default 180) |
| `--warmup-cap SECONDS` | the cap for hydrate (default 900) |
| `--steps 2,5b` | run only the named steps (`1` `2` `3` `4` `5a` `5b`), in that order; `5b` brings `5a`; without `1` there is no hydrate, and an untimed `bin/vs --version` fetches the pinned engine first |

The exit code is 0 only when every row passes; 2 is a usage error.

## Reading the table

```
| step                                        | time    | target          | verdict |
|---------------------------------------------|---------|-----------------|---------|
| 1 bin/vs hydrate                            | 900.1 s | no target found | FAIL    |
| 2 first vs -e '(+ 1 2)' after hydrate       | 90 ms   | <= 50 ms        | FAIL    |
| 3 never-seen vs -e (nonce 890325849)        | 20 ms   | no target found | PASS    |
| 4 bin/vs release check                      | 949 ms  | no target found | PASS    |
| 5a vs-install greet-app + acme.greet.jar    | 182.4 s | no target found | FAIL    |
| 5b run greet-app, PATH without cc/gcc/clang | 0 ms    | no target found | FAIL    |
ACCEPT: 2/6 PASS
```

That is the dry run on main `3298335813` (ds-lanes, 2026-12-13 14:29–14:53 ET, fresh worktree, load1 3.5–13). A row
passes when its step held and, if it has a target, took no more than the target. "no target found" means no source
states a time for that step; the row passes if the step held and stayed under its cap. Above each table the tool
prints one line per step with its exit code, and on a failure the tail of its output.

What the FAILs above were: step 1 was killed at the 900 s warm-up cap (cold hydrate is 10–15+ minutes on this box);
step 2 took 90 ms against 50 ms (median 134 ms over 20 later samples; `release/install-path` @ `d9a9e4970b` fixes
it, 18 ms median after); step 5a hit the 180 s cap compiling `toolchain/vs-install.vs`; step 5b did not run.

## Known gaps

- **Cold hydrate** takes 10–15+ minutes on this 8-core box under load: 628.0 s in one run (load not recorded), over
  900 s in another (ds-lanes, 2026-12-13).
- **The first run of an installer needed a host C compiler** on main (tier 2). `ts/release-install-objs` @
  `d9165943c7` ships the native object instead; 5b on an installer built from merged tree `8fb149e578`: exit 0,
  35 ms first run, 27 ms by this tool (ds-lanes, 16:15–16:25 ET, 2026-12-13; load not recorded).
- **A tree whose engine sources are newer than its pinned engine** stops `bin/vs` with exit 69 (seen on the merged
  tree with 1brc's `vs.c` changes): such a tree needs a re-pinned engine before check 2 can run.
