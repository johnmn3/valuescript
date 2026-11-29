# Implementation Plan — WASI Capabilities for Clojure / ValueScript

Low-level plan, 2026-11-28. Companion to `MAPPING.md` (the mapping and the
design rationale). This document is the buildable version: exact namespaces,
data structures, algorithms, tool shapes, phases and gates.

**Decisions locked by John, 2026-11-28:**
- **D1.** The dynamic root capability map exists **only** behind the
  `clojure.*` compat facade. The `vs.*` public surface is strictly explicit:
  every capability arrives as an argument.
- **D2.** Capability budget violations are a **hard compile error in
  libraries**, and a **lockfile gate for programs** (computed world diffed
  against a checked-in `caps.edn`; CI fails on drift until the lockfile is
  deliberately updated).

---

## 0. Research findings this plan is grounded on

Verified 2026-11-28 against wasi.dev, docs.rs (wasmtime-wasi), the Component
Model book, and the WASI 0.3 migration guide. Facts that change design
choices are marked ★.

**Wasmtime host side (the grant machinery):**
- `WasiCtxBuilder` defaults are deny-by-default in the literal sense: stdin
  closed, stdout/stderr are sinks that discard, **no env vars, no arguments,
  no preopens**. Every grant is an explicit builder call. Our launcher's
  root map is a direct transcription of a builder configuration.
- ★ `preopened_dir(host_path, guest_path, FsPerms)` — current wasmtime-wasi
  takes a unified `FsPerms` (older API: separate `DirPerms`/`FilePerms`).
  **`FsPerms::ReadOnly` exists**: the host *can* grant a genuinely read-only
  directory subtree. This revises MAPPING.md §3's note — read-only preopens
  are host-supported in Wasmtime today (they were not in early preview1
  implementations). Our `IReadableDescriptor`-only grant is therefore a
  host-level fact, not only a guest wrapper. Guest attenuation wrappers are
  still needed for *sub*-directory and per-path narrowing, which FsPerms
  cannot express.
- ★ `socket_addr_check` — the builder accepts a host callback
  (`SocketAddrCheck`: given `SocketAddr` + `SocketAddrUse` (bind/connect/…)
  return allow/deny). Per-address network policy is a host primitive in
  Wasmtime. Our `INetwork` narrowing (single-host, port-range) maps onto it
  1:1 instead of needing a guest proxy socket.
- ★ Clocks and RNGs are **pluggable** in the builder (`wall_clock`,
  `monotonic_clock`, `random`, `insecure_random`, `insecure_random_seed`
  fields). A host can inject a virtual clock / deterministic RNG. This is
  the testability seam: capability carriers are host-injected in the
  reference runtime too, so our protocol-carrier design is idiomatic, and
  deterministic test worlds (frozen clock, seeded random) come for free.
- CLI grants (wasmtime 25+ syntax): `--dir host::guest`, `--env K=V`,
  `-S http=y`, `-S inherit-network=y`, `-S allow-ip-name-lookup`,
  `-S cli`. `wasmtime serve` for http-proxy-world components takes
  `-S cli,inherit-network`-style compound flags. The `vs` launcher's grant
  flags (§6) transcribe onto these.

**Component Model mechanics:**
- A core module becomes a component with `wasm-tools component new`, using
  the preview1→preview2 adapter for WASI imports. ★ This is the migration
  bridge for VS: VS emits core modules today; componentization does **not**
  require changing the compiler first (§5).
- Inspection: `wasm-tools component wit <file>` prints the exact world a
  component declares. This is our verification oracle for world synthesis:
  synthesized WIT vs extracted WIT must match (§5.3).
- Composition: `wac plug` (name-matched wiring) and `wac compose` with a
  `.wac` script (arbitrary wiring, `--dep` bindings). Our composition
  manifest (§7) is a `.wac` file plus a caps annotation, not a new format.
- ★ **WASI-Virt** exists: a tool that virtualizes a component's WASI
  imports — deny-all by default, then selectively allow (e.g. only stdout),
  implemented as composition with a virtualization component. Where a
  deployment is component-shaped, attenuation can be applied *to a binary
  we did not build* with WASI-Virt; our in-language wrappers (§7) cover the
  guest/library case. Two layers, same policy source (the caps lockfile).

**WASI 0.3 (ratified 2026-06-11; Wasmtime 46+ enables it by default):**
- ★ `wasi:io` is **removed**; `pollable` → `future<T>`, `input-stream` /
  `output-stream` → `stream<u8>` values, `poll` → `await`. The stream-plus-
  future pattern (a call returns `tuple<stream<u8>, future<result<…>>>`)
  replaces read/write/poll throughout filesystem, sockets, cli.
- `wasi:http` collapses from 11 resource types (0.2.4) to ~5; `handle` is a
  single async call; bodies are `stream<u8>`.
- In 0.3 the `wasi:sockets/network` handle is implicit at the world level —
  guests no longer thread it through each call. (Our `INetwork` threading
  is a 0.2-shape API; see §9 for the forward-compat rule.)
- 0.2 does not break: 0.3 hosts polyfill 0.2 imports onto 0.3 primitives,
  and Wasmtime dispatches per-component. **Plan consequence: target 0.2
  interface shapes now; design the io protocols so the 0.3 lowering is an
  implementation swap (§9). Do not emit 0.3 worlds until a toolchain lane
  proves VS's emitter path on 0.3.**

**VS's actual current state (read firsthand 2026-11-28, `~/src/valuescript`):**
- Programs are core wasm modules over WASI preview1 arms: `vs.file` doc
  states paths resolve in the program's first preopened directory
  (`wasmtime run --dir <d>::/`), files cross as **byte-strings** (the path
  MEMORY.md already rules retired — bytes are `vs.bin` now; the fs
  protocols in this plan are bytes-native, closing that).
- ★ `vs.host` already *is* a capability system in embryo: hosts announce
  served **op families** via env `VS_HOST_OPS` (net, http, fetch, kv, sql,
  timer, opfs, idb, worker, prove, random); ops leave as frames on fd 1 and
  answers return on fd 0. Families ≈ capability families, but the grant is
  a comma-separated string, checks are per-op runtime failures
  (`no host serves op family :fetch`), and nothing is statically known.
  This plan is, in large part, **typing and staticizing vs.host**: same
  families, promoted to protocols + tags + worlds (§8).
- Namespaces the census starts from: `src/vs/file.vs`, `src/vs/net.vs` +
  `src/vs/net/*`, `src/vs/http/*`, `src/vs/host.vs`, `src/vs/thread.vs`,
  `src/vs/crypto.vs`, `src/vs/mmap.vs`, `src/vs/fetch.vs`, `vs.dom`.

**Clojure mechanics relied on:**
- `defprotocol` accepts metadata on the protocol var and per-method;
  protocol fns are vars whose dispatch is on the first argument's type.
  `satisfies?` / `extends?` give runtime introspection the census and the
  attenuation checks use. Deftype protocol impls are compile-time known —
  the analyzer can read a type's protocol set off its definition form.
- VS's analyzer already builds the var-reference graph the tag propagation
  (§4) runs over; tags are an analysis product, stored like records
  metadata, not a language change to `defn`.

---

## 1. The `vs.cap` namespace — exact shape

One file, `src/vs/cap.vs`, namespace `vs.cap`. Contents, in order:

### 1.1 The registry

```clojure
(def capabilities
  "name (string, WASI interface) -> descriptor. The single source of truth;
   every protocol below registers here. Tools (census, world synthesis,
   lockfile) read this, never source text."
  {"wasi:io/error"        {:package "wasi:io"        :status :standard :since "0.2.0"}
   "wasi:io/streams"      {:package "wasi:io"        :status :standard :since "0.2.0" :p3 :absorbed}
   "wasi:io/poll"         {:package "wasi:io"        :status :standard :since "0.2.0" :p3 :absorbed}
   "wasi:clocks/wall-clock"      {:package "wasi:clocks" :status :standard :since "0.2.0"}
   "wasi:clocks/monotonic-clock" {:package "wasi:clocks" :status :standard :since "0.2.0"}
   "wasi:random/random"          {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:random/insecure"        {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:random/insecure-seed"   {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:filesystem/types"       {:package "wasi:filesystem" :status :standard :since "0.2.0"}
   "wasi:filesystem/preopens"    {:package "wasi:filesystem" :status :standard :since "0.2.0"}
   "wasi:sockets/network"            {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/instance-network"   {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/tcp"                {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/tcp-create-socket"  {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/udp"                {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/udp-create-socket"  {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/ip-name-lookup"     {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:cli/environment"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/exit"         {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stdin"        {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stdout"       {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stderr"       {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-input"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-output" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stdin"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stdout" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stderr" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:http/types"           {:package "wasi:http" :status :standard :since "0.2.0"}
   "wasi:http/outgoing-handler" {:package "wasi:http" :status :standard :since "0.2.0"}
   "wasi:http/incoming-handler" {:package "wasi:http" :status :standard :since "0.2.0" :direction :export}
   ;; provisional (Phase 1–2 proposals; protocol shapes may move with the WIT)
   "wasi:keyvalue/store"  {:status :provisional}
   "wasi:messaging/messaging" {:status :provisional}
   "wasi:runtime-config/store" {:status :provisional}
   ;; extensions (MAPPING.md §6)
   "vsx:eval"    {:status :extension}
   "vsx:threads" {:status :extension}
   "vsx:host"    {:status :extension}})
```

Count check: 30 standard interfaces (io 3, clocks 2, random 3, filesystem 2,
sockets 7, cli 10, http 3) — the "~30" of the mapping, enumerated exactly.

### 1.2 Protocol definition convention

Every capability protocol is defined with a `:capability` key in the
protocol's metadata naming its registry entry, and each method carries the
WIT function name it lowers to:

```clojure
(defprotocol IDescriptor
  "wasi:filesystem/types — a directory or file descriptor. All paths are
   relative to the descriptor; there is no absolute-path operation."
  {:capability "wasi:filesystem/types"}
  (open-at     [d path opts]      {:wit "open-at"})
  (stat-at     [d path]           {:wit "stat-at"})
  (read-dir    [d]                {:wit "read-directory"})
  (create-dir-at [d path]         {:wit "create-directory-at"})
  (unlink-at   [d path]           {:wit "unlink-file-at"})
  (rename-at   [d path to-d to]   {:wit "rename-at"})
  (sync        [d]                {:wit "sync-data"})
  ...)
```

Facet split (from MAPPING.md, now concrete): `IDescriptor` is the union
protocol; the facets are separate protocols a carrier may implement
independently —

- `IReadableDescriptor` — `open-at` (read), `stat-at`, `read-dir`, `readlink-at`
- `IWritableDescriptor` — `open-at` (write/append), `create-dir-at`,
  `unlink-at`, `rename-at`, `set-size-at`, `set-times-at`, `sync`
- `IDescriptorStreams` — `read-via-stream`, `write-via-stream` (the io
  composition point; in 0.3 these return `tuple<stream, future>`)

A host directory carrier implements all three. The read-only wrapper (§7)
implements only `IReadableDescriptor` + `IDescriptorStreams` (read side).
Tagging is at facet granularity where facets exist, interface granularity
otherwise; the world synthesizer unions facets back to the WIT interface
(a component importing `wasi:filesystem/types` imports the whole interface —
facets are a *language-level* narrowing, the world records the interface,
and the lockfile records the facet detail for review).

### 1.3 The full protocol list (definition order in `vs.cap`)

io: `IIoError` (not a dispatch protocol — a data convention; see §1.4),
`IInputStream`, `IOutputStream`, `IPollable`.
clocks: `IWallClock`, `IMonotonicClock`.
random: `ISecureRandom`, `IInsecureRandom`, `IInsecureSeed`.
filesystem: `IDescriptor` + facets above, `IPreopens`.
sockets: `INetwork` (with `tcp-create`/`udp-create`/`resolve` as separately
tagged methods), `IInstanceNetwork`, `ITcpSocket`, `ITcpListener`,
`IUdpSocket`, `INameLookup` (a facet protocol over `INetwork`'s impl, so a
network value can be narrowed to no-DNS by wrapper).
cli: `IEnvironment`, `IExit`, `ITerminal` (five terminal interfaces are one
protocol with a `terminal-kind` facet — they differ only in which stream
they describe; the world synthesizer expands to the five WIT names based on
which stream roots the instance binds — recorded as an explicit exception
to one-protocol-per-interface, justified: no program distinguishes them
except through the streams themselves).
http: `IHttpTypes` (data convention + resource protocols `IHttpRequest`,
`IHttpResponse`, `IHttpFields`), `IHttpClient`, `IHttpHandler` (export
side; a handler is a plain fn in the language, the protocol exists so the
*world* can name the export — it has one method, `handle`).

### 1.4 Errors

`wasi:io/error` has no methods to dispatch; it is the rule that every host
error value crossing into the guest becomes
`(ex-info msg {:capability <name> :interface <name> :code <wit-error-code> …})`.
Implemented once in the host-bridge layer (`vs.host` answer path and the
WASI arm path), tested by a single conformance test per carrier.

---

## 2. Carriers — the host deftypes

Two carrier families implement the same protocols; the program cannot tell
which it holds (that is the point of protocols):

**Family A — WASI carriers** (component or preview1-arm execution):
- `vs.host.wasi/DirDescriptor` — wraps a descriptor (component resource
  handle, or a preview1 fd integer in the arm path). Minted only by the
  preopens enumeration at instance start.
- `vs.host.wasi/Network`, `TcpSocket`, `TcpListener`, `UdpSocket` — wrap
  socket resources/fds.
- `vs.host.wasi/StreamIn`, `StreamOut` — wrap stream resources/fds.
- `vs.host.wasi/WallClock`, `MonoClock`, `SecureRandom`, `InsecureRandom`,
  `Seed`, `Environment`, `Exit`, `Terminal`, `HttpClient` — stateless
  carriers; the instance holds one of each granted kind in its root map.

**Family B — frame carriers** (vs.host frame hosts: Node, workerd, browser):
- `vs.host.frame/FsDir` — descriptor = an opfs/idb root or a host directory
  handle, ops lowered to frame families (`opfs`, plus a new `fs` family
  with descriptor-relative verbs mirroring `IDescriptor` method-for-method).
- `vs.host.frame/Net`, `HttpClient` (fetch family), `TimerClock` (timer
  family implements both clock protocols), `FrameRandom` (random family),
  `KvStore` (kv family → provisional `wasi:keyvalue/store` protocol).
- Browser-only carriers register under `vsx:host`.

**Minting rule, enforced structurally:** carrier constructors are not
public vars. Instances enter a program exactly three ways: (1) the root map
at instance start (§6), (2) a protocol method on an existing carrier
(`open-at` returns a new descriptor; `tcp-create` a socket), (3) an
attenuation wrapper (§7). There is no fourth path because there is no
public constructor to call — the census (§10) greps for carrier constructor
references outside `vs.host.*` as a gate.

**Instance root record:**

```clojure
(defrecord Roots [preopens network env wall-clock mono-clock
                  secure-random insecure-random insecure-seed
                  stdin stdout stderr exit terminal http-client])
;; every field nullable; nil = not granted. Built by the host layer at
;; instance start from the grant; the ONE object the compat facade reads.
```

---

## 3. Language surface — how namespaces present capabilities

Per D1 and the Nov 26 layering ruling:

- **`vs.cap`** — protocols + registry only. No fns that touch anything.
- **`vs.fs`, `vs.net`, `vs.io`, `vs.time`, `vs.random`, `vs.cli`,
  `vs.http.*`** (public facades over the carriers; successors to `vs.file`,
  `vs.fetch`, parts of `vs.net`/`vs.http`) — every public fn takes its
  carrier explicitly as the first argument, Clojure-style:
  `(vs.fs/read-bytes dir "a.edn")`, `(vs.net.tcp/connect net addr)`,
  `(vs.time/now wall)`. Facade fns are thin: argument shaping + protocol
  call. Their tags (§4) are therefore exactly the protocols they call.
- **`vs.base.*`** — unchanged role (VS's own implementations); base code
  that needs a capability takes the carrier as an argument like everything
  else (eve adapters already do this shape).
- **`clojure.*` compat** — root-resolved (§6). `clojure.java.io`, the
  `java.io`/`java.net`/`java.time` shims in cohost/VS, `clojure.core`'s
  `slurp`/`spit`/`rand*`/`prn` family. These vars carry the capability tag
  of what they resolve to, declared by hand in the facade (they are few,
  and they are the audited seam).

Deprecation path for today's ambient spellings in `vs.*` (e.g. `vs.file/
read-file` resolving in "the program's first preopened directory"):
kept as compat vars for one cycle, re-expressed as root-resolved (they
move to the clojure.* side of the line conceptually), and the `vs.fs`
explicit forms are the documented surface. Byte-strings: `vs.fs` is
bytes-only (`vs.bin`); string decoding is an explicit `vs.string/decode`
step in caller code — the retired byte-string path does not re-enter
through the new API.

---

## 4. Tagging — the analyzer pass

### 4.1 Data

- Var metadata gains `:caps` — a set of capability names (strings as in the
  registry). Written by the analyzer pass, never by hand, except the seed
  set (§4.2) and the compat facades (§3), which declare `:caps` in the
  `defn` form and which the pass *verifies* rather than computes.
- A sidecar index, `caps-index.edn` per records tree (sibling to the
  records check): `{ns {var #{cap …}}}` for every analyzed var, plus
  per-namespace rollups. Tools read the index; the compiler reads var meta.

### 4.2 Seeds

The fixpoint needs leaves. Seeds are exactly:
1. Every protocol method var in `vs.cap` — tagged with its protocol's
   capability (facet-aware).
2. Hand-declared vars: the compat facades (§3) and the host-bridge
   primitives in `vs.host` (`op!` call sites are *not* seeds — see §8;
   the frame-carrier method impls are, tagged by the protocol they
   implement).
3. Interop/host-arm primitives in the kernel (`wasi/path-*` arms etc.) —
   enumerated by the census (§10) and tagged in their defining ns.

### 4.3 Propagation algorithm

```
caps(v) = declared(v)                                  if v is a seed
        | ⋃ { caps(m) : m a protocol method invoked in body(v) }
          ⋃ { caps(u) : u a var referenced in body(v) }
          ⋃ { caps of any deftype method body defined in v's form }
```
Computed as a least fixpoint over the var graph (the analyzer already
materializes references per var; the pass is a monotone set-union iteration
to stability — the graph is finite, sets are ≤ ~35 names, convergence is
fast; run inside the existing analysis, cached per records state like other
analysis products).

Details that decide correctness:

- **Protocol calls:** a call to a protocol fn var tags the *protocol's*
  capability regardless of the receiver's static type — dispatch target
  doesn't matter, the capability is exercised either way. If the analyzer
  can prove the receiver is a specific deftype (rare), no refinement is
  applied: over-approximation is the safe direction and keeps the rule
  explainable in one sentence.
- **Deftype method bodies:** a method body that calls capability methods
  tags the *method's protocol* as exercised-by-implementation — recorded
  separately as `:caps-impl` on the type, **not** added to the protocol's
  own tag (implementing `IOutputStream` over a socket must not make
  `IOutputStream` itself a sockets capability; the *type* carries
  `#{wasi:io/streams wasi:sockets/tcp}` in its `:caps-impl`, and vars that
  *construct* the type inherit it).
- **Constructors:** referencing a deftype constructor (`->Type`, `map->Type`)
  or a `deftype`'s positional factory tags the var with the type's
  `:caps-impl` ∪ the protocols the type implements. This is the formal
  content of "deftypes that implement capability protocols have the
  capability built in": the tag is on the type, and construction is the
  moment it enters a var's set.
- **Higher-order flow:** passing a fn value does not transfer tags at the
  call site (the fn's own vars carry their tags; a *program's* world is
  computed over all vars reachable from entry points, §5, so a callback's
  caps enter through reachability, not through the applying var). `apply`,
  `map`, transducers etc. are core and tag-free; reachability does the
  work. This is the one place the design leans on whole-program
  reachability rather than per-var sets alone — stated plainly so the
  world synthesizer (§5) is understood to be the soundness-critical piece,
  with per-var tags as its input and as the budget/lockfile language.
- **`eval` / dynamic load:** `eval`, `load-string`, `load` and the REPL
  entry are tagged `vsx:eval` and, for world computation, treated as
  *opaque*: a program whose reachable set contains `vsx:eval` gets the
  world of its declared *eval environment* (the value passed to eval —
  §8.2) or, absent a declared one, the build refuses to synthesize a world
  and the program must ship a hand-written world in its lockfile, reviewed
  as such. No silent under-approximation.
- **Multimethods:** a `defmulti`'s tag = union over its `defmethod`s
  (methods are vars in the graph). A method added from another ns updates
  the union — the index is whole-program, so this is natural.
- **Macros:** analysis runs on expanded forms (as the existing analyzer
  does), so macro-generated capability calls tag the *caller's* var —
  correct: the capability is exercised in the caller's code.
- **Interop:** calls into host objects not behind protocols (raw `js/*`,
  Java interop on cohost/JVM) tag `vsx:host` unless the target type is a
  carrier or a known pure host type (String, Math…). The census (§10)
  produces the pure-host-type allowlist; anything unlisted defaults to
  `vsx:host`. Conservative by construction.

### 4.4 Budgets (D2 mechanics)

- Namespace form gains an optional key:
  `(ns vs.fs {:caps #{"wasi:filesystem/types" "wasi:io/streams"}} …)`
  — the set of capabilities vars in this ns may exercise.
- **Library mode** (an ns whose `:vs/library true` meta is set, or any ns
  under a library root in the build config): analyzer error if any var's
  computed set ⊄ budget, or if the ns has capability-tagged vars and no
  budget at all. Error format names the var, the offending capability, and
  the protocol method call that introduced it (the propagation path is
  retained per var as `:caps-path` during analysis for exactly this
  message — one witness path per (var, cap) pair).
- **Program mode:** no per-ns error; the world is computed (§5) and the
  lockfile gate ( §5.4) is the control.
- Core namespaces (budget `#{}`) get the strongest form of the check: any
  capability tag appearing in `vs.core`-family namespaces fails the build.
  This is the machine-enforced version of "the core is pure".

---

## 5. World synthesis and componentization

### 5.1 World computation

Entry points: a program declares `(ns … {:vs/entry run}` or the build
names them. Reachable vars = transitive closure over the var graph from
entries (+ all deftype method bodies of constructed types, + multimethod
bodies). World caps = ⋃ caps over reachable vars. Exports: if any
reachable var is an `IHttpHandler` impl or a `wasi:cli/run` entry, the
corresponding export is declared.

### 5.2 WIT emission

Caps → WIT by table lookup in the registry (each registry entry knows its
package + version pin `@0.2.6` — pin to the current 0.2.x the toolchain
emits; the pin lives in exactly one place, `vs.cap/wasi-version`).
Emission template per program `foo`:

```wit
package vs:foo@0.1.0;
world foo {
  import wasi:filesystem/types@0.2.6;
  import wasi:filesystem/preopens@0.2.6;
  import wasi:io/streams@0.2.6;
  import wasi:clocks/wall-clock@0.2.6;
  export wasi:cli/run@0.2.6;
}
```
Interfaces not in the registry's standard set are emitted only when the
lockfile marks them `:provisional-ok` / `:extension-ok` (extensions emit
as `vsx:` imports the host must satisfy with frame carriers).

### 5.3 Componentization path (no compiler rewrite first)

1. Build the program as today → core module `foo.wasm` (preview1 arms).
2. `wasm-tools component new foo.wasm -o foo.component.wasm` with the
   preview1 adapter — *only valid when the synthesized world's WASI need
   is coverable by the adapter* (filesystem/clocks/random/cli yes; sockets
   and http-outgoing are **not** in preview1's shape — programs using them
   stay on the frame-host path or the native-component path below until
   the emitter grows native component support; the synthesizer reports
  which case a program is in, it does not silently mis-emit).
3. Verification gate: `wasm-tools component wit foo.component.wasm`
   output, normalized, must equal the synthesized world (imports ⊆
   synthesized ∪ adapter-provided). Any import in the binary not in the
   synthesized world fails the build — this is the check that the tags
   told the truth about the binary.
4. Native component emission (emitter produces component-model binaries
   directly, resources as real component resources) is a **separate later
   lane**; this plan's protocols/tags/worlds are designed to survive it
   unchanged — only the carriers' Family A impls change.

### 5.4 The lockfile (D2, program side)

`caps.edn` beside the program's build definition:

```clojure
{:program vs.examples/fetch-tool
 :world #{"wasi:filesystem/types" "wasi:filesystem/preopens"
          "wasi:io/streams" "wasi:http/types" "wasi:http/outgoing-handler"
          "wasi:cli/environment"}
 :facets {"wasi:filesystem/types" #{:read}}
 :exports #{"wasi:cli/run"}
 :grant {:dirs {"/data" :read} :net {:http true}}}
```
A toolchain checker (`vs caps check`, a .vs tool per the CP33
tools-in-VS direction — no new bash/python) recomputes the world from the
caps index and diffs: world drift, facet widening, or grant widening each
fail with the differing entries named. Updating the file is a deliberate
commit, reviewed like a records change.

---

## 6. The grant side — launcher, roots, REPL

### 6.1 Grant description

One EDN shape everywhere (launcher flags are sugar over it):

```clojure
{:dirs  {"/host/data" {:guest "/data" :perms :read}     ; :read | :read-write
         "/host/out"  {:guest "/out"  :perms :read-write}}
 :env   {"APP_MODE" "prod"}          ; or :inherit (dev only)
 :args  ["--serve"]
 :net   {:tcp true :udp false :dns true
         :addr-check {:allow ["10.0.0.0/8:443" "api.example.com:443"]}}
 :http  {:outgoing true}
 :stdio :inherit                     ; or :pipe / :sink
 :clock :system                      ; or {:frozen <instant>} (test worlds)
 :random :system}                    ; or {:seed <hex>}     (test worlds)
```

### 6.2 Transcription to hosts

- **wasmtime CLI:** `:dirs` → `--dir host::guest` (read-only needs the
  embedder API or a read-only bind — CLI `--dir` grants read-write; the
  launcher therefore prefers its embedder path for `:read` grants, and
  *says so* when it falls back); `:env` → `--env`; `:net` → `-S
  inherit-network` + addr-check cannot be expressed in CLI flags → again
  the embedder path (a small Rust host shim using `WasiCtxBuilder`, or
  Wasmtime's config via the `vs` launcher binary) is the reference
  runner for anything beyond demo grants. The plan includes that shim as
  a deliverable (it is ~the `WasiCtxBuilder` example with our grant EDN
  as input); frame hosts keep serving non-Wasmtime venues.
- **Frame hosts (Node/workerd/browser):** the grant is the set of families
  served *plus* their backing roots (which directory/opfs root, which
  fetch allowlist). `VS_HOST_OPS` remains the announcement wire format;
  its value is now *derived from the grant*, and §8 makes the program
  check it against its tags at startup.

### 6.3 Roots and the compat facade (D1 mechanics)

At instance start the host layer builds the `Roots` record (§2) from the
grant and binds it as the root binding of `vs.cap/*roots*`. Rules:

- Guest code cannot rebind or alter `*roots*` (the var is marked
  `:vs/host-bound`; the analyzer rejects `binding`/`alter-var-root` on it
  outside `vs.host`).
- The `clojure.*` facade reads roots at call time through the dynamic
  binding, so `binding [*out* …]`-style stock idioms keep working: `*out*`
  etc. are ordinary dynamic vars whose *root* values are the granted
  streams.
- In a `vs.*`-only program the roots exist (the instance needs stdio
  roots for the entry protocol) but no `vs.*` fn reads them; the census
  gate (§10) fails any `vs.*` ns that references `*roots*` outside an
  allowlist of exactly the entry/bootstrap namespaces.

### 6.4 REPL and `vs run`

Both are programs whose grant is the command world by default
(`:dirs {cwd :read-write}`, net on, env inherit, stdio inherit) — a
launcher policy printed in their lockfiles like any other program's, so
"the REPL has everything" is a visible grant, not a language property.
A `--caps caps.edn` flag runs any program, REPL included, under a
restricted grant; instantiation/startup failure lists the missing
capabilities by name (from the world diff), which is the user-facing
error this whole design exists to make precise.

---

## 7. Attenuation library

Ships as ordinary library code in `vs.cap.attenuate` (and per-area
namespaces), each wrapper a guest deftype:

| Wrapper | Takes | Implements | Drops |
|---|---|---|---|
| `read-only-dir` | `IDescriptor` | `IReadableDescriptor`, read streams | all write facets |
| `sub-dir` | `IDescriptor` + path | full facets, rooted deeper | everything outside the subtree (path escape impossible: all ops are descriptor-relative; `..` handling is the carrier's, tested) |
| `append-only-log` | `IDescriptor` + path | `IOutputStream` source | read, seek, truncate |
| `net-allowlist` | `INetwork` + addr rules | `INetwork` with checked `tcp-create`/`resolve` | disallowed addresses (guest-side twin of the host's `socket_addr_check`; used on frame hosts that lack the host primitive) |
| `env-subset` | `IEnvironment` + keys | `IEnvironment` | all other keys (secrets hygiene for subprocess-shaped code) |
| `http-allowlist` | `IHttpClient` + host rules | `IHttpClient` | other hosts (SSRF guard) |
| `deadline-clock` | `IMonotonicClock` + budget | `IMonotonicClock` + a pollable that fires at the deadline | — (adds a bound, drops nothing) |

Soundness rules enforced by the analyzer gate: a wrapper deftype may not
(a) expose a public field holding the wrapped carrier, (b) implement a
facet it does not list in its `:conferred` type meta, (c) be constructed
outside its defining ns except through its smart constructor. The census
of `:caps-impl` vs `:conferred` per type is a printed table in the
lockfile for composed programs.

**Component-level twin:** for composed binaries, the same policies are
expressed as a `.wac` composition inserting adapter components, or a
WASI-Virt config (`wasi-virt --allow-stdout --deny-net …` shape), generated
from the same `caps.edn` grant section. One policy source, two
enforcement layers; the plan generates the WASI-Virt config in Phase 4
and diffs it in CI like the lockfile.

---

## 8. vs.host convergence

### 8.1 Families → protocols

| vs.host family (today) | Protocol(s) | Carrier family |
|---|---|---|
| net | `INetwork`, `ITcpSocket`, `IUdpSocket` | frame `Net` |
| http | `IHttpHandler` (incoming) | frame |
| fetch | `IHttpClient` | frame `HttpClient` |
| kv | provisional `wasi:keyvalue/store` → `IKvStore` | frame |
| sql | provisional (wasi-sql is Phase 1) → `ISql` extension-tagged until the proposal stabilizes | frame |
| timer | `IWallClock` + `IMonotonicClock` | frame `TimerClock` |
| opfs / idb | `IDescriptor` facets over browser storage roots | frame `FsDir` |
| random | `ISecureRandom` | frame |
| worker | `vsx:host` (browser profile) | frame |
| prove | `vsx:host` | frame |
| (new) fs | `IDescriptor` full, for hosts with real directories | frame |

### 8.2 Startup check (replaces per-op failure as the common path)

At instance start, after roots are built, `vs.host/check-world!` compares
the program's required families (from its tags, baked into the program as
a data literal at build time — the *required-families manifest*) against
the host's announced `VS_HOST_OPS` + preopens. Mismatch throws one precise
error at startup: `program requires :fs (wasi:filesystem/types) — host
serves #{:timer :random}`. Per-op `require-family!` remains as the
backstop. `eval` containment (MAPPING.md §6) lands here: `vs.core/eval`
takes an env value whose capability content is the roots/families the
caller passes; the frame for eval'd code is built from exactly that.

---

## 9. WASI 0.3 readiness rules

1. Protocols name 0.2 interfaces; method *shapes* avoid 0.2-only idioms
   where a 0.3 shape is known: stream reads are modeled as "obtain a
   byte-source value" (`IByteSource`) rather than exposing `pollable`
   in public signatures — `IPollable` exists but is marked internal to
   `vs.io`; public code composes sources/sinks. In 0.3, `IByteSource`
   lowers to `stream<u8>` + `future`, `IPollable` disappears, public
   code does not change.
2. `INetwork` threading (0.2 shape) is kept in `vs.*` even though 0.3
   makes the network implicit at the world level: explicit threading is
   the attenuation seam (§7 wrappers need a value to wrap). If 0.3
   adoption arrives, carriers adapt internally; the surface stays.
3. `wasi:http` protocol shapes follow the 0.3 simplification direction
   (request/response as values + body sources) rather than the full 0.2
   resource zoo; the 0.2 carrier does the extra resource bookkeeping
   internally.
4. No 0.3 world emission, no `wasip3` dependency, until the toolchain
   lane proves the emitter path (tracked as an open question, §12).

---

## 10. Phase 0 — the census (first deliverable)

A toolchain tool, `vs caps census` (.vs, per CP33 direction), that:

1. Loads the seed hand-tags: kernel arms, `vs.host` primitives, compat
   facades. The seed file is a checked-in EDN, each entry with a one-line
   justification — the audit surface for the whole system.
2. Runs the §4.3 fixpoint over the full `src/vs` + `src/clojure` +
   `src/vs/base` trees.
3. Emits `census.edn` + a human report:
   - every public var with a non-∅ cap set, grouped by namespace;
   - every var that resisted classification, by reason (unlisted interop
     target, dynamic call the graph couldn't resolve, host-arm with no
     seed) — the §6 findings list, each one a named decision for John;
   - namespaces whose computed set is surprising (e.g. a collections ns
     with a clock tag — the classic ambient leak) flagged at the top.
4. Exit criterion: the unclassified list is empty or every entry has a
   written disposition. The census is a report that lands before any
   protocol code moves, per MAPPING.md Phase 0.

Estimated seed set (to be confirmed by the census itself): the `wasi/*`
arm vars in the kernel/program-runtime, `vs.host/op!` family call sites
(~10 families × their wrapper ns's), `vs.file` (2 vars + the `slurp`/`spit`
arms), `System/*` shim vars (getenv, currentTimeMillis, nanoTime, exit),
`vs.thread` spawn entry (→ `vsx:threads`), the random arms.

---

## 11. Work phases, files, gates

All VS work on the fast loop (session per lane, form-at-a-time, harvest,
records check stale 0 · doubled 0), landing through stream 1 per standing
procedure. Each phase is independently landable.

**Phase 0 — Census (§10).**
Files: `toolchain/caps-census.vs` (new tool), `caps/seeds.edn`,
`caps/census.edn` (generated), report doc.
Gate: census report delivered; unclassified list dispositioned.
No src changes.

**Phase 1 — `vs.cap` + carriers.**
Files: `src/vs/cap.vs` (registry + ~30 protocols), `src/vs/host/wasi.vs`
+ `src/vs/host/frame.vs` (carrier deftypes over existing arms/frames),
`src/vs/host/roots.vs` (Roots record + binding + startup check §8.2).
Tests: per-protocol conformance tests run against *both* carrier families
where the venue supports both (`vs test vs.cap-test` pattern per
protocol); error-shape test (§1.4).
Gate: existing suites unchanged-green (carriers are additive; nothing
re-routed yet).

**Phase 2 — Facades.**
Files: `src/vs/fs.vs`, `src/vs/io.vs`, `src/vs/time.vs`,
`src/vs/random.vs`, `src/vs/cli.vs`, `src/vs/net2`→ rename discipline:
facades land as new namespaces; `vs.file`/`vs.fetch` become thin compat
over them (root-resolved where they were ambient — flagged in their
docstrings as compat, per D1's line).
Tests: facade round-trips per area (fs over a temp preopen; http client
against a local frame/wasmtime server fixture).
Gate: `vs.net.remote-atom` deletion (already ruled) composes: remote
atoms take an `INetwork`-holding broker root explicitly.

**Phase 3 — Tagging + budgets.**
Files: analyzer pass (`src/vs/analyzer*.vs` + the caps index writer),
`toolchain` caps checker, ns `:caps` support in the ns form handling.
Rollout order: budgets first on `vs.cap` itself and the new facades
(born compliant), then per-namespace adoption in dependency order,
libraries before programs (D2). Core namespaces get `#{}` budgets last
(after the census dispositions land — expect a small number of genuine
ambient leaks to fix here; each is a finding, fixed at its root).
Gate: whole-tree caps index builds; budgets enforced in the build used
by the landing lane; records check still stale 0.

**Phase 4 — Worlds + lockfiles + launcher.**
Files: world synthesizer + WIT emitter (toolchain), `vs caps check`,
the Wasmtime embedder shim (grant EDN → `WasiCtxBuilder`), launcher
flags, WASI-Virt config generation, composition manifest (`.wac` +
caps annotation).
Proof program: one real tool end-to-end — pick the existing
file+http-shaped utility with the smallest surface (a fetch-and-store
tool over `vs.http.client` + `vs.fs`), shipped with `caps.edn`, run
under (a) wasmtime CLI, (b) the embedder shim with a read-only grant —
demonstrating a denied write at instantiation, not at call time.
Gate: §5.3's wit-diff check wired into that program's build.

**Phase 5 — Compat roots on cohost side.**
The `clojure.*` root-resolution mirrored in cohost's shim layer (the
java.* shims read the same Roots shape), so a stock program's world
computes identically on both. Coordinated with the cohost seat; VS side
lands first (it owns the Roots definition), cohost vendors it.

---

## 12. Risks and open implementation questions

Answered during research (no longer open): read-only preopens (host
supports via FsPerms — §0), per-address network policy (host callback —
§0), deterministic clocks/RNG for tests (builder-pluggable — §0),
componentization without compiler work (adapter path — §5.3, with its
sockets/http limit stated), 0.2-on-0.3 host compatibility (polyfill —
§9 needs no 0.3 work now).

Still open, with the plan's working assumption:

1. **Protocol dispatch cost on hot paths.** Descriptor/stream methods sit
   under file and network I/O (already host-crossing costs) — negligible.
   The one hot case is byte-source reads in tight loops (1BRC-shaped).
   Assumption: facades expose bulk ops (`read-bytes-into`) so dispatch is
   per-buffer, not per-byte; if a museum row regresses, the fix is a
   wider bulk method, never removing the protocol. *Verify in Phase 2
   with one museum row before/after.*
2. **Records churn.** `vs.cap` is a new kernel-adjacent ns; facades
   re-found `vs.file`/`vs.fetch`. Assumption: land Phase 1–2 as their
   own landing units (not folded into another CP), harvest per form,
   expect the records delta to be dominated by the new namespaces.
3. **The var graph across `require` boundaries in the REPL/fast loop.**
   Tags are a whole-tree analysis product; a session that loads forms
   incrementally has a partial graph. Assumption: budgets/worlds are
   *build-time* products (full tree), the session only warns with the
   last-built index. World synthesis never runs off a session's partial
   graph.
4. **Preview1 arm coverage for sockets.** VS's current net story is the
   frame protocol, not WASI sockets arms. Assumption: Family A socket
   carriers wait for native component emission; until then sockets/http
   programs run on frame hosts or the embedder shim with host-provided
   carriers behind the same protocols. The protocols do not wait.
5. **`wasi:cli/command` world naming for stock programs.** A stock
   program's computed world will usually *equal* the command world; the
   synthesizer should recognize and emit the standard world name when
   the set matches, so stock-shaped programs stay interchangeable with
   other toolchains' output.
6. **Facet→interface widening in worlds.** A program using only
   `IReadableDescriptor` still imports all of `wasi:filesystem/types` at
   the WIT level (interfaces are the import unit). The *grant* is where
   read-only is enforced (FsPerms + preopen choice). The lockfile's
   `:facets` section is what keeps the narrower truth visible to
   reviewers. Accepted WASI granularity limit, recorded here so it is
   not rediscovered as a defect.

---

## 13. What this plan deliberately does not do

- No new permission-prompt UX (WASI has none; grant-time policy is the
  launcher's, §6).
- No changes to Eve's internals: Eve atoms acquire tags at their
  constructors via the tiers (MAPPING.md §5); the adapter work is Eve's
  normal vendoring path.
- No 0.3 emission, no threads standardization work (the `vsx:threads`
  tag only), no browser-world redesign beyond registering `vsx:host`.
- No retrofit of budgets onto program namespaces as errors (D2: programs
  are lockfile-gated, libraries are error-gated — not the reverse).
