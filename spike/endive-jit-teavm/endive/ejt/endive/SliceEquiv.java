package ejt.endive;

import ejt.slice.MethodSlice;
import ejt.slice.UnsupportedInSlice;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.jar.JarEntry;
import java.util.jar.JarInputStream;
import java.util.jar.JarOutputStream;
import java.util.jar.Manifest;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Label;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import run.endive.compiler.Cache;
import run.endive.compiler.MachineFactoryCompiler;
import run.endive.runtime.GlobalInstance;
import run.endive.runtime.HostFunction;
import run.endive.runtime.ImportMemory;
import run.endive.runtime.ImportValues;
import run.endive.runtime.Instance;
import run.endive.runtime.Memory;
import run.endive.wasi.WasiExitException;
import run.endive.wasi.WasiOptions;
import run.endive.wasi.WasiPreview1;
import run.endive.wasi.WasiPreview1_ModuleFactory;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;
import run.endive.wasm.types.FunctionImport;
import run.endive.wasm.types.FunctionType;
import run.endive.wasm.types.Import;
import run.endive.wasm.types.MutabilityType;
import run.endive.wasm.types.ValType;

/**
 * Value equality of the per-method slice against the JVM, on endive's real generated methods at real calls.
 *
 * A VS program (a wasm module) runs on endive's JIT (run.endive 1.2.0, MachineFactoryCompiler, WASI preview 1). Every
 * generated {@code func_N} gets a prologue (ASM) that counts its calls ({@code profile}) or, for the selected
 * functions at calls 1, 2, 4, 8, ... ({@code check}), compares two runs of that call. Each runs on its own fork: a
 * second instance of the program given the live instance's memory, mutable globals and dropped data segments, with
 * its own WASI (fixed clock, seeded random, captured output). The live program is never touched.
 * <ol>
 * <li>JVM: endive's generated {@code func_N}, called with the fork's memory and instance;
 * <li>slice: MethodSlice of the unmodified generated class, run as a wasm module on endive's wasm interpreter, its
 *     imports bound to the fork: {@code env.memory} to its memory, {@code f.func_M} to its machine (the same
 *     generated code the JVM side calls), {@code env.global_get/set} to {@code instance.global(k)},
 *     {@code env.interrupt} to the generated {@code checkInterruption}, {@code env.atomic.*} to the memory's own
 *     atomic accessors.
 * </ol>
 * Equal means: the same value (raw bits) or both trap, and the same memory (SHA-256), page count, globals, dropped
 * segments and output afterwards. {@code -Dejt.control=N:M} checks func_N against the slice of func_M instead, a
 * negative control that must report DIFF.
 *
 *   SliceEquiv <module.wasm> <rt-dir> <work-dir> profile <top-n> [program-args...]
 *   SliceEquiv <module.wasm> <rt-dir> <work-dir> check <N,N,...> <checks-per-function> [program-args...]
 *
 * rt-dir holds endive's runtime classes (the slice path besides the generated classes); work-dir receives the
 * generated classes (classes/) and each slice (func_N.wasm).
 */
public final class SliceEquiv {
    static int failures;
    static int passed;
    static int refused;
    static int trapped;

    private SliceEquiv() {
    }

    public static void main(String[] args) throws Exception {
        File moduleFile = new File(args[0]);
        File rtDir = new File(args[1]);
        File work = new File(args[2]);
        String mode = args[3];
        int argAt;
        int top = 0;
        if (mode.equals("profile")) {
            top = Integer.parseInt(args[4]);
            argAt = 5;
        } else if (mode.equals("check")) {
            argAt = 6;
        } else {
            throw new IllegalArgumentException("mode must be profile or check");
        }
        List<String> programArgs = new ArrayList<>();
        programArgs.add(moduleFile.getName());
        programArgs.addAll(Arrays.asList(args).subList(argAt, args.length));

        WasmModule module = Parser.parse(Files.readAllBytes(moduleFile.toPath()));
        int functionCount = module.importSection().count(run.endive.wasm.types.ExternalType.FUNCTION)
                + module.functionSection().functionCount();
        Probe.calls = new long[functionCount];
        Probe.selected = new boolean[functionCount];
        Probe.checks = new int[functionCount];
        if (mode.equals("check")) {
            for (String n : args[4].split(",")) {
                Probe.selected[Integer.parseInt(n)] = true;
            }
            Probe.checksPerFunction = Integer.parseInt(args[5]);
        }

        // endive's generated classes, as its Cache stores them
        long t0 = System.nanoTime();
        byte[][] blob = new byte[1][];
        MachineFactoryCompiler.builder(module).withMaxFunctionsPerClass(1).withCache(new Cache() {
            @Override
            public byte[] get(String key) {
                return null;
            }

            @Override
            public void putIfAbsent(String key, byte[] value) {
                blob[0] = value;
            }
        }).compile();
        Map<String, byte[]> original = new LinkedHashMap<>();
        Manifest[] manifest = new Manifest[1];
        try (JarInputStream jar = new JarInputStream(new ByteArrayInputStream(blob[0]))) {
            manifest[0] = jar.getManifest();
            for (JarEntry e = jar.getNextJarEntry(); e != null; e = jar.getNextJarEntry()) {
                if (!e.isDirectory()) {
                    original.put(e.getName(), jar.readAllBytes());
                }
            }
        }
        File classes = new File(work, "classes");
        for (Map.Entry<String, byte[]> e : original.entrySet()) {
            File f = new File(classes, e.getKey());
            f.getParentFile().mkdirs();
            Files.write(f.toPath(), e.getValue());
        }
        byte[] instrumented = instrument(original, manifest[0]);
        say("SliceEquiv: " + original.size() + " generated entries, instrumented in "
                + (System.nanoTime() - t0) / 1_000_000 + " ms");

        // the program, on endive's JIT with the instrumented classes
        var machine = MachineFactoryCompiler.builder(module).withMaxFunctionsPerClass(1).withCache(new Cache() {
            @Override
            public byte[] get(String key) {
                return instrumented;
            }

            @Override
            public void putIfAbsent(String key, byte[] value) {
            }
        }).compile();
        WasiPreview1 wasi = WasiPreview1.builder().withOptions(WasiOptions.builder().withArguments(programArgs)
                .withStdout(System.out).withStderr(System.err).build()).build();
        Instance instance = Instance.builder(module)
                .withImportValues(ImportValues.builder()
                        .addFunction(WasiPreview1_ModuleFactory.toHostFunctions(wasi)).build())
                .withMachineFactory(machine).withStart(false).build();
        Checker checker = new Checker(instance, module, machine, programArgs, original, rtDir, work);
        Probe.checker = checker::check;
        long t1 = System.nanoTime();
        int exit = 0;
        try {
            instance.export("_start").apply();
        } catch (WasiExitException e) {
            exit = e.exitCode();
        }
        say("SliceEquiv: program exit " + exit + " after " + (System.nanoTime() - t1) / 1_000_000 + " ms");

        if (mode.equals("profile")) {
            Integer[] order = new Integer[functionCount];
            for (int i = 0; i < functionCount; i++) {
                order[i] = i;
            }
            Arrays.sort(order, (a, b) -> Long.compare(Probe.calls[b], Probe.calls[a]));
            for (int i = 0; i < top && Probe.calls[order[i]] > 0; i++) {
                say("profile func_" + order[i] + " calls=" + Probe.calls[order[i]]);
            }
            return;
        }
        say("SliceEquiv: " + passed + " checks equal (" + trapped + " of them traps on both sides), " + failures
                + " failed, " + refused + " functions refused");
        if (failures > 0) {
            throw new AssertionError(failures + " checks failed");
        }
    }

    static void say(String line) {
        System.out.println(line);
        System.out.flush();
    }

    // ---- the prologue ----

    static byte[] instrument(Map<String, byte[]> entries, Manifest manifest) throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (JarOutputStream jar = manifest != null ? new JarOutputStream(bytes, manifest)
                : new JarOutputStream(bytes)) {
            for (Map.Entry<String, byte[]> e : entries.entrySet()) {
                byte[] data = e.getValue();
                if (e.getKey().matches("run/endive/\\$gen/CompiledMachineFuncGroup_\\d+\\.class")) {
                    data = instrumentClass(data);
                }
                jar.putNextEntry(new JarEntry(e.getKey()));
                jar.write(data);
                jar.closeEntry();
            }
        }
        return bytes.toByteArray();
    }

    static byte[] instrumentClass(byte[] data) {
        ClassReader reader = new ClassReader(data);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_FRAMES) {
            @Override
            protected String getCommonSuperClass(String a, String b) {
                try {
                    return super.getCommonSuperClass(a, b);
                } catch (RuntimeException | LinkageError e) {
                    return "java/lang/Object"; // generated classes are not loadable here; none of them is merged
                }
            }
        };
        reader.accept(new ClassVisitor(Opcodes.ASM9, writer) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] exc) {
                MethodVisitor mv = super.visitMethod(access, name, desc, sig, exc);
                if ((access & Opcodes.ACC_STATIC) == 0 || !name.matches("func_\\d+")
                        || !desc.contains("Lrun/endive/runtime/Memory;Lrun/endive/runtime/Instance;)")) {
                    return mv;
                }
                int func = Integer.parseInt(name.substring(5));
                Type[] params = Type.getArgumentTypes(desc);
                return new MethodVisitor(Opcodes.ASM9, mv) {
                    @Override
                    public void visitCode() {
                        super.visitCode();
                        Label skip = new Label();
                        push(mv, func);
                        mv.visitMethodInsn(Opcodes.INVOKESTATIC, "ejt/endive/Probe", "hit", "(I)Z", false);
                        mv.visitJumpInsn(Opcodes.IFEQ, skip);
                        push(mv, func);
                        push(mv, params.length - 2);
                        mv.visitIntInsn(Opcodes.NEWARRAY, Opcodes.T_LONG);
                        int slot = 0;
                        for (int i = 0; i < params.length - 2; i++) {
                            mv.visitInsn(Opcodes.DUP);
                            push(mv, i);
                            Type t = params[i];
                            mv.visitVarInsn(t.getOpcode(Opcodes.ILOAD), slot);
                            switch (t.getSort()) {
                                case Type.INT:
                                    mv.visitInsn(Opcodes.I2L);
                                    break;
                                case Type.FLOAT:
                                    mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/Float", "floatToRawIntBits",
                                            "(F)I", false);
                                    mv.visitInsn(Opcodes.I2L);
                                    break;
                                case Type.DOUBLE:
                                    mv.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/Double",
                                            "doubleToRawLongBits", "(D)J", false);
                                    break;
                                case Type.LONG:
                                    break;
                                default:
                                    throw new IllegalStateException("parameter " + t + " of func_" + func);
                            }
                            mv.visitInsn(Opcodes.LASTORE);
                            slot += t.getSize();
                        }
                        mv.visitVarInsn(Opcodes.ALOAD, slot);
                        mv.visitVarInsn(Opcodes.ALOAD, slot + 1);
                        mv.visitMethodInsn(Opcodes.INVOKESTATIC, "ejt/endive/Probe", "check",
                                "(I[JLrun/endive/runtime/Memory;Lrun/endive/runtime/Instance;)V", false);
                        mv.visitLabel(skip);
                    }
                };
            }
        }, ClassReader.SKIP_FRAMES);
        return writer.toByteArray();
    }

    static void push(MethodVisitor mv, int value) {
        mv.visitLdcInsn(value);
    }

    // ---- the comparison ----

    static final class Outcome {
        final boolean trapped;
        final long value;
        final String detail;
        final String memory;
        final String globals;
        final int pages;

        Outcome(boolean trapped, long value, String detail, String memory, String globals, int pages) {
            this.trapped = trapped;
            this.value = value;
            this.detail = detail;
            this.memory = memory;
            this.globals = globals;
            this.pages = pages;
        }

        boolean sameAs(Outcome o) {
            return trapped == o.trapped && (trapped || value == o.value) && memory.equals(o.memory)
                    && globals.equals(o.globals) && pages == o.pages;
        }

        @Override
        public String toString() {
            return (trapped ? "trap(" + detail + ")" : "value=" + value) + " pages=" + pages + " mem="
                    + memory.substring(0, 12) + " globals=" + globals.substring(0, 12);
        }
    }

    static final class Checker {
        final Instance live;
        final WasmModule module;
        final java.util.function.Function<Instance, run.endive.runtime.Machine> machine;
        final List<String> programArgs;
        final Map<String, byte[]> original;
        final File rtDir;
        final File work;
        final Map<Integer, Object[]> slices = new HashMap<>(); // func -> {WasmModule slice, Method jvm} or {reason}
        Method interrupt;

        Checker(Instance live, WasmModule module, java.util.function.Function<Instance, run.endive.runtime.Machine>
                machine, List<String> programArgs, Map<String, byte[]> original, File rtDir, File work) {
            this.live = live;
            this.module = module;
            this.machine = machine;
            this.programArgs = programArgs;
            this.original = original;
            this.rtDir = rtDir;
            this.work = work;
        }

        /** A second instance of the program, in the live instance's state at this call; the live one is untouched. */
        final class Fork {
            final ByteArrayOutputStream output = new ByteArrayOutputStream();
            final Instance instance;

            Fork() throws Exception {
                WasiPreview1 wasi = WasiPreview1.builder().withOptions(WasiOptions.builder()
                        .withArguments(programArgs).withStdout(output).withStderr(output)
                        .withClock(java.time.Clock.fixed(java.time.Instant.EPOCH, java.time.ZoneOffset.UTC))
                        .withRandom(new java.util.Random(0)).build()).build();
                instance = Instance.builder(module)
                        .withImportValues(ImportValues.builder()
                                .addFunction(WasiPreview1_ModuleFactory.toHostFunctions(wasi)).build())
                        .withMachineFactory(machine).withStart(false).build();
                Memory from = live.memory();
                Memory to = instance.memory();
                if (to.pages() < from.pages()) {
                    to.grow(from.pages() - to.pages());
                }
                to.write(0, from.readBytes(0, from.pages() * 65536));
                for (int i = 0; i < live.globalCount(); i++) {
                    GlobalInstance g = live.global(i);
                    GlobalInstance f = instance.global(i);
                    if (f.getMutabilityType() == MutabilityType.Var) {
                        f.setValueLow(g.getValueLow());
                        f.setValueHigh(g.getValueHigh());
                    }
                }
                boolean[] memoryDropped = dropped(from);
                boolean[] instanceDropped = dropped(live);
                for (int i = 0; i < memoryDropped.length; i++) {
                    if (memoryDropped[i]) {
                        to.drop(i);
                    }
                }
                for (int i = 0; i < instanceDropped.length; i++) {
                    if (instanceDropped[i]) {
                        instance.dropDataSegment(i);
                    }
                }
            }
        }

        void check(int func, long[] args, Memory memory, Instance instance) throws Exception {
            Object[] slice = slices.get(func);
            if (slice == null) {
                slice = prepare(func);
                slices.put(func, slice);
            }
            if (slice.length == 1) {
                return; // refused
            }
            WasmModule sliceModule = (WasmModule) slice[0];
            Method jvm = (Method) slice[1];
            Class<?>[] types = jvm.getParameterTypes();

            Fork a = new Fork();
            Object[] jvmArgs = new Object[types.length];
            for (int i = 0; i < args.length; i++) {
                jvmArgs[i] = box(types[i], args[i]);
            }
            jvmArgs[types.length - 2] = a.instance.memory();
            jvmArgs[types.length - 1] = a.instance;
            Outcome onJvm;
            try {
                Object r = jvm.invoke(null, jvmArgs);
                onJvm = outcome(false, unbox(jvm.getReturnType(), r), null, a);
            } catch (InvocationTargetException e) {
                onJvm = outcome(true, 0, e.getCause().toString(), a);
            }

            Fork b = new Fork();
            // no initialization: the slice has no data or globals, and initializing would hand the imported memory
            // the slice's (empty) passive data segments
            Instance sliceInstance = Instance.builder(sliceModule).withImportValues(imports(sliceModule, b.instance))
                    .withInitialize(false)
                    .build();
            Outcome onSlice;
            try {
                long[] r = sliceInstance.export(sliceModule.exportSection().getExport(0).name()).apply(args);
                onSlice = outcome(false, r == null || r.length == 0 ? 0 : normalize(jvm.getReturnType(), r[0]), null,
                        b);
            } catch (RuntimeException | StackOverflowError e) {
                onSlice = outcome(true, 0, e.toString(), b);
            }

            boolean same = onJvm.sameAs(onSlice);
            say((same ? "equal " : "DIFF  ") + "func_" + func + " call#" + Probe.calls[func] + " args="
                    + Arrays.toString(args) + "\n      jvm   " + onJvm + "\n      slice " + onSlice);
            if (same) {
                passed++;
                if (onJvm.trapped) {
                    trapped++;
                }
            } else {
                failures++;
            }
        }

        Object[] prepare(int func) throws Exception {
            // negative control: -Dejt.control=N:M checks func_N against the slice of func_M (same signature); it
            // must report DIFF, showing the comparison can fail
            String control = System.getProperty("ejt.control", "");
            int sliced = control.startsWith(func + ":") ? Integer.parseInt(control.substring(control.indexOf(58) + 1))
                    : func;
            String gen = "run/endive/$gen/CompiledMachineFuncGroup_";
            byte[] bytes = original.get(gen + sliced + ".class");
            Class<?> liveClass = live.getMachine().getClass().getClassLoader().loadClass((gen + func).replace('/', '.'));
            Method jvm = null;
            for (Method m : liveClass.getDeclaredMethods()) {
                if (m.getName().equals("func_" + func)) {
                    jvm = m;
                }
            }
            jvm.setAccessible(true); // the generated classes are package-private
            String desc = Type.getMethodDescriptor(jvm);
            File classes = new File(work, "classes");
            MethodSlice.Result result;
            long t0 = System.nanoTime();
            try {
                result = MethodSlice.compile(bytes, "func_" + sliced, desc, name -> {
                    for (File dir : new File[] { classes, rtDir }) {
                        File f = new File(dir, name + ".class");
                        if (f.isFile()) {
                            return Files.readAllBytes(f.toPath());
                        }
                    }
                    return null;
                });
            } catch (UnsupportedInSlice e) {
                say("refused func_" + func + ": " + e.getMessage());
                refused++;
                return new Object[] { e.getMessage() };
            }
            Files.write(new File(work, "func_" + func + ".wasm").toPath(), result.wasm);
            say("slice  func_" + func + " " + desc + " -> " + result.wasm.length + " B, " + result.functions
                    + " functions, " + result.imports + " imports, " + (System.nanoTime() - t0) / 1_000_000 + " ms");
            if (interrupt == null) {
                interrupt = liveClass.getClassLoader().loadClass("run.endive.$gen.CompiledMachineShaded")
                        .getDeclaredMethod("checkInterruption");
                interrupt.setAccessible(true); // package-private too
            }
            return new Object[] { Parser.parse(result.wasm), jvm };
        }

        ImportValues imports(WasmModule sliceModule, Instance target) throws Exception {
            ImportValues.Builder imports = ImportValues.builder();
            for (int i = 0; i < sliceModule.importSection().importCount(); i++) {
                Import imp = sliceModule.importSection().getImport(i);
                if (imp instanceof FunctionImport) {
                    FunctionType type = sliceModule.typeSection().getType(((FunctionImport) imp).typeIndex());
                    imports.addFunction(new HostFunction(imp.module(), imp.name(), type, bind(imp, type, target)));
                } else {
                    imports.addMemory(new ImportMemory(imp.module(), imp.name(), target.memory()));
                }
            }
            return imports.build();
        }

        run.endive.runtime.WasmFunctionHandle bind(Import imp, FunctionType type, Instance target)
                throws Exception {
            String name = imp.name();
            if (imp.module().equals("f")) {
                int callee = Integer.parseInt(name.substring(5));
                return (inst, a) -> target.getMachine().call(callee, a);
            }
            switch (name) {
                case "interrupt":
                    return (inst, a) -> {
                        invokeStatic(interrupt);
                        return null;
                    };
                case "global_get":
                    return (inst, a) -> new long[] { target.global((int) a[0]).getValue() };
                case "global_set":
                    return (inst, a) -> {
                        target.global((int) a[1]).setValue(a[0]);
                        return null;
                    };
                default:
                    break;
            }
            if (name.startsWith("atomic.")) {
                List<ValType> params = type.params();
                Class<?>[] javaTypes = new Class<?>[params.size()];
                for (int i = 0; i < javaTypes.length; i++) {
                    javaTypes[i] = params.get(i).equals(ValType.I64) ? long.class : int.class;
                }
                Method m = Memory.class.getMethod(name.substring(7), javaTypes);
                return (inst, a) -> {
                    Object[] boxed = new Object[javaTypes.length];
                    for (int i = 0; i < boxed.length; i++) {
                        boxed[i] = javaTypes[i] == long.class ? (Object) a[i] : (Object) (int) a[i];
                    }
                    Object r;
                    try {
                        r = m.invoke(target.memory(), boxed);
                    } catch (InvocationTargetException e) {
                        throw (RuntimeException) e.getCause();
                    } catch (IllegalAccessException e) {
                        throw new IllegalStateException(e);
                    }
                    return r == null ? null : new long[] { r instanceof Integer ? (long) (int) (Integer) r
                            : (Long) r };
                };
            }
            throw new IllegalStateException("unknown slice import " + imp.module() + "." + name);
        }

        static void invokeStatic(Method m) {
            try {
                m.invoke(null);
            } catch (InvocationTargetException e) {
                throw (RuntimeException) e.getCause();
            } catch (IllegalAccessException e) {
                throw new IllegalStateException(e);
            }
        }

        // which passive data segments are dropped (endive stores PassiveDataSegment.EMPTY in their slot)
        static boolean[] dropped(Object owner) throws Exception {
            java.lang.reflect.Field f = owner.getClass().getDeclaredField("dataSegments");
            f.setAccessible(true);
            Object[] segments = (Object[]) f.get(owner);
            boolean[] out = new boolean[segments == null ? 0 : segments.length];
            for (int i = 0; i < out.length; i++) {
                out[i] = segments[i] == run.endive.wasm.types.PassiveDataSegment.EMPTY;
            }
            return out;
        }

        Outcome outcome(boolean trapped, long value, String detail, Fork fork) throws Exception {
            Memory memory = fork.instance.memory();
            int pages = memory.pages();
            MessageDigest sha = MessageDigest.getInstance("SHA-256");
            sha.update(memory.readBytes(0, pages * 65536));
            String mem = hex(sha.digest());
            sha.reset();
            for (int i = 0; i < fork.instance.globalCount(); i++) {
                GlobalInstance g = fork.instance.global(i);
                for (long v : new long[] { g.getValueLow(), g.getValueHigh() }) {
                    for (int s = 0; s < 64; s += 8) {
                        sha.update((byte) (v >>> s));
                    }
                }
            }
            sha.update(Arrays.toString(dropped(memory)).getBytes());
            sha.update(Arrays.toString(dropped(fork.instance)).getBytes());
            sha.update(fork.output.toByteArray());
            return new Outcome(trapped, value, detail, mem, hex(sha.digest()), pages);
        }

        static Object box(Class<?> type, long v) {
            if (type == int.class) {
                return (int) v;
            } else if (type == long.class) {
                return v;
            } else if (type == float.class) {
                return Float.intBitsToFloat((int) v);
            }
            return Double.longBitsToDouble(v);
        }

        static long unbox(Class<?> type, Object r) {
            if (type == int.class) {
                return (Integer) r;
            } else if (type == long.class) {
                return (Long) r;
            } else if (type == float.class) {
                return Float.floatToRawIntBits((Float) r);
            } else if (type == double.class) {
                return Double.doubleToRawLongBits((Double) r);
            }
            return 0;
        }

        static long normalize(Class<?> type, long v) {
            return type == int.class || type == float.class ? (long) (int) v : v;
        }

        static String hex(byte[] bytes) {
            StringBuilder sb = new StringBuilder();
            for (byte b : bytes) {
                sb.append(Character.forDigit((b >> 4) & 15, 16)).append(Character.forDigit(b & 15, 16));
            }
            return sb.toString();
        }
    }
}
