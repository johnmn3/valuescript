# SESSION_HOOK WALL — repro on integration 3bfc095ecd

Command (TMPDIR=/workspace/1brc-z/tmp-sh, clean tree):

    VS_ENGINE=wasmtime VS_TEST_TIMEOUT=600 nice -n 19 bin/vs test -v session_hook_test

Output, verbatim:

    START 2026-11-30 09:17:33 EST host=grok-bot-vm-524857728 load=11.52 15.13 11.28 commit=3bfc095ecd414e0f658367a8ec2f037c592c676c tree=clean lock=none(bigjob.lock held by teavm m818 harness pid 3791470) nice=19
    IMAGE-REFUSED /home/box/.cache/vs-session/images/f7a16406d0478f27f7740dc58af89b58665227478c30016310ecd5514be90a8b-45.0.1-83166ba31-x86_64.cwasm: no key file
      WALLED(run: form 484 throw #error {  :cause "build-gen: override names a target the generator cannot see: //:miniprobe"  :data {:type :build-gen/unknown-override, :label "//:minipro) vs/session_hook_test.vs
    VS-TEST: files=1 pass=0 fail=0 walled=1
    RC=1 WALL=223s END 09:21:16 EST

Producer: vs.toolchain.build-gen/merge-overrides (src/vs/toolchain/build_gen.vs). session_hook_test's
labels test calls hook/project-labels on test-fixtures/build/mini, i.e. build-gen/generate-project. Since W4-D
(ff6c7ec1ad, 121251b589) that fixture's bazel.vs.edn :targets declare sister-leg targets (//:miniprobe glojure_program,
//jank/clock:clock, //:mini_java_teavm, //:mini_paths, //:jank_src_hello) whose sources are Go/Java/Python/C++.
The ns walk never sees them, and merge-overrides treats every :targets entry as an override of a generated
target, so the first one throws :build-gen/unknown-override.
