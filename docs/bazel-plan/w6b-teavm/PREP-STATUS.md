# W6-B live-gate rehearsal — a TeaVM action through host dispatch, in-guest, under its grant (teavm-driver)

Lane from the Coordinator replies of 2026-11-29 10:16 PM and 11:02 PM ET. Branch `claude/bazel-w6b-teavm-rehearsal`,
cut from `claude/bazel-w6-prep` @ `5247d77baf` (named at 10:16 PM), then merged forward to
`claude/bazel-w6-prep` @ `dcfde2f2b1` (the fold of vs.build-guest into vs.build-dispatch, 1772/0; named at 11:02 PM)
— no rewrite. The input is cohost's W4-A `teavm_library` output from `claude/bazel-w4-teavm-b` @ `1128747c21`.

Plan: run that TeaVM-built action directly; run it again through vs.host dispatch inside the guest under its grant;
assert identical output; add an out-of-grant fixture refused by capability name. Land nothing.

Status: lane cut. Work in progress.
