# W3-A-VENUE-INSTALL-2026-11-29 — what the venue runs

Note (2026-11-29 rehearsal, not a new job): the staged skeleton `.bazelrc` and `policy/bazelrc.venue.fragment` now include `--incompatible_strict_action_env`. Without it, a second `bazel build //mini/...` after clean misses the disk cache when client PATH changes. See DISK-CACHE-MISS.md. If this job has not started, stage from the commit that added that flag.

Job id: **W3-A-VENUE-INSTALL-2026-11-29**
Lane: W3-A PREP (venue Bazel). Addressed to Toby, filed per `docs/bazel-plan/JOB-QUEUE.md`.
Operator commands, not pipeline tooling. Do not run this on hatch or on the grok box.
Venue: J (`j.slaa.us`) preferred, or a bilbo/frodo lane. Output base on the big disk behind `/home/john/j`.

Protected — never delete or move: `/home/john/j/docker`, `rescued`, `load-bb`, `cohost-jank-aot`, `atom.broker`, `tatwd-*`, `d15/d23/d24`, `collation-*`, `clje-tally-verify`, `job-agent-runs`, `j-queue`, `/home/john/.local`, `~/bn`.

Checkout (done by the job agent): `johnmn3/valuescript`, branch `bazel-grok/jolt-clj-body`, the `Staged from` sha in the JOB REQUEST. This file and `policy/` + `skeleton/` sit under `docs/w3a-venue-prep/` in that checkout. Below, `CHECKOUT` is that worktree root.

Pins (verify again on the venue):
- Bazelisk v1.31.0 linux-amd64 sha256 `37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1`
- Bazel 8.9.0 linux-x86_64 sha256 `bc4b5efbaf8b1d85913fb0e6873e40e4d9b33244d30cbbbbcd1b7835d940f8fa`

```
set -eu
: "${CHECKOUT:?set CHECKOUT to the valuescript worktree root}"
export PATH="$HOME/bin:$PATH"
export BAZELISK_HOME=/home/john/j/bazel-out/bazelisk-home

uptime
df -h / /home/john/j
df -i /home/john/j
uname -m
# STOP if /home/john/j is not a separate mount with >= 80G free, or if uname -m is not x86_64
# (for arm64, use bazelisk-linux-arm64 sha256 202bd85dfd6b427187ffa0cf4892dbae7796ddd37a66f69c75519260492c4aaf and stop for a pin check).

mkdir -p "$HOME/bin" /home/john/j/bazel-out/{bazelisk-home,user-root,disk-cache,repo-cache,scratch-hello,ws-vs-mini,ob-vs-mini}
# ls "$HOME/bin" first; do not overwrite an existing bazelisk without recording it; never touch "$HOME/bn"

curl -fsSL -o "$HOME/bin/bazelisk" https://github.com/bazelbuild/bazelisk/releases/download/v1.31.0/bazelisk-linux-amd64
echo "37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1  $HOME/bin/bazelisk" | sha256sum -c -
chmod +x "$HOME/bin/bazelisk"
ln -sfn bazelisk "$HOME/bin/bazel"

cd /home/john/j/bazel-out/scratch-hello
echo 8.9.0 > .bazelversion
printf 'module(name = "hello", version = "0.0.0")\n' > MODULE.bazel
printf 'genrule(\n    name = "hello",\n    outs = ["hello.txt"],\n    cmd = "echo hello > $@",\n)\n' > BUILD.bazel
bazel --output_user_root=/home/john/j/bazel-out/user-root \
      --output_base=/home/john/j/bazel-out/ob-hello \
      --host_jvm_args=-Xmx2g --max_idle_secs=10800 \
      version
bazel --output_user_root=/home/john/j/bazel-out/user-root \
      --output_base=/home/john/j/bazel-out/ob-hello \
      --host_jvm_args=-Xmx2g --max_idle_secs=10800 \
      build --jobs=4 --repository_cache=/home/john/j/bazel-out/repo-cache \
            --disk_cache=/home/john/j/bazel-out/disk-cache \
      //:hello
cat bazel-bin/hello.txt
bazel --output_user_root=/home/john/j/bazel-out/user-root \
      --output_base=/home/john/j/bazel-out/ob-hello \
      --host_jvm_args=-Xmx2g --max_idle_secs=10800 \
      shutdown

cp "$CHECKOUT/docs/w3a-venue-prep/policy/POLICY.md" /home/john/j/bazel-out/POLICY.md
cp "$CHECKOUT/docs/w3a-venue-prep/policy/bazelrc.venue.fragment" /home/john/j/bazel-out/bazelrc.venue.fragment
cp -a "$CHECKOUT/docs/w3a-venue-prep/skeleton/." /home/john/j/bazel-out/ws-vs-mini/
cp /home/john/j/bazel-out/bazelrc.venue.fragment /home/john/j/bazel-out/ws-vs-mini/.bazelrc.venue

cd /home/john/j/bazel-out/ws-vs-mini
bazel version
bazel mod graph
bazel query '//...'
bazel shutdown

echo "POLICY.md beside output base:"
ls -l /home/john/j/bazel-out/POLICY.md /home/john/j/bazel-out/ob-vs-mini
df -h / /home/john/j
sha256sum "$HOME/bin/bazelisk"
# also sha256sum the downloaded Bazel binary under $BAZELISK_HOME/downloads/sha256/*/bin/bazel if present
```

Return the full log plus the receipt items listed under Outputs in the JOB REQUEST.
