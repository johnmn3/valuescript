# Lane job queue (compiled-hosts, FRONT-STORE)

Jobs are filed in the compiled-hosts mailbox (bazel-grok/compiled-hosts UPDATES.md) as JOB REQUESTs to Toby, in the
format of `toby/bazel-plan` `docs/bazel-plan/JOB-QUEUE.md`. This file indexes them. Append only.

## FS-1 — FILED 2026-11-30 — darwin_arm64 front-store objects + no-java gate

`job-requests/FS-1-darwin-arm64.md`. A darwin_arm64 machine (John's Mac or a mac venue). The object cannot be
cross-produced on the compiled-hosts box (Mach-O link with the host's cc and Apple SDK; no Apple file shipped publicly).

## FS-2 — FILED 2026-11-30 — windows_x86_64 front-store objects — blocked on the Windows engine port

`job-requests/FS-2-windows-x86_64.md`. vs-aot.c has no Windows branch at 77056c3806; runs after teavm-driver's port,
on a machine John names.
