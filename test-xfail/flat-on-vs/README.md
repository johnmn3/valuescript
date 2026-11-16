# flat values on VS — the verdict's repros (2026-11-16)

Tree: branch claude/awesome-sagan-ri6xi7 (release/vs 5815b56d2 + the session-macro commits; vendor/eve =
release/eve-0.9.3.2 @ e31a079875ff). Tools: wasmtime 45.0.1, wabt 1.0.39. Each run in a fresh directory.

VERDICT: flat values cannot be validated on VS, because eve.flat.chunk — the namespace that packs and opens them —
does not compile for VS. VS reads a .cljc file with :clj reader features, and chunk's :clj arm is its JVM arm.

## What the JVM arm of eve.flat.chunk asks for, and what VS answers (the shipped CLI: `bin/vs run <file>`)

| file | what it asks | VS |
|---|---|---|
| `definterface.vs` | `definterface` (chunk.cljc:166 IBuf, the writer; flat/build.cljc:54 IBuildSio) | `Unable to resolve symbol: definterface`, rc 75 |
| `proxy_apersistentmap.vs` | `proxy` over clojure.lang.APersistentMap / APersistentSet (chunk.cljc:2260, :2441 — the map, record, tagged, row and set handles `open` returns) | `Unable to resolve symbol: proxy`, rc 75 |
| `deftype_collection_interfaces.vs` | a deftype's clojure.lang interfaces answering clojure.core (the vector, list and batch handles, chunk.cljc:2127 defseqhandle) | `count` throws, `seq` throws, `reduce` throws, `conj` throws, `get` nil, `=` false both ways, hash differs; `nth` 2 and `(.count v)` 3 work |
| `messagedigest.vs` | java.security.MessageDigest (chunk's :clj import) | `RUN-TRIP … java.security.MessageDigest/getInstance` |
| `writer_buffer_as_protocol.vs` | the writer as a defprotocol + a mutable-field deftype (the arm chunk gives bb, glojure and jank) | works: `z2 [4 7]`, the shipped CLI and the session compile |

Eve's own text names the same gap for three other hosts: on bb, glojure and jank the handle factories are stubs that
throw "eve.flat handles are not available on this host yet" (chunk.cljc:2110-2126, :2335-2433). chunk.cljc has no arm
for VS.

## How far the load itself gets

`flat_pack_open.vs` (requires eve.flat.chunk; pack, then open), under the session compile over the vehicle
(../session-macros/eve-vehicle): 1,851 forms compiled — every namespace chunk requires, and chunk's first forms —
then the image traps (931 s). Over vendor/eve itself, and on the shipped CLI, no program requiring an Eve namespace
gets that far: ../session-macros/README.md.

Not measured: java.util.HashMap / ArrayList / Arrays as chunk uses them (a probe timed out at 50 s, inconclusive).

## The same wall stops Eve's own types

`eve_map.vs` (requires eve.core and eve.map; builds an eve map), same session compile over the vehicle: 2,529 forms
compiled, and the image traps at the same place — after `eve.flat.chunk/buf-raw` (1,323 s). eve.map's load chain passes
through eve.flat.chunk at this pin (chunk.cljc:2113 says so of every host), so until chunk has an arm VS compiles, no
Eve collection, no eve/deftype type and no eve.atom loads on VS either.

Everything flat reaches chunk: eve.flat.freeze (the flat delivery of an atom's deref) and eve.flat.sister (the flat
kind of an eve/deftype) both require it.
