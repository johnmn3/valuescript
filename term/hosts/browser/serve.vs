(ns vs-term-browser-serve
  "serve.vs — the browser host's server, in VS (it replaces serve.py): the program over the library vs.browser.serve
   (src/vs/browser/serve.vs: the routes, the checks and the command line, documented there).

       vs-aot --host --inherit-env --dir /::/ serve.wasm <root> <program.wasm> [port]
              [--file PATH | --project FILE [--css CSS] | --page FILE] [--open]"
  (:require [vs.browser.serve :as serve]))

(serve/main *command-line-args*)
