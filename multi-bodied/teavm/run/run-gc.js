require("./wasm-gc-runtime.js");
const path=require("path");
const fs=require("fs");
(async()=>{const t0=performance.now();
const wasm=path.resolve(process.argv[2]);
const dir=path.dirname(wasm);
let installImports;
if (process.env.EVE_REGION_JS) {
  const region = await import(path.resolve(process.env.EVE_REGION_JS));
  const bound = region.freshRegion(process.env.EVE_REGION_SNAP || "/tmp/teavm-region-snap");
  if (process.env.EVE_REGION_LOAD === "1") bound.tbl.load(process.env.EVE_REGION_SNAP);
  installImports = (importObj) => bound.install(importObj);
}
// C2 3a: when the late host sits beside this runner (build.sh LATE=1) or beside the image (a split image: the
// core plus AOT late parts named in manifest.json), link late modules
let late = null;
const hasParts = fs.existsSync(path.join(dir, "manifest.json"));
const lateJs = [path.join(__dirname, "late-host.mjs"), path.join(dir, "late-host.mjs")].find((f) => fs.existsSync(f));
if (lateJs) {
  late = (await import(require("url").pathToFileURL(lateJs).href)).lateHost(wasm, { dump: process.env.LATE_DUMP, memEvery: Number(process.env.LATE_MEM_EVERY || 0) });
  const prev = installImports;
  installImports = (importObj) => { if (prev) prev(importObj); late.install(importObj); };
}
const teavm=await TeaVM.wasmGC.load(wasm, installImports ? { installImports } : undefined);
if (late) { late.attach(teavm); if (hasParts) late.loadPartitions(dir); }
const t1=performance.now();
await teavm.exports.main(process.argv.slice(3));
console.error(`load ${(t1-t0).toFixed(1)}ms main ${(performance.now()-t1).toFixed(1)}ms`);})().catch(e=>{console.error("FAIL",e);process.exit(1)});
