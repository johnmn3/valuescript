#!/usr/bin/env bash
# Re-run selected battery rows with a long per-row timeout (load recovery).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
STAGE="$HERE/../stage/vs"
export PATH="/home/hatch/.local/bin:$PATH"
export TMPDIR="$HERE/work/tmp"; mkdir -p "$TMPDIR"
VS="$STAGE/bin/vs"
row() {
  local id="$1" cwd="$2" stdin="$3"; shift 3
  local o rc
  if [ "$stdin" = "-" ]; then
    o="$(cd "$cwd" && timeout 600 "$VS" "$@" </dev/null 2>/tmp/bat-e)"; rc=$?
  else
    o="$(cd "$cwd" && printf '%b' "$stdin" | timeout 600 "$VS" "$@" 2>/tmp/bat-e)"; rc=$?
  fi
  echo "== $id :: vs $*"
  echo "rc=$rc"
  echo "stdout: $(printf '%s' "$o" | head -4 | tr '\n' '|')"
  echo "stderr: $(head -3 /tmp/bat-e | tr '\n' '|')"
}
B="$HERE"
row N1 "$B" - -e '(+ 1 2)'
row N2 "$B" - run hello.vs
row N8 "$B" - -e '(throw (ex-info "boom" {}))'
row C3 "$B" - -M -e '(+ 1 2)'
row C4 "$B" - run args.vs one two
row C5 "$B" - args.vs one two
row C6 "$B" - run args.vs -- one -x
row C7 "$B" - -M args.vs one two
row C1 "$B" '(+ 40 2)\n'
row C11 "$B" '(+ 40 2)\n' --repl
row C12 "$B" '(+ 40 2)\n' -M -r
row C24 "$B/proj46" 'user-marker\n'
