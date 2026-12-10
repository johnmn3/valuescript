(ns vs.tool.check-link-latency
  "check-link-latency — item 10's LINKER GATE as a named check (docs/linker-latency/REPORT.md), its bar a parameter:
     vs-aot --host --inherit-env --dir /::/ check-link-latency.wasm --root <tree> --embed <tree>/src/term/hosts/c/vs-embed \
       --work <scratch> [--n 40] [--p95-ms <ms>] [--max-ms <ms>]
   It runs link-latency's measurement over the gate's own cases (mini, pathlast; --cases is refused), N edits each
   (default 40), and PASSES (exit 0) iff every answer is right, no E / X / ran-trapped row, the p95 of the per-edit total
   <= --p95-ms and every edit < --max-ms. The bar's defaults are the one John accepted on 2026-11-29 at 5:32 PM ET:
   p95 <= 250 ms, every edit < 1000 ms (vs.toolchain.link-latency/bar). The last line:
     check-link-latency: PASS|FAIL · bar p95 <= <ms> ms, every edit < <ms> ms · <right>/<n> right · <b> bad rows · p95 <ms> · max <ms>
   Exit 0 PASS · 1 FAIL or refused · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.link-latency-run :as run]))

(let [code (try (run/measure (vec *command-line-args*) true)
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (run/err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
