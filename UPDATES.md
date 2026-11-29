# teavm-driver check-ins (W2-A CAS tiers 1–2)

## teavm-driver — 21:15 ET
Lane: Wave 2 / W2-A — CAS tiers 1–2 (src/vs/toolchain/build_cas.vs)
Gate: test/vs/build_cas_test.vs green via vs test on the wasmtime leg; put→get round-trip byte-identical; corrupt-entry detection proven (a stored entry whose bytes no longer match its digest is refused, with the fixture in the test). · not done
Moved: none
Evidence: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w2-cas` returned no ref (branch exists only locally at f739af1e27; src/vs/toolchain/build_cas.vs and test/vs/build_cas_test.vs are uncommitted). Newest gate evidence is lanes/cas/logs/test-2.log (21:10 ET): `FAIL(timeout 400s) vs/build_cas_test.vs` then `VS-TEST: files=1 pass=0 fail=1 walled=0`. Earlier test-1.log (21:03 ET): `FAIL(timeout 60s) vs/build_cas_test.vs`. No REPORT.md. Lane STATUS.txt last written 20:59 ET (stale; still says next is write build_cas.vs). After the timeouts the lane compiled out/probe.wasm and out/probe2.wasm; at 21:14 ET `timeout 60 wasmtime run … probe2.wasm` was running, and by 21:15 ET it had exited with no run log in the lane folder. Mailbox branch bazel-grok/teavm-driver was missing on the remote and was created this run from claude/zealous-lamport-t99phl @ db4f8f9826.
Next: recover output from the probe2.wasm run, then get bin/vs test of test/vs/build_cas_test.vs green on the wasmtime leg without a timeout.
Blocked: lanes/cas/logs/test-2.log: `FAIL(timeout 400s) vs/build_cas_test.vs` / `VS-TEST: files=1 pass=0 fail=1 walled=0` (invoking command not recorded in the log).
