# vs inspect — the simulator and its dashboard

```
vs inspect                 # start the simulator, open the dashboard
vs inspect --port 9100 --no-open
```

The end-to-end check is a VS program on the native launcher's host:

```
vs compile vs/inspect/check.vs -o /tmp/inspect-check.wasm
vs/spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --dir /::/ /tmp/inspect-check.wasm vs
```

`vs inspect` is a simulator of the Cloudflare deployment, written in VS and run by the native front (no bb, no Python):
`launch.vs` starts every node as a child of the native host and serves the dashboard.

| node                | what runs                                                                                                       |
| ------------------- | --------------------------------------------------------------------------------------------------------------- |
| browser             | the dashboard, `dashboard.vs`, in dom.js's Web Worker; it reads and `swap!`s the atoms itself                   |
| dashboard server    | `launch.vs`: the page, and `/api/topology` · `/api/store` · `/api/broker-log` · `/api/eval` · `/api/job`        |
| atom broker         | atom.broker's `broker/main.vs` under `cf_sim.vs` (its Worker and a Coordinator per domain, SQLite for storage)  |
| blob broker         | `blob_broker.vs`: S3 SigV4 presigned routes, the signature checked; it answers `/health` with its counts        |
| thread runtimes 0–2 | `thread_runtime.vs` under its own `cf_sim.vs`: `eve.thread.server` on the network rung, each with a `:work` pool |
| atoms               | `counter`, `app-state`, made by the page at boot                                                                |

The map polls every 2 s; each node shows its state (green up, red down) and its latency. Selecting a node shows what
it holds: the blob broker's PUT count, the broker's `/health` and the atoms' epochs, a thread runtime's pool and jobs
(with a button that submits `eve.thread.probe/who` to the pool by name — the map lights the runtime that ran it), an
atom's value. `swap!` on the counter runs from the page, and the console sends code to the server for a fresh
`vs -e`. The server answers only its own page. Ctrl+C stops every node.

`check.vs` drives the page in Chromium over the DevTools protocol (`vs.browser.cdp`) and prints one line per check,
then `VS-INSPECT: <passed>/<checks> -> PASS|FAIL`.
