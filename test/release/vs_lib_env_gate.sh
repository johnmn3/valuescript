#!/bin/sh
# test/release/vs_lib_env_gate.sh [<scratch-dir>] — G4 (2026-12-13): the vs-lib caps gate end to end on a small library
# that reads the environment. the scaffold budget (toolchain/vs-lib.vs inferred-row) does not hold wasi:cli/environment, filesystem or
# random, so "vs-lib build" of a library calling System/getenv with the scaffolded :caps MUST be refused (D2, nothing
# written); with the proven caps declared in bazel.vs.edn :caps it MUST pass, and "vs-lib check" must PASS.
# Prints VS-LIB-ENV-GATE: PASS, exit 0; any other outcome exits 1.
set -u
VS=$(cd "$(dirname "$0")/../.." && pwd)
if [ $# -ge 1 ]; then D=$1; else T=$(printenv TMPDIR || echo /tmp); D=$(mktemp -d "$T/vs-lib-env.XXXXXX"); fi
rm -rf "$D"; mkdir -p "$D"; cd "$D" || exit 1
fail() { echo "VS-LIB-ENV-GATE: FAIL — $1"; exit 1; }
"$VS/bin/vs" run "$VS/toolchain/vs-lib.vs" new acme/envlib acme.envlib >new.log 2>&1 || { cat new.log; fail "new"; }
cat > src/acme/envlib.vs <<'EOF'
(ns acme.envlib)

(defn home
  "the HOME environment variable: this library's one capability is wasi:cli/environment"
  []
  (System/getenv "HOME"))
EOF
"$VS/bin/vs" compile src/acme/envlib.vs -o out/vs/acme.envlib.wasm >compile.log 2>&1 || { cat compile.log; fail "compile"; }
echo '$ vs run toolchain/vs-lib.vs build   # bazel.vs.edn :caps = the scaffold source inferred row (no wasi:cli/environment)'
"$VS/bin/vs" run "$VS/toolchain/vs-lib.vs" build >refused.log 2>&1; rc=$?
cat refused.log; echo "exit $rc"
[ $rc -ne 0 ] || fail "build without the env cap was not refused"
grep -q 'wasi:cli/environment' refused.log || fail "the refusal does not name wasi:cli/environment"
[ ! -e lib.edn ] || fail "a refused build wrote lib.edn"
# declare what the build proved: the capabilities the refusal names past the budget, added to the target's :caps :vs
caps=$(sed -n 's/.* infers \(.*\) outside its declared :caps budget.*/\1/p' refused.log | head -1 | tr -d ',')
[ -n "$caps" ] || fail "the refusal names no capability past the budget"
python3 - "$caps" <<'PY'
import sys,re
caps=sys.argv[1].split()
s=open('bazel.vs.edn').read()
m=re.search(r':caps \{:vs #\{([^}]*)\}',s)
have=set(re.findall(r'"([^"]+)"',m.group(1)))
s=s[:m.start()]+':caps {:vs #{'+' '.join('"%s"'%c for c in sorted(have|set(caps)))+'}'+s[m.end():]
open('bazel.vs.edn','w').write(s)
PY
echo '$ vs run toolchain/vs-lib.vs build   # bazel.vs.edn :caps + the proven caps: '"$caps"
"$VS/bin/vs" run "$VS/toolchain/vs-lib.vs" build >passed.log 2>&1; rc=$?
cat passed.log; echo "exit $rc"
[ $rc -eq 0 ] || fail "build with the env cap declared was refused"
"$VS/bin/vs" run "$VS/toolchain/vs-lib.vs" check >check.log 2>&1 || { cat check.log; fail "check"; }
tail -1 check.log
echo "VS-LIB-ENV-GATE: PASS"
