package spike.modc;

// The module compiler's C emitter (docs/chicory-selfhost/MODULES-SCOPE.md, M1): one Wasm module in, one C file out,
// against aot/vsmod.h. Endive is the front end — its parser decodes and validates the module and gives each
// function's instructions with their operands resolved — and this class is the back end: one pass per function
// over those instructions, with a type stack (each operand-stack depth is a typed C local, s<type><depth>) and a
// control stack (blocks, loops and ifs become labels and gotos; a branch copies its arity of values down to its
// target's height). Unreachable code after a branch is skipped to its block's end, as Wasm's typing allows.
//
// M1 scope: numeric ops, memory, locals and globals, structured control, calls, select/drop, data segments, the
// start function, function imports and exports. Tables, call_indirect, exceptions, atomics, SIMD and references are
// refused here, named (M2 adds them): a module this class cannot compile stays on the interpreter tier.
//
//   ModC <module.wasm> <out.c>

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;
import run.endive.wasm.types.ActiveDataSegment;
import run.endive.wasm.types.AnnotatedInstruction;
import run.endive.wasm.types.BlockType;
import run.endive.wasm.types.DataSegment;
import run.endive.wasm.types.ExternalType;
import run.endive.wasm.types.FunctionBody;
import run.endive.wasm.types.FunctionImport;
import run.endive.wasm.types.FunctionType;
import run.endive.wasm.types.Global;
import run.endive.wasm.types.Import;
import run.endive.wasm.types.Instruction;
import run.endive.wasm.types.MemoryLimits;
import run.endive.wasm.types.OpCode;
import run.endive.wasm.types.PassiveDataSegment;
import run.endive.wasm.types.ValType;

public final class ModC {
    static final class Unsupported extends RuntimeException {
        Unsupported(String what) {
            super(what);
        }
    }

    private final WasmModule m;
    private final StringBuilder out = new StringBuilder();
    private final List<FunctionImport> fimports = new ArrayList<>();

    ModC(WasmModule m) {
        this.m = m;
        for (int i = 0; i < m.importSection().importCount(); i++) {
            Import im = m.importSection().getImport(i);
            if (im.importType() == ExternalType.FUNCTION) {
                fimports.add((FunctionImport) im);
            } else {
                throw new Unsupported("import of a " + im.importType() + " (" + im.module() + "." + im.name() + ")");
            }
        }
    }

    public static void main(String[] a) throws IOException {
        long t0 = System.nanoTime();
        byte[] bytes = Files.readAllBytes(Path.of(a[0]));
        WasmModule module = Parser.parse(bytes);
        long t1 = System.nanoTime();
        String c;
        try {
            c = new ModC(module).emit();
        } catch (Unsupported e) {
            System.err.println("emit-c: not compiled: " + e.getMessage());
            System.exit(3);
            return;
        }
        long t2 = System.nanoTime();
        Files.write(Path.of(a[1]), c.getBytes(StandardCharsets.UTF_8));
        System.err.printf(
                "emit-c: %s %d B -> %s %d B; parse+validate %.1f ms, emit %.1f ms%n",
                a[0], bytes.length, a[1], c.length(), (t1 - t0) / 1e6, (t2 - t1) / 1e6);
    }

    // ---- types ----

    static char letter(ValType t) {
        if (t.equals(ValType.I32)) return 'i';
        if (t.equals(ValType.I64)) return 'l';
        if (t.equals(ValType.F32)) return 'f';
        if (t.equals(ValType.F64)) return 'd';
        throw new Unsupported("value type " + t);
    }

    static String ctype(char k) {
        switch (k) {
            case 'i': return "int32_t";
            case 'l': return "int64_t";
            case 'f': return "float";
            case 'd': return "double";
            default: throw new Unsupported("value letter " + k);
        }
    }

    static String sig(FunctionType t) {
        StringBuilder s = new StringBuilder();
        for (ValType p : t.params()) s.append(letter(p));
        s.append(':');
        for (ValType r : t.returns()) s.append(letter(r));
        return s.toString();
    }

    static String ret(FunctionType t) {
        if (t.returns().size() > 1) throw new Unsupported("a function with " + t.returns().size() + " results");
        return t.returns().isEmpty() ? "void" : ctype(letter(t.returns().get(0)));
    }

    FunctionType ftype(int funcIdx) {
        if (funcIdx < fimports.size()) return m.typeSection().getType(fimports.get(funcIdx).typeIndex());
        return m.typeSection().getType(m.functionSection().getFunctionType(funcIdx - fimports.size()));
    }

    String fname(int funcIdx) {
        return "f" + funcIdx;
    }

    // ---- the module ----

    String emit() {
        out.append("/* emitted by emit-c (spike.modc.ModC) — docs/chicory-selfhost/MODULES-SCOPE.md M1 */\n");
        out.append("#include \"vsmod.h\"\n#include <math.h>\n\n");
        prelude();
        int nf = m.functionSection().functionCount();
        // import trampolines and forward declarations
        for (int i = 0; i < fimports.size(); i++) {
            FunctionType t = ftype(i);
            out.append("#define ").append(fname(i)).append("(I, ...) ((").append(ret(t)).append(" (*)(vs_inst *");
            for (ValType p : t.params()) out.append(", ").append(ctype(letter(p)));
            out.append(")) (I)->imports[").append(i).append("])(I, ##__VA_ARGS__)\n");
        }
        for (int i = 0; i < nf; i++) {
            int idx = fimports.size() + i;
            out.append("static ").append(decl(idx)).append(";\n");
        }
        out.append('\n');
        // globals: one 64-bit slot each
        int ng = m.globalSection().globalCount();
        for (int g = 0; g < ng; g++) letter(m.globalSection().getGlobal(g).valueType()); // refuse non-numeric
        // data segments
        DataSegment[] segs = m.dataSection().dataSegments();
        for (int s = 0; s < segs.length; s++) {
            byte[] d = segs[s].data();
            out.append("static const uint8_t data").append(s).append("[").append(Math.max(d.length, 1)).append("] = {");
            for (int k = 0; k < d.length; k++) {
                if (k % 24 == 0) out.append("\n  ");
                out.append(d[k] & 0xff).append(',');
            }
            out.append("\n};\nstatic int data").append(s).append("_dropped;\n");
        }
        // bodies
        for (int i = 0; i < nf; i++) {
            int idx = fimports.size() + i;
            new Fn(idx, ftype(idx), m.codeSection().getFunctionBody(i)).emit();
        }
        // init: globals, then active data segments
        out.append("static void vsmod_init(vs_inst *I) {\n");
        for (int g = 0; g < ng; g++) {
            Global gl = m.globalSection().getGlobal(g);
            out.append("  gset_").append(letter(gl.valueType())).append("(I, ").append(g).append(", ")
                    .append(constExpr(gl.initInstructions(), letter(gl.valueType()))).append(");\n");
        }
        for (int s = 0; s < segs.length; s++) {
            if (segs[s] instanceof ActiveDataSegment) {
                ActiveDataSegment a = (ActiveDataSegment) segs[s];
                out.append("  { uint64_t o = (uint32_t) ").append(constExpr(a.offsetInstructions(), 'i'))
                        .append("; VS_CHECK(I, o, ").append(a.data().length).append("); memcpy(I->mem + o, data")
                        .append(s).append(", ").append(a.data().length).append("); data").append(s)
                        .append("_dropped = 1; }\n");
            } else if (!(segs[s] instanceof PassiveDataSegment)) {
                throw new Unsupported("data segment kind " + segs[s].getClass().getSimpleName());
            }
        }
        out.append("}\n\n");
        // start
        String start = "0";
        if (m.startSection().isPresent()) {
            int si = (int) m.startSection().get().startIndex();
            out.append("static void vsmod_start(vs_inst *I) { ").append(fname(si)).append("(I); }\n");
            start = "vsmod_start";
        }
        // imports and exports tables
        out.append("static const vsmod_import IMPORTS[] = {\n");
        for (int i = 0; i < fimports.size(); i++) {
            out.append("  {").append(cstr(fimports.get(i).module())).append(", ").append(cstr(fimports.get(i).name()))
                    .append(", \"").append(sig(ftype(i))).append("\"},\n");
        }
        out.append("  {0, 0, 0}\n};\nstatic const vsmod_export EXPORTS[] = {\n");
        int nexp = 0;
        for (int e = 0; e < m.exportSection().exportCount(); e++) {
            var ex = m.exportSection().getExport(e);
            if (ex.exportType() == ExternalType.FUNCTION) {
                out.append("  {").append(cstr(ex.name())).append(", (void *) ").append(fname(ex.index()))
                        .append(", \"").append(sig(ftype(ex.index()))).append("\"},\n");
                nexp++;
            }
        }
        out.append("  {0, 0, 0}\n};\n");
        int hasMem = 0;
        int memInit = 0;
        int memMax = 65536;
        int shared = 0;
        if (m.memorySection().isPresent() && m.memorySection().get().memoryCount() > 0) {
            MemoryLimits lim = m.memorySection().get().getMemory(0).limits();
            hasMem = 1;
            memInit = lim.initialPages();
            memMax = lim.maximumPages();
            shared = lim.shared() ? 1 : 0;
        }
        out.append("static const vsmod_desc DESC = {VSMOD_ABI, ").append(fimports.size()).append(", IMPORTS, ")
                .append(nexp).append(", EXPORTS, ").append(hasMem).append(", ").append(memInit).append("u, ")
                .append(memMax).append("u, ").append(shared).append(", ").append(ng).append(", vsmod_init, ")
                .append(start).append("};\n");
        out.append("__attribute__((visibility(\"default\"))) const vsmod_desc *vsmod_describe(void) { return &DESC; }\n");
        return out.toString();
    }

    String decl(int idx) {
        FunctionType t = ftype(idx);
        StringBuilder s = new StringBuilder(ret(t)).append(' ').append(fname(idx)).append("(vs_inst *I");
        for (int p = 0; p < t.params().size(); p++) s.append(", ").append(ctype(letter(t.params().get(p)))).append(" l").append(p);
        return s.append(')').toString();
    }

    static String cstr(String s) {
        StringBuilder b = new StringBuilder("\"");
        for (byte x : s.getBytes(StandardCharsets.UTF_8)) {
            int c = x & 0xff;
            if (c == '"' || c == '\\') b.append('\\').append((char) c);
            else if (c >= 32 && c < 127) b.append((char) c);
            else b.append(String.format("\\%03o", c));
        }
        return b.append('"').toString();
    }

    String constExpr(List<Instruction> ins, char k) {
        if (ins.size() < 1) throw new Unsupported("empty constant expression");
        Instruction i = ins.get(0);
        switch (i.opcode()) {
            case I32_CONST: return lit('i', i.operand(0));
            case I64_CONST: return lit('l', i.operand(0));
            case F32_CONST: return lit('f', i.operand(0));
            case F64_CONST: return lit('d', i.operand(0));
            case GLOBAL_GET: return "gget_" + k + "(I, " + i.operand(0) + ")";
            default: throw new Unsupported("constant expression " + i.opcode());
        }
    }

    static String lit(char k, long bits) {
        switch (k) {
            case 'i': return "((int32_t) 0x" + Integer.toHexString((int) bits) + "u)";
            case 'l': return "((int64_t) 0x" + Long.toHexString(bits) + "ull)";
            case 'f': return "f32_bits(0x" + Integer.toHexString((int) bits) + "u)";
            case 'd': return "f64_bits(0x" + Long.toHexString(bits) + "ull)";
            default: throw new Unsupported("literal " + k);
        }
    }

    // ---- one function ----

    final class Fn {
        final int idx;
        final FunctionType type;
        final FunctionBody body;
        final List<Character> locals = new ArrayList<>();
        final List<Character> stack = new ArrayList<>();
        final List<Ctrl> ctrls = new ArrayList<>();
        final StringBuilder code = new StringBuilder();
        final int[][] maxSlot = new int[1][4];
        int labels;

        Fn(int idx, FunctionType type, FunctionBody body) {
            this.idx = idx;
            this.type = type;
            this.body = body;
            for (ValType p : type.params()) locals.add(letter(p));
            for (ValType l : body.localTypes()) locals.add(letter(l));
        }

        final class Ctrl {
            final String kind; // func, block, loop, if
            final int height;
            final List<Character> params;
            final List<Character> results;
            final String endLabel;
            final String loopLabel;
            String elseLabel;
            boolean unreachable;
            boolean sawElse;

            Ctrl(String kind, int height, List<Character> params, List<Character> results) {
                this.kind = kind;
                this.height = height;
                this.params = params;
                this.results = results;
                this.endLabel = "L" + (labels++);
                this.loopLabel = kind.equals("loop") ? "L" + (labels++) : null;
            }

            List<Character> branchTypes() {
                return kind.equals("loop") ? params : results;
            }

            String branchLabel() {
                return kind.equals("loop") ? loopLabel : endLabel;
            }
        }

        String slot(int depth, char k) {
            int ki = "ilfd".indexOf(k);
            if (depth + 1 > maxSlot[0][ki]) maxSlot[0][ki] = depth + 1;
            return "s" + k + depth;
        }

        String top(int fromTop) { // 0 = top
            int d = stack.size() - 1 - fromTop;
            return slot(d, stack.get(d));
        }

        String push(char k) {
            stack.add(k);
            return slot(stack.size() - 1, k);
        }

        char pop() {
            return stack.remove(stack.size() - 1);
        }

        void line(String s) {
            code.append("  ").append(s).append('\n');
        }

        Ctrl cur() {
            return ctrls.get(ctrls.size() - 1);
        }

        List<Character> letters(List<ValType> ts) {
            List<Character> r = new ArrayList<>();
            for (ValType t : ts) r.add(letter(t));
            return r;
        }

        List<Character>[] blockSig(long bt) {
            @SuppressWarnings("unchecked")
            List<Character>[] r = new List[] {new ArrayList<Character>(), new ArrayList<Character>()};
            if (BlockType.isEmpty(bt)) return r;
            if (BlockType.isValueType(bt)) {
                r[1].add(letter(ValType.builder().fromId(BlockType.valueTypeId(bt)).build()));
                return r;
            }
            FunctionType t = m.typeSection().getType((int) BlockType.typeIndex(bt));
            r[0] = letters(t.params());
            r[1] = letters(t.returns());
            return r;
        }

        // copy the top n values (types ts) down to depths base..base+n-1
        void moveDown(List<Character> ts, int base) {
            int n = ts.size();
            int from = stack.size() - n;
            if (from == base) return;
            for (int i = 0; i < n; i++) line(slot(base + i, ts.get(i)) + " = " + slot(from + i, ts.get(i)) + ";");
        }

        void branchTo(int depth) {
            Ctrl t = ctrls.get(ctrls.size() - 1 - depth);
            if (t.kind.equals("func")) {
                emitReturn();
                return;
            }
            moveDown(t.branchTypes(), t.height);
            line("goto " + t.branchLabel() + ";");
        }

        void emitReturn() {
            if (type.returns().isEmpty()) line("return;");
            else line("return " + top(0) + ";");
        }

        void unreachableNow() {
            cur().unreachable = true;
        }

        void emit() {
            ctrls.add(new Ctrl("func", 0, new ArrayList<>(), letters(type.returns())));
            for (AnnotatedInstruction in : body.instructions()) {
                step(in);
            }
            out.append("static ").append(decl(idx)).append(" {\n");
            for (int l = type.params().size(); l < locals.size(); l++) {
                out.append("  ").append(ctype(locals.get(l))).append(" l").append(l).append(" = 0;\n");
            }
            for (int ki = 0; ki < 4; ki++) {
                char k = "ilfd".charAt(ki);
                for (int d = 0; d < maxSlot[0][ki]; d++) {
                    out.append("  ").append(ctype(k)).append(" s").append(k).append(d).append(";\n");
                }
            }
            out.append(code).append("}\n\n");
        }

        void step(AnnotatedInstruction in) {
            OpCode op = in.opcode();
            Ctrl c = cur();
            if (c.unreachable) { // skip to this block's end, keeping nested structure balanced
                switch (op) {
                    case BLOCK:
                    case LOOP:
                    case IF:
                        Ctrl dead = new Ctrl("block", stack.size(), new ArrayList<>(), new ArrayList<>());
                        dead.unreachable = true;
                        ctrls.add(dead);
                        return;
                    case ELSE:
                        if (!c.kind.equals("if")) return;
                        break; // the else arm is reachable again
                    case END:
                        break;
                    default:
                        return;
                }
            }
            switch (op) {
                case NOP: return;
                case UNREACHABLE:
                    line("vs_trap(I, \"unreachable\");");
                    unreachableNow();
                    return;
                case BLOCK:
                case LOOP:
                case IF: {
                    List<Character>[] s = blockSig(in.operand(0));
                    String cond = null;
                    if (op == OpCode.IF) {
                        cond = top(0);
                        pop();
                    }
                    Ctrl b = new Ctrl(op == OpCode.BLOCK ? "block" : op == OpCode.LOOP ? "loop" : "if",
                            stack.size() - s[0].size(), s[0], s[1]);
                    ctrls.add(b);
                    if (op == OpCode.LOOP) line(b.loopLabel + ": ;");
                    if (op == OpCode.IF) {
                        b.elseLabel = "L" + (labels++);
                        line("if (!" + cond + ") goto " + b.elseLabel + ";");
                    }
                    return;
                }
                case ELSE: {
                    Ctrl b = cur();
                    if (!b.unreachable) line("goto " + b.endLabel + ";");
                    line(b.elseLabel + ": ;");
                    b.sawElse = true;
                    b.unreachable = false;
                    while (stack.size() > b.height) pop();
                    stack.addAll(b.params);
                    return;
                }
                case END: {
                    Ctrl b = ctrls.remove(ctrls.size() - 1);
                    if (b.kind.equals("if") && !b.sawElse) line(b.elseLabel + ": ;");
                    while (stack.size() > b.height) pop();
                    stack.addAll(b.results);
                    if (b.kind.equals("func")) {
                        line(b.endLabel + ": ;");
                        emitReturn();
                        return;
                    }
                    line(b.endLabel + ": ;");
                    return;
                }
                case BR:
                    branchTo((int) in.operand(0));
                    unreachableNow();
                    return;
                case BR_IF: {
                    String cond = top(0);
                    pop();
                    code.append("  if (").append(cond).append(") {\n");
                    branchTo((int) in.operand(0));
                    code.append("  }\n");
                    return;
                }
                case BR_TABLE: {
                    String idxv = top(0);
                    pop();
                    long[] ops = in.operands(); // targets..., default last
                    line("switch ((uint32_t) " + idxv + ") {");
                    for (int k = 0; k < ops.length - 1; k++) {
                        line("case " + k + "u: {");
                        branchTo((int) ops[k]);
                        line("}");
                    }
                    line("default: {");
                    branchTo((int) ops[ops.length - 1]);
                    line("}");
                    line("}");
                    unreachableNow();
                    return;
                }
                case RETURN:
                    emitReturn();
                    unreachableNow();
                    return;
                case CALL: {
                    int f = (int) in.operand(0);
                    FunctionType t = ftype(f);
                    int n = t.params().size();
                    StringBuilder args = new StringBuilder();
                    for (int p = 0; p < n; p++) args.append(", ").append(top(n - 1 - p));
                    for (int p = 0; p < n; p++) pop();
                    String call = fname(f) + "(I" + args + ")";
                    if (t.returns().isEmpty()) line(call + ";");
                    else if (t.returns().size() == 1) line(push(letter(t.returns().get(0))) + " = " + call + ";");
                    else throw new Unsupported("a call with " + t.returns().size() + " results");
                    return;
                }
                case DROP:
                    pop();
                    return;
                case SELECT:
                case SELECT_T: {
                    String cond = top(0);
                    pop();
                    String b = top(0);
                    pop();
                    String a = top(0);
                    line(a + " = " + cond + " ? " + a + " : " + b + ";");
                    return;
                }
                case LOCAL_GET: {
                    int l = (int) in.operand(0);
                    line(push(locals.get(l)) + " = l" + l + ";");
                    return;
                }
                case LOCAL_SET: {
                    int l = (int) in.operand(0);
                    line("l" + l + " = " + top(0) + ";");
                    pop();
                    return;
                }
                case LOCAL_TEE: {
                    int l = (int) in.operand(0);
                    line("l" + l + " = " + top(0) + ";");
                    return;
                }
                case GLOBAL_GET: {
                    int g = (int) in.operand(0);
                    char k = letter(m.globalSection().getGlobal(g).valueType());
                    line(push(k) + " = gget_" + k + "(I, " + g + ");");
                    return;
                }
                case GLOBAL_SET: {
                    int g = (int) in.operand(0);
                    char k = letter(m.globalSection().getGlobal(g).valueType());
                    line("gset_" + k + "(I, " + g + ", " + top(0) + ");");
                    pop();
                    return;
                }
                case I32_CONST: line(push('i') + " = " + lit('i', in.operand(0)) + ";"); return;
                case I64_CONST: line(push('l') + " = " + lit('l', in.operand(0)) + ";"); return;
                case F32_CONST: line(push('f') + " = " + lit('f', in.operand(0)) + ";"); return;
                case F64_CONST: line(push('d') + " = " + lit('d', in.operand(0)) + ";"); return;
                case MEMORY_SIZE: line(push('i') + " = (int32_t) I->mem_pages;"); return;
                case MEMORY_GROW: line(top(0) + " = vs_memory_grow(I, (uint32_t) " + top(0) + ");"); return;
                case MEMORY_FILL: {
                    String n = top(0), v = top(1), d = top(2);
                    pop(); pop(); pop();
                    line("VS_CHECK(I, (uint32_t) " + d + ", (uint32_t) " + n + "); memset(I->mem + (uint32_t) " + d
                            + ", (int) " + v + ", (uint32_t) " + n + ");");
                    return;
                }
                case MEMORY_COPY: {
                    String n = top(0), s = top(1), d = top(2);
                    pop(); pop(); pop();
                    line("VS_CHECK(I, (uint32_t) " + s + ", (uint32_t) " + n + "); VS_CHECK(I, (uint32_t) " + d
                            + ", (uint32_t) " + n + "); memmove(I->mem + (uint32_t) " + d + ", I->mem + (uint32_t) "
                            + s + ", (uint32_t) " + n + ");");
                    return;
                }
                case MEMORY_INIT: {
                    int seg = (int) in.operand(0);
                    String n = top(0), s = top(1), d = top(2);
                    pop(); pop(); pop();
                    int len = m.dataSection().getDataSegment(seg).data().length;
                    line("{ uint32_t sl = data" + seg + "_dropped ? 0u : " + len + "u; if ((uint64_t)(uint32_t) " + s
                            + " + (uint32_t) " + n + " > sl) vs_trap(I, \"out of bounds memory access\"); VS_CHECK(I, "
                            + "(uint32_t) " + d + ", (uint32_t) " + n + "); memcpy(I->mem + (uint32_t) " + d
                            + ", data" + seg + " + (uint32_t) " + s + ", (uint32_t) " + n + "); }");
                    return;
                }
                case DATA_DROP:
                    line("data" + in.operand(0) + "_dropped = 1;");
                    return;
                default:
                    if (load(op, in) || store(op, in) || numeric(op)) return;
                    throw new Unsupported("opcode " + op + " in function " + idx);
            }
        }

        boolean load(OpCode op, AnnotatedInstruction in) {
            String fn;
            char k;
            switch (op) {
                case I32_LOAD: fn = "ld_i32"; k = 'i'; break;
                case I64_LOAD: fn = "ld_i64"; k = 'l'; break;
                case F32_LOAD: fn = "ld_f32"; k = 'f'; break;
                case F64_LOAD: fn = "ld_f64"; k = 'd'; break;
                case I32_LOAD8_S: fn = "ld_i32_8s"; k = 'i'; break;
                case I32_LOAD8_U: fn = "ld_i32_8u"; k = 'i'; break;
                case I32_LOAD16_S: fn = "ld_i32_16s"; k = 'i'; break;
                case I32_LOAD16_U: fn = "ld_i32_16u"; k = 'i'; break;
                case I64_LOAD8_S: fn = "ld_i64_8s"; k = 'l'; break;
                case I64_LOAD8_U: fn = "ld_i64_8u"; k = 'l'; break;
                case I64_LOAD16_S: fn = "ld_i64_16s"; k = 'l'; break;
                case I64_LOAD16_U: fn = "ld_i64_16u"; k = 'l'; break;
                case I64_LOAD32_S: fn = "ld_i64_32s"; k = 'l'; break;
                case I64_LOAD32_U: fn = "ld_i64_32u"; k = 'l'; break;
                default: return false;
            }
            String a = top(0);
            pop();
            line(push(k) + " = " + fn + "(I, (uint32_t) " + a + ", " + Long.toUnsignedString(in.operand(1)) + "u);");
            return true;
        }

        boolean store(OpCode op, AnnotatedInstruction in) {
            String fn;
            switch (op) {
                case I32_STORE: fn = "st_i32"; break;
                case I64_STORE: fn = "st_i64"; break;
                case F32_STORE: fn = "st_f32"; break;
                case F64_STORE: fn = "st_f64"; break;
                case I32_STORE8: fn = "st_i32_8"; break;
                case I32_STORE16: fn = "st_i32_16"; break;
                case I64_STORE8: fn = "st_i64_8"; break;
                case I64_STORE16: fn = "st_i64_16"; break;
                case I64_STORE32: fn = "st_i64_32"; break;
                default: return false;
            }
            String v = top(0), a = top(1);
            pop();
            pop();
            line(fn + "(I, (uint32_t) " + a + ", " + Long.toUnsignedString(in.operand(1)) + "u, " + v + ");");
            return true;
        }

        // numeric ops: name -> (operand letters, result letter, C expression over a/b)
        boolean numeric(OpCode op) {
            String[] r = NUM.get(op);
            if (r == null) return false;
            String in = r[0];
            char res = r[1].charAt(0);
            String expr = r[2];
            if (in.length() == 1) {
                String a = top(0);
                pop();
                line(push(res) + " = " + expr.replace("$a", a) + ";");
            } else {
                String b = top(0), a = top(1);
                pop();
                pop();
                line(push(res) + " = " + expr.replace("$a", a).replace("$b", b) + ";");
            }
            return true;
        }
    }

    static final java.util.EnumMap<OpCode, String[]> NUM = new java.util.EnumMap<>(OpCode.class);

    static void num(OpCode op, String in, String res, String expr) {
        NUM.put(op, new String[] {in, res, expr});
    }

    static {
        String[][] cmp = {{"EQ", "=="}, {"NE", "!="}};
        // i32
        num(OpCode.I32_EQZ, "i", "i", "($a == 0)");
        num(OpCode.I32_EQ, "ii", "i", "($a == $b)");
        num(OpCode.I32_NE, "ii", "i", "($a != $b)");
        num(OpCode.I32_LT_S, "ii", "i", "($a < $b)");
        num(OpCode.I32_LT_U, "ii", "i", "((uint32_t) $a < (uint32_t) $b)");
        num(OpCode.I32_GT_S, "ii", "i", "($a > $b)");
        num(OpCode.I32_GT_U, "ii", "i", "((uint32_t) $a > (uint32_t) $b)");
        num(OpCode.I32_LE_S, "ii", "i", "($a <= $b)");
        num(OpCode.I32_LE_U, "ii", "i", "((uint32_t) $a <= (uint32_t) $b)");
        num(OpCode.I32_GE_S, "ii", "i", "($a >= $b)");
        num(OpCode.I32_GE_U, "ii", "i", "((uint32_t) $a >= (uint32_t) $b)");
        num(OpCode.I32_CLZ, "i", "i", "i32_clz($a)");
        num(OpCode.I32_CTZ, "i", "i", "i32_ctz($a)");
        num(OpCode.I32_POPCNT, "i", "i", "__builtin_popcount((uint32_t) $a)");
        num(OpCode.I32_ADD, "ii", "i", "(int32_t) ((uint32_t) $a + (uint32_t) $b)");
        num(OpCode.I32_SUB, "ii", "i", "(int32_t) ((uint32_t) $a - (uint32_t) $b)");
        num(OpCode.I32_MUL, "ii", "i", "(int32_t) ((uint32_t) $a * (uint32_t) $b)");
        num(OpCode.I32_DIV_S, "ii", "i", "i32_div_s(I, $a, $b)");
        num(OpCode.I32_DIV_U, "ii", "i", "i32_div_u(I, $a, $b)");
        num(OpCode.I32_REM_S, "ii", "i", "i32_rem_s(I, $a, $b)");
        num(OpCode.I32_REM_U, "ii", "i", "i32_rem_u(I, $a, $b)");
        num(OpCode.I32_AND, "ii", "i", "($a & $b)");
        num(OpCode.I32_OR, "ii", "i", "($a | $b)");
        num(OpCode.I32_XOR, "ii", "i", "($a ^ $b)");
        num(OpCode.I32_SHL, "ii", "i", "(int32_t) ((uint32_t) $a << ((uint32_t) $b & 31))");
        num(OpCode.I32_SHR_S, "ii", "i", "($a >> ((uint32_t) $b & 31))");
        num(OpCode.I32_SHR_U, "ii", "i", "(int32_t) ((uint32_t) $a >> ((uint32_t) $b & 31))");
        num(OpCode.I32_ROTL, "ii", "i", "i32_rotl($a, $b)");
        num(OpCode.I32_ROTR, "ii", "i", "i32_rotr($a, $b)");
        // i64
        num(OpCode.I64_EQZ, "l", "i", "($a == 0)");
        num(OpCode.I64_EQ, "ll", "i", "($a == $b)");
        num(OpCode.I64_NE, "ll", "i", "($a != $b)");
        num(OpCode.I64_LT_S, "ll", "i", "($a < $b)");
        num(OpCode.I64_LT_U, "ll", "i", "((uint64_t) $a < (uint64_t) $b)");
        num(OpCode.I64_GT_S, "ll", "i", "($a > $b)");
        num(OpCode.I64_GT_U, "ll", "i", "((uint64_t) $a > (uint64_t) $b)");
        num(OpCode.I64_LE_S, "ll", "i", "($a <= $b)");
        num(OpCode.I64_LE_U, "ll", "i", "((uint64_t) $a <= (uint64_t) $b)");
        num(OpCode.I64_GE_S, "ll", "i", "($a >= $b)");
        num(OpCode.I64_GE_U, "ll", "i", "((uint64_t) $a >= (uint64_t) $b)");
        num(OpCode.I64_CLZ, "l", "l", "i64_clz($a)");
        num(OpCode.I64_CTZ, "l", "l", "i64_ctz($a)");
        num(OpCode.I64_POPCNT, "l", "l", "(int64_t) __builtin_popcountll((uint64_t) $a)");
        num(OpCode.I64_ADD, "ll", "l", "(int64_t) ((uint64_t) $a + (uint64_t) $b)");
        num(OpCode.I64_SUB, "ll", "l", "(int64_t) ((uint64_t) $a - (uint64_t) $b)");
        num(OpCode.I64_MUL, "ll", "l", "(int64_t) ((uint64_t) $a * (uint64_t) $b)");
        num(OpCode.I64_DIV_S, "ll", "l", "i64_div_s(I, $a, $b)");
        num(OpCode.I64_DIV_U, "ll", "l", "i64_div_u(I, $a, $b)");
        num(OpCode.I64_REM_S, "ll", "l", "i64_rem_s(I, $a, $b)");
        num(OpCode.I64_REM_U, "ll", "l", "i64_rem_u(I, $a, $b)");
        num(OpCode.I64_AND, "ll", "l", "($a & $b)");
        num(OpCode.I64_OR, "ll", "l", "($a | $b)");
        num(OpCode.I64_XOR, "ll", "l", "($a ^ $b)");
        num(OpCode.I64_SHL, "ll", "l", "(int64_t) ((uint64_t) $a << ((uint64_t) $b & 63))");
        num(OpCode.I64_SHR_S, "ll", "l", "($a >> ((uint64_t) $b & 63))");
        num(OpCode.I64_SHR_U, "ll", "l", "(int64_t) ((uint64_t) $a >> ((uint64_t) $b & 63))");
        num(OpCode.I64_ROTL, "ll", "l", "i64_rotl($a, $b)");
        num(OpCode.I64_ROTR, "ll", "l", "i64_rotr($a, $b)");
        // floats
        for (String[] w : new String[][] {{"F32", "f", "f"}, {"F64", "d", ""}}) {
            String P = w[0];
            String k = w[1];
            String sfx = w[2];
            for (String[] c : cmp) num(OpCode.valueOf(P + "_" + c[0]), k + k, "i", "($a " + c[1] + " $b)");
            num(OpCode.valueOf(P + "_LT"), k + k, "i", "($a < $b)");
            num(OpCode.valueOf(P + "_GT"), k + k, "i", "($a > $b)");
            num(OpCode.valueOf(P + "_LE"), k + k, "i", "($a <= $b)");
            num(OpCode.valueOf(P + "_GE"), k + k, "i", "($a >= $b)");
            num(OpCode.valueOf(P + "_ABS"), k, k, "fabs" + sfx + "($a)");
            num(OpCode.valueOf(P + "_NEG"), k, k, "(-$a)");
            num(OpCode.valueOf(P + "_CEIL"), k, k, "ceil" + sfx + "($a)");
            num(OpCode.valueOf(P + "_FLOOR"), k, k, "floor" + sfx + "($a)");
            num(OpCode.valueOf(P + "_TRUNC"), k, k, "trunc" + sfx + "($a)");
            num(OpCode.valueOf(P + "_NEAREST"), k, k, "nearbyint" + sfx + "($a)");
            num(OpCode.valueOf(P + "_SQRT"), k, k, "sqrt" + sfx + "($a)");
            num(OpCode.valueOf(P + "_ADD"), k + k, k, "($a + $b)");
            num(OpCode.valueOf(P + "_SUB"), k + k, k, "($a - $b)");
            num(OpCode.valueOf(P + "_MUL"), k + k, k, "($a * $b)");
            num(OpCode.valueOf(P + "_DIV"), k + k, k, "($a / $b)");
            num(OpCode.valueOf(P + "_MIN"), k + k, k, (k.equals("f") ? "f32" : "f64") + "_min($a, $b)");
            num(OpCode.valueOf(P + "_MAX"), k + k, k, (k.equals("f") ? "f32" : "f64") + "_max($a, $b)");
            num(OpCode.valueOf(P + "_COPYSIGN"), k + k, k, "copysign" + sfx + "($a, $b)");
        }
        // conversions
        num(OpCode.I32_WRAP_I64, "l", "i", "(int32_t) (uint32_t) (uint64_t) $a");
        num(OpCode.I64_EXTEND_I32_S, "i", "l", "(int64_t) $a");
        num(OpCode.I64_EXTEND_I32_U, "i", "l", "(int64_t) (uint32_t) $a");
        num(OpCode.I32_EXTEND_8_S, "i", "i", "(int32_t) (int8_t) $a");
        num(OpCode.I32_EXTEND_16_S, "i", "i", "(int32_t) (int16_t) $a");
        num(OpCode.I64_EXTEND_8_S, "l", "l", "(int64_t) (int8_t) $a");
        num(OpCode.I64_EXTEND_16_S, "l", "l", "(int64_t) (int16_t) $a");
        num(OpCode.I64_EXTEND_32_S, "l", "l", "(int64_t) (int32_t) $a");
        for (String t : new String[] {"I32", "I64"}) {
            String rk = t.equals("I32") ? "i" : "l";
            String rl = t.toLowerCase();
            for (String f : new String[] {"F32", "F64"}) {
                String fk = f.equals("F32") ? "f" : "d";
                String fl = f.toLowerCase();
                for (String sg : new String[] {"S", "U"}) {
                    String s = sg.toLowerCase();
                    num(OpCode.valueOf(t + "_TRUNC_" + f + "_" + sg), fk, rk, rl + "_trunc_" + fl + "_" + s + "(I, $a)");
                    num(OpCode.valueOf(t + "_TRUNC_SAT_" + f + "_" + sg), fk, rk, rl + "_trunc_sat_" + fl + "_" + s + "($a)");
                    num(OpCode.valueOf(f + "_CONVERT_" + t + "_" + sg), rk, fk,
                            "(" + (fk.equals("f") ? "float" : "double") + ") (" + (sg.equals("U") ? "u" : "")
                                    + "int" + (t.equals("I32") ? "32" : "64") + "_t) $a");
                }
            }
        }
        num(OpCode.F32_DEMOTE_F64, "d", "f", "(float) $a");
        num(OpCode.F64_PROMOTE_F32, "f", "d", "(double) $a");
        num(OpCode.I32_REINTERPRET_F32, "f", "i", "(int32_t) f32_to_bits($a)");
        num(OpCode.I64_REINTERPRET_F64, "d", "l", "(int64_t) f64_to_bits($a)");
        num(OpCode.F32_REINTERPRET_I32, "i", "f", "f32_bits((uint32_t) $a)");
        num(OpCode.F64_REINTERPRET_I64, "l", "d", "f64_bits((uint64_t) $a)");
    }

    void prelude() {
        out.append(PRELUDE);
    }

    static final String PRELUDE = String.join("\n",
            "static inline float f32_bits(uint32_t b) { float f; memcpy(&f, &b, 4); return f; }",
            "static inline double f64_bits(uint64_t b) { double d; memcpy(&d, &b, 8); return d; }",
            "static inline uint32_t f32_to_bits(float f) { uint32_t b; memcpy(&b, &f, 4); return b; }",
            "static inline uint64_t f64_to_bits(double d) { uint64_t b; memcpy(&b, &d, 8); return b; }",
            "#define LDF(name, T, W, CAST) static inline CAST name(vs_inst *I, uint32_t a, uint32_t off) { "
                    + "uint64_t e = (uint64_t) a + off; VS_CHECK(I, e, W); T v; memcpy(&v, I->mem + e, W); return (CAST) v; }",
            "LDF(ld_i32, int32_t, 4, int32_t) LDF(ld_i64, int64_t, 8, int64_t) LDF(ld_f32, float, 4, float)",
            "LDF(ld_f64, double, 8, double) LDF(ld_i32_8s, int8_t, 1, int32_t) LDF(ld_i32_8u, uint8_t, 1, int32_t)",
            "LDF(ld_i32_16s, int16_t, 2, int32_t) LDF(ld_i32_16u, uint16_t, 2, int32_t)",
            "LDF(ld_i64_8s, int8_t, 1, int64_t) LDF(ld_i64_8u, uint8_t, 1, int64_t) LDF(ld_i64_16s, int16_t, 2, int64_t)",
            "LDF(ld_i64_16u, uint16_t, 2, int64_t) LDF(ld_i64_32s, int32_t, 4, int64_t) LDF(ld_i64_32u, uint32_t, 4, int64_t)",
            "#define STF(name, T, W, ARG) static inline void name(vs_inst *I, uint32_t a, uint32_t off, ARG x) { "
                    + "uint64_t e = (uint64_t) a + off; VS_CHECK(I, e, W); T v = (T) x; memcpy(I->mem + e, &v, W); }",
            "STF(st_i32, int32_t, 4, int32_t) STF(st_i64, int64_t, 8, int64_t) STF(st_f32, float, 4, float)",
            "STF(st_f64, double, 8, double) STF(st_i32_8, uint8_t, 1, int32_t) STF(st_i32_16, uint16_t, 2, int32_t)",
            "STF(st_i64_8, uint8_t, 1, int64_t) STF(st_i64_16, uint16_t, 2, int64_t) STF(st_i64_32, uint32_t, 4, int64_t)",
            "#define GSLOT(I, g) ((I)->globals + (g))",
            "static inline int32_t gget_i(vs_inst *I, int g) { int32_t v; memcpy(&v, GSLOT(I, g), 4); return v; }",
            "static inline int64_t gget_l(vs_inst *I, int g) { int64_t v; memcpy(&v, GSLOT(I, g), 8); return v; }",
            "static inline float gget_f(vs_inst *I, int g) { float v; memcpy(&v, GSLOT(I, g), 4); return v; }",
            "static inline double gget_d(vs_inst *I, int g) { double v; memcpy(&v, GSLOT(I, g), 8); return v; }",
            "static inline void gset_i(vs_inst *I, int g, int32_t v) { memcpy(GSLOT(I, g), &v, 4); }",
            "static inline void gset_l(vs_inst *I, int g, int64_t v) { memcpy(GSLOT(I, g), &v, 8); }",
            "static inline void gset_f(vs_inst *I, int g, float v) { memcpy(GSLOT(I, g), &v, 4); }",
            "static inline void gset_d(vs_inst *I, int g, double v) { memcpy(GSLOT(I, g), &v, 8); }",
            "static inline int32_t i32_clz(int32_t a) { return a ? __builtin_clz((uint32_t) a) : 32; }",
            "static inline int32_t i32_ctz(int32_t a) { return a ? __builtin_ctz((uint32_t) a) : 32; }",
            "static inline int64_t i64_clz(int64_t a) { return a ? __builtin_clzll((uint64_t) a) : 64; }",
            "static inline int64_t i64_ctz(int64_t a) { return a ? __builtin_ctzll((uint64_t) a) : 64; }",
            "static inline int32_t i32_rotl(int32_t a, int32_t b) { uint32_t x = (uint32_t) a, n = (uint32_t) b & 31; "
                    + "return (int32_t) ((x << n) | (x >> ((32 - n) & 31))); }",
            "static inline int32_t i32_rotr(int32_t a, int32_t b) { uint32_t x = (uint32_t) a, n = (uint32_t) b & 31; "
                    + "return (int32_t) ((x >> n) | (x << ((32 - n) & 31))); }",
            "static inline int64_t i64_rotl(int64_t a, int64_t b) { uint64_t x = (uint64_t) a, n = (uint64_t) b & 63; "
                    + "return (int64_t) ((x << n) | (x >> ((64 - n) & 63))); }",
            "static inline int64_t i64_rotr(int64_t a, int64_t b) { uint64_t x = (uint64_t) a, n = (uint64_t) b & 63; "
                    + "return (int64_t) ((x >> n) | (x << ((64 - n) & 63))); }",
            "static inline int32_t i32_div_s(vs_inst *I, int32_t a, int32_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "if (a == INT32_MIN && b == -1) vs_trap(I, \"integer overflow\"); return a / b; }",
            "static inline int32_t i32_div_u(vs_inst *I, int32_t a, int32_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "return (int32_t) ((uint32_t) a / (uint32_t) b); }",
            "static inline int32_t i32_rem_s(vs_inst *I, int32_t a, int32_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "return b == -1 ? 0 : a % b; }",
            "static inline int32_t i32_rem_u(vs_inst *I, int32_t a, int32_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "return (int32_t) ((uint32_t) a % (uint32_t) b); }",
            "static inline int64_t i64_div_s(vs_inst *I, int64_t a, int64_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "if (a == INT64_MIN && b == -1) vs_trap(I, \"integer overflow\"); return a / b; }",
            "static inline int64_t i64_div_u(vs_inst *I, int64_t a, int64_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "return (int64_t) ((uint64_t) a / (uint64_t) b); }",
            "static inline int64_t i64_rem_s(vs_inst *I, int64_t a, int64_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "return b == -1 ? 0 : a % b; }",
            "static inline int64_t i64_rem_u(vs_inst *I, int64_t a, int64_t b) { if (!b) vs_trap(I, \"integer divide by zero\"); "
                    + "return (int64_t) ((uint64_t) a % (uint64_t) b); }",
            "#define FMINMAX(name, T, SB) static inline T name(T a, T b) { if (a != a || b != b) return a + b; "
                    + "if (a == b) return SB; return CMP ? a : b; }",
            "static inline float f32_min(float a, float b) { if (a != a || b != b) return a + b; "
                    + "if (a == b) return signbit(a) ? a : b; return a < b ? a : b; }",
            "static inline float f32_max(float a, float b) { if (a != a || b != b) return a + b; "
                    + "if (a == b) return signbit(a) ? b : a; return a > b ? a : b; }",
            "static inline double f64_min(double a, double b) { if (a != a || b != b) return a + b; "
                    + "if (a == b) return signbit(a) ? a : b; return a < b ? a : b; }",
            "static inline double f64_max(double a, double b) { if (a != a || b != b) return a + b; "
                    + "if (a == b) return signbit(a) ? b : a; return a > b ? a : b; }",
            "#define TRUNC(name, R, F, LO_OK, HI) static inline R name(vs_inst *I, F x) { if (x != x) "
                    + "vs_trap(I, \"invalid conversion to integer\"); if (!(LO_OK) || !(x < HI)) "
                    + "vs_trap(I, \"integer overflow\"); return (R) x; }",
            "TRUNC(i32_trunc_f32_s, int32_t, float, x >= -2147483648.0f, 2147483648.0f)",
            "TRUNC(i32_trunc_f32_u, int32_t, float, x > -1.0f, 4294967296.0f)",
            "TRUNC(i32_trunc_f64_s, int32_t, double, x > -2147483649.0, 2147483648.0)",
            "TRUNC(i32_trunc_f64_u, int32_t, double, x > -1.0, 4294967296.0)",
            "TRUNC(i64_trunc_f32_s, int64_t, float, x >= -9223372036854775808.0f, 9223372036854775808.0f)",
            "TRUNC(i64_trunc_f32_u, int64_t, float, x > -1.0f, 18446744073709551616.0f)",
            "TRUNC(i64_trunc_f64_s, int64_t, double, x >= -9223372036854775808.0, 9223372036854775808.0)",
            "TRUNC(i64_trunc_f64_u, int64_t, double, x > -1.0, 18446744073709551616.0)",
            "#define TSAT(name, R, U, F, LO, HI, RMIN, RMAX) static inline R name(F x) { if (x != x) return 0; "
                    + "if (x <= LO) return (R) RMIN; if (x >= HI) return (R) RMAX; return (R) (U) x; }",
            "TSAT(i32_trunc_sat_f32_s, int32_t, int32_t, float, -2147483648.0f, 2147483648.0f, INT32_MIN, INT32_MAX)",
            "TSAT(i32_trunc_sat_f32_u, int32_t, uint32_t, float, -1.0f, 4294967296.0f, 0, UINT32_MAX)",
            "TSAT(i32_trunc_sat_f64_s, int32_t, int32_t, double, -2147483649.0, 2147483648.0, INT32_MIN, INT32_MAX)",
            "TSAT(i32_trunc_sat_f64_u, int32_t, uint32_t, double, -1.0, 4294967296.0, 0, UINT32_MAX)",
            "TSAT(i64_trunc_sat_f32_s, int64_t, int64_t, float, -9223372036854775808.0f, 9223372036854775808.0f, INT64_MIN, INT64_MAX)",
            "TSAT(i64_trunc_sat_f32_u, int64_t, uint64_t, float, -1.0f, 18446744073709551616.0f, 0, UINT64_MAX)",
            "TSAT(i64_trunc_sat_f64_s, int64_t, int64_t, double, -9223372036854775808.0, 9223372036854775808.0, INT64_MIN, INT64_MAX)",
            "TSAT(i64_trunc_sat_f64_u, int64_t, uint64_t, double, -1.0, 18446744073709551616.0, 0, UINT64_MAX)",
            "",
            "");
}
