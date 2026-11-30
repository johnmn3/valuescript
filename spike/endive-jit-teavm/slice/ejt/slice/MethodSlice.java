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
 *               --(SliceLowering: primitive subset)--> TeaVM wasm model --(TeaVM WasmBinaryRenderer)--> .wasm
 * </pre>
 *
 * The unit is the hot method plus the static methods of the same class it calls (transitively). The subset is
 * static methods over int/long/float/double/boolean/byte/short/char: arithmetic with Java semantics, comparisons,
 * structured control flow (if, loops, labelled break/continue, switch) and static calls within the unit. Anything
 * else (objects, fields, arrays, exceptions, calls out of the unit) is refused with {@link UnsupportedInSlice}: such
 * a method stays in the tier below, it is never compiled wrongly. Integer division by zero traps (the host turns
 * the trap into ArithmeticException); Integer.MIN_VALUE / -1 follows Java.
 *
 *   MethodSlice <class-file> <method-name> <descriptor> <out.wasm> [reps]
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
        for (int rep = 1; rep <= reps; rep++) {
            long t0 = System.nanoTime();
            Result result;
            try {
                result = compile(classFile, name, desc);
            } catch (UnsupportedInSlice e) {
                say("MethodSlice REFUSED: " + e.getMessage());
                throw e; // non-zero exit; TeaVM's C classlib has no System.exit
            }
            long ms = (System.nanoTime() - t0) / 1_000_000;
            try (OutputStream os = new FileOutputStream(out)) {
                os.write(result.wasm);
            }
            sampleHeap();
            say("MethodSlice rep=" + rep + " ms=" + ms + " out=" + result.wasm.length + "B functions="
                    + result.functions + " heapPeak=" + heapPeak + "B");
        }
    }

    public static final class Result {
        public final byte[] wasm;
        public final int functions;

        Result(byte[] wasm, int functions) {
            this.wasm = wasm;
            this.functions = functions;
        }
    }

    public static Result compile(byte[] classFile, String hotName, String hotDesc) {
        ClassNode node = new ClassNode(org.teavm.parsing.AsmUtil.API_VERSION);
        new ClassReader(classFile).accept(node, 0);
        String className = node.name.replace('/', '.');
        Map<String, MethodNode> byKey = new HashMap<>();
        boolean hasStaticInit = false;
        for (MethodNode m : node.methods) {
            byKey.put(m.name + m.desc, m);
            if (m.name.equals("<clinit>")) {
                hasStaticInit = true;
            }
        }

        ReferenceCache cache = new ReferenceCache();
        Parser parser = new Parser(cache);
        ClassHolder cls = new ClassHolder(className);
        if (node.superName != null) {
            cls.setParent(node.superName.replace('/', '.'));
        }
        UnitSource source = new UnitSource(cls);

        // the unit: the hot method and, transitively, the static methods of this class it calls
        Map<String, MethodHolder> unit = new LinkedHashMap<>();
        Deque<String> work = new ArrayDeque<>();
        work.add(hotName + hotDesc);
        while (!work.isEmpty()) {
            String key = work.poll();
            if (unit.containsKey(key)) {
                continue;
            }
            MethodNode mn = byKey.get(key);
            if (mn == null) {
                throw new UnsupportedInSlice("no method " + className + "." + key);
            }
            MethodHolder method = parser.parseMethod(mn, node.sourceFile);
            cls.addMethod(method);
            if (!method.hasModifier(ElementModifier.STATIC) || method.getProgram() == null) {
                throw new UnsupportedInSlice(method.getReference() + ": only static methods with a body");
            }
            unit.put(key, method);
            Program program = method.getProgram();
            for (int b = 0; b < program.basicBlockCount(); b++) {
                BasicBlock block = program.basicBlockAt(b);
                for (Instruction insn : block) {
                    if (insn instanceof InvokeInstruction) {
                        MethodReference callee = ((InvokeInstruction) insn).getMethod();
                        if (((InvokeInstruction) insn).getInstance() != null
                                || !callee.getClassName().equals(className)) {
                            throw new UnsupportedInSlice(method.getReference() + " calls " + callee
                                    + ": calls leave the unit");
                        }
                        work.add(callee.getName() + callee.getDescriptor().signatureToString());
                    }
                }
            }
        }

        ClassHierarchy hierarchy = new ClassHierarchy(source);
        Decompiler decompiler = new Decompiler(source, Set.of(), false);
        List<RegularMethodNode> asts = new ArrayList<>();
        for (MethodHolder method : unit.values()) {
            optimize(method, source, hierarchy);
            new RegisterAllocator(new DefaultVariableCategoryProvider())
                    .allocateRegisters(method.getReference(), method.getProgram(), false);
            asts.add(decompiler.decompileRegular(method));
            sampleHeap();
        }

        WasmModule module = new SliceLowering(className, hasStaticInit).lower(asts,
                unit.get(hotName + hotDesc).getReference());
        module.prepareForRendering();
        WasmBinaryWriter writer = new WasmBinaryWriter();
        new WasmBinaryRenderer(writer, WasmBinaryVersion.V_0x1, false, null, null, null, null,
                WasmBinaryStatsCollector.EMPTY).render(module);
        sampleHeap();
        return new Result(writer.getData(), asts.size());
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

    /** The unit's single class; every other class is unknown to the slice. */
    static final class UnitSource implements ClassHolderSource {
        private final ClassHolder cls;

        UnitSource(ClassHolder cls) {
            this.cls = cls;
        }

        @Override
        public ClassHolder get(String name) {
            return cls.getName().equals(name) ? cls : null;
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
