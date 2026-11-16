require("./wasm-gc-runtime.js");
const path=require("path");
(async()=>{const t0=performance.now();
let installImports;
if (process.env.EVE_REGION_JS) {
  const region = await import(path.resolve(process.env.EVE_REGION_JS));
  const bound = region.freshRegion(process.env.EVE_REGION_SNAP || "/tmp/teavm-region-snap");
  if (process.env.EVE_REGION_LOAD === "1") bound.tbl.load(process.env.EVE_REGION_SNAP);
  installImports = (importObj) => bound.install(importObj);
}
// C2 3a: when the late host sits beside this runner (build.sh LATE=1), link late modules
let late = null;
const lateJs = path.join(__dirname, "late-host.mjs");
if (require("fs").existsSync(lateJs)) {
  late = (await import(lateJs)).lateHost(path.resolve(process.argv[2]), { dump: process.env.LATE_DUMP, memEvery: Number(process.env.LATE_MEM_EVERY || 0) });
  const prev = installImports;
  installImports = (importObj) => { if (prev) prev(importObj); late.install(importObj); };
}
const teavm=await TeaVM.wasmGC.load(path.resolve(process.argv[2]), installImports ? { installImports } : undefined);
if (late) late.attach(teavm);
const t1=performance.now();
await teavm.exports.main(process.argv.slice(3));
console.error(`load ${(t1-t0).toFixed(1)}ms main ${(performance.now()-t1).toFixed(1)}ms`);})().catch(e=>{console.error("FAIL",e);process.exit(1)});
