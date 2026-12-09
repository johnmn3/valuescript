(ns vs.tool.kernel-encode
  "kernel-encode — THE FOLD's census and parity source (U4.4-S1, design M1): every defn of a kernel port's
   `module-form` written by vs.wasm.encode/write-kernel-fn! in the port module's own index space (its function imports,
   then its defns, in order; its tags), one line per defn: `K <k> <name> <hex of the code entry's body>` (the local
   declarations, the instructions, end), or `R <k> <name> <why>` where encode refuses it. toolchain/kernel-encode-parity
   holds the K lines to the code section wabt assembles from the same port's vs-to-wat text. Run compiled, vs/
   preopened as `/`: `kernel-encode <context> <defns> <start> [k1]` — <context> the port's CONTEXT (wat-port.vs `plan
   --context`: every module item, every defn cut to its signature, which is everything a defn's index space reads),
   <defns> a vector of the texts of the defns <start>, <start>+1, … in full (toolchain/kernel-census writes it from
   `plan --defns`' spans); every port THE FOLD takes (U4.4-S2), none required by name. The encode is
   vs.toolchain.kencode/census!, a library so THE SESSION can run it over a redefined vs.wasm.encode." {:vs/lang true}
  (:require [vs.toolchain.kencode :as ke]))

(let [args (vec *command-line-args*)]
  (ke/census! println (nth args 0) (rest (read-string (slurp (nth args 0)))) (read-string (slurp (nth args 1)))
              (read-string (nth args 2)) (= "k1" (nth args 3 nil))))
