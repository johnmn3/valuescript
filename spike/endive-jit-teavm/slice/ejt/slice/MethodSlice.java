package ejt.slice;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.teavm.asm.ClassReader;
import org.teavm.asm.tree.ClassNode;
import org.teavm.asm.tree.MethodNode;
import org.teavm.ast.RegularMethodNode;
import org.teavm.ast.decompilation.Decompiler;
import org.teavm.backend.wasm.model.WasmModule;
import org.teavm.backend.wasm.render.WasmBinaryRenderer;
import org.teavm.backend.wasm.render.WasmBinaryStatsCollector;
import org.teavm.backend.wasm.render.WasmBinaryVersion;
import org.teavm.backend.wasm.render.WasmBinaryWriter;
import org.teavm.dependency.DependencyInfo;
import org.teavm.model.BasicBlock;
import org.teavm.model.ClassHierarchy;
import org.teavm.model.ClassHolder;
import org.teavm.model.ClassHolderSource;
import org.teavm.model.ClassReaderSource;
import org.teavm.model.ElementModifier;
import org.teavm.model.Instruction;
import org.teavm.model.MethodHolder;
import org.teavm.model.MethodReader;
import org.teavm.model.MethodReference;
import org.teavm.model.Program;
import org.teavm.model.ReferenceCache;
import org.teavm.model.instructions.GetFieldInstruction;
import org.teavm.model.instructions.IntegerConstantInstruction;
import org.teavm.model.instructions.InvokeInstruction;
import org.teavm.model.optimization.ArrayUnwrapMotion;
import org.teavm.model.optimization.ClassInitElimination;
import org.teavm.model.optimization.ConstantConditionElimination;
import org.teavm.model.optimization.GlobalValueNumbering;
import org.teavm.model.optimization.LoopInvariantMotion;
import org.teavm.model.optimization.MethodOptimization;
import org.teavm.model.optimization.MethodOptimizationContext;
import org.teavm.model.optimization.RedundantJumpElimination;
import org.teavm.model.optimization.RedundantNullCheckElimination;
import org.teavm.model.optimization.RedundantPhiElimination;
import org.teavm.model.optimization.RepeatedFieldReadElimination;
import org.teavm.model.optimization.ScalarReplacement;
import org.teavm.model.optimization.UnreachableBasicBlockElimination;
import org.teavm.model.optimization.UnusedVariableElimination;
import org.teavm.model.util.DefaultVariableCategoryProvider;
import org.teavm.model.util.RegisterAllocator;
import org.teavm.parsing.Parser;

/**
 * Track B per-method slice: TeaVM's compiler cut down to what one hot method needs, with no whole-program
 * dependency analysis and no plugins.
 *
 * <pre>
 *   class bytes --(relocated ASM, TeaVM Parser.parseMethod)--> SSA Program        one method at a time
 *               --(TeaVM's ADVANCED per-method optimizations, to a fixed point)-->
 *               --(TeaVM RegisterAllocator, Decompiler + AST Optimizer)--> structured AST
 *               --(SliceLowering: primitive subset + endive object model)--> TeaVM wasm model
 *               --(TeaVM WasmBinaryRenderer; shared memory import widened)--> .wasm
 * </pre>
 *
 * The unit is the hot method plus the static methods it calls (transitively), read from the hot class and the
 * class directories on the slice path. The subset is static methods over int/long/float/double/boolean/byte/short/
 * char: arithmetic with Java semantics, comparisons, structured control flow (if, loops, labelled break/continue,
 * switch) and static calls within the unit, plus endive's generated-code object model ({@link EndiveModel}: the
 * Memory/Instance parameters, memory accessors, globals, other generated functions as imports, traps) and the pure
 * java.lang statics in {@link JavaLang}. Anything else (other objects, fields, arrays, exceptions that can be caught,
 * virtual calls) is refused with {@link UnsupportedInSlice}: such a method stays in the tier below, it is never
 * compiled wrongly. Integer division by zero traps (the host turns the trap into ArithmeticException);
 * Integer.MIN_VALUE / -1 follows Java.
 *
 *   MethodSlice <class-file> <method-name> <descriptor> <out.wasm> [reps [class-dir...]]
 *
 * Beside <out.wasm> it writes <out.wasm>.deps: the class files the unit was read from on the class path, one path
 * per line, so a cache keyed by content can key on every input (ejt-slice.vs), not only the hot class.
 */
public final class MethodSlice {
    static long heapPeak;

    private MethodSlice() {
    }

    public static void main(String[] args) throws IOException {
        byte[] classFile = readAll(new File(args[0]));
        String name = args[1];
        String desc = args[2];
        File out = new File(args[3]);
        int reps = args.length > 4 ? Integer.parseInt(args[4]) : 1;
        List<File> path = new ArrayList<>();
        for (int i = 5; i < args.length; i++) {
            path.add(new File(args[i]));
        }
        Set<String> deps = new java.util.TreeSet<>();
        ClassPath classPath = internalName -> {
            for (File dir : path) {
                File f = new File(dir, internalName + ".class");
                if (f.isFile()) {
                    deps.add(f.getPath());
                    return readAll(f);
                }
            }
            return null;
        };
        for (int rep = 1; rep <= reps; rep++) {
            long t0 = System.nanoTime();
            Result result;
            try {
                result = compile(classFile, name, desc, classPath);
            } catch (UnsupportedInSlice e) {
                say("MethodSlice REFUSED: " + e.getMessage());
                throw e; // non-zero exit; TeaVM's C classlib has no System.exit
            }
            long ms = (System.nanoTime() - t0) / 1_000_000;
            try (OutputStream os = new FileOutputStream(out)) {
                os.write(result.wasm);
            }
            try (OutputStream os = new FileOutputStream(new File(out.getPath() + ".deps"))) {
                StringBuilder sb = new StringBuilder();
                for (String d : deps) {
                    sb.append(d).append('\n');
                }
                os.write(sb.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8));
            }
            sampleHeap();
            say("MethodSlice rep=" + rep + " ms=" + ms + " out=" + result.wasm.length + "B functions="
                    + result.functions + " imports=" + result.imports + " heapPeak=" + heapPeak + "B");
        }
    }

    /** Class bytes by internal name (a/b/C), or null when the class is not on the slice path. */
    public interface ClassPath {
        byte[] get(String internalName) throws IOException;
    }

    public static final class Result {
        public final byte[] wasm;
        public final int functions;
        public final int imports;

        Result(byte[] wasm, int functions, int imports) {
            this.wasm = wasm;
            this.functions = functions;
            this.imports = imports;
        }
    }

    public static Result compile(byte[] classFile, String hotName, String hotDesc) {
        return compile(classFile, hotName, hotDesc, internalName -> null);
    }

    public static Result compile(byte[] classFile, String hotName, String hotDesc, ClassPath classPath) {
        ReferenceCache cache = new ReferenceCache();
        Parser parser = new Parser(cache);
        Map<String, ClassNode> nodes = new HashMap<>();
        Map<String, ClassHolder> holders = new HashMap<>();
        Set<String> withStaticInit = new HashSet<>();
        String hotClass = load(classFile, nodes, holders, withStaticInit);
        UnitSource source = new UnitSource(holders);
        ClassHierarchy hierarchy = new ClassHierarchy(source);

        // the unit: the hot method and, transitively, the static methods it calls on the slice path, minus the calls
        // the lowering handles itself (EndiveModel.intrinsic) and other endive-generated functions (imports)
        Map<String, MethodHolder> unit = new LinkedHashMap<>();
        Deque<String[]> work = new ArrayDeque<>();
        work.add(new String[] { hotClass, hotName + hotDesc });
        while (!work.isEmpty()) {
            String[] item = work.poll();
            String unitKey = item[0] + "." + item[1];
            if (unit.containsKey(unitKey)) {
                continue;
            }
            ClassNode node = nodes.get(item[0]);
            if (node == null) {
                byte[] bytes;
                try {
                    bytes = classPath.get(item[0].replace('.', '/'));
                } catch (IOException e) {
                    throw new UnsupportedInSlice("cannot read class " + item[0] + ": " + e.getMessage());
                }
                if (bytes == null) {
                    throw new UnsupportedInSlice("class " + item[0] + " is not on the slice path");
                }
                load(bytes, nodes, holders, withStaticInit);
                node = nodes.get(item[0]);
            }
            MethodNode mn = null;
            for (MethodNode m : node.methods) {
                if ((m.name + m.desc).equals(item[1])) {
                    mn = m;
                }
            }
            if (mn == null) {
                throw new UnsupportedInSlice("no method " + unitKey);
            }
            MethodHolder method = parser.parseMethod(mn, node.sourceFile);
            holders.get(item[0]).addMethod(method);
            if (!method.hasModifier(ElementModifier.STATIC) || method.getProgram() == null) {
                throw new UnsupportedInSlice(method.getReference() + ": only static methods with a body");
            }
            unit.put(unitKey, method);
            // fold the endive constants, then optimize before collecting callees, so dead branches pull in nothing
            Program program = method.getProgram();
            foldEndiveConstants(program);
            optimize(method, source, hierarchy);
            for (int b = 0; b < program.basicBlockCount(); b++) {
                BasicBlock block = program.basicBlockAt(b);
                for (Instruction insn : block) {
                    if (!(insn instanceof InvokeInstruction)) {
                        continue;
                    }
                    InvokeInstruction invoke = (InvokeInstruction) insn;
                    MethodReference callee = invoke.getMethod();
                    boolean self = callee.getClassName().equals(hotClass) && callee.getName().equals(hotName)
                            && callee.getDescriptor().signatureToString().equals(hotDesc);
                    if (EndiveModel.intrinsic(callee) || (!self && EndiveModel.generatedFunction(callee))
                            || (callee.getName().equals("<init>")
                                && EndiveModel.TRAPS.contains(callee.getClassName()))) {
                        continue; // lowered in place (a trap constructor only inside a throw)
                    }
                    if (invoke.getInstance() != null) {
                        throw new UnsupportedInSlice(method.getReference() + " calls " + callee
                                + ": virtual calls leave the unit");
                    }
                    work.add(new String[] { callee.getClassName(), callee.getName()
                            + callee.getDescriptor().signatureToString() });
                }
            }
        }

        Decompiler decompiler = new Decompiler(source, Set.of(), false);
        List<RegularMethodNode> asts = new ArrayList<>();
        for (MethodHolder method : unit.values()) {
            new RegisterAllocator(new DefaultVariableCategoryProvider())
                    .allocateRegisters(method.getReference(), method.getProgram(), false);
            asts.add(decompiler.decompileRegular(method));
            sampleHeap();
        }

        SliceLowering lowering = new SliceLowering(holders.keySet(), withStaticInit);
        WasmModule module = lowering.lower(asts, unit.get(hotClass + "." + hotName + hotDesc).getReference());
        module.prepareForRendering();
        WasmBinaryWriter writer = new WasmBinaryWriter();
        new WasmBinaryRenderer(writer, WasmBinaryVersion.V_0x1, false, null, null, null, null,
                WasmBinaryStatsCollector.EMPTY).render(module);
        sampleHeap();
        byte[] wasm = module.sharedMemory ? widenSharedMemoryImport(writer.getData()) : writer.getData();
        pagesAsMemorySize(wasm);
        return new Result(wasm, asts.size(), lowering.importCount());
    }



    /**
     * endive's {@code Memory.pages()} is the current size, which wasm reads with {@code memory.size}; TeaVM 0.14.1's
     * wasm model has no memory.size expression, so SliceLowering lowers it as {@code memory.grow} by a constant 0
     * (the same value). On a shared memory a grow takes the runner's grow lock (MEASURED 2026-11-30, DESIGN §7.11:
     * the largest single cost of the linked fib), so after rendering, each {@code i32.const 0; memory.grow 0} of a
     * function body becomes {@code memory.size 0; nop; nop} — the same four bytes, so no size changes. The bodies are
     * walked instruction by instruction (the opcode subset SliceLowering emits); a body with an opcode outside it
     * is left as rendered (the grow stays: correct, only slower). Returns the number rewritten; edits wasm in place.
     */
    static int pagesAsMemorySize(byte[] wasm) {
        int[] at = { 8 };
        int rewritten = 0;
        while (at[0] < wasm.length) {
            int id = wasm[at[0]++] & 0xFF;
            int size = (int) leb(wasm, at);
            int end = at[0] + size;
            if (id == 10) {
                long count = leb(wasm, at);
                for (long f = 0; f < count; f++) {
                    int bodySize = (int) leb(wasm, at);
                    int bodyEnd = at[0] + bodySize;
                    rewritten += rewriteBody(wasm, at[0], bodyEnd);
                    at[0] = bodyEnd;
                }
            }
            at[0] = end;
        }
        return rewritten;
    }

    private static int rewriteBody(byte[] w, int from, int end) {
        int[] at = { from };
        long groups = leb(w, at);
        for (long g = 0; g < groups; g++) {
            leb(w, at);
            at[0]++;
        }
        java.util.List<Integer> sites = new java.util.ArrayList<>();
        int lastConst0 = -1;
        while (at[0] < end) {
            int here = at[0];
            int op = w[at[0]++] & 0xFF;
            boolean const0 = false;
            if (op == 0x41) {
                const0 = (w[at[0]] & 0xFF) == 0;
                leb(w, at);
            } else if (op == 0x40) {
                if ((w[at[0]] & 0xFF) != 0) {
                    return 0;
                }
                at[0]++;
                if (lastConst0 >= 0 && here == lastConst0 + 2) {
                    sites.add(lastConst0);
                }
            } else if (!skipImmediates(w, at, op)) {
                return 0; // outside the subset: leave the body as rendered
            }
            lastConst0 = const0 ? here : -1;
        }
        if (at[0] != end) {
            return 0;
        }
        for (int s : sites) {
            w[s] = 0x3f; // memory.size 0
            w[s + 1] = 0;
            w[s + 2] = 0x01; // nop
            w[s + 3] = 0x01; // nop
        }
        return sites.size();
    }

    /** the immediates of one instruction of SliceLowering's subset, skipped; false for any other opcode */
    private static boolean skipImmediates(byte[] w, int[] at, int op) {
        switch (op) {
            case 0x00: case 0x01: case 0x05: case 0x0b: case 0x0f: case 0x1a: case 0x1b: case 0xd1:
                return true;
            case 0x02: case 0x03: case 0x04: case 0x0c: case 0x0d: case 0x10: case 0x20: case 0x21: case 0x22:
            case 0x23: case 0x24: case 0x42:
                leb(w, at);
                return true;
            case 0x0e: {
                long n = leb(w, at);
                for (long k = 0; k <= n; k++) {
                    leb(w, at);
                }
                return true;
            }
            case 0x1c: {
                long n = leb(w, at);
                at[0] += (int) n;
                return true;
            }
            case 0x43: at[0] += 4; return true;
            case 0x44: at[0] += 8; return true;
            case 0x3f: at[0]++; return true;
            case 0xfc: {
                long sub = leb(w, at);
                if (sub <= 7) {
                    return true;
                }
                if (sub == 10) {
                    at[0] += 2;
                    return true;
                }
                if (sub == 11) {
                    at[0]++;
                    return true;
                }
                return false;
            }
            default:
                if (op >= 0x28 && op <= 0x3e) {
                    leb(w, at);
                    leb(w, at);
                    return true;
                }
                return op >= 0x45 && op <= 0xc4;
        }
    }

    /**
     * TeaVM 0.14.1 renders a shared memory import with its maximum equal to its minimum, which links to nothing that
     * can grow. Rewrites that import's limits to [min, 65536 pages] (the wasm32 ceiling) so it links to any shared
     * memory, re-encoding the import section's size. Everything else is copied byte for byte.
     */
    static byte[] widenSharedMemoryImport(byte[] wasm) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(wasm, 0, 8);
        int[] at = { 8 };
        while (at[0] < wasm.length) {
            int id = wasm[at[0]++] & 0xFF;
            int size = (int) leb(wasm, at);
            int start = at[0];
            byte[] payload = java.util.Arrays.copyOfRange(wasm, start, start + size);
            at[0] = start + size;
            if (id == 2) {
                payload = widenImports(payload);
            }
            out.write(id);
            writeLeb(out, payload.length);
            out.write(payload, 0, payload.length);
        }
        return out.toByteArray();
    }

    private static byte[] widenImports(byte[] payload) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        int[] at = { 0 };
        long count = leb(payload, at);
        writeLeb(out, count);
        for (long i = 0; i < count; i++) {
            int from = at[0];
            int moduleName = (int) leb(payload, at);
            at[0] += moduleName;
            int fieldName = (int) leb(payload, at);
            at[0] += fieldName;
            int kind = payload[at[0]++] & 0xFF;
            out.write(payload, from, at[0] - from);
            from = at[0];
            switch (kind) {
                case 0: // function: type index
                    leb(payload, at);
                    break;
                case 1: { // table: reftype, limits
                    at[0]++;
                    int flags = payload[at[0]++] & 0xFF;
                    leb(payload, at);
                    if ((flags & 1) != 0) {
                        leb(payload, at);
                    }
                    break;
                }
                case 2: { // memory: limits
                    int flags = payload[at[0]++] & 0xFF;
                    long min = leb(payload, at);
                    if ((flags & 1) != 0) {
                        leb(payload, at);
                    }
                    if ((flags & 2) != 0) {
                        out.write(3);
                        writeLeb(out, min);
                        writeLeb(out, 65536);
                        continue;
                    }
                    break;
                }
                case 3: // global: value type, mutability
                    at[0] += 2;
                    break;
                default:
                    throw new UnsupportedInSlice("import kind " + kind + " in the rendered module");
            }
            out.write(payload, from, at[0] - from);
        }
        out.write(payload, at[0], payload.length - at[0]);
        return out.toByteArray();
    }

    private static long leb(byte[] bytes, int[] at) {
        long result = 0;
        int shift = 0;
        while (true) {
            int b = bytes[at[0]++] & 0xFF;
            result |= (long) (b & 0x7F) << shift;
            if ((b & 0x80) == 0) {
                return result;
            }
            shift += 7;
        }
    }

    private static void writeLeb(ByteArrayOutputStream out, long value) {
        do {
            int b = (int) (value & 0x7F);
            value >>>= 7;
            out.write(value != 0 ? b | 0x80 : b);
        } while (value != 0);
    }

    private static String load(byte[] bytes, Map<String, ClassNode> nodes, Map<String, ClassHolder> holders,
            Set<String> withStaticInit) {
        ClassNode node = new ClassNode(org.teavm.parsing.AsmUtil.API_VERSION);
        new ClassReader(bytes).accept(node, 0);
        String name = node.name.replace('/', '.');
        nodes.put(name, node);
        ClassHolder cls = new ClassHolder(name);
        if (node.superName != null) {
            cls.setParent(node.superName.replace('/', '.'));
        }
        holders.put(name, cls);
        for (MethodNode m : node.methods) {
            if (m.name.equals("<clinit>")) {
                withStaticInit.add(name);
            }
        }
        return name;
    }


    // Shaded.memCopyWorkaround reads as false (see EndiveModel); the class-init check before it goes with it
    static void foldEndiveConstants(Program program) {
        for (int b = 0; b < program.basicBlockCount(); b++) {
            for (Instruction insn : program.basicBlockAt(b)) {
                if (insn instanceof GetFieldInstruction) {
                    GetFieldInstruction get = (GetFieldInstruction) insn;
                    if (get.getInstance() == null && get.getField().getClassName().equals(EndiveModel.SHADED)
                            && get.getField().getFieldName().equals(EndiveModel.MEM_COPY_WORKAROUND)) {
                        IntegerConstantInstruction zero = new IntegerConstantInstruction();
                        zero.setConstant(0);
                        zero.setReceiver(get.getReceiver());
                        zero.setLocation(get.getLocation());
                        get.replace(zero);
                    }
                }
            }
        }
    }

    // TeaVM.getOptimizations() at ADVANCED, minus SystemArrayCopyOptimization (a C-target pass) and with no
    // dependency info: none of these passes reads it
    static List<MethodOptimization> optimizations() {
        List<MethodOptimization> list = new ArrayList<>();
        list.add(new RedundantJumpElimination());
        list.add(new ArrayUnwrapMotion());
        list.add(new ScalarReplacement());
        list.add(new LoopInvariantMotion());
        list.add(new RepeatedFieldReadElimination());
        list.add(new GlobalValueNumbering(false));
        list.add(new RedundantNullCheckElimination());
        list.add(new ConstantConditionElimination());
        list.add(new RedundantJumpElimination());
        list.add(new UnusedVariableElimination());
        list.add(new ClassInitElimination());
        list.add(new UnreachableBasicBlockElimination());
        list.add(new UnusedVariableElimination());
        list.add(new RedundantPhiElimination());
        return list;
    }

    static void optimize(MethodHolder method, ClassHolderSource source, ClassHierarchy hierarchy) {
        Program program = method.getProgram();
        if (program.basicBlockCount() == 0) {
            return;
        }
        MethodOptimizationContext context = new MethodOptimizationContext() {
            @Override
            public MethodReader getMethod() {
                return method;
            }

            @Override
            public DependencyInfo getDependencyInfo() {
                throw new UnsupportedInSlice("the per-method slice has no whole-program dependency info");
            }

            @Override
            public ClassReaderSource getClassSource() {
                return source;
            }

            @Override
            public ClassHierarchy getHierarchy() {
                return hierarchy;
            }
        };
        boolean changed;
        do {
            changed = false;
            for (MethodOptimization optimization : optimizations()) {
                changed |= optimization.optimize(context, program);
            }
        } while (changed);
    }

    /** The unit's classes; every other class is unknown to the slice. */
    static final class UnitSource implements ClassHolderSource {
        private final Map<String, ClassHolder> classes;

        UnitSource(Map<String, ClassHolder> classes) {
            this.classes = classes;
        }

        @Override
        public ClassHolder get(String name) {
            return classes.get(name);
        }
    }

    static void sampleHeap() {
        long total = Runtime.getRuntime().totalMemory();
        if (total > heapPeak) {
            heapPeak = total;
        }
    }

    static void say(String line) {
        System.out.println(line);
        System.out.flush();
    }

    static byte[] readAll(File file) throws IOException {
        try (InputStream in = new FileInputStream(file)) {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            int n;
            while ((n = in.read(buffer)) > 0) {
                bytes.write(buffer, 0, n);
            }
            return bytes.toByteArray();
        }
    }
}
