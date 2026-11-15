(ns veil-edit
  "`vs edit <file>` — Veil, the code editor, as one compiled program: it edits the file named by its first
   argument. The session is veil.term-editor (keys -> veil.input -> an atom; a save on every swap! that changes
   the text), the screen is veil.text-render; the host only pumps bytes (vs/term/ARCHITECTURE.md), so the same
   .wasm runs on every host.

     vs edit notes.txt                 # a terminal: the wasmtime host (vs/term/hosts/wasmtime/vs-term)
     vs edit --browser notes.txt       # xterm.js: the browser host (vs/term/hosts/browser/serve.py)
     vs edit notes.txt < keys          # off a terminal: stdin's bytes are the keys, nothing is drawn

   C-q quit · C-s save · C-z undo · C-y redo — every edit is saved as it is made (vs/veil/README.md)."
  (:require [veil.term-editor :as te]))

(te/main *command-line-args*)
