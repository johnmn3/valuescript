package spike.chicory;

// Step-4 probe (STATUS.md): can Chicory parse, validate and instantiate the
// runner's own TeaVM WasmGC image (R'), every import bound to a stub that
// refuses by name? Runs on a stock JVM: it asks whether the nested level is
// possible in principle before any import emulation is written.
//   java -cp <chicory jars>:<this> spike.chicory.NestProbe classes.wasm

import run.endive.runtime.ByteBufferMemory;
import run.endive.runtime.HostFunction;
import run.endive.runtime.ImportMemory;
import run.endive.runtime.ImportValues;
import run.endive.runtime.Instance;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;
import run.endive.wasm.types.FunctionImport;
import run.endive.wasm.types.MemoryImport;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;

public final class NestProbe {
    public static void main(String[] a) throws Exception {
        byte[] bytes = Files.readAllBytes(Paths.get(a[0]));
        long t0 = System.currentTimeMillis();
        WasmModule m = Parser.parse(bytes);
        long t1 = System.currentTimeMillis();
        System.out.println("parse+validate ok: " + bytes.length + " B, " + (t1 - t0) + " ms, functions "
                + m.functionSection().functionCount() + ", types " + m.typeSection().typeCount());
        ImportValues.Builder iv = ImportValues.builder();
        List<HostFunction> fns = new ArrayList<>();
        for (int i = 0; i < m.importSection().importCount(); i++) {
            var imp = m.importSection().getImport(i);
            if (imp instanceof FunctionImport) {
                var fi = (FunctionImport) imp;
                String who = fi.module() + "." + fi.name();
                fns.add(new HostFunction(fi.module(), fi.name(), m.typeSection().getType(fi.typeIndex()),
                        (inst, args) -> { throw new UnsupportedOperationException("probe stub: " + who); }));
            } else if (imp instanceof MemoryImport) {
                var mi = (MemoryImport) imp;
                iv.addMemory(new ImportMemory(mi.module(), mi.name(), new ByteBufferMemory(mi.limits())));
            } else {
                System.out.println("unhandled import kind: " + imp.importType() + " " + imp.module() + "." + imp.name());
            }
        }
        iv.addFunction(fns.toArray(new HostFunction[0]));
        Instance inst = Instance.builder(m).withImportValues(iv.build()).withStart(false).build();
        long t2 = System.currentTimeMillis();
        System.out.println("instantiate ok: " + (t2 - t1) + " ms (" + fns.size() + " function imports stubbed)");
        try {
            inst.export("main").apply(0);
            System.out.println("main returned");
        } catch (RuntimeException e) {
            System.out.println("main: " + e);
        }
    }
}
