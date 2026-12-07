cd /workspace/image-runner-spike/work/b4
for c in "u1r 4 empty" "u1r 1 core" "u1r 4 core" "u1 1 core" "u1 4 core"; do echo "== $c"; bash b4.sh $c 2>&1 | grep -E 'STEP|ANSWER'; done
echo "== control: u1 4 core, host naming OFF"; NAME=0 bash b4.sh u1 4 core 2>&1 | grep -E 'STEP|ANSWER'
