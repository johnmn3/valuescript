(ns st-trap
  "run.py --self-test (C2): a program whose run is a wasm TRAP -- CRASH whatever the test expects (an expect=fail test
   that crashes must never read XFAIL). Unbounded non-tail recursion exhausts the wasm call stack (the hosts' 64 MiB
   max-wasm-stack): a trap, not a thrown exception. The trap is the point.")
(defn down [n] (+ 1 (down (inc n))))
(println "answer=" (down 0))
