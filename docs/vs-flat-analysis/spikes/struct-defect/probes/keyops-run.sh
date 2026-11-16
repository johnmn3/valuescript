#!/usr/bin/env bash
set -u
cd "$(dirname "$0")"
/home/user/valuescript/bin/vs compile keyops.vs -o keyops.wasm --debug >/dev/null 2>compile.err; echo "compile rc=$?"
for op in get-same get-eq get-other contains-same set-contains-same set-contains-eq set-contains-other set-count-dup set-count-diff set-get disj dissoc assoc-count invoke-map find keys update select-keys into-set merge distinct frequencies group-by dedupe some-eq index-of holder-get-other holder-get-eq holder-map-get holder-assoc-count holder-assoc-read holder-set-count holder-set-contains holder-keys holder-distinct holder-frequencies holder-two-types holder-eq-two-types ref-eq ref-holder-eq ref-holder-ne ref-holder-get ref-nested-get ref-holder-hash f-eq-zero f-holder-get f-holder-eq; do
  out=$(timeout 20 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ keyops.wasm "$op" 2>&1); rc=$?
  if [ $rc -eq 0 ]; then echo "$out"; else echo "OPS $op => TRAP rc=$rc: $(echo "$out" | grep -m3 -E 'wasm trap|!vs\.|!form|RUN-TRIP' | tr '\n' ' ' | cut -c1-260)"; fi
done
