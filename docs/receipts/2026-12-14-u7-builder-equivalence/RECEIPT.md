# Unit 7's member code in builder style: old against new on THE SESSION

**Commit measured:** 6fe18cd79 on ts/unit-7, against its parent 97c769031. 6fe18cd79 rewrote four namespaces in builder
style: vs.cost.infer, vs.cost.axioms, vs.meter.schedule and vs.toolchain.sha256. Its change list is
docs/type-system/U7-cost-certificates.md §3, "P5's change list".

**When:** 2026-12-14, 6:37–6:41 PM ET.

## The question

Does the new code answer what the old code answered, on every public function, for the inputs the u7 tests use?

This run says nothing about traps on a probe pair. The dev image serves every core body, so traps are pair P5's
measure (U7 §3).

## The method

The run is one session on the landing's dev image, `src/vs/kernel/wasm/valuescript-dev.wasm`:
- the session runs `src/term/hosts/c/vs-embed --exec-load abi --cwasm <cache> --dir <work>::/ <image> session exec
  lazy session.vs`;
- each file below is sent as one `eval` request, then a `stat`;
- every row the session writes is kept.

The nine evals, in order:

1. The old code: 97c769031's `src/vs/toolchain/sha256.vs`, `src/vs/meter/schedule.vs`, `src/vs/cost/axioms.vs` and
   `src/vs/cost/infer.vs`, as `git show 97c769031:<path>` prints them.
2. The new code: 6fe18cd79's same four files, with only their namespace names changed, so they load beside the old:
   - vs.toolchain.sha256 → eqv.sha256;
   - vs.meter.schedule → eqv.schedule;
   - vs.cost.axioms → eqv.axioms;
   - vs.cost.infer → eqv.infer.

   The names change in each `(ns …)` line and in the `[… :as …]` require lines, and nothing else changes.
3. `samples.vs` (this directory), a program in `eqv.run`, which:
   - holds the 25 distinct CIRs of `test/vs/u7_check_rules_test.vs`, `u7_pin_test.vs`, `u7_tampered_cert_test.vs`
     and `u7_scope_bookkeeping_test.vs`, copied as written;
   - holds 10 typed cores, covering let, loop, if, call, self, recur, vector, fn, other, conj, char-count,
     rt-supersede, an op on a non-number, an empty let and a rebound name;
   - compares the old fn and the new fn on each input with `=`. A throw is compared by its `ex-data`.

The comparisons:
- certificate:
  - bare;
  - with eight claims;
  - with every CIR's sig-of as its callees;
  - with the table passed in.
- constraints and solve.
- parse-certificate and sig-of, over the old code's certificate text.
- def-certificate!, for each claim.
- cert-rows and sigma-bound?, including texts with `\r\n` and blank lines.
- cir-of, and the certificate of each typed core.
- analyzer-certificate, under 8 metadata shapes, and record-certificate.
- claims (10 maps, a keyword and a quoted form), holds?, lf-of and lf-text.
- axioms-id, id-of (with its refusal of a non-ASCII character), canonical, schedule-id-under, frame-bytes and hex.

The program ends with one comparison planted to differ (`1` against `2`), which proves a difference is reported.

## The answer

The session's answer row for the samples eval:

```
R 17 862 119555952 30784 174 632 [:compared 664 :differ 0 :canary [[:canary] 1 2] :out []]
```

- 664 comparisons were made, and 0 differ.
- The planted difference was reported.
- The samples eval ran 161,870 ms.
- The loads took 29.1 s, 4.4 s, 1.6 s and 20.1 s for the old four, and 0.4 s, 5.1 s, 1.7 s and 24.5 s for the new.
