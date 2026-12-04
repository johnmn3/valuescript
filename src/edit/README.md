# vs edit — Veil, the code editor

`vs edit <file>` opens `<file>` in Veil's text editor, as **one compiled program** that runs on every host of the
terminal layer ([`../term/`](../term/README.md)): a terminal (the wasmtime host) or a browser tab (the browser host,
xterm.js). Every edit is saved to the file as it is made. `--dom` serves **Veil's page** instead — the app as it was
written ([`src/edit/src/veil/app.vs`](src/veil/app.vs)), rendered into the page's DOM — which runs out of memory within a
few dozen keystrokes ([below](#veils-page---dom)).

```
vs edit notes.txt                 # this terminal
vs edit --browser notes.txt       # a browser tab: prints the URL (and opens it when there is a display)
vs edit --dom notes.vs            # a browser tab: Veil's page — Ctrl+S saves; out of memory within a few dozen keystrokes
vs edit notes.txt < keys          # no terminal: stdin's bytes are the keys, nothing is drawn
vs edit --debug notes.txt         # the editor with its names attached: wasmtime's own backtraces name VS functions
```

| key                                                             | does                                                     |
| --------------------------------------------------------------- | -------------------------------------------------------- |
| text, Enter, Tab (two spaces), Backspace, Delete (C-d)          | edit — each change saved to the file at once             |
| arrows (C-b C-f C-p C-n) · Home End (C-a C-e) · PageUp PageDown | move                                                     |
| bracketed paste                                                 | one insertion (CR LF and CR become line breaks)          |
| C-z (C-_) · C-y                                                 | undo · redo — one step per change, saved too             |
| C-s · C-l · C-c                                                 | save now (confirms) · redraw · how to quit               |
| C-q (C-x)                                                       | quit; the line `<file>: <n> bytes, <k> saves` is printed |

The status line shows the file, the last save (or why it failed) and the cursor's line and character column. A file
that does not exist yet is created at the first edit; a file whose first line ends in CR LF keeps CR LF.

## How it is built (the operator's design: A2 + B1)

```
 vs edit f ─► vs/scripts/vs-wasm-leg `edit` ─► compile vs/veil/edit.vs once (cached by every input's sha256)
                                            ├─► vs/term/hosts/wasmtime/vs-term --dir <f's dir>::/  edit.wasm f
                                            └─► vs/term/hosts/browser/serve.py edit.wasm --file f   (--browser)

 edit.wasm (identical on both hosts — every line .vs)
   veil-edit (vs/veil/edit.vs)        the program: (veil.term-editor/main *command-line-args*)
   veil.term-editor                   bytes ─► vs.term.lineedit/next-key ─► veil.input ─► one swap! of an atom
                                      holding veil.peer-editor's editor ─► add-watch: spit on every text change
   veil.text-render                   the view (document, selection, scroll) ─► a frame (rows of styled
                                      segments, the cursor) ─► the changed rows' bytes, one write
   vs.term.io                         the host edge: getenv, fd 0 reads, print
```

- **A2 — the view is text, drawn by the program.** No DOM and no replicant: `veil.text-render` turns the editor's
  state into terminal cells (tabs to Veil's `:tab-size`, `^X` for control bytes, wide and combining characters by
  `vs.term.lineedit/cp-width`, UTF-8 byte offsets turned into cell columns in one place) and `repaint` writes only the
  rows that changed. xterm.js in the browser host shows exactly what a terminal shows.
- **B1 — the browser's file edge.** The browser worker preopens the one file `serve.py --file` serves (fd 3, `/`) and
  passes its name as the program's argument; each write the program makes to it is `PUT /file` to `serve.py`, which
  writes the file, before `fd_write` returns — so a failed save is an error the editor reports, never silent. The
  record: [`../term/SCOPE-DECISIONS.md`](../term/SCOPE-DECISIONS.md), decision 7.
- **The keys go through Veil.** Editing keys become `veil.input` key events and run Veil's own keymap and commands;
  typed text goes through `veil.input` too (a character of several UTF-8 bytes as text input). Every text change is
  one recorded undo step in Veil's history (`veil.commands`); a keymap command that edits is recorded as the change
  it made.

## Memory: every key's garbage stays

A compiled program never frees what it builds (vs's `docs/architecture.md`, Memory): a
session's total allocation, not its live data, must fit in the slab's 2 GiB. And here a collection is the costly
value — a map of three keys is ~14 KiB of slab, a vector ~1 KiB an element; a string or a number is a few bytes. So
the key path is written to build little: line lookups that answer a number or a string, not a line map
(`veil.text/line-number-at`, `line-text`, `line-start`); a frame that walks each line's bytes instead of building its
cells (`text-col`, `text-clip`), keeps the rows of the frame on the screen that draw the same, and builds rows by
`mapv` or a transient, never a growing `conj`; calls of eight arguments at most (nine take the spread path); no
destructuring on the way. Measured (a drawing session, 24 × 80, a 200-line source file): a Down key that scrolls ~0.3
MiB — 7.8 MiB before, when arrowing that file down and back filled the slab and trapped.

The session watches what is left: within 128 MiB of the ceiling it refuses keys that edit or move (the status line
says so; every edit is saved already; C-q, C-s and the session's own keys still work), and within 16 MiB it ends
itself as C-q does, the closing line saying why. A key never meets the trap.

## Veil's page (`--dom`)

The page is the whole app: the title bar, the activity bar, the file tree of the project (`<file>`'s directory, two
levels), the outline, tabs, the editor with its gutter, bracket matching and minimap, and the status bar. Its boot
([`src/edit/src/veil/app/page.vs`](src/veil/app/page.vs), CLJSJ Phase 5) maps these inputs:

| input                                                                                                                         | does                                                                                                                                                                                                                                                        |
| ----------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a click in the text · arrows, Home/End, PageUp/PageDown, Ctrl+arrows · Shift with any of them, a drag, a double-click, Ctrl+A | puts the caret or selects, as the browser does in editable text; `page.vs` reads the selection back (`selectionchange`) as the app's cursor and selection — a drag's once, at the button's release — so the status bar's Ln/Col and the current line follow |
| typing, Enter, Backspace, Delete, Ctrl+Backspace/Ctrl+Delete, Tab                                                             | in the editor's text, edits the document at the caret, over the selection when there is one (Tab: two spaces); in another input (the search box) it is that input's                                                                                         |
| Ctrl+X · Ctrl+C · Ctrl+V                                                                                                      | cut · copy · paste through the system clipboard; pasted CR LF become LF                                                                                                                                                                                     |
| Ctrl+Z · Ctrl+Shift+Z or Ctrl+Y (Cmd on a Mac)                                                                                | undo · redo, per file, up to 200 steps; a typed word (with the space before it) or a run of Backspaces is one step                                                                                                                                          |
| Ctrl+S (Cmd+S)                                                                                                                | saves the document to its file (`action/save` → `POST /api/save`); the title bar's ● clears                                                                                                                                                                 |
| a click on a file in the tree · a tab                                                                                         | opens it in a tab (`POST /api/open`) · switches to it                                                                                                                                                                                                       |
| a click on an outline entry                                                                                                   | moves the cursor to its line                                                                                                                                                                                                                                |

A file that does not exist yet opens empty and is created by its first save. The text crosses as UTF-8 with LF line
ends; a file whose first line ends in CR LF is saved with CR LF again, and a file that is not UTF-8 text is never
written from the page (it does not open from the tree; named on the command line, it opens empty and its save is
refused).

**Why it is not `--browser` — the memory wall, measured** (the editor's design notes (`docs/code-editor/veil-finish-status.md`, outside this tree);
`vs/veil/test/edit_dom_test.cjs` records it on every run), and what the page does not do yet:

- **Memory.** A compiled program has no collector: it frees only what an atom's write replaces
  (vs's `docs/architecture.md`, Memory), so a session's total allocation must fit under the
  slab's 2 GiB. The page renders the whole app on every change of its state — once per keystroke and once per caret
  move (typing was three renders until 2026-10-17: the app's `action/insert-text` is three `swap!`s, and `page.vs`
  rendered on each; it now edits in one) — and a render's cost grows with the file:
  on a 5-line file the page is ready at 370 MB and each keystroke takes about 72 MB, so the 26th runs out of memory;
  a 118-line file (a copy of `src/veil/app/page.vs`) takes 1,850 MB to open, and its first keystroke runs out. The
  unsaved edits go with the program. The text editor, in the same browser host, took 244 keystrokes on the 5-line
  file and 55 on the 118-line one, and every one of them was on disk already when it stopped. `vs edit --dom` says so
  on stderr when it starts. Re-measured 2026-10-16 (ET) on main 661041599, driven by Playwright: on a 21-line file the
  page took ~130 inputs (typing, Backspace, a paste, Ctrl+S, then one key at a time, ~84 ms a key) and ran out at the
  88th key of the last run ("out of memory: no memory left in the slab, building a vector", exit 134); the text
  editor took 300 keys at 243 ms a key, every one on disk, with no refusal. With the caret model (2026-10-17 ET),
  from a fresh page on the same file: 32 rounds of a click and two typed keys (~96 renders, 854 ms a round), then
  out of memory (exit 134). Bank by bank — `?mem=1` on the page prints every event's memory (vs.memstat), and
  `test/veil/veil_mem_probe.pw.mjs` reports it: the editor's design notes (`docs/code-editor/veil-memory.md`, outside this tree).
  The slab fills (2,036–2,041 of 2,046 regions) with every size class 95–100% live, +6.3 MB an event; a typed key
  keeps 18.5 MB, most of it replicant's render. Against eve's model (`vs/docs/memory-model.md`: a committed write
  reclaims what it superseded, by VSv1's exact walk): the page's atom writes keep their path copies (a `swap!` with a
  closure retires nothing today), and building a collection keeps its every intermediate version (an 8-key map
  literal keeps 35 KB for a 2.7 KB map).
- **Not on the page yet.** No syntax highlighting: `veil.app`'s `editor-line` hands every line to the renderer as
  one plain token (its tokenizer's per-character `subs` ran the page out of memory on a second file's open — the
  `TEMP` note there). The command palette and the editor's search keys are not mapped (the retired runtime's boot,
  `src/veil/app/boot.vs` `keydown-decision`, mapped them onto the app's actions). Opening a file asks serve.py for
  `/api/git/diff` and `/api/git/file-log`, which it does not serve (404s). The status bar's Col counts a line's
  UTF-8 bytes, so it reads high after a non-ASCII character (the caret itself is placed by characters).

### The serving architecture

**What compiles, when.** Once per build, at the first `vs edit --dom` after a change to any input: `edit_page` (in
`vs-wasm-leg`) composes the page's compile — `src/veil/app/page.vs` with the repository's `src/` a `VS_CLJS_ROOTS`
directory, so the page and `veil.app` are ClojureScript-dialect sources, behind THE CLJS PRELUDE (`vs.cljs`, the `js/`
shims it spells, `vs.dom`, `vs.replicant`, `vs.nexus`, the `veil.*` libraries `veil.app` requires, each with its
dialect: 37 files, 560,856 bytes) — and keys the result by the sha256 of every input: the page, that prelude, the
builder, the core and the launcher. A miss runs `vs compile` (THE WINDOWED COMPILE: the composed source is past the
window threshold) into `${XDG_CACHE_HOME:-~/.cache}/vs-edit/veil-page-<key>.wasm`; a hit compiles nothing. Nothing is
compiled in the browser and nothing at serve time.

**What serves what.** `serve.py` (Python standard library; cross-origin isolated: COOP `same-origin`, COEP
`require-corp`, which `SharedArrayBuffer` and the program's shared memory need):

| request                         | answer                                                                                          |
| ------------------------------- | ----------------------------------------------------------------------------------------------- |
| `GET /`                         | `dom.html` — the `vs.dom` host page (decision 8)                                                |
| `GET /dom.js`                   | the page's thread: applies the program's DOM op frames, pushes events and answers into the ring |
| `GET /worker.js`                | the program's thread: the 19-function preview1, fd 0 the ring, fd 1 the op frames               |
| `GET /program.wasm`             | the compiled page, `veil-page-<key>.wasm`                                                       |
| `GET /app.css`                  | `src/veil/app/veil.css` (the page links it)                                                     |
| `GET /api/init`                 | `{file, content, root, fileTree}`: `f`'s text and its directory, listed two levels              |
| `POST /api/open` `{path}`       | `{ok, path, text}`: a file of the project (a click in the tree)                                 |
| `POST /api/save` `{path, text}` | `{ok}`: the document written to its file (Ctrl+S)                                               |

`/api` answers only this server's own loopback Host, and a POST only as JSON from this server's own origin (the
threat model: [`../term/SCOPE-DECISIONS.md`](../term/SCOPE-DECISIONS.md), decision 9). The app's git, terminal and
file-management routes, which the retired Node server answered, are not served (404).

**In what order.** `vs edit --dom f` → the page compiled (or found) → `serve.py` up, printing
`vs-term browser host: http://127.0.0.1:<port>/ (program …, project f)` → the browser opens `/` → `dom.js` starts
`worker.js` with a `SharedArrayBuffer` ring → the worker fetches `program.wasm`, instantiates it and runs `_start`:
`page.vs`'s top-level forms link `app.css`, declare the keys the page must prevent (a worker cannot prevent in time)
and listen for them, render the empty app, `fetch` `/api/init` (an op the page performs) and enter `(vs.dom/run!)`,
the event loop → the answer arrives through the ring like any event → the app's state → render → `VEIL-READY <file>
<chars>` on the console. From then on: a DOM event → the ring → the program's listener → a nexus action → `swap!` of
the state atom → `add-watch` → `vs.replicant` renders → one op frame → `dom.js` applies it.

## Tests

| layer                   | command                                                                                            | covers                                                                                                                                                                                                                                                                                       |
| ----------------------- | -------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| the renderer            | `vs/bin/vs test text_render`                                                                       | cells, clipping, the gutter and status line, the cursor's cell, scrolling, the selection, paint/repaint bytes                                                                                                                                                                                |
| the session             | `vs/bin/vs test term_editor`                                                                       | keys → the atom → a save per text change; undo/redo; paste; split keys; the session's keys; the drawn frame; a 200-line file paged and arrowed to the bottom and back, each key drawn, inside an eighth of the slab; keys near the ceiling refused                                           |
| a terminal, end to end  | `python3 vs/veil/test/edit_pty_test.py -v`                                                         | `vs edit` on real ptys; the file on disk checked while the session runs                                                                                                                                                                                                                      |
| a browser, end to end   | `NODE_PATH=… node vs/veil/test/edit_browser_test.cjs` (Playwright, headless Chromium)              | `vs edit --browser` in xterm.js; the file on disk; `/file` refuses another Host                                                                                                                                                                                                              |
| Veil's page, end to end | `NODE_PATH=… [RECEIPTS=<dir>] node vs/veil/test/edit_dom_test.cjs` (Playwright, headless Chromium) | `vs edit --dom`: the page compiled and served at `/`; open, type, save — the DOM and the files on disk; a file from the tree; tabs; Backspace and Delete; CR LF kept; a new file; the refusals; the page compiled once; the caret against the program's cursor and the memory wall, observed |
| the verb                | `vs/scripts/vs-wasm-leg --self-test` (section 14)                                                  | usage errors; keys on a pipe edit and save; `--debug`'s copy is the module's bytes and a `name` section                                                                                                                                                                                      |
| the trap report         | `python3 vs/term/test/pty_test.py -k wasmtime_host`                                                | the wasmtime host names a trap's frames, off a terminal and on one (the main screen given back)                                                                                                                                                                                              |

## Limits

- One file per session; no search, no selection by keys (Veil's default keymap has no Shift bindings), no mouse.
- A trap (not an exception: a wasm `unreachable`) ends the program; every edit before it is on disk already. The
  wasmtime host gives the main screen back, restores the terminal and prints its report: the reason and the backtrace
  named through the editor's names ([`../term/hosts/wasmtime/NOTES.md`](../term/hosts/wasmtime/NOTES.md)).
- A session is finite: a compiled program has no collector, so every keystroke's allocation stays until the program
  exits, and the program stops at the slab's 2 GiB (`out of memory: no memory left in the slab`, then the trap above).
  Measured in the browser host: 244 keystrokes on a 5-line file (from about 3.5 MB each at the start of a line to
  about 15 MB at its 240th character), 55 on a 118-line one (about 35 MB each).
- Undo steps are one change each, not grouped: grouping composes changes, and `veil.changeset/compose` drops text
  (measured; the editor's design notes (`docs/code-editor/edit-status.md`, outside this tree), follow-ups).
- Saving rewrites the whole file on every change (`spit`); fine for source files, slow for very large ones.
