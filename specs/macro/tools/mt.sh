#!/usr/bin/env bash
# mt.sh — each case as a macro body in its own fresh dir; VS under the dev-image session vs bb
cd /home/user/w/mt; rm -rf runs; mkdir runs
while IFS=$'\t' read -r name expr; do
  d=runs/$(echo "$name" | tr -c 'a-zA-Z0-9\n' '_'); mkdir -p $d
  printf '(ns mt.main)\n(defmacro m [] (let [r %s] (list (quote quote) r)))\n(println "MT" (pr-str (m)))\n' "$expr" > $d/c.vs
  want=$(timeout 20 bb -e "(defmacro m [] (let [r $expr] (list (quote quote) r))) (println \"MT\" (pr-str (m)))" 2>&1 | tail -1)
  s=$(date +%s)
  ( cd $d && VS_CLI_SESSION_IMAGE=/home/user/w/dev3/byform.wasm VS_CLI_HOST=embed VS_CLI_COMPILE=session timeout 40 /home/user/vsroot/vs/bin/vs run c.vs ) > $d/out 2> $d/err; rc=$?
  got=$(grep '^MT' $d/out | tail -1); t=$(( $(date +%s) - s ))
  if [ "$rc" = 124 ]; then v=SPIN; elif [ "$got" = "$want" ]; then v=OK; elif [ -n "$got" ]; then v=WRONG; elif grep -q trapped $d/err; then v=TRAP; else v=ERR; fi
  printf '%s\t%s\trc=%s\t%ss\tgot=%s\twant=%s\t%s\n' "$v" "$name" "$rc" "$t" "$got" "$want" "$(grep -E '^(E|X) |trapped|vs: ' $d/err | grep -v '^vs: compile: session: kept' | head -2 | tr '\n' ' ' | cut -c1-160)"
done < cases.tsv
