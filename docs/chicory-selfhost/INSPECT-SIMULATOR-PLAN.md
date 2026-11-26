# `vs inspect` as the simulator — implementation plan

Handoff from the C7 seat to the inspector agent, 2026-11-26 (ET). The operator's direction, the findings behind it, the
target, and the units in order with their done bars. Read the rulings first; every unit answers to them.

## 1. The rulings (John, 2026-11-26, verbatim or near-verbatim, in order)

1. "The browser should be acting like a full VS peer... the browser instance should be running a full version of VS in
   it. And it should be connecting to the server as an atom broker. Not as a 'remote atom'... This 'remote atom' thing
   built a solution around the correct solution."
2. "There's not 'peer protocol' - there's just how eve and VS works. 'remote atom' is not how eve works."
3. Two modes: "1. the browser is a sovereign peer, which connects to the backend atom as a foreign atom, not owned by
   its runtime. 2. The browser is a kind of thread being invoked from the backend, sharing the runtime atom with the
   backend." — "The browser thread can swap on the backend atom, but doing so is not via a 'remote atom' - it's just via
   the backend acting as a local atom broker, the same way it always works." — "For the inspector, we'll use a browser
   thread. But we will not use any 'remote atom.'"
4. "'gateway' might be part of the problem. See the 'simulator'... It simulates an atom broker, which normally lives on
   cloudflare, and runs it locally."
5. "The 'inspector' was always supposed to be launching a simulator scenario... Launching 'inspect' is supposed to
   launch your app in the simulator, allowing you to see how it will behave in the cloud. The inspector frame that pops
   up in the browser 'connects back' to the atom broker, in the simulator, like any other browser peer does on the atom
   broker network."
6. "vs inspect is a simulator launcher, and a dashboard with a network *view* _in_side it. It definitely has a
   dashboard. It has a network view of the simulator, in that dashboard. That's def all there."
7. "Instead of using any bb, it should use pure vs to launch the simulator, which is supposed to simulate the CF
   scenario, with an atom broker, a blob broker, and one or more runtimes hosting threads (like CF xf/thread workers).
   And the inspector is a peer in that network. But it will use the 'browser thread' impl used in that set up (from
   recent eve commits) that spawns the browser thread and the browser code will be instantiated from that thread."
8. "Those eve facilities need to be mapped to vs facilities. Most `eve.*` namespaces will need to be exposed as `vs.*`
   namespaces. That's the point of vendoring in eve. We get all those impls and they get ours."
9. "All of eve's namespaces should have been in the stream."
10. Standing: never run anything over 600 s (cap runs at 300 s); `vs` has no Python or babashka dependency.

## 2. Where it stands (measured or read, with sources)

| piece | today | source |
|---|---|---|
| the network `vs inspect` starts | eve's `bb net:local` (broker, store, 3 thread servers on babashka) | `inspect/launch.vs:225` |
| the pool job | `timeout 120 bb -e JOB-CLJ …` | `inspect/launch.vs:269` |
| the dashboard's atoms | `ra/` handles of `vs.net.remote-atom` (`ra/deref`, `ra/swap!`) | `inspect/dashboard.vs:24, 92–126` |
| the dashboard's network view (nodes, health, latency, atoms, store, console) | exists; keep | `inspect/dashboard.vs` |
| the app | none launched | `src/vs/main/run.vs` `inspect-run` |
| the browser runtime | the page host runs the program in `worker.js`, the page executes eve.dom frames (`term/hosts/browser/dom.js` `hostOps.evedom`) | DOM lane, reagami_counter 12/12 |
| the network tier | deleted by EM6 ("THE NETWORK IS NO TIER") | `src/vs/tier.vs` docstring; atom.broker `docs/eve-migration/lanes/EM6-eve-wire.md` (an agent lane) |
| eve in THE SERVED STREAM | 70 of 148 vendored namespaces until `a76d0c8bf8` (all 148 roots); the mint and landing are the landing lane's | `src/vs/eve_stream.vs` |
| the native front and eve programs | served natively since `1169313a01` | `src/vs/main/build.vs` `eve-stream-decide` |
| the DOM analyzer (dotted locals, `set!` of properties) | CP26, with the landing lane; the dashboard's windowed compile needs it | C7-STATUS 08:49 ET item |

The old simulator, the reference for what is simulated:
- VSv2: atom.broker `atom-broker/services/atom-broker/test/hosts/broker_sim_test.py` — the REAL broker program
  (`atom-broker/services/atom-broker/src/broker/main.vs`) in local workerd, its Worker role in front and its Coordinator
  role a SQLite-backed Durable Object; rows A1–A9 (create, deref + lease, CAS + 409, two writers to `{:n 100}`, policy
  denial, restart survival, presigned blobs, no blob route).
- VSv1: `atom-broker/services/atom-broker/simulation.vs` — the broker in-process, a blob server, three thread servers.
- Neither has a gateway. Both have a client side on `vs.net.remote-atom`, which goes with it.

The peer model (VSv1's design, the shape to restore): atom.broker `docs/xvthread-local/phase-4-atom-peer.md` ("The
thread server is just another peer... No special server-side atom protocol": a plain `swap!` — deref the root at the
coordinator, `f` on the peer's own slab, the new blocks to the store, CAS the root, retry on 409);
`docs/unified-peers/README.md` (every connected runtime a peer with its own slab and runtime atom);
`docs/tiered-atom/README.md` (the network as the slab's top tier; a missing block fetched on miss).

eve's browser threads (eve main, 11-20 → 11-24): `adapters/thread/browser/src/eve/thread_host.cljs` (`:runtime
:browser`, the SPAWN ring; `dddb7474` spawn requests as eve.wire bytes; `0cc0fffb`, `3718cac8`; `4b06fa7b` the
browser `thread-submit-64` cell, 17.1 ms) and `adapters/dom/browser/src/eve/dom/app.cljs` (the program's main on an
`eve.thread-host` thread; the page only executes DOM operations).

## 3. The target

```
vs inspect app.vs
  └─ the simulator, pure VS on the native launcher (no bb, no Python, no workerd)
       ├─ the atom broker      — the real broker program (broker/main.vs): Worker + Coordinator,
       │                         its storage through the vs.host bridge's SQL family
       ├─ the blob broker      — presigned GET/HEAD/PUT/DELETE, the store's own signature check
       ├─ thread runtimes ×N   — VS runtimes hosting eve threads (vs.thread over eve.thread), peers of the broker
       ├─ the app              — app.vs, run as a peer (its atoms on the broker)
       └─ the inspector page   — opened by the simulator; the page spawns the BROWSER THREAD (eve's browser
                                 thread host model); the dashboard is that thread's program: a peer that
                                 swap!s / @s the broker's atoms the ordinary way, and whose network view
                                 shows the simulator (broker, blob broker, thread runtimes, app, atoms)
```

No `vs.net.remote-atom`, no `ra/`, no `eve.net.gateway`, no `bb`, no `python3`, no `node` in the path.

## 4. The units, in dependency order

Each unit: the change, the test it names, its done bar. Every run capped at 300 s; a run that would exceed it is a
unit that is too big or a defect (find it; never raise the cap). Landing items go to both mailboxes (C7-STATUS / your
own, and `specs/fold-fix/cohost-parfuse/cp19-updates.md` on the landing lane's branch).

**U0 — eve whole in THE SERVED STREAM (landing lane; precondition).** `a76d0c8bf8` (roots = every vendored eve
namespace) → `toolchain/eve-closure.txt` regenerated → the eve family minted → landed. A namespace that does not compile
on VS is a defect to fix and land, not a reason to drop it. Done: the stream's `namespaces` holds every vendored `eve.*`
(148); `vs compile` of a program requiring `eve.thread`, `eve.net.broker` and `eve.dom.core` links them as run 0 (no
`W` rows for eve's forms) under 60 s.

**U1 — `vs.*` faces over eve (the map).** Expose eve's facilities as `vs.*` namespaces the way `vs.dom` sits over
`eve.dom`; retire VS's duplicates in the same change that faces each:

| eve | `vs.*` face | VS duplicate retired |
|---|---|---|
| `eve.thread`, `eve.thread.*`, `eve.thread-host` (VS adapter: `vendor/eve/adapters/thread/vs`) | `vs.thread` | `src/vs/thread.vs`'s own mechanism, where eve's covers it |
| `eve.net.broker`, `eve.net.store`, `eve.net.presign`, `eve.net.wire`, `eve.net.run` | `vs.net` (broker, blob broker, client) | `vs.net.coordinator` |
| `eve.net.snapshot`, `eve.net.graft`, `eve.net.bytes`, `eve.net.blobs`, `eve.net.crypto`/`aes`/`gcm` | `vs.net.*` | `vs.net.snapshot`, `vs.net.graft`, `vs.net.bytes`, `vs.net.blob-io`, `vs.net.blob-crypto`, `vs.net.s3-sign` |
| `eve.net.atom` | — (the client under the broker-rooted atom, never a program API) | `vs.net.remote-atom` + `test/vs/net_remote_atom_test.vs` |
| `eve.crypto` | `vs.crypto` | VS's own (`src/vs/crypto.vs`) |
| `eve.net.pages` (the network tier) | `vs.tier` | EM6's "the network is no tier" |
| `eve.atom`, `eve.stm`, `eve.flat.*`, `eve.wire`, `eve.sorted` | where a program names them | case by case |

Done per row: the face's own tests (ported eve tests where eve has them), every caller of the retired duplicate moved,
the duplicate deleted, `scripts/check-wasm-ratchet` and `check-js` green.

*U1's layering (John, 2026-11-26 ~11:55 AM ET, near-verbatim: "The base thread api needs to be hidden behind
vs.base.thread, etc. Then vs.thread should be the public api. And it should provide everything the old one did. Users
should not have to know about the base impls. That goes for all eve features in VS. The apis that eve sits on, if they
re-expose the same apis, they need to hide their base impls behind a base ns, then have the eve impls live on those,
and then have the public impls sit in the one-true-place that users know as the api.")* Three layers: **`vs.base.X`**
(the VS substrate an eve adapter is built on) ← **eve's adapter and eve's portable namespace** ← **`vs.X`**, the one
public API: eve's implementation, plus whatever the old `vs.X` offered that eve does not. Enumerated by measurement
(2026-11-26 11:58 AM ET: each adapter under `vendor/eve/adapters/*/vs`, its `:require`s and fully qualified `vs.*` calls;
then every `vs.*` namespace against eve's 148 roots by feature):

| # | VS namespace today | what eve builds on it (adapter) | the public API it must become | base |
|---|---|---|---|---|
| A1 | `vs.thread` (the mesh) | `eve.thread-host`, `eve.process`, `eve.host` | `vs.thread` = eve.thread + every old `vs.thread` name | `vs.base.thread` — kernel and core bind its names (`mesh.vs` exports `mesh:vs.thread/…`, boot's `lk_mesh_keep`, core's `"vs.thread/pool-config"`): a landing |
| A2 | `vs.net.bytes` | `eve.crypto` | `vs.net.bytes` = eve.net.bytes + the old names | `vs.base.bytes` |
| A3 | `vs.mmap` | `eve.region` | `vs.mmap` = eve.region (eve.read-region) + the old names | `vs.base.mmap` |
| A4 | `vs.http.server` | `eve.http-server` | `vs.http.server` = eve.http-server + the old names | `vs.base.http.server` (and `vs.http.net`, the net-family server it sits beside) |

Bases eve builds on that eve does NOT re-expose under the same API (they stay where they are): `vs.core` (the
language), `vs.host` (the bridge's frames: `eve.http`, `eve.dom.vs-host`; eve.host is a different API, the host
contract, and is no face of it), `vs.cljs` (`eve.dom.vs-host`), `vs.interop` (`eve.types`).

VS public namespaces that duplicate an eve feature with no base role. VS's own implementation is retired and the
name becomes eve's face, keeping its old names:

| # | VS today | eve | note |
|---|---|---|---|
| B1 | `vs.fetch` (over vs.host) | `eve.http` (client) | eve.http's adapter sits on vs.host directly |
| B2 | `vs.crypto` | `eve.crypto` | |
| B3 | `vs.tier` | `eve.net.pages` | |
| B4 | `vs.net.snapshot` | `eve.net.snapshot` | |
| B5 | `vs.net.graft` | `eve.net.graft` | |
| B6 | `vs.net.blob-io`, `vs.net.walk` | `eve.net.blobs` | one public name, `vs.net.blobs` (its face is written) |
| B7 | `vs.net.blob-crypto` | `eve.net.crypto` | |
| B8 | `vs.net.coordinator` | `eve.net.wire` | one public name, `vs.net.wire` (its face is written) |
| B9 | `vs.net.remote-atom` | `eve.net.atom` | deleted; the program API is `vs.atom/at` + the core's `@`/`swap!` (U2) |
| B10 | `vs.eve-disk` | `eve.atom` (disk atoms) | `vs.atom` |
| B11 | `vs.net.eve-wire` | `eve.wire` / `eve.codec` | |
| — | `vs.dom` | `eve.dom` | already this shape (eve.dom is the impl; vs.dom the API) |

Kept, no eve counterpart: `vs.net.s3-sign` (SigV4; eve's presign is HMAC), `vs.merkle`, `vs.meter`, `vs.memstat`,
`vs.watcher`, `vs.nexus`, `vs.http.router`, `vs.http.url`, `vs.cf.*`. eve features with no `vs.*` name yet get one
where a program names them (`vs.atom`, `vs.thread.*`, `vs.net.*` are written; eve.stm, eve.sorted, eve.flat.*,
eve.dataset.*, eve.alpha.*, eve.edn, eve.digest … follow the same rule). The faces written today under other names fold
into this: `vs.thread.api` becomes `vs.thread` itself (A1); `vs.thread.pool`, `.server`, `.net`, `.domain` and `.probe`
are its sub-namespaces, as eve.thread's are.

**U2 — the atom on the broker.** An ordinary atom whose root lives at a broker: core `@` and `swap!` on it go deref
root → `f` on the peer's slab → new blocks to the store → CAS the root (409 backs off and retries), the network tier
faulting missing pages in (`vs.tier/install!` over the blob broker). Its reference travels as data (broker
coordinates + atom id), so any peer holding it — the app, a thread runtime, the browser thread — does the same.
Tests: the old simulator's rows A1–A9 rewritten with `@` / `swap!` (no `ra/`), A5's two-writer race at `{:n 100}`
included.

*U2's design (read 2026-11-26 11:50 AM ET from eve's own namespaces).* eve has the atom already. U2 opens it the
ordinary way and deletes VS's duplicate.
1. **The atom is eve.net.atom's `NetAtom`.** It is a host type (`eve/host-deftype`) that implements
   `clojure.lang.IDeref` and `clojure.lang.IAtom`, so core `@a`, `(swap! a f …)`, `reset!` and `compare-and-set!` are
   the program's own calls; no `ra/` API exists for a program to name.
   - Under it is the broker's protocol, done once: the broker's deref under a lease, the changed entries' images
     fetched by presigned GET and each checked against its key, swap!'s images PUT (HEAD first), its graft, then the
     CAS.
   - A 409 backs off (10 ms × 2^n, capped at 2 s, seeded jitter, 50 attempts); a 403 throws once.
   - Its transport is `eve.net.run` steps over the host's platform: the http adapter `adapters/http/vs`, which sits on
     vs.host's fetch.
   - It is the protocol of VS's `vs.net.remote-atom`, so that duplicate goes, with `test/vs/net_remote_atom_test.vs`.
     Its callers move to the location below.
2. **Its reference is its location, as data**: `{:rung :net :endpoint … :domain-id … :name "<atom id>"}`.
   - eve opens a location with `eve.thread.rung/open`; `eve.thread.net` registers the `:net` opener.
   - A program does the same through a face, `vs.atom/at` (U1, the eve.atom row): a location in, the ordinary atom
     out, `NetAtom` for `:net` and eve's own for `:heap`/`:disk`/`:window`.
   - The app, a thread runtime (U4: the same location is its domain cell's rendezvous atom) and the browser thread
     (U5) all hold the same map and all `swap!` the same way.
3. **The value is a map**, as eve.net.atom's snapshot needs: top-level entries, each imaged by its digest. A counter is
   `{:n 0}`, which is A5's shape.
4. **The tests** are `broker_sim_rows.vs`'s A3–A5, written with `@` / `swap!` on `(vs.atom/at loc)` against the
   simulator (U3):
   - A3: a nested value is stored, every store request presigned, and the root key is the blob's SHA-256.
   - A4: a fresh peer derefs equal, and a tampered blob throws naming it.
   - A5: two peers, 50 `(swap! a update :n inc)` each → `{:n 100}`, with 409s seen and no lease left.
- **Depends on U0** (eve.net.* and the http adapter served as run 0) **and U3** (the broker). The runtime check of
  `NetAtom`'s host-deftype on VS (core `@`/`swap!` dispatch to `IDeref`/`IAtom`) is its first step.

**U3 — the broker and the blob broker on native VS.** Run `broker/main.vs` (Worker + Coordinator) under
`vs-aot --host`: the Coordinator's SQLite through the `vs.host` bridge's SQL family (measure first whether the native
launcher serves it; if not, that is this unit's first change). The blob broker: presigned routes with the signature
check, no blob route (`/blob/<sha>` 404). Done: `broker_sim_test.py`'s rows pass against the native-VS broker instead
of workerd.

*U3's design (measured 2026-11-26 11:10 AM ET).* The broker program is one program in two roles (`broker/main.vs`): the
entry Worker (`vs.cf.worker/serve` — the HOST owns the listener and hands each request in as an `http` event, the
program answers with `respond!`) forwarding data-plane requests to a domain's Coordinator by `host/do-fetch` (the `do`
family), and the Coordinator (VS_HOST `cloudflare-do`) whose storage is `host/sql-exec`. The native host serves `proc`,
`net`, `fetch`, `timer` and — since `27a6ecdc29` — `sql` (SQLite; `VS_HOST_SQL` names a node's database). It does not
serve `http` in or `do`: on Cloudflare, workerd does. So the simulator plays workerd, in VS:
1. **The simulator host (a VS program on the native launcher)** listens on the broker's port (`vs.http.net` over `net`)
   and starts the broker program's roles as child processes (`proc`): one Worker, one Coordinator per domain (its own
   `VS_HOST_SQL` file, `VS_HOST=cloudflare-do`).
2. **Bridge pass-through (C, small, `vs-bridge.h`)**: a child's frames for a family its own native host does not serve
   (`http`, `do`) go up its stdio to its parent instead of answering "no host serves op family"; the parent's answers
   come back down. The simulator serves them: an HTTP request it took becomes the Worker's `http` event; a `do-fetch`
   becomes the named Coordinator's `http` event, its `respond!` the fetch's answer.
3. **The broker program runs unchanged** — the same code as on Cloudflare.

**U4 — thread runtimes.** N VS runtimes hosting eve threads (`vs.thread` over `eve.thread`), joined to the simulator's
thread domain, each a peer of the broker. The pool job ("run who on the pool") is a descriptor in that domain
(`eve.thread.probe/who`), submitted from VS. Done: a submitted task runs on a thread runtime and the dashboard's
network view lights it.

*U4's design (read 2026-11-26 11:45 AM ET from eve's own namespaces).* eve already has the thread runtime; U4 runs it on
VS inside the simulator and writes no mechanism of its own:
1. **A thread runtime is `eve.thread.server/serve!`** (through its face `vs.thread.server`). It is an eve runtime
   attached to a domain cell over the network rung, serving a named pool with its threads until it is stopped. It
   holds no state of its own: what it runs and what it answers are the domain cell's. It answers `GET /health`
   `{role rid pool threads jobs atom}` with CORS open, so the dashboard's network view maps it.
2. **The domain cell is the meta-atom of a rendezvous atom at the simulator's broker** (`eve.thread.net/rung`,
   rung 3). The descriptors live there, the same atom U2's peers use. Pools, the registry, leases, election and
   adoption are `eve.thread.domain`'s moves; each is a swap of that meta-atom, so there is no coordinator. Work
   crosses as data: a registered task's name with its form's hash (`deftask`). `eve.thread.probe/who` is always served
   and answers which runtime and rung ran it.
3. **The simulator starts N of them** with the `proc` family, as it starts the broker's roles. Each is a VS program,
   `inspect/thread_runtime.vs`, under `vs-aot --host` (net, fetch and timer are native). Each gets its own rid
   (`t0`…), the broker's endpoint and domain, and the pool `:work`.
4. **A submission is `(t/submit (dom/pool dh :work …) 'eve.thread.probe/who [x])`** from any peer: the app, the
   dashboard's browser thread (U5) or a check. Whichever runtime claims it runs it.
- **Depends on U2:** the rendezvous atom is a network atom (`eve.net.atom` under the broker-rooted atom). It also
  depends on eve's VS http adapters (`adapters/http/vs`, `adapters/http-server/vs`), which are in the 148-root
  closure, and on U0 for all of them to be served.
- **Faces it needs (U1):** `vs.thread.server`, `vs.thread.net`, `vs.thread.domain`, `vs.thread.probe`, beside
  `vs.thread.api` and `vs.thread.pool`.
- **Done (unchanged):** a `who` submitted from VS runs on a thread runtime (its receipt names the rid), and
  `/health`'s jobs count moves.

**U5 — the browser thread.** The simulator opens the inspector page; the page spawns the browser thread (eve's browser
thread host, `:runtime :browser`, on VS's page host: `term/hosts/browser/{dom.js,worker.js}`), and the dashboard's
code is instantiated in that thread (eve.dom.app's model; VS already runs the program in `worker.js` with eve.dom
frames). Done: the dashboard renders, and its counter is a broker-rooted atom it `swap!`s.

**U6 — `vs inspect app.vs`.** `inspect/launch.vs` becomes the simulator launcher: U3's broker and blob broker, U4's
runtimes, the app as a peer, U5's page. `bb` and the `net:local` ready-line parsing go. The dashboard's network view
reads the simulator's nodes (its existing view, re-pointed). `inspect/dashboard.vs`'s `ra/` calls become `@` /
`swap!` on broker-rooted atoms.

**U7 — the check.** `inspect/check.py` (runs the native `vs`, `24083cb96a`) against the simulator: start, the nine
nodes (browser, server, broker, blob broker, three thread runtimes, the app, two atoms — re-count from U6), health,
the counter's `swap!` moving its epoch, the blob broker's PUT count, a pool job lit, the console, Ctrl+C stopping every
node. Every step under 300 s on a warm box; the box warmed first (`vs test` of one file runs THE NATIVE WARM-UP:
builder, core, variants, the source map's tool — 71 s on this box for the CP25 pair).

## 5. What is not this plan's

- The flip of `bin/vs` to the native front (C7's).
- The DOM lane's remainder (C7's): the headless `reagami_test`, first paint, `#js` printing — its eve.dom pieces are
  U1's `vs.dom` row, already done.
- The served stream's mint itself (the landing lane's; U0 is its precondition here).

## 6. Traps measured today (avoid them)

- `bin/vs` is the bash leg (wasmtime). A check that runs it compiles the dashboard past any bound. Use the native `vs`
  (`spike/chicory-selfhost/aot/out/vs`).
- A new pair arrives cold: its builder object (~266 MB of C) and core variants are built by whatever compiles first.
  Warm the pair as its own step after every landing.
- A killed front rebuild used to leave `<cache>/front/lock` and block every launch (fixed, `35eedc1288`); killing a
  process by pattern can hit another run's compile — kill by pid.
- THE SESSION compiles a program's library prelude form by form (~0.85 s a form): a prelude outside the served stream
  costs minutes. U0 first.
- eve namespaces resolve only for an internal requirer (a `vs.*` library): a user program cannot require `eve.*`
  directly; put the code in a `vs.*` face (U1).
