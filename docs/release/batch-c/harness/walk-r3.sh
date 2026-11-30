. /var/tmp/batch-c/walk.sh; F=$RC/r3-lib-walk.txt; H=$B/h3; W=$B/w3; P=$B/pub/greet.git; rm -rf $W $H $B/pub; mkdir -p $W $H; git init -q --bare -b main $P
echo "# R3 walk (LIBRARIES.md) on the Batch C merged tree @ $(git -C $R rev-parse --short=10 HEAD), clean clone $R (VS=$R), empty HOME $H, env -i; publish = git push to a throwaway local bare repo $P (file://), not the private GitHub demo repo; $(date '+%F %H:%M:%S') ET" > $F
E="env -i PATH=/home/box/.local/bin:/usr/local/bin:/usr/bin:/bin HOME=$H TERM=dumb GIT_AUTHOR_NAME=walk GIT_AUTHOR_EMAIL=walk@example.invalid GIT_COMMITTER_NAME=walk GIT_COMMITTER_EMAIL=walk@example.invalid"
mkdir -p $W/greet; cd $W/greet
step $F $E $R/bin/vs run $R/toolchain/vs-lib.vs new acme/greet acme.greet
step $F $E $R/bin/vs compile src/acme/greet.vs -o out/vs/acme.greet.wasm
step $F $E $R/bin/vs run $R/toolchain/vs-lib.vs build
step $F $E sh -c 'unzip -l out/jar/*.jar 2>/dev/null || ls -R out | head -30'
step $F $E sh -c 'for j in $(find . -name "*.jar"); do echo $j; unzip -p $j META-INF/vs/caps.edn; done'
step $F $E $R/bin/vs run $R/toolchain/vs-lib.vs check
step $F $E sh -c 'git init -q -b main && git add -A && git commit -q -m "acme/greet 0.1.0" && git tag v0.1.0'
step $F $E git remote add origin file://$P
step $F $E git push -q -u origin main v0.1.0
SHA=$(git rev-parse 'v0.1.0^{commit}'); step $F $E git rev-parse 'v0.1.0^{commit}'
mkdir -p $W/app/src/app; cd $W/app
printf '{:paths ["src"]\n :deps {acme/greet {:git/url "file://%s" :git/tag "v0.1.0" :git/sha "%s"}}}\n' $P $SHA > deps.edn
printf '(ns app.main (:require [acme.greet :as g]))\n(println (g/greeting "VS"))\n' > src/app/main.vs
step $F $E clojure -Spath
step $F $E sh -c "VS_CLJ_ROOTS=\"\$(clojure -Spath)\" $R/bin/vs run src/app/main.vs"
echo "# end $(date '+%H:%M:%S') ET" >> $F
