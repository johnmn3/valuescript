set -u
cd /workspace/bazel-vs-impl/lanes/drift-budgets/battery
O=../logs/battery
test "$(git rev-parse HEAD)" = a2bedc00dc537e887b3af02b46371db153c99c79 || exit 1
export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300
echo "start $(date '+%F %H:%M:%S %Z') host $(hostname)" > $O/times.txt
bash scripts/gate-battery > $O/w4d-gate-battery.log 2>&1; echo "gate-battery exit $? $(date '+%H:%M:%S %Z')" >> $O/times.txt
bin/vs test -v 'test/vs/(build_drift|build_model|build_proof|build_engine|lpy_narrow)_test\.vs$|vs/build/' > $O/w4d-suites.log 2>&1; echo "suites exit $? $(date '+%H:%M:%S %Z')" >> $O/times.txt
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/"
bin/vs compile toolchain/check-caps-drift.vs -o /tmp/w4d-ccd.wasm && $W /tmp/w4d-ccd.wasm $PWD > $O/w4d-drift.log 2>&1; echo "drift exit $? $(date '+%H:%M:%S %Z')" >> $O/times.txt
bin/vs compile toolchain/check-build-lock.vs -o /tmp/w4d-cbl.wasm && $W /tmp/w4d-cbl.wasm $PWD > $O/w4d-lock.log 2>&1; echo "lock exit $? $(date '+%H:%M:%S %Z')" >> $O/times.txt
git status --short > $O/status-after.txt
echo "done $(date '+%H:%M:%S %Z')" >> $O/times.txt
