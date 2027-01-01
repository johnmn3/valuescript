# modc-vs: the module translator

One program in ValueScript reads a wasm module, checks it, and writes one of three things: its C (`emit.vs`, `names.vs`, `prelude.vs`),
its register code for the interpreter (`ir.vs`), or the interpreter's adapters (`adapters.vs`). Every file says at its top what it holds;
`main.vs` has the functions a caller sees.

- **How the engine carries it.** As the C it writes of its own module: `src/engine/aot/vs-modc-seed.c`, behind `vs-modc.c` and `vs-modc.h`,
  compiled into `vs-aot`, `vs-embed-native` and `vs-boot`. No process is started to translate, and no Java.
- **After an edit here** run `toolchain/modc-seed.vs make`; `test/vs/modc_seed_test.vs` is red until then. The seed is one of the
  engine's sources, so an edit asks for new engine packs (`toolchain/engine-prebuilt/PIN.md`, THE MODULE TRANSLATOR).
- **Memory.** It goes function by function and writes as it goes, so a run needs the module and what its largest function takes.
  MEASURED 2026-12-26 on a loaded linux-x86_64 box: a program of 45 MB in 15.2 s and 263 MB as C, in 3.6 s and 111 MB as register code.
  Module and working memory must fit in the 4 GB a wasm memory has; past that it says `this program is too large for VS`, with the size.
- **What it does not take.** The garbage-collection instructions, by name. As register code also vectors and the accesses of a second
  memory: such a function runs compiled, or stops the module by name where nothing compiled is there (`ir.vs`).

`modi.vs` is an earlier port of the register code alone. Nothing uses it.
