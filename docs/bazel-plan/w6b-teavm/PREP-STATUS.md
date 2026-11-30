# W6-B live-gate rehearsal — a TeaVM action through host dispatch, in-guest, under its grant (teavm-driver)

Lane from the Coordinator reply of 2026-11-29 10:16 PM ET. Branch `claude/bazel-w6b-teavm-rehearsal`, cut from
eve-release's converged `claude/bazel-w6-prep` @ `5247d77baff93fdfae7c91a75731d97bd349ff95` (as named in the reply;
the prep branch has since moved to `dcfde2f2b1`, which folds vs.build-guest into vs.build-dispatch — not taken here
until needed). The input is cohost's W4-A `teavm_library` output from `claude/bazel-w4-teavm-b` @ `1128747c21`.

Plan: run that TeaVM-built action directly; run it again through vs.host dispatch inside the guest under its grant;
assert identical output; add an out-of-grant fixture refused by capability name. Land nothing.

Status: lane cut. Work in progress.
