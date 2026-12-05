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

`run.vs` and `check.vs` serve this page on the `vs.dom` page host (`dom.html`'s `dom.js`), which runs one program on one
Web Worker: there `spawn` and `future` run on that Worker, one after another. The browser also has a mesh — a
thread-transformed program on Web Workers over one shared memory, built by `mesh.vs` (`src/term/hosts/browser/NOTES.md`
§The browser mesh) — and this page runs on it unchanged: `serve.wasm <root> core.threads.wasm 8765 --mesh mesh.wasm
--page docs/examples/reagami_counter/index.html` (the module from `VS_LINK_MESH=1 vs compile core.cljs`). There the
renderer `spawn`ed by the program is a mesh worker, its `future`s run on other workers, and every thread's DOM ops reach
the page (`test/hosts/browser/threads_test.py`, 2026-12-05: the counter renders, `Counted: 0`, 4 instances at
`?workers=3`; `progs/dom_future.cljs`, the same shape with the threads named in the DOM: the future on worker 2, the
render on worker 1, main 0, and a click counts to 100).

**A click does not count on the mesh yet.** The click handler runs on main (thread 0, whose run loop takes the page's
events) and drives d3 while the renderer re-renders on its worker; eve.dom's guest state
(`vendor/eve/src/eve/dom/core.cljc`, `st`: the op queue, its count, the handle ranges, the callback table) is one set of
volatiles in the shared memory, so the two threads write one queue and send it twice (MEASURED 2026-12-05: thread 1's
and thread 0's frames byte-identical, then `eve.dom: a callback threw: transition not found`). The counter stays at
`Counted: 0`. eve.dom is single-threaded by design; on the mesh its ops need one owner at a time (a lock around an op's
queue-and-send) or a guest per thread.

The P3 battery (`ebbdac9e7:test-cljs-thread/`, the programs under `git archive ebbdac9e7 test-cljs-thread`) on the
browser mesh at 3 workers, 2026-12-05: `p3-core-watch`, `p3-demo-shapes`, `p3-identity` and `p3_cljs_shapes` equal their
expected files; `p3-smoke` differs in two lines, `{:a "x"}` expected and `{:a x}` printed (`println` prints a string
inside a collection without quotes, as Clojure's does) — and the Node mesh's run of the same modules prints the same
five outputs.
