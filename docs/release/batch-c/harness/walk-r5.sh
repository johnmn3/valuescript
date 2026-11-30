. /var/tmp/batch-c/walk.sh; F=$RC/r5-installer-walk.txt; H=$B/h3; A=$R/spike/chicory-selfhost/aot; I=$B/inst/greet-app; rm -rf $B/inst; mkdir -p $B/inst
echo "# R5 walk (INSTALLERS.md) on the Batch C merged tree @ $(git -C $R rev-parse --short=10 HEAD), clean clone $R, the R3 consumer $B/w3/app (HOME $H, its gitlibs), install into $I with a user env -i of PATH=/usr/bin:/bin only (no VS tree, no wasmtime, JAVA=/nonexistent); $(date '+%F %H:%M:%S') ET" > $F
E="env -i PATH=/home/box/.local/bin:/usr/local/bin:/usr/bin:/bin HOME=$H TERM=dumb"
cd $B/w3/app; SHA=$(git -C $B/w3/greet rev-parse 'v0.1.0^{commit}'); JAR=$(ls $H/.gitlibs/libs/acme/greet/$SHA/jar/*.jar /home/box/.gitlibs/libs/acme/greet/$SHA/jar/*.jar 2>/dev/null | head -1); echo "# lib jar: $JAR (gitlibs follow the JVM user.home, not HOME)" >> $F
step $F $E sh -c "mkdir -p $A/out && cc -o $A/out/build $A/build.c && $A/out/build"
step $F $E sh -c "mkdir -p build && VS_ENGINE=wasmtime $R/bin/vs compile $R/toolchain/vs-install.vs -o build/vs-install.wasm"
step $F $E $A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm build $R src/app/main.vs $PWD/greet-app --lib $JAR
step $F $E $A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm check $R greet-app
U="env -i PATH=/usr/bin:/bin HOME=$B/inst JAVA=/nonexistent"
step $F $U sh -c "mkdir -p $I && tar -xzf greet-app.tar.gz -C $I --strip-components=1"
step $F $U $I/bin/greet-app; step $F $U $I/bin/greet-app
echo "# end $(date '+%H:%M:%S') ET" >> $F
