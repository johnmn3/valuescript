(ns ^{:vs/grant {:clock :system :random :system :stdio true}} caps.refused
  "docs/examples/caps: the program's grant with one definition outside it. The grant holds clocks, randomness and
   stdio; get-page reaches the HTTP client, so the compile refuses the definition by name (README, \"The grant is the
   compile's too\"). This file is compiled only to be refused: toolchain/check-examples.vs runs the README's step."
  (:require [vs.cap :as cap]))

(defn get-page [c req] (cap/send-request c req))
