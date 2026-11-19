#!/usr/bin/env bash
# sem.sh [ref|vs] [probe…] — the macro semantics probes (specs/macro/sem/*.vs: each a program JVM Clojure 1.12.0 loads
# as it stands). `ref`: run each under `clojure -M` and write <probe>.want — its SEM lines, then `EXIT <rc>` and, for a
# failure, `ERR <the first line of the exception's message>`. `vs` (default): run each under `bin/vs run` in a fresh
# directory (SEM_ENV: extra environment, e.g. VS_CLI_SESSION_IMAGE=<image>) and compare with .want: OK / DIFF per probe.
HERE=$(cd "$(dirname "$0")" && pwd); mode=${1:-vs}; [ $# -gt 0 ] && shift
VS=${SEM_VS:-$HERE/../../../bin/vs}; W=${SEM_DIR:-/home/user/w/sem}; mkdir -p "$W"
ps=("$@"); [ ${#ps[@]} -gt 0 ] || ps=($(cd "$HERE" && ls *.vs | sed 's/\.vs$//'))
for p in "${ps[@]}"; do
  if [ "$mode" = ref ]; then
    out=$(cd "$HERE" && timeout 120 clojure -M "$p.vs" 2> "$W/$p.referr"); rc=$?
    { echo "$out" | grep '^SEM'; echo "EXIT $([ $rc = 0 ] && echo 0 || echo 1)"
      [ $rc = 0 ] || echo "ERR $(grep -v '^Picked up\|^Downloading\|^WARNING' "$W/$p.referr" | grep -m1 -E 'Syntax error|Execution error|Exception|rror' | cut -c1-200)"
      [ $rc = 0 ] || grep -v '^Picked up' "$W/$p.referr" | sed -n 2p | cut -c1-200 | sed 's/^/ERR2 /'; } > "$HERE/$p.want"
    echo "ref $p: $(grep -c '^SEM' "$HERE/$p.want") SEM lines, $(grep '^EXIT' "$HERE/$p.want")"
  else
    d=$(mktemp -d "$W/$p.XXXX"); cp "$HERE/$p.vs" "$d/"
    ( cd "$d" && env $SEM_ENV timeout ${SEM_TIMEOUT:-60} "$VS" run "$p.vs" > out 2> err ); rc=$?
    { grep '^SEM' "$d/out"; echo "EXIT $([ $rc = 0 ] && echo 0 || echo 1)"; } > "$d/got"
    if diff -q <(grep -v '^ERR' "$HERE/$p.want") "$d/got" > /dev/null; then echo "OK   $p"
    else echo "DIFF $p (rc $rc, $d)"; diff <(grep -v '^ERR' "$HERE/$p.want") "$d/got" | head -${SEM_LINES:-12} | cut -c1-230
      grep -E '^(E|X) |trapped|^vs: ' "$d/err" | grep -v 'kept' | head -3 | cut -c1-230 | sed 's/^/  err: /'; fi
  fi
done
