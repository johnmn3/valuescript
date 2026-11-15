# The ABI surface

What `valuescript.wasm`, `valuescript-core.wasm` and every program they link present to the outside: their exports,
imports and memory, the verbs the builder answers, the sealed symbol table and the files beside each artifact, and the
contract a program's values keep with the host. `scripts/check-abi`, `scripts/check-imports` and
`scripts/check-symbol-fence` enforce it.

## Exports, imports, memory

| | the builder, the core, every linked program |
|---|---|
| exports | exactly two: `memory` (memory 0) and `_start` (a function) |
| custom sections | none in the builder, the core and every generation (no `name` section; names go to the `.names` file beside the module); a program `vs compile` links carries one, `sourceMappingURL` — its source map (vs/docs/sourcemap.md) |
| imports | `wasi_snapshot_preview1` only, 21 functions (21 since main's perf-1brc range reads added `fd_pread`, measured 2026-10-25 with `check-imports` on the M0 landing's builder and core; measured 2026-10-14 with the bytes of the chain18 landing's builder and core, `check-imports`; 19 on 2026-10-13 with `wasm-objdump -x -j Import` on the builder, the core and a linked program): `args_sizes_get` `args_get` `environ_sizes_get` `environ_get` `fd_prestat_get` `path_open` `fd_read` `fd_pread` `fd_write` `fd_close` `fd_filestat_get` `clock_time_get` `poll_oneoff` `proc_exit` and the file-system six `path_filestat_get` `path_create_directory` `path_unlink_file` `path_remove_directory` `path_rename` `fd_readdir` and `random_get`, the twentieth, added by L14 unit 3 (commit 989fbb97e, boot.vs: the page-CID salt is drawn by 32 bytes of WASI `random_get` on every boot; kernel.wasm keeps no imports, the call is in boot) |
| memory | defined in the module, shared, 268 pages minimum, 32,768 maximum (2 GiB) |
| proposals | threads (shared memory, atomics), exception handling; run with `-W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864` |

Every symbol fact a tool needs is in the sealed symbol table, never in an export (below).

## The builder's verbs

`_start` reads WASI argv. The last element is always the source path, resolved in the first preopened directory; the
verb is found among the elements before it.

| argv (before the path) | what the builder does |
|---|---|
| *(none)* · `count` | read the file; print the number of top-level forms |
| `eval` · `run` | evaluate the file's forms with the boot interpreter; `run` prints program output only (the CLI's `vs run`, `vs eval` and `vs -e` do not use it: they compile and link the program, then run it — `scripts/vs-wasm-leg --help`, RUN CONTRACT and EVAL CONTRACT) |
| `compile` | read, analyze, IR, emit; print the four stage receipts |
| `compile link <template>` | compile, then link over `<template>` (a module in the second preopen) into `<stem>.wasm` + `<stem>.names` |
| `compile pair w<S>:<C>` | read, analyze and lower the whole file, emit forms [S, S+C), and write that window's record stream `p.rec` + `m<k>.wasm` (each module with its position marks as a custom section `vs.pos`, vs/docs/sourcemap.md) |
| `pairlink <template> [drop <list>] [program] <stream>` | link a record stream over the running module; `program` links a program, otherwise a generation; `drop` names the template members to leave out |
| `core [drop <list>] <template>` | write the core (`valuescript-core.wasm` + `.names`) from the running builder; `drop <list>` (`<funcidx>\t<name>` lines) leaves those functions out — no root, no kept body, no row: the landed core drops its modules' (`valuescript-core.modules`, vs/docs/build.md) |
| `symtab -` | write the running module's live symbol table to stdout |
| `test <prelude>` | compile the file behind a `.vs` prelude found in a later preopen |

The core answers only `pairlink <template> program <stream>` and `symtab -`; any other argv exits 64.

The common exit codes of the builder and of linked programs: 0 success · 1 a `RUN-TRIP` (a throw past the top level, or a baked
member's trip) · 64 usage · 71 argv unreadable · 75 a malformed source, named at its read (`X 1 …`), or a trip thrown in analyze or IR (`X <stage> …`) · 77 a form the
emitter cannot lower (`V <form> 0 …`, then a `G <form> <kind> <def>` row on stderr naming what gapped: the top-level form's IR node kind as its four-letter tag, `NLET`, `NIF `, `NFN `, …, and the first def under it, `<ns>/<name>`, or `-` when it holds none — boot.vs `print_g`, work L12 C2; no consumer reads it, `grep '^V '` and `'^X '` are the machine rows) · 134 a trap. `scripts/vs-wasm-leg --help` lists the launcher's own codes.

## The symbol table and the files beside each artifact

Every cut, generation and core carries its symbol table, `vs-symtab`, as data rooted in a slab-header cell; the module
installs it at boot and THE LINK reads it from memory. A **row** is (kind, key, facts); the kinds are a closed list:

| kind | key | facts |
|---|---|---|
| `member` | `ns/name` | function index, type index, parameter count, signature (`plain` · `rest` · `multi`), its source |
| `closure` | closure id | function index, type index, captures, arity, owning member |
| `override` | (name, arity) or (name, any) | function index, type index: the program runtime's own body for a name |
| `ground` | (name, arity) | function index: a runtime twin behind its guard |
| `leg` | wire code `<mod>.<name>` | the leg and its binding: a runtime function, a dispatcher, a call-by-name trampoline of arity k, or call-direct |
| `arm` | (name, arity) of a call-by-name dispatcher | the dispatcher's leg row and flags |
| `var` | var-registry key | its init class and literal |
| `arity` | a core name, as a program calls it (`inc`, `clojure.string/index-of`) | its declared arity set — Clojure's, from `core.vs`'s `;;@arity` lines: the fixed arities, and the least count of a rest arity |

Beside the rows the table holds the **alias index** — not a row kind: entries (key offset, key length, row) sorted by
key, then row, made for the `member` and `closure` rows keyed `vs.…` — a key's tail after its last `/`, the tail past a
`vs-` prefix, and past a `-c2-` prefix with its trailing digits cut one by one. THE LINK's third resolution step takes
the one row an alias key names that can take the call's argument count; two or more are refused as ambiguous.

A variadic core name's **spread row** is its member `vs.core/prog--<name>--&` (`/` spelled `--`): one parameter, every
argument of the call in one vector, in order. A program link takes it for a count none of the name's other rows serves
and its `arity` row holds — a direct call (the arguments packed), a call past the frame's call-direct slots (its own
vector), a call through a fn value of up to three arguments (packed).

Beside it the header holds 15 **slots**: the function indices of the plumbing THE LINK calls (`clo-new`, `var.value`,
`core.main`, …).

Each artifact has three files beside it:

| file | contents |
|---|---|
| `<stem>.symtab` | the sealed sidecar: `VSYMSEAL` · version 1 · the module's size and sha256 · the image's size · the image — the exact bytes `symtab -` writes. The `symtab` tool (`toolchain/symtab.vs`) reads it — `rows`, `stats`, `flags` — and its `verify` checks that the seal names the module and the image is the module's own |
| `<stem>.names` | the function names, by index; `vs compile --debug` attaches them as a `name` section to a copy. No link, compile or run decision reads it |
| `<stem>.manifest.json` | the builder's: bytes, sha256, memory, `importSurface`, exports, both sidecars' sha256, and the `generation` block (the by-form production: its `maker` and `method: by-form`, the source commit, each corpus file's digest, the template cut, the records count, the pair manifest, the kept, orphaned and dropped members). The core's: bytes, sha256, sections, both sidecars, and `builderSha256` — the builder it was derived from |

`scripts/check-artifact-freshness` reads all of it back against the tree.

## A program's files and arguments

A compiled program reaches the host only through the program runtime's WASI arms:

| the program says | what it does |
|---|---|
| `*command-line-args*` | the WASI argv after the program's own name, as a list of strings; nil when there is none |
| `(slurp path)` · `(slurp path :encoding "UTF-8")` | the file's bytes as a string (an `:encoding` option is clojure.java.io's, read by `vs.interop/-slurp`; the positional `(slurp path "utf-16")` throws Clojure's `IllegalArgumentException` "No value supplied for key: utf-16") |
| `(spit path x)` · `(spit path x :append true)` | create or truncate — or, with `:append true`, append — and write a string's bytes verbatim (any other value as its `str` form); nil |
| `(java.io.File. path)` and its methods | Clojure's spelling of the file system (the WINE model, `vs/src/java/io/File.vs` over the `wasi/path-*` arms below): `exists` `isFile` `isDirectory` `length` `lastModified` `list` `listFiles` `mkdir` `mkdirs` `delete` `renameTo` …; `clojure.java.io/file` builds one |
| `(vs.file/read-file path)` · `(vs.file/write-file path bytes)` | `slurp` / `spit` whose refusal is `(ex-info "read-file: cannot read <path>" {:path …})` |
| `(System/getenv name)` | the environment variable as a string; nil when unset |
| `(wasi/fd-read fd max)` | one read of a descriptor (fd 0: stdin): what it has ready, 1..max bytes (≤ 65,536) as a string; it blocks until one; nil at end of input or on any error |
| `(wasi/fd-filetype fd)` | the descriptor's WASI filetype — 2 for a terminal, 0 for a pipe or a redirected file under wasmtime; nil on error |
| `(wasi/fd-ready? fd ms)` | true when a read would not block within `ms` milliseconds (bytes or end of input), else false |

The last four are the terminal layer's host calls (vs/term/ARCHITECTURE.md; `vs.term.io` binds them).

The file-system arms `java.io.File` and clojure.java.io are written over (`vs/src/vs/kernel/wasm/program_runtime.vs`,
the `fs_*` bodies; each answers 0 or a value on success, else the WASI errno, which the shim turns into Java's answer):

| arm | the WASI call | answers |
|---|---|---|
| `(wasi/path-filestat path)` | `path_filestat_get` (following symlinks) | the 64-byte filestat as a byte string (filetype u8 @16: 3 a directory, 4 a regular file; size @32; mtim @48), or the errno |
| `(wasi/path-read path)` | `path_open` + `fd_read` | the file's bytes as a byte string, or the errno (31 for a directory) |
| `(wasi/path-write path bytes mode)` | `path_open` + `fd_write` | mode 0 creates or truncates, 1 appends, 2 creates exclusively (20 when the file exists); 0, or the errno |
| `(wasi/path-create-directory path)` · `(wasi/path-unlink-file path)` · `(wasi/path-remove-directory path)` | `path_create_directory` · `path_unlink_file` · `path_remove_directory` | 0, or the errno |
| `(wasi/path-rename from to)` | `path_rename` | 0, or the errno |
| `(wasi/path-readdir path cookie)` | `fd_readdir` from `cookie` (0 the start) | the dirents it wrote (24-byte headers and names) as a byte string, or the errno |

A path resolves in the program's first preopened directory, a leading `/` stripped; `..` out of it is refused. A
refusal throws a `java.io.FileNotFoundException` naming the path (`{:vs-type "java.io.FileNotFoundException" :message
"<path> (No such file or directory)"}`, §Exceptions) — catchable, and uncaught it ends
`RUN-TRIP form <k> throw {:vs-type "java.io.FileNotFoundException", …}`, exit 1. There is no
seeking, network or process spawning through these arms (a host serves the network: `vs.fetch`, `vs.net`,
`vs.http.server` over `vs.host`, vs/docs/architecture.md §Host capabilities). The builder's `run` / `eval` tier has no
file arm and no program arguments.

## The `js/` names

ValueScript runs no JavaScript: the ambient `js/` globals of VSv1 are gone by design, and Clojure's own spellings carry what they did (`java.io.File`, `java.util.Date`, `(.getBytes s "UTF-8")`,
`vs.cljs.json`). A program in a user namespace may spell exactly these `js/` names — each implemented in the artifact with
JavaScript's semantics — and every other `js/<name>` is refused at analysis, `Unable to resolve symbol: js/<name> in this
context` (rc 75, no module; L15 C1), at every arity a call head has; a `(js/<C>. …)` of any other class is refused the
same way, naming `js/<C>.` (C3). The roster is the `BEGIN JS-ARMS … END JS-ARMS` block of
`vs/src/vs/analyzer_scope.vs` (plus its JS-ALIASES block); `vs/scripts/check-js-roster` holds it equal to the artifact's
rows (the `prog:js/` exports, the `js/` rows of `ground.json`, core.vs's `prog--js--` rows, the leg classes) and holds the
REPL's tables — generated into `vs.repl.vocab` from the same sources — equal to them.

| name | JavaScript's | implemented by |
|---|---|---|
| `js/Number` | `Number(x)`: a string trimmed, `""` 0, a whole numeric literal its number (`0x` hex, `Infinity`), anything else NaN; nil 0; a boolean 1 / 0; a number itself | program row `prog:js/Number/1` |
| `js/Number.isNaN` · `js/Number.isFinite` | total predicates: a non-number answers false | ground rows `isnan` · `isfin` (u.f1) |
| `js/Number.isInteger` · `js/Array.isArray` · `js/Object.is` | as JavaScript | ground rows `isint` · `isarr` · `k7objis` |
| `js/Math.abs` · `js/Math.trunc` | as JavaScript (`Math.trunc` of a value past the i32 range is a trap, `program_runtime.vs` RESULT CONVENTION) | ground rows `mabs` · `mtrunc` |
| `js/isNaN` · `js/parseInt` (1, 2 arguments) · `js/parseFloat` | the global functions | program rows `prog:js/isNaN/1`, `prog:js/parseInt/1` `/2`, `prog:js/parseFloat/1` |
| `js/process.exit` | ends the program with the code (unwinds to the driver first, §Exceptions) | program row `prog:js/process.exit/1` |
| `js/typeof` · `js/BigInt` | `typeof x`'s text; `BigInt(x)` — a string read as `parseInt` reads it at radix 0 (no bigint representation on this path: past 2^53 the nearest double), any other value itself | core.vs `prog--js--typeof--1` · `prog--js--BigInt--1` |
| `js/undefined` | nil | the analyzer |
| `(js/Error. m)` · `(js/TypeError. m)` · `(js/RangeError. m)` | the error, a Throwable carrying `m` | the analyzer's leg (`leg-class`) |
| `(js/Date.)` · `(js/Date. x)` | a Date as its EPOCH MILLIS: the clock now; `x` a number itself, UTC ISO-8601 text parsed; more arguments refused at analysis, "js/Date. takes 0 or 1 argument: a Date is its epoch millis" (C13) | the analyzer's leg |
| `(js/URL. s)` | the parsed URL | the analyzer's leg |
| `js/setTimeout` · `js/setInterval` · `js/clearTimeout` · `js/clearInterval` · `js/queueMicrotask` | Node's timer API on the core's task loop: microtasks, then due timers in due order (one due time in the order set), then the host's wait — WASI `poll_oneoff`, or a host's `timer` op; the loop runs after a program's last top-level form (THE LINK ends `_start` with the core's exit hook, `prog--vs--at-exit--0`, which runs it when the program scheduled anything), and `(run-loop!)` runs it where it is written (C24); a host that serves the `timer` op is the loop's wait (vs.host publishes its timer-wait as the var-table key `" vs-task-sleep"` the loop reads: the wasmtime bridge, Node, a Worker or Durable Object, the browser's DOM page); an uncleared `setInterval` keeps the program alive until its caller's bound ends it, as Node's does (`vs test`'s per-file `vs-test-timeout`, a host's own limit, `timeout`) — the loop adds none; the exit hook runs AFTER a `vs test` file's summary, so an `is` inside a timer callback that nothing drains explicitly (`(run-loop!)` before the end of the deftest) is never counted; an uncaught throw in a callback is reported `Uncaught (timer): <message>` on stdout and the loop continues; the loop's state is one set of slab atoms shared by every thread, so a timer scheduled from a worker thread is run by whichever thread runs the loop (the main thread's exit hook, or a `(run-loop!)`); draining it on the worker before a `spawn` or `future` settles (`@(spawn (js/setTimeout #(yield 99) 50))`) is L05 C10's and L13's call of this loop, and no test here runs a timer across threads | core.vs `prog--js--setTimeout--<n>` … over `set-timer!` / `run-loop!` (the CLJS dialect's names alias them) |
| `js/fetch` | `fetch(url, init)` answering the response map `{:status :headers :body}` (or `{:error why}`) — the call blocks, the host waits; no Promise. With no host serving the `fetch` op family it throws `no host serves op family :fetch` | the analyzer's JS-ALIASES row: `vs.fetch/fetch` (the launcher composes vs.fetch for a program that spells it) |
| `js/kr.*` · `js/V.*` | the language's own kernel and value rows (the runtime's tests and the corpus spell them) | `prog--js--kr-*` core rows and the kernel |

`.push` / `.pop` stay served host legs with no user receiver: a JavaScript array cannot be made (`(js/Array.)` is refused).

## Exceptions and exit

A program's `try` takes three kinds of exception, each handed to the handler as a value: its own `throw`s and the
runtime's refusals; the reader's errors — `read-string` on malformed text
throws the ex-info `{:message <the reader's text> :data {:type :reader-exception :line L :col C}}` (`#=`, `#js` and
`#inst` are refused the same way); and an **embedder's import that throws** (a JS host's exception, another module's
tag), which arrives as the ex-info `{:message "host exception" :data {:type :host-exception}}`. A call at an arity the
fn does not have throws Clojure's arity error, `Wrong number of args (<n>) passed to a fn` — a program fn's by its
defs, a core name's by its `arity` row: a count outside the name's declared set (`(call0 inc)`, `(subs "abc")`).
A **trip** — a call the runtime does not implement, one at a count the name's declared set holds too — is never
caught, so `thrown?` never passes on one (`(try (wasi/fd-filetype) (catch :default e :caught))` — a WASI arm at a count
it does not serve — ends `RUN-TRIP form <k> wasi/fd-filetype`, exit 1: measured on the committed builder 2026-10-13 as a
program's second form, `RUN-TRIP form 1 wasi/fd-filetype`; `(conj)`, the example this sentence named before, answers
`[]` as Clojure's does). `System/exit` and
`(js/process.exit n)` unwind to the driver before calling `proc_exit`, so an embedder whose `proc_exit` is a sentinel
throw (node:wasi's `returnOnExit`) sees its sentinel leave `_start` with the code, whatever `try` the call sat in.
`test/host-exception/run` holds these against a throwing embedder written in WAT.

**A raise carries its class (UP1 A3, the exception model).** A runtime refusal throws a THROWABLE — the map
`{:vs-type "<the JDK class>" :message <the language's message>}`, vs.interop's instance shape, read as an instance of
that class — with the class the JVM throws for the error: an index out of range `java.lang.IndexOutOfBoundsException`,
a value of the wrong kind `java.lang.ClassCastException` (nil `java.lang.NullPointerException`), a bad argument
`java.lang.IllegalArgumentException` (`NumberFormatException`, `ArityException` and `PatternSyntaxException` its
subclasses), an operation the receiver does not support `java.lang.UnsupportedOperationException`, a missing file
`java.io.FileNotFoundException`; `ex-info` is a `clojure.lang.ExceptionInfo` (its `:data` `{}` for nil, `:cause` when
given). `ex-message`, `ex-data` and `ex-cause` read a Throwable's, and answer nil for any other value. A program may
still throw any value (`(throw "x")`, ClojureScript's), but only a Throwable is an instance of a Throwable class. The
`byte` and `bytes` refusals are the same: a non-integral number an `IllegalArgumentException`, nil a
`NullPointerException`, any other value a `ClassCastException`, the message the argument's `str`.

## Catching every failure

`try`/`catch` catches a program's exceptions (`throw`, `ex-info`). A **trip** — the runtime refusing an operation it
does not carry, an analyzer error in a live program — is not an exception and passes every `catch` (`rt-try0` re-throws
any payload that is not a program exception). Two program-runtime arms (`vs-repl` `77723682`, the REPL's
ruling 8) catch both:

| the program says | what it does |
|---|---|
| `(vs.core/rt-try-any f)` | calls `f` with no arguments; answers its value, or — when anything was thrown on the throw tag — a marker: the program exception's own marker, or a trip marker holding the trip's payload |
| `(vs.core/rt-trip? x)` | true when `x` is a trip marker from `rt-try-any` |
| `(vs.core/rt-thrown? x)` · `(vs.core/rt-thrown-value x)` | (existing) a caught marker, and the value it carries — the exception, or the trip's payload |

A wasm trap (`unreachable`, an integer division by zero, the call stack exhausted) is neither: nothing inside the
instance catches it, and the instance ends.

## Bytes

A binary value is an ordinary string, addressed by byte through the host methods: `(.-length s)` is its byte count,
`(.charCodeAt s i)` byte `i`, `(.substring s a b)` / `(.slice s a b)` the bytes from `a` to `b`, and `=` compares bytes.
A program's own string fns read CHARS (UP1 A1, the operator's 2026-10-04 ruling: keywords, chars and strings are
distinct types with Clojure's semantics): `seq` / `first` / `nth` / `get` of a string are chars (a char is its own value
class, `\a`, never a one-character string; so is `.charAt` outside the `vs.` namespaces), and in a user namespace
`count`, `subs`, `clojure.string/index-of` and `last-index-of` count, slice and index in chars — a char is a code point
read off the UTF-8, and a byte that begins no well-formed sequence is a char of its own, so the chars partition the
bytes and `(apply str (seq s))` is `s`. The language's own namespaces — the ones marked `{:vs/lang true}` on their `ns`
form (the compiler, the toolchain under `vs.tool.`, the editor, the Java and Clojure shims, the CLJS runtime's
JavaScript and Closure shims); the marker, never the name, selects them — keep `count` and `subs` in bytes: they are written against the byte view, and the bake's
tools read wasm modules through them. A ClojureScript namespace (the CLJS dialect) reads them in bytes too, and its
`(= a b)` and `(not= a b)` take a char as the one-character string of its text (ClojureScript has no char type; `case`
compares the same way, `hash` and a set or map key do not). The host methods stay the byte view in every namespace —
`.indexOf` / `.lastIndexOf` answer byte indexes — and take a char where they take a string, as its text
(`(.indexOf "a-b" \-)` is 1). An index pairs with its own view: `subs` with `clojure.string/index-of`, `.substring` /
`.slice` with `.indexOf`; on non-ASCII text `(subs s (.indexOf s x))` mixes a byte index into a char slice.
`(byte n)` is the one-byte string of n's low 8 bits in the language's own namespaces; in a user namespace `byte` is
Clojure's checked cast to a byte-range long (UP1 A2, the operator's 2026-10-04 ruling: the numeric tower is Clojure's),
and the one-byte string is spelled `vs.core/byte` there — `vs.core/<name>` names the language's own fn for every name
the tower routes. `(bytes & pieces)` joins strings unchanged (up to eight pieces in a direct call, any number through
`apply`). Invalid UTF-8, NUL and a `0x01` lead are bytes like any other, so a file read
and written back is the same file. The printers copy every byte they do not escape: `pr-str` escapes `"`, `\` and the C0
controls (`\n` `\t` `\r` `\b` `\f`, `\u00XX` for the rest) and nothing else, so a string that is not a symbol's carrier
reads back as itself. A `0x01`-led string is the symbol carrier: `(symbol? s)` answers true, and `str` and the printers
render one with a name after its `0x01` as the symbol (the lone byte `0x01` renders as itself); `bytes`, `spit`,
`.-length`, `.charCodeAt`, `.substring` and `=` never interpret it.

## The binding-site holds (`r.h`, `r.l`)

A compiled form keeps a value it bound to a let or loop local as a raw slab offset, and the working-set policy may evict the
page that offset lies in and reuse its region (vs/docs/semantics.md, the working set). The contract of the ruling
of 2026-10-13 — a value a form holds always reads its own bytes — is kept where the value becomes the form's data (L04 MF1
round 2b, the coordinator's ruling A of 2026-10-14). Two NEW wire codes, added to every host-call frame (wext, wxc, uni — the
byte emitter and `vs.wasm.backend` —, wmulti) as its LAST two imports, after every conditional block, so every funcidx before
them is what it was and `$entry` moves by two:

| code | type | what the emitted code does | the leg (`program-runtime.wat` export) |
|---|---|---|---|
| `r.h` | (i32) → i32 | right after the `local.set` of a let / loop binding whose machine type is a slab offset (an int, float, bool, nil or char the analyzer typed raw is never held): `x → x`, the region of `x` held when it lies in an adopted page, else a range check and a return | `leg:r.h` = `pg_hold_bind` → kernel `eve_region_bind` (round 4: a program-closure block — `'clo '` at +0 — passes the leg's prefilter too, and the kernel descends its capture slots: each capture in an adopted page is one hold, a capture that is a closure is descended in turn, 64 levels) |
| `r.l` | (i32, i32) → i32 | where the binding's scope ends — every value exit of the let, every leaf of a loop's tail walk, and a recur (which holds each new value where it is produced, `r.h new`, and releases the values it replaces only once EVERY arg is evaluated: the releases ride the last arg, `r.l (… r.l (r.h last) old₁ …) oldₙ`, before any slot is written): `(v, x) → v`, `x`'s hold given back, `v` passed through | `leg:r.l` = `pg_hold_release` → kernel `eve_region_unbind` (the same descent, the captures in reverse order) |
| `r.hs` | (i32) → i32 | L24 (2026-10-24), at the hold positions of every frame that opens scopes — the uni frame, and (the remainders unit) the wext, wxc and wmulti fn frames; `r.h` / `r.l` stay region-only in the root and def frames and a wxc body with a fn-level recur: a COUNTED hold, `x → x` — used only where the frame carries no scopes (every uni frame reserves scope locals, so today: the loop-carried values at a loop's inits and recurs; a let binding and a call's argument hold nothing in a frame with scopes — the open scope keeps them) | `leg:r.hs` = `tally_hold` + `k_ec_hold` |
| `r.ls` | (i32, i32) → i32 | the counted release: `(v, x) → v` | `leg:r.ls` = `tally_drop` + `k_ec_release` |
| `r.so` | () → i32 | THE SCOPE PER FORM: a let, a loop iteration (at the loop head, re-entered by every recur) and a fn body open a scope before their code unless the analyzer proves the form allocates nothing (`w5-sc-pure?`: literals, locals, if / do over them, a num-* op the rung emits unboxed, a let / loop of such); the handle lands in the frame's scope locals (K of them, `w5-sc-need` + 3, above the hold scratch) | `leg:r.so` = `tally_scope_open` |
| `r.sc` | (i32, i32) → i32 | `(v, s) → v`: the form's value kept into s's parent, s tossed (its log released, the skipped scopes above it on the chain popped — a throw's unwinding); a recur closes down to the loop's base with `0` and drops; an f64 value parks in the numbox scratch around the close | `leg:r.sc` = `tally_scope_close` |
| `r.ss` | (i32, i32, i32) → i32 | the frame-store rule at a counted `set!` of a slot: `(c, old, new) → new`; when `tally_store` refuses (an uncounted holder) and `tally_reads c` is 0, the new value is held and the old dropped; since K6 `tally_store` itself publishes an uncounted holder its scope's log noted (held, then the log's count alone), so only an unlogged uncounted holder reaches that arm | `leg:r.ss` = `tally_store` / `tally_reads` / `tally_hold` / `tally_drop` |
| `r.cy` | (i32, i32, i32) → i32 | L24 K7, a loop's CARRY: `(C, j, v)` — carried local v kept at keep slot j of the carry scope C (the slots below j filled with 0; v held when it is a block, the value it replaces dropped); emitted before the loop over each offset-carrying local and again after every recur's sets, then dropped. An explicit loop's carry scope sits at its own depth with its iteration's scope above; a fn-level recur's is the fn body's scope, its iteration's opened at the loop head. A throw's pop drops the carried values with the scope | `leg:r.cy` = `tally_keep_set` |
| `r.nq` | (i32, i32, i32) → i32 | U5.15 THE CARRY HANDOFF (Act 5, ruling D5-17; a kernel leg of BUILD 2, emitted by no generation yet): `(a, b, k)` — `num-*`'s arithmetic over the tower (k: op in bits 0-1, 0 + · 1 − · 2 ×; mode in bits 2-3, 0 Clojure's · 1 promoting · 2 unchecked · 3 exact), its result minted with NO log note exactly when that arithmetic mints one block and cannot throw (two INT32-range Longs; a Double with a Long or a Double; two Longs whose op does not overflow, or unchecked); any other operands run it logged, as the `num-*` row does. For a recur arg that is a loop's carried value, so the iteration's scope stays unmaterialized | `leg:r.nq` = `pg_num_quiet` (n_arith inside `tally_quiet_begin` / `_end` when `nq_quiet` holds); eve-core `ec_num_quiet` |
| `r.cf` | (i32, i32, i32) → i32 | U5.15 THE CARRY HANDOFF: `(C, j, v)` — `r.cy`'s keep, then the advancing flush (the toss's own), which frees the value v replaced once no reader can reach it; in place of `r.cy` where the recur's carried value came from `r.nq`, after the recur's sets, with nothing between `r.nq` and it that can throw (a quiet v is no log's until this keep: a throw between leaks it, never frees it) | `leg:r.cf` = `tally_keep_set` + `tally_flush`; eve-core `ec_keep_flush` |

An f64-valued scope parks its value in the frame's numbox scratch around the releases (and leaves the hold to the unit's end where
the frame reserves none). What the unwinding skips (a throw out of a let) stays on the thread's hold list and is released by
the unit's end (`rt-unit-end`: THE LINK's form-end after each top-level form, `task-run!`, `vs.http.server/serve`, a mesh
worker's task). EVERY host-call frame imports the pair — the def-store frame and the closure-body frame (`wretclo`) included
(measured on `compile pair`: both end their imports with `r.h`, `r.l`; round 2b's sentence that they hold nothing was wrong) — but
the def-store frame's body never calls them (it binds nothing), and only the frames that import nothing at all (a form with no
host call: an `ns`, a bare literal) carry neither. A hold is a COUNT, never deduped by region: a let local and a closure's capture
of the same value are two holds (the closure's capture is `eve_region_bind` too, `closures.vs cap_store`); a closure that
outlives its unit is held by the retire ledger, which reaches into its capture slots, until the swap that replaces the stored
version. `vs.core/prog--vs--run-begin--0`, called by THE LINK once before a program's first form, resets the region hold counts
(`rt-hold-reset`: a persisted slab's stale counts) and then re-takes the ledger's own (round 4, MF-3: the new kernel export
`retire_hold_rebuild() -> n`, one region hold per live ledger entry of an adopted page, under the ledger mutex; `pm_hold_reset` calls it right after
`eve_hold_reset`, which cannot — retire imports eve). The kernel's exports: `eve_region_hold` (the deduping unit-lifetime hold, round 2b) is gone
(`eve_region_bind` is the one hold); `retire_hold_rebuild` is new in round 4 (676 -> 677 function exports on the merged tip; `eve_region_bind` / `eve_region_unbind` keep their names
and now answer the number of holds taken / released, 1 / 0 for an adopted-page value as before). A mesh worker's task is a hold unit through the program
rows `prog:vs.core/rt-unit-begin` / `rt-unit-end` (round 4, MF-2: transform.py finds them as `program/prog:vs.core/rt-unit-begin` / `rt-unit-end` in the link's names
— a link names program rows, never kernel functions).

### The call-argument holds (the same two legs; L04 §5.30)

The binding-site holds cover a value a form NAMES. An ARGUMENT of a call is a temporary no binding names — `(f (get m :a) (get m2 :b))`:
row 1 answers X (a block of an adopted page), the sibling row (the second argument) runs the working-set policy and evicts X's page, the callee
faults and adopts a page into the region the eviction freed, and X reads another page's bytes (`rq_direct.py rqi`). The ruling 1
(2026-10-14: a form's bindings and temporaries are the form's own data, compiler-emitted hold / release calls the mechanism; the coordinator's ruling
(i) on L04 round 5) puts the hold in the emitter, with no new wire code, import or leg: a call in a UNI frame holds each of its temporary arguments with
`r.h` where it is produced and gives it back with `r.l` after the call's answer is taken. (Ported from `unify-fix-arg-holds` via the
busy-goldberg adoption audit §1.1; main's frame layout has no C4 rung, so the scratch base is `numbox + 2`.)

| what | rule |
|---|---|
| held | an argument whose node is a call, an if, a do, a let or a loop (`w5-ah-cand-kind?`), not a known scalar by shape (`w5-hold-scalar-node?`), emitted as a slab offset (`w6-mt-host` / `-f64`: the hook reads the machine type the emission answers — a raw int / f64 the call boxes is never held; a STATIC type check per candidate was measured and dropped, it cost ~6-10% of compile time for no coverage); a call whose callee is the core's own arithmetic / compare / bitwise op is not wrapped |
| not held | a local (a let / loop local is held at its binding, a parameter by the caller's hold of it as an argument, a capture by its closure), a literal, a closure, a collection literal (fresh memory, a program constant), a raw int / f64 the call boxes, a computed callee head, a fn-level recur's parameter feeds (N6, unchanged) |
| where | `r.h` then `local.tee` into a scratch local right after the argument's code (`w5-ah-hook`, from `w5-emit-typed`; the backend's `d-ah-hook`); after the call `local.get` + `r.l` per held argument, the last first, the answer passed through (`w5-emit-call-ah`, `d-emit-call-ah`; an f64 answer is parked in the numbox scratch as the binding sites park theirs) |
| scratch | K i32 locals appended after the numbox pair (base = numbox + 2), K = the walk's maximum of simultaneously held arguments (`w5-ah-need`: a call's candidates plus the deepest need under it), carried on the uni param env under key -7031; only the uni frame (the byte emitter and `vs.wasm.backend`) reserves them — a wext / wxc / wmulti / def-store frame holds no argument |
| pairing | the call's scratch locals are ZEROED before its arguments run; a release whose hold was not taken (an arm that emitted the argument another way, a type that came out raw) reads 0, which `r.l` answers at once — never an early release, never a double release |
| count | a hold is a COUNT, as everywhere: a let local passed as an argument takes no second hold; a throw's unwinding leaves the entries on the thread's list to the unit's end |

## Invariants

| | invariant | held by |
|---|---|---|
| I1 | The shipped artifacts, every template and every generation export exactly `memory` and `_start` — beside a generation's PUBLISHED MEMBERS, none or all: `tbl` (table 0, its max lifted to 262144 = 65536 rows × 4, the rows a cid below 65536 names) and `f<i>`, `g<i>`, `t<i>` for every function, global and tag index (model-migration U2.1: the names a record loaded at run time imports, THE DELTA's `c.*`; an index carries no symbol fact, I5) | `check-abi`, `manifest.vs` `abi-failures` |
| I2 | They carry no custom section | `check-abi` |
| I3 | Every decision THE LINK makes about its template comes from the in-memory table | the link's own code; the negative controls |
| I4 | The template of every link is the running module: the table's digest and image are checked against the module before a link | `pairlink` refuses another module |
| I5 | No tool learns a symbol fact by parsing the export, `name` or custom sections of a shipped artifact, a cut or a generation; tools read the sealed table. Input objects (the frozen pair, the kernel's modules, per-window records) are outside I5 | `check-symbol-fence` |
| I6 | Wire codes are frozen keys; a new one enters the table and its source (`leg-names.json` or a `leg:<code>` export of `program-runtime.wat`) together (`r.nq` and `r.cf`, above — U5.15, Act 5 — are the newest; before them `r.hs`, `r.ls`, `r.so`, `r.sc`, `r.ss` and `r.cy`, L24) | review |
| I7 | The row kinds (eight: `member` · `closure` · `override` · `ground` · `leg` · `arm` · `var` · `arity`) and the slots are closed lists; this document changes first | review |
| I8 | Every `member` row has a signature and its source; a `default` source is counted, not hidden | the `symtab` tool's `stats` |
| I9 | No link, compile or run decision reads a names file | the fast path links without one |

The import floor — WASI and nothing else, the manifest agreeing with the bytes — is `check-imports`.
