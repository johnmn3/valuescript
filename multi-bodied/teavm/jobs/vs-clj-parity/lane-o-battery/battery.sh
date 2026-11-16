#!/usr/bin/env bash
# Lane O parity battery: the same invocation set before/after.
# Usage: battery.sh <label>   (writes results-<label>.txt beside this script)
# Runs the STAGE tree's leg via bin/vs (node) so bin/vs is exercised too.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
STAGE="$HERE/../stage/vs"
OUT="$HERE/results-${1:-run}.txt"
export PATH="/home/hatch/.local/bin:$PATH"
export TMPDIR="$HERE/work/tmp"; mkdir -p "$TMPDIR"
VS="$STAGE/bin/vs"
: > "$OUT"

SKIP_REPL="${SKIP_REPL:-0}"
row() { # row <id> <cwd> <stdin-text|-> <argv...>
  local id="$1" cwd="$2" stdin="$3"; shift 3
  if [ "$SKIP_REPL" = 1 ]; then case "$id" in C1|C11|C12|C24) echo "$id skipped"; return ;; esac; fi
  local o e rc
  if [ "$stdin" = "-" ]; then
    o="$(cd "$cwd" && timeout 120 "$VS" "$@" </dev/null 2>/tmp/bat-e)"; rc=$?
  else
    o="$(cd "$cwd" && printf '%b' "$stdin" | timeout 120 "$VS" "$@" 2>/tmp/bat-e)"; rc=$?
  fi
  e="$(cat /tmp/bat-e)"
  {
    echo "== $id :: vs $*"
    echo "rc=$rc"
    echo "stdout: $(printf '%s' "$o" | head -4 | tr '\n' '|')"
    echo "stderr: $(printf '%s' "$e" | head -3 | tr '\n' '|')"
  } >> "$OUT"
  echo "$id rc=$rc"
}

B="$HERE"
row N1 "$B" - -e '(+ 1 2)'
row N2 "$B" - run hello.vs
row N3 "$B" - hello.vs
row N4 "$B" - --help
row N5 "$B" - --version
row N6 "$B" - frobnicate
row N7 "$B" - run nosuch.vs
row N8 "$B" - -e '(throw (ex-info "boom" {}))'
row C1 "$B" '(+ 40 2)\n'
row C2 "$B" - -Sdescribe
row C3 "$B" - -M -e '(+ 1 2)'
row C4 "$B" - run args.vs one two
row C5 "$B" - args.vs one two
row C6 "$B" - run args.vs -- one -x
row C7 "$B" - -M args.vs one two
row C8 "$B" - -M -i init.vs usesinit.vs
row C9 "$B" - -M -e '(+ 1 2)' args.vs z
row C10 "$B" '(println "from-stdin")\n' -
row C11 "$B" '(+ 40 2)\n' --repl
row C12 "$B" '(+ 40 2)\n' -M -r
row C13 "$B" - -X foo/bar
row C14 "$B" - -Spath
row C15 "$B" - -J-Xmx1g -M -e '(+ 1 2)'
row C16 "$B" - -Spom
row C17 "$B" - -M -m foo.core
row C18 "$B" - -M -e '(throw (ex-info "boom" {}))'
row C19 "$B" - -M bad.vs
row C20 "$B" - -Sverbose -M -e '(+ 1 2)'
row C21 "$B" - -T foo
row C22 "$B" - -A:foo -M -e '(+ 1 2)'
row C23 "$B" - -e '(println *command-line-args*)' -- x y
row C24 "$B/proj46" 'user-marker\n'
echo "battery done -> $OUT"
