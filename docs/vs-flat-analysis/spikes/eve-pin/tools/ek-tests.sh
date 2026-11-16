#!/usr/bin/env bash
# ek-tests.sh — the eve-kernel test sets' own checks that need no test-kernel build (test/eve-kernel/run, run-colls,
# run-values over the COMMITTED kernel.wasm), and the JVM reference answers re-derived from each eve tree and compared
# with the committed .expected files. Runs from a scratch directory (clojure's .cpcache lands there, never in an eve
# tree); the eve trees are named by absolute path. Nothing in any tree is written.
set -uo pipefail
VS="${VS_TREE:-/home/user/valuescript}"
PUB=/home/user/eve; PIN=/home/user/eve-0932-pin
S="/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/ektests-$(date +%s)"
mkdir -p "$S" && cd "$S" || exit 1
T="$VS/test/eve-kernel"
echo "EK-TESTS vs=$(git -C "$VS" rev-parse --short HEAD) kernel=$(sha256sum < "$VS/src/vs/kernel/wasm/kernel.wasm" | cut -c1-16) cwd=$S"
echo "--- 1. eve.hamt-util INSIDE the committed kernel.wasm against the committed JVM answers (test/eve-kernel/run)"
bash "$T/run"; echo "RESULT run rc=$?"
echo "--- 2. the JVM's hamt-util answers re-derived from each eve tree (the script's own --jvm classpath, absolute)"
for pair in "pub:$PUB" "pin:$PIN"; do
  l="${pair%%:*}"; e="${pair#*:}"
  clojure -Sdeps "{:paths [\"$e/src\" \"$e/adapters/core/clojure/src\" \"$e/adapters/completion/clojure/src\" \"$e/adapters/int32/jvm/src\"]}" \
    -M "$T/jvm_ref.clj" < "$T/hamt_util.cases" 2> "jvm-ref-$l.err" | grep -v '^Picked up' > "hamt_util.expected.$l"; rc=${PIPESTATUS[0]}
  if cmp -s "hamt_util.expected.$l" "$T/hamt_util.expected"; then v=IDENTICAL; else v="DIFFERS ($(diff "hamt_util.expected.$l" "$T/hamt_util.expected" | grep -c '^[<>]') lines)"; fi
  echo "RESULT jvm-ref $l ($(git -C "$e" rev-parse --short HEAD)): rc=$rc, $(wc -l < "hamt_util.expected.$l") answers, against the committed hamt_util.expected: $v"
  [ -s "jvm-ref-$l.err" ] && grep -v '^Picked up\|^WARNING' "jvm-ref-$l.err" | head -4 | cut -c1-400
done
echo "--- 3. the JVM's xxh3 answers: run-xxh3 --jvm's own classpath ({:paths [\"src\"]}), then with the pin's roots"
for pair in "pub:$PUB" "pin:$PIN"; do
  l="${pair%%:*}"; e="${pair#*:}"
  clojure -Sdeps "{:paths [\"$e/src\"]}" -M "$T/jvm_xxh3.clj" < "$T/xxh3.cases" 2> "jvm-xxh3-$l.err" | grep -v '^Picked up' > "xxh3.expected.$l"; rc=${PIPESTATUS[0]}
  if cmp -s "xxh3.expected.$l" "$T/xxh3.expected"; then v=IDENTICAL; else v="DIFFERS"; fi
  echo "RESULT jvm-xxh3 $l with {:paths [src]}: rc=$rc, $(wc -l < "xxh3.expected.$l") answers, against the committed xxh3.expected: $v"
  grep -v '^Picked up\|^WARNING' "jvm-xxh3-$l.err" | grep -m2 -i 'exception\|could not locate\|error' | cut -c1-400
done
clojure -Sdeps "{:paths [\"$PIN/src\" \"$PIN/adapters/crypto/portable/src\"]}" -M "$T/jvm_xxh3.clj" < "$T/xxh3.cases" 2> jvm-xxh3-pin2.err | grep -v '^Picked up' > xxh3.expected.pin2; rc=${PIPESTATUS[0]}
if cmp -s xxh3.expected.pin2 "$T/xxh3.expected"; then v=IDENTICAL; else v="DIFFERS"; fi
echo "RESULT jvm-xxh3 pin with {:paths [src adapters/crypto/portable/src]}: rc=$rc, $(wc -l < xxh3.expected.pin2) answers, against the committed xxh3.expected: $v"
echo "--- 4. test kernels for run-xxh3 / run-codec (built by kernel-rebuild, excluded from this round)"
for k in xxh3 codec; do f="$VS/.work/eve-kernel/$k-kernel/kernel.wasm"; [ -f "$f" ] && echo "RESULT test kernel $k: present ($f)" || echo "RESULT test kernel $k: ABSENT ($f) — run-$k cannot run without --build"; done
echo "--- 5. run-values and run-colls (the committed kernel; one program on the shipped CLI; Clojure alone on the JVM)"
timeout 900 bash "$T/run-values" > run-values.out 2>&1; echo "RESULT run-values rc=$?"; tail -n 4 run-values.out | cut -c1-300
timeout 900 bash "$T/run-colls" > run-colls.out 2>&1; echo "RESULT run-colls rc=$?"; tail -n 4 run-colls.out | cut -c1-300
