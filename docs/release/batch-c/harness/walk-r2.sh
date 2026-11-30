. /var/tmp/batch-c/walk.sh; F=$RC/r2-dev-loop-walk.txt; H=$B/h2; W=$B/w2; rm -rf $W $H; mkdir -p $W/hello/src/hello $H
echo "# R2 walk (DEV-LOOP.md §0–3) on the Batch C merged tree @ $(git -C $R rev-parse --short=10 HEAD), clean clone $R, empty HOME $H, env -i, $(date '+%F %H:%M:%S') ET" > $F
E="env -i PATH=/home/box/.local/bin:/usr/local/bin:/usr/bin:/bin HOME=$H TERM=dumb VS_CHECKOUT=$R"
cd $W/hello; printf '{:paths ["src"]}\n' > deps.edn
printf '(ns hello.core) (defn greeting [who] (str "hello, " who))\n' > src/hello/core.vs
printf '(ns hello.app (:require [hello.core :as core]))\n(defn -main [& args] (println (core/greeting (or (first args) "world"))))\n' > src/hello/app.vs
printf '(ns hello.main (:require [hello.app :as app])) (app/-main (first *command-line-args*))\n' > src/hello/main.vs
echo "## step 0: the native launcher" >> $F
cd $R; step $F $E mkdir -p spike/chicory-selfhost/aot/out
step $F $E sh -c 'cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build'
echo "## step 2: run from source (first, second, edit), then the wasmtime leg" >> $F
cd $W/hello; step $F $E $R/bin/vs run src/hello/main.vs dev; step $F $E $R/bin/vs run src/hello/main.vs dev
sed -i 's/"hello, "/"hi, "/' src/hello/core.vs; step $F $E $R/bin/vs run src/hello/main.vs dev
sed -i 's/"hi, "/"hello, "/' src/hello/core.vs
step $F $E VS_ENGINE=wasmtime VS_LIB_ROOTS=src $R/bin/vs run src/hello/main.vs leg
echo "## step 3: the REPL in a pipe" >> $F
step $F $E sh -c "printf \"(require 'hello.app)\\n(hello.app/-main \\\"repl\\\")\\n\" | $R/repl/vs-repl"
step $F $E sh -c "printf \"(require 'hello.app)\\n(hello.app/-main \\\"repl\\\")\\n\" | $R/repl/vs-repl"
echo "# end $(date '+%H:%M:%S') ET" >> $F
