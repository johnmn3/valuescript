#!/bin/bash
# L12 round 3 (the hoist divergence) gate line: WHICH PATH a nested defn takes. A straight-line nested defn (a let / do / loop
# body, no branch and no fn body above it) keeps the hoist: $def_hoist lifts it to a program def, so `vs compile` lists
# `user/<name>` in the .names file beside the .wasm. A defn below a branch (when / if / cond / case / and / or arm) or inside a
# fn body stays in its frame, binds when it runs, and is called through its var ($rd_mark): no program def, no .names row.
# Run from vs/:   bash test/xfail/jit-backend/probe-nested-defn-direct.sh
# Two compiles: SINGLE (single-arity shapes: compiles on every builder) and MULTI (multi-arity shapes: needs a builder carrying
# L12 C1's $masplit_deep, so it reports `compile rc 77` on the committed builder).
# Env: VALUESCRIPT_PATH selects the builder (a generation carrying program_runtime.vs $lf_walk's cd flag; the committed builder
# does not, and FAILS on the var half — red by design until a builder carries the change).
#      PROBE_WRONG=1 adds a capturing straight-line defn to the DIRECT set of SINGLE: it is var-routed today (a capturing fn
# cannot leave its frame), so the probe must FAIL — the deliberately wrong classification the direct half is red against.
# PASS: every DIRECT name is a program def and no VAR name is. Prints one line per shape either way.
set -uo pipefail
VS="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
bad=0
half() {  # half <label> <file> <direct names> -- <var names>
  local label="$1" f="$2" direct="$3" varn="$4" out rc n
  out="$("$VS/bin/vs" compile "$f" -o "${f%.vs}.wasm" 2>&1)"; rc=$?
  if [ "$rc" != 0 ] || [ ! -f "${f%.vs}.names" ]; then
    echo "BAD  $label: compile rc=$rc: $(printf '%s' "$out" | grep -m1 -E '^V ' | head -c 120)"; bad=$((bad+1)); return
  fi
  for n in $direct; do
    if grep -qP "\tuser/$n\$" "${f%.vs}.names"; then echo "ok   $label direct $n: a program def"
    else echo "BAD  $label direct $n: not a program def (var-routed)"; bad=$((bad+1)); fi
  done
  for n in $varn; do
    if grep -qP "\tuser/$n\$" "${f%.vs}.names"; then echo "BAD  $label var    $n: hoisted to a program def (its var binds when the form starts)"; bad=$((bad+1))
    else echo "ok   $label var    $n: stays in its frame"; fi
  done
}
cat > "$T/single.vs" <<'VS'
(let [y 1] (defn pd1 [a] (+ a 1)))
(def pd3v (do (defn pd3 [a] (* a 3)) 1))
(when true (defn pv1 [a] (+ a 1)))
(defn pv2-outer [] (defn pv2 [a] a))
(cond false (defn pv4 [a] 4) :else nil)
(if true (defn pv5 [a] (inc a)) nil)
VS
sd="pd1 pd3"
if [ "${PROBE_WRONG:-0}" = 1 ]; then printf '(let [y 1] (defn pw1 [a] (+ a y)))\n' >> "$T/single.vs"; sd="$sd pw1"; fi
half SINGLE "$T/single.vs" "$sd" "pv1 pv2 pv4 pv5"
cat > "$T/multi.vs" <<'VS'
(let [y 1] (defn pd2 ([a] 1) ([a b] 2)))
(when true (defn pv3 ([a] 1) ([a b] 2)))
VS
half MULTI "$T/multi.vs" "pd2" "pv3"
if [ "$bad" = 0 ]; then echo "PASS probe-nested-defn-direct"; exit 0; fi
echo "FAIL probe-nested-defn-direct: $bad finding(s)"; exit 1
