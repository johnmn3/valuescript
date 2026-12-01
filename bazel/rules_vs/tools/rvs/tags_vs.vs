(ns rvs.tags-vs
  "rvs.tags-vs — the VS/Clojure Layer-1 tag table (IMPL-PLAN §3.6 \"Layer 1 taggers … tables live as data\"), the
   data rvs.tagger reads. Every value is a vector of capability names, each EITHER a vs.host frame family (\"net\",
   \"fetch\", \"timer\", … — expanded through vs.toolchain.build-proof/frame-caps, the SAME table Layer 2 proves with,
   so inferred and proven sets are stated in one vocabulary) OR a vs.cap registry name directly (it contains a
   colon: \"wasi:cli/stdout\"). rvs.tagger/check-table refuses a name that is neither.

   Kept as a VS data literal, not an .edn file the worker slurps: under Bazel the worker's own files are staged as
   symlinks out of the guest's preopen (the J /vs1-cwd finding), so a runtime read of a sibling file would miss.

   Layer 1 is planning truth and errs WIDE: inferred ⊇ proven is the drift rule's requirement (§3.6), so a name
   that MIGHT reach a capability (a required namespace, a shadowable clojure.core name) is tagged."
  {:vs/lang true})

(def ns-table
  "a namespace or Java/JS class prefix -> caps. A key ending in \".\" matches every name under it (\"java.io.\"
   matches java.io.File); any other key matches that exact name. Applied to required namespaces, imported classes,
   and the resolved namespace of every qualified symbol."
  {"vs.net"            ["net"]
   "vs.http"           ["fetch"]
   "vs.http-server"    ["http"]
   "vs.file"           ["fs"]
   "vs.fsync"          ["fs"]
   "vs.clock"          ["timer"]
   "vs.thread"         ["threads"]
   "vs.repl.eval"      ["eval"]
   "vs.src-eval"       ["eval"]
   "clojure.java.io"   ["fs"]
   "clojure.java.shell" ["vsx:host"]
   "java.io."          ["fs"]
   "java.nio.file."    ["fs"]
   "java.time."        ["wasi:clocks/wall-clock"]
   "java.net."         ["net"]
   "java.net.http."    ["fetch"]
   "java.util.Random"  ["random"]
   "java.security.SecureRandom" ["random"]
   "java.lang.Thread"  ["threads"]
   "java.lang.ProcessBuilder" ["vsx:host"]})

(def sym-table
  "a fully-resolved symbol \"ns/name\" -> caps. A key ending in \"*\" matches every name with that prefix in that
   namespace (\"vs.host/net-*\"). clojure.core names apply to an unqualified use too (a local that shadows one is
   over-tagged, never under-tagged). Java statics resolve java.lang classes by their short names (System, Thread)."
  {"clojure.core/println"  ["wasi:cli/stdout"]
   "clojure.core/print"    ["wasi:cli/stdout"]
   "clojure.core/prn"      ["wasi:cli/stdout"]
   "clojure.core/pr"       ["wasi:cli/stdout"]
   "clojure.core/printf"   ["wasi:cli/stdout"]
   "clojure.core/newline"  ["wasi:cli/stdout"]
   "clojure.core/flush"    ["wasi:cli/stdout"]
   "clojure.core/read-line" ["wasi:cli/stdin"]
   "clojure.core/slurp"    ["fs"]
   "clojure.core/spit"     ["fs"]
   "clojure.core/rand"     ["random"]
   "clojure.core/rand-int" ["random"]
   "clojure.core/rand-nth" ["random"]
   "clojure.core/shuffle"  ["random"]
   "clojure.core/random-uuid" ["random"]
   "clojure.core/random-sample" ["random"]
   "clojure.core/eval"     ["eval"]
   "clojure.core/load-string" ["eval"]
   "clojure.core/load-file" ["eval" "fs"]
   "clojure.core/future"   ["threads"]
   "clojure.core/future-call" ["threads"]
   "clojure.core/pmap"     ["threads"]
   "clojure.core/pcalls"   ["threads"]
   "clojure.core/pvalues"  ["threads"]
   "clojure.core/agent"    ["threads"]
   "clojure.core/send-off" ["threads"]
   "java.lang.System/getenv"   ["wasi:cli/environment"]
   "java.lang.System/exit"     ["wasi:cli/exit"]
   "java.lang.System/currentTimeMillis" ["wasi:clocks/wall-clock"]
   "java.lang.System/nanoTime" ["wasi:clocks/monotonic-clock"]
   "java.lang.System/out"      ["wasi:cli/stdout"]
   "java.lang.System/err"      ["wasi:cli/stderr"]
   "java.lang.System/in"       ["wasi:cli/stdin"]
   "java.lang.Thread/sleep"    ["timer"]
   "java.lang.Math/random"     ["random"]
   "js/Date"            ["wasi:clocks/wall-clock"]
   "js/performance*"    ["wasi:clocks/monotonic-clock"]
   "js/fetch"           ["fetch"]
   "js/console*"        ["wasi:cli/stdout"]
   "js/setTimeout"      ["timer"]
   "js/setInterval"     ["timer"]
   "js/Math.random"     ["random"]
   "js/crypto*"         ["random"]
   "vs.host/net-*"      ["net"]
   "vs.host/next-request" ["http"]
   "vs.host/respond!"   ["http"]
   "vs.host/fetch"      ["fetch"]
   "vs.host/fetch-all"  ["fetch"]
   "vs.host/do-fetch"   ["fetch"]
   "vs.host/binding-fetch" ["fetch"]
   "vs.host/kv-*"       ["kv"]
   "vs.host/analytics-write" ["vsx:host"]
   "vs.host/opfs-*"     ["opfs"]
   "vs.host/idb-*"      ["idb"]
   "vs.host/sql-*"      ["sql"]
   "vs.host/timer-*"    ["timer"]
   "vs.host/worker*"    ["worker"]
   "vs.host/random-hex" ["random"]
   "vs.host/prove-*"    ["prove"]
   "vs.host/proc-*"     ["vsx:host"]
   "vs.crypto/random-bytes" ["random"]})

(def java-lang
  "short class names resolved to java.lang without an import"
  #{"System" "Thread" "Math" "ProcessBuilder" "Runtime"})
