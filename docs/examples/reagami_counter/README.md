# Reagami Counter on VS

cljs-thread's demo (`johnmn3/cljs-thread`, branch `eve-external`, `docs/examples/reagami_counter/src/reagami_counter/core.cljs`)
running on VSv2: `core.cljs` is compiled by VS in its ClojureScript dialect to wasm and runs on the browser page host
(`vs/term/hosts/browser/dom.js`) in a Web Worker; the page thread applies its DOM ops. A counter, a d3 bar that grows a
tenth per click, and canvas-confetti at the tenth click.

Both are VS programs on the native launcher's host (compile each once with `vs compile <file> -o <out>.wasm`):

```
vs-aot --host --inherit-env --dir /::/ run.wasm <vsroot> [port] [--no-open]   # compile, serve on :8770, open the browser
vs-aot --host --inherit-env --dir /::/ check.wasm <vsroot> [program.wasm]    # the page in Chromium, end to end
```

`run.vs` serves the page with the browser host's VS server (`vs/term/hosts/browser/serve.vs`); `check.vs` drives it
over the DevTools protocol (`vs.browser.cdp`): ten clicks, the bar, the confetti.

## What it is made of

| piece                                                              | where                                                                                                                       |
| ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------- |
| the demo                                                           | `core.cljs` (this directory)                                                                                                |
| reagami (borkdude/reagami v0.0.36)                                 | `vs/src/reagami/core.vs` — the renderer ported onto vs.dom; tests `vs/test/vs/reagami_test.vs`                              |
| cljs-thread's API (`t/atom`, `spawn`, `in`, `future`, `add-watch`) | `vs/src/cljs_thread/core.vs` (the P3 work); battery `vs/test-cljs-thread/run.sh`                                            |
| d3 and canvas-confetti                                             | the page's libraries (`index.html`, jsdelivr), called through vs.dom's proxy executor (`px-global`, `px-call`; the P1 work) |
| the page                                                           | `index.html` over the browser page host; `serve.vs --page` serves it                                                        |

## Changes from the original, each forced by the platform

1. **The macros come in through `:require`.** VS's `:require-macros` resolves nothing; `future`, `in` and `spawn` are
   referred from `cljs-thread.core` through the plain `:require`, and `add-watch` with them (a named atom's watches are
   that namespace's).
2. **d3 and canvas-confetti stay on the page.** No npm module crosses into the program. `(d3/select "#bar")` becomes
   `(dom/px-call (dom/px-global "d3") "select" "#bar")`, and the confetti call passes a map, which crosses as a plain
   object.
3. **The program starts itself:** `(main)`, then vs.dom's event loop. cljs-thread's screen called `main`.

## What it does not do yet

This page still runs `spawn` and `future` on the program's own Web Worker, one after another: it is the `vs.dom` page
host (`dom.html`), which runs one program. The browser now has a mesh — `src/term/hosts/browser/mesh.html`, a
thread-transformed program on Web Workers over one shared memory, built by `mesh.vs` (NOTES.md §The browser mesh) — and
cljs-thread's API has real threads there: `@(spawn (yield 42))` answers 42 and `@(future (worker-id))` a worker's id
(`test/hosts/browser/threads_test.py`, 2026-12-05). The mesh page serves its threads no `vs.dom` (`evedom`) family,
so this demo does not run on it yet: that is the next step, the mesh page serving the DOM ops of its main thread.

The P3 battery (`ebbdac9e7:test-cljs-thread/`, the programs under `git archive ebbdac9e7 test-cljs-thread`) on the
browser mesh at 3 workers, 2026-12-05: `p3-core-watch`, `p3-demo-shapes`, `p3-identity` and `p3_cljs_shapes` equal their
expected files; `p3-smoke` differs in two lines, `{:a "x"}` expected and `{:a x}` printed (`println` prints a string
inside a collection without quotes, as Clojure's does) — and the Node mesh's run of the same modules prints the same
five outputs.
