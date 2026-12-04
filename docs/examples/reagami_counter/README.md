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

`spawn` and `future` run on the program's own Web Worker, one after another: the page host runs one program, and
cljs-thread's threads need the browser mesh (the P2 work, not merged). On the mesh hosts
the same API has real threads (every `vs run`, a thread a core; the node and wasmtime mesh hosts too), and three of its battery programs are red there on
today's main.
