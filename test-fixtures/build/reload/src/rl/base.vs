(ns rl.base
  "Item 11 reload fixture (W6-A prep): the edited namespace. Its value is CAPTURED by rl.app at load time, so a
   redefinition here leaves rl.app stale until rl.app is reloaded — the case a Var alone does not cure."
  {:vs/lang true})

(def base 0)
