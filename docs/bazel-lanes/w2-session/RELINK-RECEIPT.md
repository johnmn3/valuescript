# W2-C probe relink (John 10:41 ET; coordinator 11:24 ET: `build . --link`, no --land)

Tree: claude/bazel-w2-session @ e5e48e3be4 (select-keys core fix 6360ca7b32 + its harvested records).
Command (12:00–12:09 PM ET, niced, under /workspace/1brc-z/bigjob.lock; JOB-QUEUE down): toolchain/vs-build.vs compiled (VS_ENGINE=wasmtime bin/vs compile toolchain/vs-build.vs), then
`vs-aot --host --inherit-env --dir /::/ vs-build.wasm build <tree> --link <lane>/link1` with VS_HOST_CMD set — exactly what `vs build --link` runs (the native front's own rebuild failed twice: 'cannot write ~/.cache/vs-tools/attach-sourcemap-*.wasm').
vs-build spawns its own link step; nothing was run by hand. No --land: nothing installed into src/vs/kernel/wasm.

```
VS-BUILD stale set: 0 records in 0 files (12:03:42 PM ET)
VS-BUILD kernel ports and corpus harvest side by side (jobs 8) (12:03:43 PM ET)
VS-BUILD RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0 · layout value 13057 c (12:04:46 PM ET)
VS-BUILD linked /workspace/bazel-vs-impl/lanes/session-int/link1/link/byform.wasm 58230764d733f3bd (12:09:13 PM ET)

preflight: bytes layer EQUAL (12:05:40 PM ET)
KERNEL_KEYSTREAM=1 · kernel.wasm sha b131cc7434c28290 (12:05:40 PM ET)
SYMTAB-SEAL: /workspace/bazel-vs-impl/lanes/session-int/link1/link/template.symtab (109408 B table of template.wasm)
TEMPLATE: built from records by this link — 1881369 B sha ceb3e99b3b947692 in 28s (12:06:08 PM ET)
stream: 7707 modules, 7707 non-empty (12:06:08 PM ET)
DROPDEL: template ceb3e99b3b947692 (1881369 B) · member rows 255 · records 7707 · orphans 0 · source-absent 0 · dropped 0 · kept by the guard 0 -> the drop list dropdel.txt (0 function(s))
  DECLARED-STALE vs.core/init: not a source-absent orphan of this template
pairlink rc=0 wall=39s Z 405 14167 19476 19881 L 19118731 13798 5 9104 L 0 0 0 32 D 0 0 0 0 
SYMTAB-SEAL: /workspace/bazel-vs-impl/lanes/session-int/link1/stream/all.symtab (528000 B table of all.wasm)
DROPDEL-VERIFY: 0 dropped · rows naming them 0 · stubs 0/0 · reachable 0 (0 shadowed arms discounted over 0 trampolines, 0 bucketed; 19498 of 19903 functions reachable from 9240 roots) -> OK
link round 1: pairlink L 19118731 13798 5 9104 · drop 0 · verify rc=0 (12:08:23 PM ET)
byform VALID: 19118731 B sha 58230764d733f3bd (12:08:34 PM ET)
unresolved callees rc=0: UNRESOLVED-CALLEES: sites=1096 names=48 allowed=1096 stale=0 -> CLEAN (12:09:13 PM ET)
arm check rc=0: ARM-CHECK: sites=23290 names=59 arms=562 unserved=9 -> CLEAN (12:09:13 PM ET)
BYFORM-LINK DONE (12:09:13 PM ET)
```

Artifacts (not committed: a 19 MB builder in the tree is the landing's install): link1/link/byform.wasm sha256 58230764d733f3bd30a83886ad28999695383c7053c460fc8d3aa75479fd1504, template.wasm ceb3e99b3b9476920f74061cebcd2baf4f0df6427cd5e54925913db2a97b0792.
