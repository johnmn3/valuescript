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

## 1b. The units' state (2026-11-26 1:40 PM ET, VS `claude/epic-gauss-plitax` 1998f8eb7c; eve 6ab5ee7d)

Read this table before the rest. Each row: what is written, what was measured here, and what its runtime check waits on.
There are two waits, both now in the landing lane's order of 1:30 PM: CP29 (the line view), CP30 (this tip,
`1998f8eb7c`), then the one eve mint on CP30's pair.
- **The eve mint:** until the eve family is minted, every program requiring eve compiles eve from source, past this
  seat's 290 s cap. The renamed bases also leave the served stream unmade on this tree.
- **CP30, the landing of kernel and corpus:** the binary arms and L9's analyzer edit run only on a pair that carries
  them. A1's mesh names and the emitter fix landed in CP27 (`8cac599215`, builder 104bf354b44e36ff).

| unit | written | measured here | waits on |
|---|---|---|---|
| U1 L1 threads | `vs.base.thread`; `vs.thread` = eve.thread + old names; `vs.thread.*`; kernel/boot/core names | dsl-port-gate mesh, boot 2/2; check-mesh-hooks base OK | LANDED in CP27; the eve mint for `vs.thread`'s face |
| U1 L2 atoms | `vs.base.atom` (was vs.eve-disk); `vs.atom` = eve.atom + `at` + `release!` + old names; default modules → `vs.atom` / `vs.region` | — | CP27 |
| U1 L3 regions | `vs.base.region` (was vs.mmap); `vs.region` | — | CP27 (eve adapter) |
| U1 L4–L6, L11 | 56 plain facades (`vs.map` … `vs.flat.*`, `vs.dataset.*`, `vs.alpha.*`, `vs.codec`) | — | CP27 |
| U1 L7 crypto | `vs.base.crypto`; `vs.crypto` = eve.crypto + old names, `sha256` by representation | — | landing (binary arms) for a binary; CP27 |
| U1 L8 net | `vs.base.net.{wire,blobs,walk,snapshot,graft,crypto,pages}`, `vs.base.wire`, `vs.base.net.bytes`; facades `vs.net.*`, `vs.wire` | net_graft_test, eve_wire_test, tl_02c_coordinator_cas_test pass on the bases | CP27 for the facades |
| U1 L9 http | `vs.base.http`, `vs.base.http-server`; `vs.http`, `vs.http-server`; js/fetch → `vs.http/fetch` | counter_do under cf_sim (1, 2, sql row); `vs.http` fetch/get/request vs the blob broker; analyzer_scope harvested (`1998f8eb7c`), linkstream clean | CP30 |
| U1 L10 dom | `vs.dom` over eve.dom (earlier) | reagami_counter 12/12 (earlier) | names to normalize |
| U1b step 1 | the sites B1 broke, fixed | HMAC = Python's; paths cut right; session_test, hi_router_test pass | — |
| U1b step 2 | kernel: crypto/base64 binary arms (item 1); block/slot binary arms and twins (item 2) | dsl-port-gate program-runtime EMITTED both (3,095 → 3,103 defns) | landing; named test `u1b_crypto_binary_test.vs` |
| U1b step 3 | eve.encoding's VS codec slots filled (kernel base64, hex table); `vs.bin` over the core's binary | `vs.bin`'s bodies with bytes ≥ 0x80 (count, hex, b64, nth/ubyte, slice, join, u32, compare) | CP27 (eve.host) |
| U1b steps 4–7 | inventory `U1b-BYTE-STRINGS-INVENTORY.md`; `vs.net.bytes` → base (42 callers); blob crypto's AES on the kernel row (`a6e4914f0d`) | blob_enc_test (the AES change) | CP30's binary arms for the leaf codecs, the wire consumers and the tests; then the toolchain |
| U2 | `vs.atom/at`; `vs.net.remote-atom` deleted; dashboard, shape tests on `at` | — | CP27; landing (emitter) for the broker |
| U3 | sql family, the upstream pass-through, `cf_sim`, `blob_broker`, `vs.net.broker`, `broker_sim_rows.vs` | counter_do under cf_sim; blob broker's signature checks and `/health`; cf_sim (245 s) and broker_sim_rows (39 s) compile on CP27's pair | the broker's compile needs this builder's `:redef` macro image (`link-redef`, 524 s, past the 300 s cap): the eve mint's image on CP30's pair |
| U4 | `src/inspect/thread_runtime.vs` under cf_sim | — | CP27 |
| U5 | the dashboard is the page host's worker thread and a peer on `vs.atom/at` | reagami_counter (earlier) | CP27; its metadata reads still on `vs.base.net.wire` |
| U6 | `vs inspect` starts the simulator (no bb): blob broker, broker under cf_sim, thread runtimes; job as a peer | — | the two above |
| U7 | `src/inspect/check.vs` (was check.py; no Python, John) checks the simulator's nodes (blob broker, broker, thread runtimes) | blob broker `/health` | U6 |

## 2. Where it stands (measured or read, with sources)

| piece | today | source |
|---|---|---|
| the network `vs inspect` starts | eve's `bb net:local` (broker, store, 3 thread servers on babashka) | `src/inspect/launch.vs:225` |
| the pool job | `timeout 120 bb -e JOB-CLJ …` | `src/inspect/launch.vs:269` |
| the dashboard's atoms | `ra/` handles of `vs.net.remote-atom` (`ra/deref`, `ra/swap!`) | `src/inspect/dashboard.vs:24, 92–126` |
| the dashboard's network view (nodes, health, latency, atoms, store, console) | exists; keep | `src/inspect/dashboard.vs` |
| the app | none launched | `src/vs/main/run.vs` `inspect-run` |
| the browser runtime | the page host runs the program in `worker.js`, the page executes eve.dom frames (`src/term/hosts/browser/dom.js` `hostOps.evedom`) | DOM lane, reagami_counter 12/12 |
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

*U1 — THE LAYERING (John, 2026-11-26, two rulings, near-verbatim).*
- **~11:55 AM ET:** "The base thread api needs to be hidden behind vs.base.thread, etc. Then vs.thread should be the
  public api. And it should provide everything the old one did. Users should not have to know about the base impls.
  That goes for all eve features in VS."
- **~12:10 PM ET:** "All of this stuff has a base vs impl. All of it has a eve impl. We're plugging some of the base
  impls into eve adapters to make it go. We have not yet finished wrapping the VS surface api back over the eve impl.
  … Every VS impl becomes the 'base impl' that goes behind `vs.base.*` and all `vs.*` becomes mostly a facade over
  eve over vs.base." Also: "we need to normalize the names. None of this weird stuff."

**The rule.** Three layers, for every eve feature:
1. **`vs.base.<name>`**: VS's own implementation as it is today. That includes the kernel's modules where the
   implementation lives there. No program names it.
2. **eve's implementation**: eve's portable namespace, on VS through eve's adapter, which plugs the base in.
3. **`vs.<name>`**: the one public API, a facade over eve that also keeps every name the old VS namespace offered.

**Names are normalized.** The facade is eve's name with `eve.` → `vs.`, and the base is `vs.base.` + that. A VS name
that does not mirror eve's is retired with its callers moved, not aliased: `vs.fetch`, `vs.tier`, `vs.eve-disk`,
`vs.net.remote-atom`, `vs.net.coordinator`, `vs.net.blob-io`, `vs.net.walk`, `vs.net.blob-crypto`, `vs.net.eve-wire`,
`vs.http.server`, `vs.thread.api`.

**Internal callers sit on the base.** VS's own libraries and eve's adapters require `vs.base.*`. Programs and tests
require `vs.*`.

**The map.** Measured 2026-11-26 12:12 PM ET:
- eve's 148 namespaces (`src/vs/eve_stream.vs`'s roots, each ns doc read);
- the `vs.*` namespaces of `src/vs`;
- the kernel's modules (`src/vs/kernel/wasm`);
- eve's VS adapters (`vendor/eve/adapters/*/vs`) and what each requires.

| # | family: eve namespaces | VS base today → `vs.base.*` | eve's VS adapter (the plug) | `vs.*` facade | state |
|---|---|---|---|---|---|
| L1 | **threads**: eve.thread, eve.thread.{pool,cell,descriptor,domain,fold,future,meta,net,probe,rung,server,task}, eve.thread-host, eve.process | `vs.thread` (the mesh) → `vs.base.thread`; kernel `mesh.vs`, `thread_word.vs` | eve.thread-host, eve.process, eve.host | `vs.thread` (+ `vs.thread.<eve sub-ns>`) | **LANDED** in CP27 (`8cac599215`, builder 104bf354b44e36ff); `vs.thread`'s face runs after the eve mint |
| L2 | **atoms and domains**: eve.atom, eve.view, eve.read-region, eve.stm, eve.process-slab, eve.jlog, eve.fsync, eve.keyring, eve.guard | core's atom (kernel `atom.vs`, `eve.vs`, `eve_core.vs`); `vs.eve-disk` → `vs.base.atom` | eve.region (on `vs.mmap`), eve.slab-io, eve.flat-io | `vs.atom` (`at` written, `542f2eefb3`), `vs.view`, `vs.stm`, `vs.jlog`, `vs.keyring` | **written** `14aec19fca`: `vs.base.atom` (was vs.eve-disk); `vs.atom` = eve.atom + `at` + `release!` + the old names; default modules `vs.atom` / `vs.region` |
| L3 | **memory and allocator**: eve.mem, eve.region, eve.slab-io, eve.deftype-proto.{alloc,coalesc,data}, eve.tally, eve.retire, eve.gc, eve.digest | kernel `alloc.vs`, `tally.vs`, `retire.vs`, `slab_io.vs`, `merkle.vs` / `digest_module.vs`; `vs.mmap` → `vs.base.mmap`; `vs.merkle` → `vs.base.digest`; `vs.memstat` (reads the kernel) | eve.region, eve.slab-io, eve.gc (none) | `vs.mem`, `vs.region`, `vs.tally`, `vs.retire`, `vs.digest` | **written** `14594b83a5`: `vs.base.region` (was vs.mmap); `vs.region` = eve.region + the old names; eve adapter `af79fd93`. plain facades `vs.mem`, `vs.tally`, `vs.retire`, `vs.digest`; the kernel's allocator stays the base |
| L4 | **collections and types**: eve.map, eve.vec, eve.set, eve.list, eve.map-entry, eve.rseq, eve.sorted, eve.hamt-util, eve.hamt-batch, eve.coll, eve.core, eve.array, eve.obj, eve.obj.impl, eve.record, eve.record-context, eve.deftype, eve.deftype.*, eve.deftype-proto.*, eve.type, eve.type-readers, eve.types, eve.protocol, eve.fast-proto | kernel `kmap.vs`, `vec.vs`, `vec_transient.vs`, `list.vs`, `hamt.vs`, `eve_hamt_util.vs`, `kcoll.vs`, `kval.vs`, `rb.vs`, `sarr.vs`, `sstruct.vs`, `node_shapes.vs`; `src/vs/kernel_collections.vs`; `vs.interop` (eve.types) | eve.host, eve.types, eve.host-completion | `vs.map`, `vs.vec`, `vs.set`, `vs.list`, `vs.sorted`, `vs.array`, `vs.obj`, `vs.record`, `vs.deftype`, `vs.type`, `vs.protocol` | **written** `00350e421d`: plain facades `vs.map`, `vs.vec`, `vs.set`, `vs.list`, `vs.map-entry`, `vs.sorted`, `vs.array`, `vs.obj`, `vs.record`, `vs.deftype`, `vs.type`, `vs.protocol`; **open:** below |
| L5 | **numbers and values**: eve.numeric, eve.math, eve.int32, eve.compare, eve.uuid, eve.clock, eve.platform, eve.host | kernel `numtower.vs`, `string.vs`; core's numbers, compare, uuid, clock | eve.int32, eve.host | `vs.numeric`, `vs.math`, `vs.compare`, `vs.uuid`, `vs.clock` | **written** `00350e421d`: plain facades `vs.numeric`, `vs.math`, `vs.compare`, `vs.uuid`, `vs.clock` (eve.int32 and eve.host are adapters, with no facade) |
| L6 | **codec, wire, flat, the binary**: eve.codec, eve.wire, eve.bin (THE bytes value: §Bytes below), eve.edn, eve.encoding, eve.crc32, eve.flat, eve.flat.* (17) | kernel `serial.vs`, `extcid.vs`, `enc.vs`, `kval.vs`; `vs.net.eve-wire` → `vs.base.wire`; core's EDN reader | eve.encoding, eve.flat-io | `vs.codec`, `vs.wire`, `vs.bin`, `vs.edn`, `vs.encoding`, `vs.flat.*` | **written**: `vs.codec`, `vs.wire` (`052864fdb1`), `vs.bin` over the core binary (covers vs.base.net.bytes since `49709b0b53`); eve.encoding's codec slots the kernel's (eve `6ab5ee7d`) |
| L7 | **crypto**: eve.crypto, eve.net.{sha256,sha512,aes,gcm,ed25519,edwards,ell2,bignum,bigops,u64,xxh3,portable-crypto} | kernel `sha256.vs`, `sha512.vs`, `aes.vs`, `gcm.vs`, `ed25519.vs`, `hkdf.vs`, `xxhash.vs`; `vs.crypto` → `vs.base.crypto` | eve.crypto | `vs.crypto`, `vs.net.<eve name>` | **written** `df116b3e91`: `vs.base.crypto`; `vs.crypto` = eve.crypto + old names, `sha256` by representation; eve.crypto's AES-CTR / GCM on the kernel rows (eve `747b22ec`) |
| L8 | **network atoms**: eve.net.{atom,wire,blobs,snapshot,graft,pages,codec,crypto,store,presign,broker,broker-disk,gateway,run,platform,json,bytes} | `vs.net.coordinator` → `vs.base.net.wire`; `vs.net.blob-io` + `vs.net.walk` → `vs.base.net.blobs`; `vs.net.snapshot`, `vs.net.graft` → `vs.base.net.*`; `vs.net.blob-crypto` → `vs.base.net.crypto`; `vs.tier` → `vs.base.net.pages`; `vs.net.bytes` → `vs.base.net.bytes`; `vs.cljs.json` (json); `vs.net.remote-atom` **deleted** (U2) | eve.http (on vs.host) | `vs.net.<eve name>` (written: broker, store, presign, wire, run, blobs); the atom is `vs.atom/at` | **written** `89a58244de`, `052864fdb1`: `vs.base.net.{wire,blobs,walk,snapshot,graft,crypto,pages,bytes}`, `vs.base.wire`; facades `vs.net.*`, `vs.wire`; clashing callers stay on the bases |
| L9 | **http**: eve.http, eve.http-server | `vs.fetch` → `vs.base.http`; `vs.http.server` → `vs.base.http-server` (+ `vs.http.net`, the net-family server) | eve.http, eve.http-server | `vs.http`, `vs.http-server` | **written** `f2f8c71fd9`; measured 12:15 PM (counter_do under cf_sim: 1, 2, sql row); analyzer_scope harvested `1998f8eb7c`; eve.http / http-server base64 on the kernel (eve `ce3a4b95`) |
| L10 | **dom**: eve.dom.{core,codec,headless,vs-host} | the page bridge (vs.host's dom family; `src/term/hosts/browser`) | eve.dom.vs-host | `vs.dom` (and `vs.dom.<eve sub-ns>`) | **written** `87dd526209`: `vs.dom.core` / `codec` / `headless`; the bridge's base64 on the kernel (eve `a5de6e24`) |
| L11 | **datasets**: eve.dataset, eve.dataset.{argops,batch,functional}, eve.alpha, eve.alpha.{col,ds,tensor}, eve.tensor | none (eve only) | — | `vs.dataset.*`, `vs.alpha.*`, `vs.tensor` | **written** `00350e421d`: `vs.dataset.*`, `vs.alpha.*`, `vs.tensor` |

**Bytes: one value, the binary (CORRECTION, 2026-11-26 ~12:08 PM ET).** At 12:08 PM, and again in a
question to John, I set `vs.net.bytes`'s byte strings against eve.net.bytes's byte vectors, as if one had to be
chosen. That framing was wrong: both are representations from before the binary work (binary-native.md §7, B1;
eve's `eve.bin`), and this tree already holds the answer.
- **The binary is one value on every host.**
  - VS's core has it as `binary` / `binary?` / `binary-ubyte` / `slurp-bytes` (B1): immutable, `=` by content and
    never to text, a signed `nth`.
  - eve's `Bin` (`eve.bin`, FORMAT-V1's 0x28 scalar) is a view over it.
  - On VS, eve's host bytes ARE B1 binaries (`adapters/flat-io/vs`: "on VS, eve's host bytes become B1's binary").
  - Text is UTF-8 bytes with UTF-16 unit semantics, which is Java's.
- **`vs.net.bytes`** says so in its own ns doc: "binary values on this leg, as byte strings … `count` / `nth` /
  `subs` see UTF-8 characters". It is the pre-B1 workaround, so its callers move to the binary.
- **eve.net.bytes's byte vectors** are eve.net's portable form from before `eve.bin`. Moving it onto `eve.bin` is
  eve's side of the same change (upstream eve).
- **So L6/L8's bytes row is a migration, not a choice.**
  - The public bytes API is `vs.bin`: eve.bin over the core's binary.
  - It carries what `vs.net.bytes` offered (hex, base64 in and out, join, slice, u32le, read-u32le) as operations on
    binaries.
  - `vs.net.bytes` goes to `vs.base.net.bytes` only while its internal callers still hold byte strings, and is
    deleted when the last one moves.
  - The callers are the vs.net stack, `vs.http.net`, `vs.tier`, `vs.merkle`, `vs.aegis.header`,
    `vs.meter.input`, the tests, and this lane's own `src/inspect/cf_sim.vs` and `src/inspect/blob_broker.vs`.
- **No question remains for John here.** The question I put to John is withdrawn.

**`vs.mmap`** (12:08 PM: "not the same API as eve.region") is under the 12:10 ruling all the same. It moved to
`vs.base.region` with `vs.region` as the facade (`14594b83a5`).

**U1b — UN-WORK-AROUND THE BYTE STRINGS (John, 2026-11-26 ~12:15 PM ET, near-verbatim).** "For many, many months,
VS has been designed around byte strings. We just flipped to binary and there will be many, many places where there
were work arounds to deal with the byte strings that need to now be un-worked around and optimized. Finding and
fixing all those cases must be part of your impl plan too."
- **The workarounds' shapes**, what the old representation forced:
  - binary held as a string, read with `.charCodeAt` / `.-length`, built with `rt-byte` / `rt-bytes`, and the
    `vs.net.bytes` helper library (`of-ints` / `ints` conversions, `join`, `slice`, `u32le`, hex, base64);
  - binary carried as TEXT across a boundary: base64 or hex in host frames (`:as :b64`, `body_b64`, `"b64"`, net
    reads `:b64`), in JSON bodies, in files;
  - wasm module bytes built as strings in the toolchain (`vs.toolchain.bytes`, `bake.vs`);
  - eve.net's byte vectors.
- **First measurement** (2026-11-26 12:14 PM ET; `grep -E` over those patterns, hits and files per area):
  - toolchain 411 / 20; tests 300 / 73; vendor/eve/src 133 / 21; src/vs/net 106 / 10; src/vs/main (the front) 102 / 7;
  - vendor/eve/apps 63 / 9; src_api 58; cst 44; inspect 38 / 3; core.vs 37; src/vs/wasm 31 / 6;
    eve adapters 24 / 8; test-hosts 23 / 8; host.vs 17; cljs 17 + 17; jit_wasm 16; kernel 14 / 5; repl 13 / 5;
    browser 13; analyzer 11; http 9; others under 10.
  - `.charCodeAt` also reads real text (the reader, cst, src_api), so these counts bound the work and are not the
    list. The classified, line-cited inventory is `U1b-BYTE-STRINGS-INVENTORY.md` (beside this file), made by
    reading each site. Its order:
    1. the category-4 sites (broken by B1);
    2. the kernel rows' binary arms and twins;
    3. eve.bin's VS host bytes as B1, eve.encoding's codec slots, `vs.bin` / `vs.crypto`;
    4. the leaf codecs, then the wire consumers;
    5. the tests with each library, and `vs.net.bytes` retired;
    6. last, the toolchain and `byte`/`bytes` (B6).
    JSON frames keep base64 until the frame format carries binary: a host-protocol decision across five wrappers.
- **The hazard to settle first:** where B1 made a string's `count` / `subs` / `nth` see UTF-16 units, any byte-string
  code that reads bytes ≥ 0x80 through text operations is wrong, not just slow. Those sites are fixed first, each with
  a test that holds a byte ≥ 0x80.
- **Per site,** one of four outcomes:
  1. becomes the binary value (`vs.bin` / the core's `binary`);
  2. a text boundary is kept only where the channel is text by nature (a JSON frame field), named as such;
  3. the binary crosses as bytes where the channel can carry them;
  4. the workaround is deleted.
  Optimizations follow the measurement: a site that copied bytes into a string to read them reads the binary in
  place.
- **Done:**
  - no `vs.net.bytes` caller left, and `vs.base.net.bytes` deleted;
  - no byte read through a text operation;
  - every boundary that encodes bytes as text either justified in one line or converted;
  - the tests of each moved site pass, with bytes ≥ 0x80 in their data.

**Stays as it is, VS-only, no eve counterpart:**
- the language itself: `vs.core`, the compiler, `vs.main`;
- `vs.host` (the bridge's frames; eve.host is a different contract);
- `vs.cljs`, `vs.interop`, `vs.net.s3-sign` (SigV4; eve's presign is HMAC), `vs.meter`, `vs.memstat`, `vs.watcher`,
  `vs.nexus`, `vs.http.router`, `vs.http.url`, `vs.cf.*`, `vs.dom`'s page side.

**Open (one question, L4):** the language's own literals and core fns — `{}`, `[]`, `#{}`, `atom`, `swap!` — are the
kernel's implementation, which is the base.
- Do clojure.core's literals stay the kernel's, with `vs.map` / `vs.atom` … the facade a program names when it wants
  eve's API (`at`, domains, views)?
- Or does the core itself become a facade over eve.map / eve.atom?
- Recommended: the first. The kernel is eve's memory model natively, the same layouts eve.net.codec reads ("the
  kernel's own layouts"), and every core call would otherwise pay an adapter hop.

**Order:** L1 (landing) → L9 → L8 (with U2/U3) → L2–L3 (U2's atom) → L6–L7 → L4–L5 → L10–L11. Each row is one change
set: the base moved, internal callers moved, the facade written over eve keeping the old names, the old odd name's
callers moved, and the row's own tests run. A row that moves a kernel- or core-bound name (L1–L5) is a landing item; the
others are lane commits, plus the eve family's re-mint when an adapter's require moves.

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
   `src/inspect/thread_runtime.vs`, under `vs-aot --host` (net, fetch and timer are native). Each gets its own rid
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
thread host, `:runtime :browser`, on VS's page host: `src/term/hosts/browser/{dom.js,worker.js}`), and the dashboard's
code is instantiated in that thread (eve.dom.app's model; VS already runs the program in `worker.js` with eve.dom
frames). Done: the dashboard renders, and its counter is a broker-rooted atom it `swap!`s.

**U6 — `vs inspect app.vs`.** `src/inspect/launch.vs` becomes the simulator launcher: U3's broker and blob broker, U4's
runtimes, the app as a peer, U5's page. `bb` and the `net:local` ready-line parsing go. The dashboard's network view
reads the simulator's nodes (its existing view, re-pointed). `src/inspect/dashboard.vs`'s `ra/` calls become `@` /
`swap!` on broker-rooted atoms.

**U7 — the check.** `src/inspect/check.vs` (a VS program on the native host, Chromium over the DevTools protocol by
`vs.browser.cdp`; it replaced check.py, Python Playwright, 2026-11-27: no Python or bash in the pipeline) against the
simulator: start, the nine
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
  (`src/engine/aot/out/vs`).
- A new pair arrives cold: its builder object (~266 MB of C) and core variants are built by whatever compiles first.
  Warm the pair as its own step after every landing.
- A killed front rebuild used to leave `<cache>/front/lock` and block every launch (fixed, `35eedc1288`); killing a
  process by pattern can hit another run's compile — kill by pid.
- THE SESSION compiles a program's library prelude form by form (~0.85 s a form): a prelude outside the served stream
  costs minutes. U0 first.
- eve namespaces resolve only for an internal requirer (a `vs.*` library): a user program cannot require `eve.*`
  directly; put the code in a `vs.*` face (U1).
