;; What every `vs -e` line with definitions runs after them (src/engine/aot/vs-unit.c): the evaluator installed, then the
;; rest of the line read and evaluated. Compiled once, when the engine pack is made (`vs-unit pack`), with vs.repl.session's
;; own libraries; a launch compiles none of it. The forms are vs.c e_split's, in its order: a line's definitions stand
;; between the `ns` and the install.
;;
;; It is the packed evaluator (toolchain/eval-any.vs) with the line's own definitions compiled beside it: the same vocabulary and
;; the same host classes (vs.repl.classes: ValueScript sources, no Java code), so a line answers the same with a definition in
;; it as without. A definition that names a class not carried is refused by vs-unit.c `takes`, and the whole line is compiled.
(ns user
  (:require [vs.repl.classes] [vs.repl.eval] [vs.repl.line] [vs.repl.session]))
(vs.repl.session/install! (vs.repl.session/project-classpath))
(vs.repl.eval/carry! vs.repl.classes/carried vs.repl.classes/statics)
(vs.repl.line/note-classes! (or (System/getenv "VSROOT") ""))
(vs.repl.line/run! (or (System/getenv "VS_E_REST") "nil"))
