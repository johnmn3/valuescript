const v8=require("v8"); const path=require("path");
const out=process.argv[2], wasm=process.argv[3], delay=+process.argv[4], rest=process.argv.slice(5);
require(path.join(path.dirname(path.resolve(wasm)),"wasm-gc-runtime.js"));
(async()=>{ const t=await TeaVM.wasmGC.load(path.resolve(wasm));
  const p=t.exports.main(rest);
  setTimeout(()=>{ const f=path.join(out,"snap-timer-midwalk.heapsnapshot"); v8.writeHeapSnapshot(f); console.error("SNAP timer wrote",f); }, delay);
  await p; console.error("DONE"); })().catch(e=>{console.error("FAIL",e);process.exit(1)});
