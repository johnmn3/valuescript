(ns vs.tool.kernel-onedefn
  "kernel-onedefn <port-ns> <context> <defn> <out.wasm> [k1] — THE LOADABLE KERNEL BODY (model-migration U4.4b, U2.2's
   change list items 1-3, STATUS 2026-10-31 5:30 PM): one kernel defn as a module of its own, everything it reaches
   imported, so a running builder can load it beside itself. The body is vs.wasm.encode/write-kernel-fn-mx!'s (the
   builder's own encoder, unchanged), written in a ONE-DEFN index space: function imports = under K1 the fourteen ks.vs
   shims, then the defn's callees in first-mention order, then the defn itself; the globals it reads or writes, the tags it
   throws or catches and the tables it calls through are imports too, and the memory. Import names: a callee defined in the
   port `k` · `<port-ns>/<name>`; a callee the port itself imports, its own module · name; a ks shim `kernel` · its name; a
   global `g` · `<port-ns>/<name>`; a tag `t` · `<port-ns>/<name>` (a loaded body must import the builder's tag, never
   define its own: throw and catch match only on the same tag object — U2.3, 2026-10-31); a table `env` · its name; the
   memory `env` · `memory`. The loader (vs/term/hosts/c/vs-embed.c, `kload`) fills a function import with the image's
   function of that name (its symtab row: the link's binding), a global or tag import with the builder's `g:` / `t:`
   export of it (U2.3's A-LINK (i)). Exports the defn under its own name. <context> is the port's CONTEXT (wat-port.vs
   `plan --context`, or the port's kernel-context record's text); <defn> holds the defn's full text.

   THE SESSION's KERNEL ARM (item 3) LIVES IN THE CORPUS now (D6-71): onedefn / emit! and their helpers are
   members of vs.wasm.encode (the file beside the encoder they wrap), minted by the shipped pair — the arm as
   session-compiled code held member-world values unlike the image's (its :i32 printed "\u0002:i32"; mem-imp and
   reader-symbol-ns threw from session code; under lazy emit! the arm's vs.toolchain.bytes references were
   unresolved — u44b-krow/session-arm-probes.txt, root-caused 2026-11-01). THE SESSION calls
   (vs.wasm.encode/emit! [<port-ns> <context> <defn text> <out> <k1?> <k>]) with one spec vector, through the
   kernel row (vs-embed kload / kecall) once (A) publishes it. This file keeps only the tool: the same onedefn,
   over the corpus member. As the tool, prints `ONEDEFN <name> <bytes> B · funcs <n> · globals <n> · tags <n> ·
   tables <n> · K0|K1` and one `I <kind> <module> <field>` line per import. Paths relative to vs/, preopened
   as `/`." {:vs/lang true}
  (:require [vs.wasm.encode :as enc]
            [vs.wasm.backend :as be]
            [vs.compiler-utils :as cu]))

;; the tool — the arm itself is vs.wasm.encode's (onedefn / emit!), above in that file
;; a PROGRAM's reader hands core lists and vectors, which formNth reads as garbage (MEASURED: the tool read through
;; vs.reader/read-string ran to `page … is not resident`), so the tool converts them to forms as the reader hands a member
;; its forms (kernel-encode.vs's ->form) — a closure, which only the tool's own form may hold
(let [->form (fn ->form [x]
               (cond (seq? x) (cu/acc-list (reduce (fn [a y] (cu/acc+ a (->form y))) (cu/acc) x))
                     (vector? x) (cu/acc-vec (reduce (fn [a y] (cu/acc+ a (->form y))) (cu/acc) x))
                     :else x))
      args (vec *command-line-args*)
      _ (reset! be/gap-mode 1)
      r (enc/onedefn [(nth args 0) (->form (vs.core/read-string (slurp (nth args 1)))) (->form (vs.core/read-string (slurp (nth args 2))))
                  (= "k1" (nth args 4 nil))])]
  (spit (nth args 3) (nth r 0))
  (doseq [l (nth r 1)] (println l)))
