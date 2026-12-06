cd /workspace/image-runner-spike
C=$HOME/.cache/vs-boot/f45b5f57dd240d58-core-jvm-endive120/classes
rm -rf work/ses-ejs-$1; mkdir -p work/ses-ejs-$1
EJ_MAIN=vs.spike.endive-serve EJ_XMX=4g sh run-heavy.sh logs/jvm-serve2-$1.log sh -c "work/ejf.sh /workspace/image-runner-spike/work/ex-core-u1 --ses /workspace/image-runner-spike/work/ses-ejs-$1 --stdin /workspace/image-runner-spike/work/smoke.in --manifest $2 --jit image --cache $C 2>&1 | tail -12"
