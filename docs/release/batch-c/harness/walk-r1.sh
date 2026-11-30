. /var/tmp/batch-c/walk.sh; F=$RC/r1-cli-walk.txt; W=$B/w1; rm -rf $W $B/h1; mkdir -p $W $B/h1; cd $W
printf '(println "hello" *command-line-args*)\n' > hello.vs; printf '(println 1)\n(undefined-thing)\n' > unres.vs
echo "# R1 walk on the Batch C merged tree: fresh clone of bazel-grok/jolt-clj-body-release-2-dx @ $(git -C $R rev-parse --short=10 HEAD) in $R, empty HOME $B/h1, env -i (PATH with repo/bin first), cwd $W, no native front (the leg route, as the owner's re-walk), $(date '+%F %H:%M:%S') ET, nproc $(nproc)" > $F
E="env -i PATH=$R/bin:/home/box/.local/bin:/usr/local/bin:/usr/bin:/bin HOME=$B/h1 TERM=dumb"
step $F $E vs --version; step $F $E vs --help
step $F $E vs -e '(println (+ 1 2))'
step $F $E vs compile hello.vs; step $F $E vs compile hello.vs -o out.wasm
step $F $E vs run hello.vs a; step $F $E vs hello.vs b; step $F $E vs count hello.vs; step $F $E vs eval hello.vs
step $F $E vs run --max-threads 2 hello.vs c; step $F $E VS_MAX_THREADS=1 vs run hello.vs d
step $F $E vs mesh hello.vs; step $F $E vs run --workers 4 hello.vs; step $F $E vs run --workers=4 hello.vs; step $F $E VS_WORKERS=2 vs run hello.vs
step $F $E vs run unres.vs; step $F $E vs -Sdescribe
step $F $E wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ hello.wasm
echo "# end $(date '+%H:%M:%S') ET" >> $F
