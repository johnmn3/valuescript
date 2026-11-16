package org.teavm.backend.wasm.generate;

import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmLocal;
import org.teavm.backend.wasm.model.WasmModule;
import org.teavm.backend.wasm.model.WasmType;
import org.teavm.backend.wasm.model.expression.WasmArrayCopy;
import org.teavm.backend.wasm.model.expression.WasmArrayGet;
import org.teavm.backend.wasm.model.expression.WasmArrayLength;
import org.teavm.backend.wasm.model.expression.WasmArrayNewDefault;
import org.teavm.backend.wasm.model.expression.WasmArrayNewFixed;
import org.teavm.backend.wasm.model.expression.WasmArraySet;
import org.teavm.backend.wasm.model.expression.WasmBlock;
import org.teavm.backend.wasm.model.expression.WasmBranch;
import org.teavm.backend.wasm.model.expression.WasmBreak;
import org.teavm.backend.wasm.model.expression.WasmCall;
import org.teavm.backend.wasm.model.expression.WasmCallReference;
import org.teavm.backend.wasm.model.expression.WasmCast;
import org.teavm.backend.wasm.model.expression.WasmCastBranch;
import org.teavm.backend.wasm.model.expression.WasmConditional;
import org.teavm.backend.wasm.model.expression.WasmConversion;
import org.teavm.backend.wasm.model.expression.WasmDefaultExpressionVisitor;
import org.teavm.backend.wasm.model.expression.WasmDrop;
import org.teavm.backend.wasm.model.expression.WasmExpression;
import org.teavm.backend.wasm.model.expression.WasmExternConversion;
import org.teavm.backend.wasm.model.expression.WasmFill;
import org.teavm.backend.wasm.model.expression.WasmCopy;
import org.teavm.backend.wasm.model.expression.WasmFloat32Constant;
import org.teavm.backend.wasm.model.expression.WasmFloat64Constant;
import org.teavm.backend.wasm.model.expression.WasmFloatBinary;
import org.teavm.backend.wasm.model.expression.WasmFloatUnary;
import org.teavm.backend.wasm.model.expression.WasmFunctionReference;
import org.teavm.backend.wasm.model.expression.WasmGetGlobal;
import org.teavm.backend.wasm.model.expression.WasmGetLocal;
import org.teavm.backend.wasm.model.expression.WasmIndirectCall;
import org.teavm.backend.wasm.model.expression.WasmInt31Get;
import org.teavm.backend.wasm.model.expression.WasmInt31Reference;
import org.teavm.backend.wasm.model.expression.WasmInt32Constant;
import org.teavm.backend.wasm.model.expression.WasmInt64Constant;
import org.teavm.backend.wasm.model.expression.WasmIntBinary;
import org.teavm.backend.wasm.model.expression.WasmIntUnary;
import org.teavm.backend.wasm.model.expression.WasmIsNull;
import org.teavm.backend.wasm.model.expression.WasmLoadFloat32;
import org.teavm.backend.wasm.model.expression.WasmLoadFloat64;
import org.teavm.backend.wasm.model.expression.WasmLoadInt32;
import org.teavm.backend.wasm.model.expression.WasmLoadInt64;
import org.teavm.backend.wasm.model.expression.WasmMemoryGrow;
import org.teavm.backend.wasm.model.expression.WasmNullBranch;
import org.teavm.backend.wasm.model.expression.WasmNullConstant;
import org.teavm.backend.wasm.model.expression.WasmPop;
import org.teavm.backend.wasm.model.expression.WasmPush;
import org.teavm.backend.wasm.model.expression.WasmReferencesEqual;
import org.teavm.backend.wasm.model.expression.WasmReturn;
import org.teavm.backend.wasm.model.expression.WasmSetGlobal;
import org.teavm.backend.wasm.model.expression.WasmSetLocal;
import org.teavm.backend.wasm.model.expression.WasmStoreFloat32;
import org.teavm.backend.wasm.model.expression.WasmStoreFloat64;
import org.teavm.backend.wasm.model.expression.WasmStoreInt32;
import org.teavm.backend.wasm.model.expression.WasmStoreInt64;
import org.teavm.backend.wasm.model.expression.WasmStructGet;
import org.teavm.backend.wasm.model.expression.WasmStructNew;
import org.teavm.backend.wasm.model.expression.WasmStructNewDefault;
import org.teavm.backend.wasm.model.expression.WasmStructSet;
import org.teavm.backend.wasm.model.expression.WasmSwitch;
import org.teavm.backend.wasm.model.expression.WasmTest;
import org.teavm.backend.wasm.model.expression.WasmThrow;
import org.teavm.backend.wasm.model.expression.WasmTry;
import org.teavm.backend.wasm.model.expression.WasmUnreachable;

/**
 * Merge functions whose type, locals, and body are structurally identical.
 * The 8.5 MB late mini has ~50k extra copies of already-identical bodies
 * (median ~36 B). Each kept its own cranelift CompiledFunction at compile
 * time; collapsing them is backend-neutral and cuts the emit/serialize
 * working set that dominates wasmtime peak RSS on the 24 MB / 325k-function
 * domain. Call sites, {@code ref.func}, the function table, and the start
 * function are retargeted. Two exported names cannot share one
 * {@link WasmFunction} in this model, so a group keeps every distinct
 * export and only folds the unexported copies into one of them.
 */
public final class WasmFunctionDedup {
    private WasmFunctionDedup() {
    }

    public static int dedup(WasmModule module) {
        if (!Boolean.parseBoolean(System.getProperty("teavm.wasm.dedupFunctions", "true"))) {
            return 0;
        }
        int total = 0;
        int pass;
        int passes = 0;
        do {
            pass = dedupOnce(module);
            total += pass;
            passes++;
        } while (pass > 0 && passes < 8);
        System.out.println("DEDUP: removed=" + total + " kept=" + module.functions.size()
                + " passes=" + passes);
        return total;
    }

    private static int dedupOnce(WasmModule module) {
        var groups = new LinkedHashMap<Fingerprint, List<WasmFunction>>();
        for (var function : module.functions) {
            if (function.getImportName() != null) {
                continue;
            }
            groups.computeIfAbsent(fingerprint(function), k -> new ArrayList<>()).add(function);
        }
        var canon = new IdentityHashMap<WasmFunction, WasmFunction>();
        var dropped = 0;
        for (var members : groups.values()) {
            if (members.size() == 1) {
                continue;
            }
            var exported = new ArrayList<WasmFunction>();
            var rest = new ArrayList<WasmFunction>();
            for (var function : members) {
                if (function.getExportName() != null) {
                    exported.add(function);
                } else {
                    rest.add(function);
                }
            }
            if (exported.isEmpty()) {
                var keep = pickCanonical(rest);
                for (var function : rest) {
                    if (function != keep) {
                        canon.put(function, keep);
                        dropped++;
                    }
                }
            } else {
                var keep = exported.get(0);
                for (var function : rest) {
                    canon.put(function, keep);
                    dropped++;
                }
                // Distinct export names stay as separate functions even when
                // the bodies match; the model has only one exportName per
                // function.
            }
        }
        if (dropped == 0) {
            return 0;
        }
        retarget(module, canon);
        if (module.getStartFunction() != null && canon.containsKey(module.getStartFunction())) {
            module.setStartFunction(canon.get(module.getStartFunction()));
        }
        var table = module.getFunctionTable();
        for (var i = 0; i < table.size(); i++) {
            var mapped = canon.get(table.get(i));
            if (mapped != null) {
                table.set(i, mapped);
            }
        }
        module.functions.removeIf(canon::containsKey);
        return dropped;
    }

    private static WasmFunction pickCanonical(List<WasmFunction> members) {
        for (var function : members) {
            if (function.isReferenced()) {
                return function;
            }
        }
        return members.get(0);
    }

    private static void retarget(WasmModule module, Map<WasmFunction, WasmFunction> canon) {
        var visitor = new WasmDefaultExpressionVisitor() {
            @Override
            public void visit(WasmCall expression) {
                var mapped = canon.get(expression.getFunction());
                if (mapped != null) {
                    expression.setFunction(mapped);
                }
                super.visit(expression);
            }

            @Override
            public void visit(WasmFunctionReference expression) {
                var mapped = canon.get(expression.getFunction());
                if (mapped != null) {
                    expression.setFunction(mapped);
                }
            }
        };
        for (var function : module.functions) {
            if (canon.containsKey(function)) {
                continue;
            }
            if (function.isReferenced()) {
                // already referenced
            }
            for (var element : function.getBody()) {
                element.acceptVisitor(visitor);
            }
        }
        // A dropped referenced function donates the flag to its canonical.
        for (var entry : canon.entrySet()) {
            if (entry.getKey().isReferenced()) {
                entry.getValue().setReferenced(true);
            }
        }
        for (var global : module.globals) {
            if (global.getInitialValue() != null) {
                global.getInitialValue().acceptVisitor(visitor);
            }
        }
    }

    private static Fingerprint fingerprint(WasmFunction function) {
        var hasher = new Hasher();
        hasher.mix(System.identityHashCode(function.getType()));
        var locals = function.getLocalVariables();
        hasher.mix(locals.size());
        var localIndex = new IdentityHashMap<WasmLocal, Integer>();
        for (var i = 0; i < locals.size(); i++) {
            localIndex.put(locals.get(i), i);
            hasher.mix(System.identityHashCode(locals.get(i).getType()));
        }
        hasher.localIndex = localIndex;
        for (var element : function.getBody()) {
            element.acceptVisitor(hasher);
        }
        return new Fingerprint(hasher.h1, hasher.h2, hasher.count);
    }

    private static final class Fingerprint {
        final long h1;
        final long h2;
        final int count;

        Fingerprint(long h1, long h2, int count) {
            this.h1 = h1;
            this.h2 = h2;
            this.count = count;
        }

        @Override
        public int hashCode() {
            return Long.hashCode(h1) * 31 + Long.hashCode(h2) * 17 + count;
        }

        @Override
        public boolean equals(Object other) {
            if (!(other instanceof Fingerprint)) {
                return false;
            }
            var that = (Fingerprint) other;
            return h1 == that.h1 && h2 == that.h2 && count == that.count;
        }
    }

    private static final class Hasher extends WasmDefaultExpressionVisitor {
        long h1 = 0x9E3779B97F4A7C15L;
        long h2 = 0xC2B2AE3D27D4EB4FL;
        int count;
        int nextBlock;
        final IdentityHashMap<WasmBlock, Integer> blocks = new IdentityHashMap<>();
        IdentityHashMap<WasmLocal, Integer> localIndex;

        void mix(long value) {
            h1 = Long.rotateLeft(h1 ^ value, 17) * 0x9E3779B97F4A7C15L;
            h2 = Long.rotateLeft(h2 + value, 13) * 0xC2B2AE3D27D4EB4FL + Long.rotateLeft(h1, 7);
            count++;
        }

        void mixObj(Object value) {
            mix(value == null ? 0 : System.identityHashCode(value));
        }

        int blockId(WasmBlock block) {
            return blocks.computeIfAbsent(block, b -> nextBlock++);
        }

        @Override
        public void visitDefault(WasmExpression expression) {
            mix(expression.getClass().getName().hashCode());
            super.visitDefault(expression);
        }

        @Override
        public void visit(WasmBlock expression) {
            mix(1);
            blockId(expression);
            mix(expression.isLoop() ? 1 : 0);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmBreak expression) {
            mix(2);
            mix(blockId(expression.getTarget()));
            super.visit(expression);
        }

        @Override
        public void visit(WasmBranch expression) {
            mix(3);
            mix(blockId(expression.getTarget()));
            super.visit(expression);
        }

        @Override
        public void visit(WasmNullBranch expression) {
            mix(4);
            mix(blockId(expression.getTarget()));
            super.visit(expression);
        }

        @Override
        public void visit(WasmCastBranch expression) {
            mix(5);
            mix(blockId(expression.getTarget()));
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmSwitch expression) {
            mix(6);
            mix(expression.getTargets().size());
            for (var target : expression.getTargets()) {
                mix(blockId(target));
            }
            mix(blockId(expression.getDefaultTarget()));
            super.visit(expression);
        }

        @Override
        public void visit(WasmConditional expression) {
            mix(7);
            super.visit(expression);
        }

        @Override
        public void visit(WasmReturn expression) {
            mix(8);
            super.visit(expression);
        }

        @Override
        public void visit(WasmUnreachable expression) {
            mix(9);
        }

        @Override
        public void visit(WasmInt32Constant expression) {
            mix(10);
            mix(expression.getValue());
        }

        @Override
        public void visit(WasmInt64Constant expression) {
            mix(11);
            mix(expression.getValue());
        }

        @Override
        public void visit(WasmFloat32Constant expression) {
            mix(12);
            mix(Float.floatToRawIntBits(expression.getValue()));
        }

        @Override
        public void visit(WasmFloat64Constant expression) {
            mix(13);
            mix(Double.doubleToRawLongBits(expression.getValue()));
        }

        @Override
        public void visit(WasmNullConstant expression) {
            mix(14);
            mixObj(expression.getType());
        }

        @Override
        public void visit(WasmGetLocal expression) {
            mix(15);
            var index = localIndex.get(expression.getLocal());
            mix(index == null ? -1 : index);
        }

        @Override
        public void visit(WasmSetLocal expression) {
            mix(16);
            var index = localIndex.get(expression.getLocal());
            mix(index == null ? -1 : index);
            super.visit(expression);
        }

        @Override
        public void visit(WasmGetGlobal expression) {
            mix(17);
            mixObj(expression.getGlobal());
        }

        @Override
        public void visit(WasmSetGlobal expression) {
            mix(18);
            mixObj(expression.getGlobal());
            super.visit(expression);
        }

        @Override
        public void visit(WasmIntBinary expression) {
            mix(19);
            mixObj(expression.getType());
            mixObj(expression.getOperation());
            super.visit(expression);
        }

        @Override
        public void visit(WasmFloatBinary expression) {
            mix(20);
            mixObj(expression.getType());
            mixObj(expression.getOperation());
            super.visit(expression);
        }

        @Override
        public void visit(WasmIntUnary expression) {
            mix(21);
            mixObj(expression.getType());
            mixObj(expression.getOperation());
            super.visit(expression);
        }

        @Override
        public void visit(WasmFloatUnary expression) {
            mix(22);
            mixObj(expression.getType());
            mixObj(expression.getOperation());
            super.visit(expression);
        }

        @Override
        public void visit(WasmConversion expression) {
            mix(23);
            mixObj(expression.getSourceType());
            mixObj(expression.getTargetType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmCall expression) {
            mix(24);
            mixObj(expression.getFunction());
            super.visit(expression);
        }

        @Override
        public void visit(WasmFunctionReference expression) {
            mix(25);
            mixObj(expression.getFunction());
        }

        @Override
        public void visit(WasmIndirectCall expression) {
            mix(26);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmCallReference expression) {
            mix(27);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStructGet expression) {
            mix(28);
            mixObj(expression.getType());
            mix(expression.getFieldIndex());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStructSet expression) {
            mix(29);
            mixObj(expression.getType());
            mix(expression.getFieldIndex());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStructNew expression) {
            mix(30);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStructNewDefault expression) {
            mix(31);
            mixObj(expression.getType());
        }

        @Override
        public void visit(WasmArrayGet expression) {
            mix(32);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmArraySet expression) {
            mix(33);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmArrayNewDefault expression) {
            mix(34);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmArrayNewFixed expression) {
            mix(35);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmArrayLength expression) {
            mix(36);
            super.visit(expression);
        }

        @Override
        public void visit(WasmArrayCopy expression) {
            mix(37);
            super.visit(expression);
        }

        @Override
        public void visit(WasmThrow expression) {
            mix(38);
            mixObj(expression.getTag());
            super.visit(expression);
        }

        @Override
        public void visit(WasmTry expression) {
            mix(39);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmCast expression) {
            mix(40);
            mixObj(expression.getTargetType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmTest expression) {
            mix(41);
            mixObj(expression.getTestType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmIsNull expression) {
            mix(42);
            super.visit(expression);
        }

        @Override
        public void visit(WasmReferencesEqual expression) {
            mix(43);
            super.visit(expression);
        }

        @Override
        public void visit(WasmDrop expression) {
            mix(44);
            super.visit(expression);
        }

        @Override
        public void visit(WasmLoadInt32 expression) {
            mix(45);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmLoadInt64 expression) {
            mix(46);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmLoadFloat32 expression) {
            mix(47);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmLoadFloat64 expression) {
            mix(48);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStoreInt32 expression) {
            mix(49);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStoreInt64 expression) {
            mix(50);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStoreFloat32 expression) {
            mix(51);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmStoreFloat64 expression) {
            mix(52);
            mix(expression.getOffset());
            mix(expression.getAlignment());
            super.visit(expression);
        }

        @Override
        public void visit(WasmMemoryGrow expression) {
            mix(53);
            super.visit(expression);
        }

        @Override
        public void visit(WasmFill expression) {
            mix(54);
            super.visit(expression);
        }

        @Override
        public void visit(WasmCopy expression) {
            mix(55);
            super.visit(expression);
        }

        @Override
        public void visit(WasmExternConversion expression) {
            mix(56);
            mixObj(expression.getType());
            super.visit(expression);
        }

        @Override
        public void visit(WasmInt31Reference expression) {
            mix(57);
            super.visit(expression);
        }

        @Override
        public void visit(WasmInt31Get expression) {
            mix(58);
            super.visit(expression);
        }

        @Override
        public void visit(WasmPush expression) {
            mix(59);
            super.visit(expression);
        }

        @Override
        public void visit(WasmPop expression) {
            mix(60);
        }
    }
}
