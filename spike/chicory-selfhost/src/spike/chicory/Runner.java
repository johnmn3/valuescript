package spike.chicory;

// The Chicory self-hosting spike's runner (docs/chicory-selfhost/SPEC.md).
// Endive 1.2.0's interpreter (run.endive runtime + wasm; Chicory renamed) driven through its
// programmatic API only (D2). Module bytes are class-path resources: a
// stock JVM reads them from the class path, a TeaVM body from the
// sister's compiled-in table (D5).
//
//   add          load add.wasm, call add(40, 2), print "add <result>"
//   vs <name>    load <name> (a linked VS program), bind its 21
//                wasi_snapshot_preview1 imports (D3), run _start, print
//                the guest's stdout, its stderr, then "exit <code>"
//   wasi <name>  the same, for any WASI command module
// AotRunner runs the same path over a module Endive's build-time compiler
// turned into JVM bytecode (runModule's machine factory).

import run.endive.runtime.HostFunction;
import run.endive.runtime.ImportValues;
import run.endive.runtime.Instance;
import run.endive.runtime.Machine;
import run.endive.runtime.Memory;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;
import run.endive.wasm.types.FunctionImport;
import run.endive.wasm.types.FunctionType;
import run.endive.wasm.types.MemoryLimits;
import run.endive.wasm.types.ValType;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Function;

public final class Runner {
    static final String WASI = "wasi_snapshot_preview1";
    static final int ERRNO_SUCCESS = 0;
    static final int ERRNO_BADF = 8;

    // proc_exit: a plain RuntimeException, never a WasmException, so it
    // unwinds past every guest try_table (SCOPE §1(d)).
    static final class ProcExit extends RuntimeException {
        final int code;

        ProcExit(int code) {
            super("proc_exit " + code);
            this.code = code;
        }
    }

    public static void main(String[] args) throws IOException {
        String mode = args.length > 0 ? args[0] : "add";
        switch (mode) {
            case "add":
                runAdd();
                break;
            case "vs":
            case "wasi": // any WASI command module: _start under the D3 binding
                runVs(args.length > 1 ? args[1] : "p.wasm");
                break;
            default:
                System.out.println("unknown mode " + mode);
        }
    }

    static byte[] resource(String name) throws IOException {
        InputStream in = ClassLoader.getSystemClassLoader().getResourceAsStream(name);
        if (in == null) {
            throw new IOException("resource not found: " + name);
        }
        try {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[65536];
            int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
            }
            return out.toByteArray();
        } finally {
            in.close();
        }
    }

    // The AOT .meta's parse: no validation (Endive's build-time compiler validated the module). The code section
    // stays: Endive's module builder refuses a function section without it ("function and code section have
    // inconsistent lengths", Validator.java:511, run even with validation off), STATUS.md speed
    static Parser fastParser() {
        return Parser.builder().withValidation(false).build();
    }

    static void runAdd() throws IOException {
        WasmModule module = Parser.parse(resource("add.wasm"));
        Instance instance = Instance.builder(module).build();
        long[] r = instance.export("add").apply(40, 2);
        System.out.println("add " + r[0]);
    }

    static void runVs(String name) throws IOException {
        runModule(name, null);
    }

    // factory null: Endive's interpreter; else the compiled machine (AotRunner)
    static void runModule(String name, Function<Instance, Machine> factory) throws IOException {
        runModule(name, factory, null, false);
    }

    // memory null: Endive's default (ByteBufferMemory); fastParse: no digest, no validation — for a module
    // Endive's build-time compiler already validated (the AOT .meta)
    static void runModule(
            String name,
            Function<Instance, Machine> factory,
            Function<MemoryLimits, Memory> memory,
            boolean fastParse)
            throws IOException {
        long t0 = System.currentTimeMillis();
        byte[] bytes = resource(name);
        WasmModule module =
                fastParse ? fastParser().parse(() -> new java.io.ByteArrayInputStream(bytes)) : Parser.parse(bytes);
        long t1 = System.currentTimeMillis();
        Wasi wasi = new Wasi();
        ImportValues imports = wasi.bind(module);
        // withStart(false): Chicory otherwise calls the "_start" export from
        // build() (Instance.java:214-221); the runner calls it below so the
        // instantiate and run times are separate and proc_exit is caught here.
        Instance.Builder builder = Instance.builder(module).withImportValues(imports).withStart(false);
        if (factory != null) {
            builder = builder.withMachineFactory(factory);
        }
        if (memory != null) {
            builder = builder.withMemoryFactory(memory);
        }
        Instance instance = builder.build();
        long t2 = System.currentTimeMillis();
        int code;
        try {
            instance.export("_start").apply();
            code = 0;
        } catch (ProcExit e) {
            code = e.code;
        }
        long t3 = System.currentTimeMillis();
        System.out.print(new String(wasi.out.toByteArray(), StandardCharsets.UTF_8));
        System.out.print(new String(wasi.err.toByteArray(), StandardCharsets.UTF_8));
        System.out.println("exit " + code);
        System.err.println(
                "runner: "
                        + name
                        + " "
                        + bytes.length
                        + " B; parse "
                        + (t1 - t0)
                        + " ms, instantiate "
                        + (t2 - t1)
                        + " ms, _start "
                        + (t3 - t2)
                        + " ms");
    }

    // D3: every wasi_snapshot_preview1 import is bound with the type the
    // module declares (Chicory checks it structurally, Instance.java:570-602);
    // the five the contract program calls behave, the rest refuse by name.
    static final class Wasi {
        final ByteArrayOutputStream out = new ByteArrayOutputStream();
        final ByteArrayOutputStream err = new ByteArrayOutputStream();
        final SecureRandom random = new SecureRandom();

        ImportValues bind(WasmModule module) {
            List<HostFunction> fns = new ArrayList<>();
            int n = module.importSection().importCount();
            for (int i = 0; i < n; i++) {
                if (!(module.importSection().getImport(i) instanceof FunctionImport)) {
                    continue;
                }
                FunctionImport fi = (FunctionImport) module.importSection().getImport(i);
                if (!WASI.equals(fi.module())) {
                    continue; // left unbound: instantiation refuses it, named
                }
                FunctionType type = module.typeSection().getType(fi.typeIndex());
                fns.add(fn(fi.name(), type));
            }
            return ImportValues.builder().addFunction(fns.toArray(new HostFunction[0])).build();
        }

        static void expect(String name, FunctionType declared, FunctionType wanted) {
            if (!declared.equals(wanted)) {
                throw new IllegalStateException(
                        "wasi " + name + ": declared " + declared + ", runner implements " + wanted);
            }
        }

        static FunctionType i32s(int params, boolean result) {
            ValType[] ps = new ValType[params];
            for (int i = 0; i < params; i++) {
                ps[i] = ValType.I32;
            }
            return FunctionType.of(ps, result ? new ValType[] {ValType.I32} : new ValType[0]);
        }

        HostFunction fn(String name, FunctionType type) {
            switch (name) {
                case "fd_write":
                    expect(name, type, i32s(4, true));
                    return new HostFunction(
                            WASI,
                            name,
                            type,
                            (inst, a) -> {
                                Memory mem = inst.memory();
                                int fd = (int) a[0];
                                int iovs = (int) a[1];
                                int len = (int) a[2];
                                int nwritten = (int) a[3];
                                ByteArrayOutputStream sink = fd == 1 ? out : fd == 2 ? err : null;
                                if (sink == null) {
                                    return new long[] {ERRNO_BADF};
                                }
                                int total = 0;
                                for (int k = 0; k < len; k++) {
                                    int ptr = mem.readInt(iovs + 8 * k);
                                    int sz = mem.readInt(iovs + 8 * k + 4);
                                    sink.write(mem.readBytes(ptr, sz), 0, sz);
                                    total += sz;
                                }
                                mem.writeI32(nwritten, total);
                                return new long[] {ERRNO_SUCCESS};
                            });
                case "proc_exit":
                    expect(name, type, i32s(1, false));
                    return new HostFunction(
                            WASI,
                            name,
                            type,
                            (inst, a) -> {
                                throw new ProcExit((int) a[0]);
                            });
                case "environ_sizes_get":
                    expect(name, type, i32s(2, true));
                    return new HostFunction(
                            WASI,
                            name,
                            type,
                            (inst, a) -> {
                                inst.memory().writeI32((int) a[0], 0);
                                inst.memory().writeI32((int) a[1], 0);
                                return new long[] {ERRNO_SUCCESS};
                            });
                case "environ_get":
                    expect(name, type, i32s(2, true));
                    return new HostFunction(
                            WASI, name, type, (inst, a) -> new long[] {ERRNO_SUCCESS});
                case "random_get":
                    expect(name, type, i32s(2, true));
                    return new HostFunction(
                            WASI,
                            name,
                            type,
                            (inst, a) -> {
                                byte[] b = new byte[(int) a[1]];
                                random.nextBytes(b);
                                inst.memory().write((int) a[0], b);
                                return new long[] {ERRNO_SUCCESS};
                            });
                default:
                    return new HostFunction(
                            WASI,
                            name,
                            type,
                            (inst, a) -> {
                                throw new UnsupportedOperationException(
                                        "wasi " + name + ": not provided by the spike runner");
                            });
            }
        }
    }
}
