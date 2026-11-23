# vs inspect — the local network and its dashboard

```
vs inspect                 # start the local network, open the dashboard
vs inspect --port 9100 --no-open
python3 vs/inspect/check.py    # the same, end to end in Chromium
```

`vs inspect` starts eve's local network on this machine and opens a dashboard that maps it live. VSv1's inspector
(`vs inspect`, its System Topology Map, retired with the JavaScript host) drew the same picture over its provider
system and peer server; this build runs eve's network — `bb net:local` from eve's tree, as one child process — and the
dashboard is a VS program, the dashboard server (launch.py) the Python host that starts them. It needs babashka
(`bb`) on PATH and eve's tree (`VS_INSPECT_EVE`, default the `eve/` beside `vs/`).

| node               | what runs                                                                                                                                                            | where                           |
| ------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------- |
| browser            | the dashboard, `dashboard.vs`, in dom.js's Web Worker; it reads and writes the atoms itself (the network atom, every block direct from the store by a presigned URL) | the page                        |
| dashboard server   | `launch.py`: the page, its program, and `/api/topology` · `/api/store` · `/api/broker-log` · `/api/eval` · `/api/job`                                                | this process                    |
| atom broker        | `eve.net.broker` (passive: deref, cas-root, presign)                                                                                                                 | `bb net:local`                  |
| blob store         | `eve.net.store`                                                                                                                                                      | `bb net:local`                  |
| thread servers 0–2 | `eve.thread.server`, each with a `:work` pool; thread server 0 is also the app host (eve's page)                                                                     | one process each                |
| atoms              | `counter`, `app-state`, made by the page at boot                                                                                                                     | the broker, blocks in the store |

The map polls every 2 s. Each node shows its state (green up, red down) and its latency. Selecting a node shows what
it holds:

- **the store:** its PUT count;
- **the broker:** the atoms' epochs and roots, and the network's own output (`bb net:local`'s lines);
- **a thread server:** its rid, pool, threads and the jobs it ran, and a button that submits `eve.thread.probe/who` to
  the pool by name — the map lights the server that ran it;
- **an atom:** its value.

`swap!` on the counter runs the network atom from the page (presign, PUTs straight to the store, `cas-root`), and the
store's PUT count moves. The console sends code to the server, which runs a fresh `vs -e` over it.

The server answers only its own page: a request's Host must be its loopback address, and a POST's Origin its own.
The broker's key is minted by `bb net:local` for the run. Ctrl+C stops every node: the network's process group, its
thread servers included.

Builds: the dashboard is compiled once per build into `~/.cache/vs-edit/inspect-<key>.wasm`, as `vs edit` compiles
its editor.

## What it does not show (yet)

- eve's broker has no read-only admin route, so the dashboard cannot list a domain's atoms; it shows the atoms it made.
- eve's store keeps its objects and request log in its process; the dashboard shows its PUT count (its `/health`).
- A pool job is submitted by the dashboard server (a `bb` client of the pool), not by the page: the page would need
  `eve.thread` on VS.
- The final form runs the broker and the store as VS programs (`vs compile`), so `vs inspect` needs only VS.
