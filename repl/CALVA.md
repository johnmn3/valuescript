# Calva and the VS nREPL server

How to use the VS nREPL server (`vs/repl/vs-nrepl`) from VS Code with Calva, and what has been proved about it —
**simulated** (Calva's requests replayed byte for byte from its source) versus **verified** (a real client process
talking to the server). VS Code and Calva do not run on the machine this was built on, so no step below was
performed in VS Code itself.

## Setup

VS Code needs to treat `.vs` files as Clojure (Calva only acts on Clojure-mode files). In the project's
`.vscode/settings.json`:

```json
{
  "files.associations": { "*.vs": "clojure" },
  "calva.replConnectSequences": [
    {
      "name": "VS (ValueScript)",
      "projectType": "generic",
      "cljsType": "none",
      "customJackInCommandLine": "/ABSOLUTE/PATH/TO/vs/repl/vs-nrepl",
      "nReplPortFile": [".nrepl-port"]
    }
  ]
}
```

**Jack-in**: _Calva: Start a Project REPL and Connect (aka Jack-In)_ → _VS (ValueScript)_. Calva runs the command line
in the project root through a shell (`projectType` `generic`: `processShellUnix` true, `cwd` the project root —
`src/nrepl/jack-in.ts` `getJackInTerminalOptions`), and connects when the process prints a line matching
`/(?:Started nREPL server|nREPL server started)[^\r\n]+?(?:on port (\d+)(?: on host (\S+))?)/i`
(`src/nrepl/jack-in-port-detection.ts`). `vs-nrepl` prints exactly
`nREPL server started on port 41234 on host 127.0.0.1 - nrepl://127.0.0.1:41234` and writes `./.nrepl-port`.

**Connect** (a server you started yourself): run `vs/repl/vs-nrepl` in the project root, then _Calva: Connect to a
Running REPL Server in the Project_ → _VS (ValueScript)_ (or _Generic_); Calva reads `.nrepl-port`.

The project root is the engine's classpath root: `deps.edn` `:paths` (default `src`), `:local/root` deps, and git deps
the Clojure CLI already fetched (vs/repl/README.md). `VS_REPL_PATH` adds roots.

## What Calva sends, and what the server answers

From Calva's source (`BetterThanTomorrow/calva`, branch `dev`, `package.json` version 2.0.600; files named below),
written with Calva's own encoder (`src/nrepl/bencode.ts`: dictionary keys in insertion order — **not sorted**,
booleans `i1e`/`i0e`, `null`/`undefined` as `i0e`):

| when                                                    | Calva's request (`src/nrepl/index.ts` unless noted)                                                                    | the server's answer                                                                     |
| ------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| connect                                                 | `eval` `*ns*`, no session                                                                                              | `value user`, `ns user`, `done` (the default session)                                   |
| … on done                                               | `clone` `client-name Calva` `client-version 2.0.600`                                                                   | `new-session`                                                                           |
| … on new-session                                        | `describe` `verbose i1e` `session`                                                                                     | `ops` (all 12), `versions` (`nrepl` 1.3.0), `aux current-ns`                            |
| after connect (`src/connector.ts`)                      | `classpath` only if `describe` lists it — it does not; the `info`-missing warning only for non-`generic` project types | —                                                                                       |
| evaluate a form (`src/evaluate.ts` `evaluateCode`)      | `eval` `id op ns session code file line column pprint`                                                                 | `out` as printed, then `value` + `ns` per form (or `err`, `ex`, `eval-error`), `done`   |
| load the file                                           | `load-file` with `fileName filePath pprint op session file id file-name file-path`                                     | as `eval`, over the file's text                                                         |
| completion                                              | `complete` `ns symbol id session context` — the prefix is under **`symbol`**, `context` may be `i0e`                   | `completions` (`candidate`, `type`)                                                     |
| hover / doc                                             | `info` `ns symbol id session`                                                                                          | `ns name doc arglists-str`, or `no-info`                                                |
| interrupt (`src/evaluate.ts` `interruptAllEvaluations`) | first `eval` `(System/getProperty "java.version")` — **awaited** — then `interrupt` `session interrupt-id id`          | the probe: `value nil` (no JVM); the eval: `interrupted`, `done`; the interrupt: `done` |
| disconnect                                              | `close` `session`, no id                                                                                               | `session-closed`, `done`                                                                |

Two things this table forced into the server: `complete` reads `symbol` as well as `prefix` (nREPL's own op says
`prefix`; cider-nrepl's, which Calva targets, says `symbol`), and any field a client sends as the integer `0` is read as
absent. And one into the host: Calva's interrupt command evaluates the `java.version` probe and waits for its value
before it sends `interrupt`; the host keeps one request in flight, so the probe would wait behind the very eval it is
meant to interrupt. While the engine is busy, `vs-nrepl` answers an exact `(System/getProperty "…")` form itself with
`nil` — the engine's own answer (vs/repl/REPL-DECISIONS.md E13).

## Proof

`python3 vs/repl/test/nrepl_client_test.py` (NREPL-CLIENT: tests=12 pass=12 fail=0, 2026-10-03 ET):

| test                                                                                                                                                                                                 | kind                          | what it shows                                                                                                                                                                                                                                                                                                                                                 |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `test_calva_connect_and_use_byte_for_byte`                                                                                                                                                           | **SIMULATED** Calva           | every request in the table above, built in Calva's key order with Calva's encoder, over TCP to a live `vs-nrepl`; every reply asserted (handshake, editor eval with file/line/column/pprint, load-file, complete via `symbol`, info, the interrupt command's probe-then-interrupt during a runaway loop, state intact after the rebuild, close without an id) |
| `test_banner_and_port_file`, `test_port_file_removed_on_exit`                                                                                                                                        | VERIFIED (host)               | the jack-in line in the format Calva's regex matches; `.nrepl-port` written and removed                                                                                                                                                                                                                                                                       |
| `test_the_session_flow_on_the_wire`                                                                                                                                                                  | VERIFIED (own wire client)    | connect → clone → eval → eval with state → complete → interrupt → close, replies asserted exactly                                                                                                                                                                                                                                                             |
| `test_babashka_bencode_client`                                                                                                                                                                       | VERIFIED (independent client) | babashka's `bencode.core` drives clone and two evals                                                                                                                                                                                                                                                                                                          |
| `test_clj_nrepl_eval_client`                                                                                                                                                                         | VERIFIED (independent client) | clojure-mcp-light's `clj-nrepl-eval` (a `clj-nrepl-eval` beside the repository, when present) evaluates a form                                                                                                                                                                                                                                                |
| `test_a_trap_answers_the_eval_and_keeps_the_session`, `test_two_connections_…`, `test_requests_queue_…`, `test_a_split_frame_…`, `test_describe_info_lookup_load_file`, `test_interrupt_when_idle_…` | VERIFIED (own wire client)    | a crash answered and survived; sessions as binding sets; queueing; byte-split frames; the lookup ops                                                                                                                                                                                                                                                          |

**Not verified here**: a VS Code window with Calva connected — its REPL window, inline results, hover rendering, the
jack-in terminal launching the command, and Calva behaviour this source reading missed. The simulation covers the
bytes Calva sends for the flows above, as of Calva 2.0.600.

## Known limits with Calva

- Features that need cider-nrepl ops the server does not offer are unavailable — Calva checks `describe` before using
  them: `classpath`, `analyze-last-stacktrace`, test running (`test-var-query` …), `format-code`, `ns-list`, the
  debugger, ClojureDocs.
- One request runs at a time: a hover or completion asked during a long evaluation is answered when it finishes.
- An interrupt abandons the evaluation and rebuilds the session from its journal (~0.2 s + ~1.5 ms per input,
  REPL-DECISIONS.md §6.2); the journaled inputs' side effects run again.
- `stdin` requests are accepted and dropped (nothing in v1 reads `*in*`).
