. /var/tmp/batch-c/walk.sh; F=$RC/r5-installer-walk.txt; H=$B/h3; A=$R/spike/chicory-selfhost/aot; I=$B/inst/greet-app; rm -rf $B/inst; mkdir -p $B/inst
cd $B/w3/app; SHA=$(git -C $B/w3/greet rev-parse 'v0.1.0^{commit}'); JAR=$(ls /home/box/.gitlibs/libs/acme/greet/$SHA/jar/*.jar | head -1)
echo "## RE-RUN $(date +%H:%M:%S) ET: the build above was refused because this harness's env -i dropped PWD (vs-install.vs reads PWD, line 33, as every interactive shell exports it); same commands with PWD=\$PWD added, as a user's shell has it" >> $F
E="env -i PATH=/home/box/.local/bin:/usr/local/bin:/usr/bin:/bin HOME=$H TERM=dumb PWD=$PWD"
step $F $E $A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm build $R src/app/main.vs $PWD/greet-app --lib $JAR
step $F $E $A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm check $R greet-app
step $F $E sh -c 'ls -la greet-app.tar.gz'
U="env -i PATH=/usr/bin:/bin HOME=$B/inst JAVA=/nonexistent"
step $F $U sh -c "mkdir -p $I && tar -xzf greet-app.tar.gz -C $I --strip-components=1"
step $F $U $I/bin/greet-app; step $F $U $I/bin/greet-app; step $F $U $I/bin/greet-app
echo "# end $(date '+%H:%M:%S') ET" >> $F
