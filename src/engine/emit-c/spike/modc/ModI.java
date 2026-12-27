package spike.modc;

// The interpreter tier's front end (docs/chicory-selfhost/STATUS.md, "Interpreter tier (M6)"): one Wasm module in,
// one IR file out, read by aot/vs-interp.c. Endive is the front end, as for the C emitter (ModC): its parser decodes
// and validates, and this class makes the same one pass per function over the instructions with a type stack and a
// control stack — but where ModC writes C, this writes a register-machine bytecode: every operand-stack depth is a
// 64-bit frame slot after the locals, an instruction names its slots (dst first), and a branch is a word offset.
//
// The bytecode's tricks, each checked against Wasm's typing:
//   - local.get and a constant push no code: the stack entry names the local's slot (or holds the constant) until
//     something needs it in its own slot — an instruction that has no immediate form, a block boundary (every entry
//     is put in its own slot when a block, loop, if or try_table opens, so a value never crosses a label lazily), a
//     write of that local (local.set/tee first copies out any entry still naming it), a branch carrying it.
//   - an instruction whose result goes straight into local.set/tee writes the local itself (the last instruction's
//     destination is retargeted), unless a label or another instruction came between.
//   - i32/i64 binary ops with a 32-bit constant operand have an immediate form (x - k is x + (-k); a constant on the
//     left of a commutative op or a comparison is swapped).
//   - reinterpret casts are free: a slot is 64 bits holding the value's bit pattern.
// Exceptions: try_table opens a nested interpreter loop under a setjmp handler on the thread's vs_thread chain
// (vsmod.h), so a throw from compiled code reaches an interpreted catch and back. A branch out of a try_table is
// BROUT <target> <try depth of the target>; a return inside one is a branch to the function's return stub.
//
//   ModI <module.wasm> <out.vsi>
//
// A function this class cannot translate (an opcode outside the ISA) is written refused, with its reason; the loader
// then requires the module's compiled build for it, named. SIMD and GC are refused.

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;
import run.endive.wasm.types.ActiveDataSegment;
import run.endive.wasm.types.ActiveElement;
import run.endive.wasm.types.AnnotatedInstruction;
import run.endive.wasm.types.BlockType;
import run.endive.wasm.types.CatchOpCode;
import run.endive.wasm.types.DataSegment;
import run.endive.wasm.types.DeclarativeElement;
import run.endive.wasm.types.Element;
import run.endive.wasm.types.ExternalType;
import run.endive.wasm.types.FunctionBody;
import run.endive.wasm.types.FunctionImport;
import run.endive.wasm.types.FunctionType;
import run.endive.wasm.types.Global;
import run.endive.wasm.types.GlobalImport;
import run.endive.wasm.types.Import;
import run.endive.wasm.types.Instruction;
import run.endive.wasm.types.MemoryImport;
import run.endive.wasm.types.MemoryLimits;
import run.endive.wasm.types.OpCode;
import run.endive.wasm.types.PassiveDataSegment;
import run.endive.wasm.types.TableImport;
import run.endive.wasm.types.TagImport;
import run.endive.wasm.types.ValType;

public final class ModI {
    static final class Unsupported extends RuntimeException {
        Unsupported(String what) {
            super(what);
        }
    }

    // ---- the ISA: names in order; aot/vs-interp.c's ISA list must equal it (the loader compares, named) ----
    static final String[] NUMERIC = (
            "I32_EQZ I32_EQ I32_NE I32_LT_S I32_LT_U I32_GT_S I32_GT_U I32_LE_S I32_LE_U I32_GE_S I32_GE_U "
            + "I32_CLZ I32_CTZ I32_POPCNT I32_ADD I32_SUB I32_MUL I32_DIV_S I32_DIV_U I32_REM_S I32_REM_U I32_AND "
            + "I32_OR I32_XOR I32_SHL I32_SHR_S I32_SHR_U I32_ROTL I32_ROTR "
            + "I64_EQZ I64_EQ I64_NE I64_LT_S I64_LT_U I64_GT_S I64_GT_U I64_LE_S I64_LE_U I64_GE_S I64_GE_U "
            + "I64_CLZ I64_CTZ I64_POPCNT I64_ADD I64_SUB I64_MUL I64_DIV_S I64_DIV_U I64_REM_S I64_REM_U I64_AND "
            + "I64_OR I64_XOR I64_SHL I64_SHR_S I64_SHR_U I64_ROTL I64_ROTR "
            + "F32_EQ F32_NE F32_LT F32_GT F32_LE F32_GE F64_EQ F64_NE F64_LT F64_GT F64_LE F64_GE "
            + "F32_ABS F32_NEG F32_CEIL F32_FLOOR F32_TRUNC F32_NEAREST F32_SQRT F32_ADD F32_SUB F32_MUL F32_DIV "
            + "F32_MIN F32_MAX F32_COPYSIGN F64_ABS F64_NEG F64_CEIL F64_FLOOR F64_TRUNC F64_NEAREST F64_SQRT F64_ADD "
            + "F64_SUB F64_MUL F64_DIV F64_MIN F64_MAX F64_COPYSIGN "
            + "I32_WRAP_I64 I32_TRUNC_F32_S I32_TRUNC_F32_U I32_TRUNC_F64_S I32_TRUNC_F64_U I64_EXTEND_I32_S "
            + "I64_EXTEND_I32_U I64_TRUNC_F32_S I64_TRUNC_F32_U I64_TRUNC_F64_S I64_TRUNC_F64_U F32_CONVERT_I32_S "
            + "F32_CONVERT_I32_U F32_CONVERT_I64_S F32_CONVERT_I64_U F32_DEMOTE_F64 F64_CONVERT_I32_S F64_CONVERT_I32_U "
            + "F64_CONVERT_I64_S F64_CONVERT_I64_U F64_PROMOTE_F32 I32_EXTEND_8_S I32_EXTEND_16_S I64_EXTEND_8_S "
            + "I64_EXTEND_16_S I64_EXTEND_32_S I32_TRUNC_SAT_F32_S I32_TRUNC_SAT_F32_U I32_TRUNC_SAT_F64_S "
            + "I32_TRUNC_SAT_F64_U I64_TRUNC_SAT_F32_S I64_TRUNC_SAT_F32_U I64_TRUNC_SAT_F64_S I64_TRUNC_SAT_F64_U")
            .split(" ");
    // binary ops with a 32-bit immediate second operand (sign-extended for i64)
    static final String[] IMM = (
            "I32_ADD I32_MUL I32_AND I32_OR I32_XOR I32_SHL I32_SHR_S I32_SHR_U I32_EQ I32_NE I32_LT_S I32_LT_U "
            + "I32_GT_S I32_GT_U I32_LE_S I32_LE_U I32_GE_S I32_GE_U "
            + "I64_ADD I64_MUL I64_AND I64_OR I64_XOR I64_SHL I64_SHR_S I64_SHR_U I64_EQ I64_NE I64_LT_S I64_LT_U "
            + "I64_GT_S I64_GT_U I64_LE_S I64_LE_U I64_GE_S I64_GE_U I32_ROTL I32_ROTR I64_ROTL I64_ROTR").split(" ");
    // fused i32 compare-and-branch (a b t, or a imm t: taken when the compare holds) and global-flag branches (g t)
    static final String[] FUSED = (
            "BR_EQ BR_NE BR_LT_S BR_LT_U BR_GT_S BR_GT_U BR_LE_S BR_LE_U BR_GE_S BR_GE_U "
            + "BR_EQ_I BR_NE_I BR_LT_S_I BR_LT_U_I BR_GT_S_I BR_GT_U_I BR_LE_S_I BR_LE_U_I BR_GE_S_I BR_GE_U_I "
            + "BRG BRGNOT").split(" ");
    static final Map<String, String> NEG = new HashMap<>();

    static {
        for (String pr : "EQ:NE NE:EQ LT_S:GE_S LT_U:GE_U GT_S:LE_S GT_U:LE_U LE_S:GT_S LE_U:GT_U GE_S:LT_S GE_U:LT_U".split(" ")) {
            String[] ab = pr.split(":");
            NEG.put(ab[0], ab[1]);
        }
    }

    static final String[] OTHER = (
            // control
            "UNREACHABLE BR BRIF BRIFNOT BRTABLE BROUT RET RET0 LOOP TRY THROW THROWREF CALL CALLI "
            // data movement
            + "MOV CONST32 CONST64 SELECT GGET GSET REFFUNC "
            // memory
            + "LD32 LD64 LD8S32 LD8U LD16S32 LD16U LD8S64 LD16S64 LD32S64 LD32U ST8 ST16 ST32 ST64 "
            + "MSIZE MGROW MFILL MCOPY MINIT DDROP "
            // atomics: loads/stores zero-extend; rmw results are the old value, zero-extended
            + "ALD8 ALD16 ALD32 ALD64 AST8 AST16 AST32 AST64 "
            + "AADD8 AADD16 AADD32 AADD64 ASUB8 ASUB16 ASUB32 ASUB64 AAND8 AAND16 AAND32 AAND64 "
            + "AOR8 AOR16 AOR32 AOR64 AXOR8 AXOR16 AXOR32 AXOR64 AXCHG8 AXCHG16 AXCHG32 AXCHG64 "
            + "ACMPXCHG8 ACMPXCHG16 ACMPXCHG32 ACMPXCHG64 AWAIT32 AWAIT64 ANOTIFY AFENCE "
            // tables
            + "TGET TSET TSIZE TGROW TFILL TCOPY TINIT EDROP "
            // multi-value: a call whose results go to its destination's slot and the ones after it; a return of n
            // values from consecutive slots
            + "CALLN CALLIN RETN").split(" ");
    static final List<String> ISA = new ArrayList<>();
    static final Map<String, Integer> OP = new HashMap<>();

    static {
        ISA.addAll(Arrays.asList(OTHER));
        ISA.addAll(Arrays.asList(NUMERIC));
        for (String s : IMM) ISA.add(s + "_I");
        ISA.addAll(Arrays.asList(FUSED));
        for (int k = 0; k < ISA.size(); k++) if (OP.put(ISA.get(k), k) != null) throw new IllegalStateException(ISA.get(k));
    }

    static final java.util.Set<String> NUMERIC_SET = new java.util.HashSet<>(Arrays.asList(NUMERIC));
    // k op x == x op' k: commutative ops and mirrored comparisons
    static final Map<String, String> SWAP = new HashMap<>();

    static {
        for (String pr : ("LT_S:GT_S LT_U:GT_U GT_S:LT_S GT_U:LT_U LE_S:GE_S LE_U:GE_U GE_S:LE_S GE_U:LE_U EQ:EQ NE:NE "
                + "ADD:ADD MUL:MUL AND:AND OR:OR XOR:XOR").split(" ")) {
            String[] ab = pr.split(":");
            SWAP.put(ab[0], ab[1]);
        }
    }

    static int op(String name) {
        Integer k = OP.get(name);
        if (k == null) throw new IllegalStateException("not in the ISA: " + name);
        return k;
    }

    // ---- the module ----
    private final WasmModule m;
    private final List<FunctionImport> fimports = new ArrayList<>();
    private final List<GlobalImport> gimports = new ArrayList<>();
    private final List<TableImport> timports = new ArrayList<>();
    private final List<TagImport> tagimports = new ArrayList<>();
    private final List<Import> allImports = new ArrayList<>();
    private final List<MemoryImport> mimports = new ArrayList<>();
    private final List<String> sigs = new ArrayList<>();
    private final Map<String, Integer> sigIdx = new HashMap<>();
    int refused, words, slotsMax;
    static int DIS = -1;
    final List<String> refusals = new ArrayList<>();

    ModI(WasmModule m) {
        this.m = m;
        for (int i = 0; i < m.importSection().importCount(); i++) {
            Import im = m.importSection().getImport(i);
            allImports.add(im);
            switch (im.importType()) {
                case FUNCTION: fimports.add((FunctionImport) im); break;
                case MEMORY: mimports.add((MemoryImport) im); break;
                case GLOBAL: gimports.add((GlobalImport) im); break;
                case TABLE: timports.add((TableImport) im); break;
                case TAG: tagimports.add((TagImport) im); break;
                default: throw new Unsupported("import of a " + im.importType() + " (" + im.module() + "." + im.name() + ")");
            }
        }
    }

    static char letter(ValType t) {
        if (t.isReference()) return 'r';
        if (t.equals(ValType.I32)) return 'i';
        if (t.equals(ValType.I64)) return 'l';
        if (t.equals(ValType.F32)) return 'f';
        if (t.equals(ValType.F64)) return 'd';
        throw new Unsupported("value type " + t);
    }

    static String sig(FunctionType t) {
        StringBuilder s = new StringBuilder();
        for (ValType p : t.params()) s.append(letter(p));
        s.append(':');
        for (ValType r : t.returns()) s.append(letter(r));
        return s.toString();
    }

    int sigOf(String s) {
        Integer k = sigIdx.get(s);
        if (k != null) return k;
        sigs.add(s);
        sigIdx.put(s, sigs.size() - 1);
        return sigs.size() - 1;
    }

    FunctionType ftype(int f) {
        if (f < fimports.size()) return m.typeSection().getType(fimports.get(f).typeIndex());
        return m.typeSection().getType(m.functionSection().getFunctionType(f - fimports.size()));
    }

    int ngi() { return gimports.size(); }
    ValType gtype(int g) { return g < ngi() ? gimports.get(g).type() : m.globalSection().getGlobal(g - ngi()).valueType(); }
    int tagTypeIdx(int tag) {
        return tag < tagimports.size() ? tagimports.get(tag).tagType().typeIdx()
                : m.tagSection().get().getTag(tag - tagimports.size()).typeIdx();
    }
    int ntags() { return tagimports.size() + (m.tagSection().isPresent() ? m.tagSection().get().tagCount() : 0); }
    List<Character> tagTypes(int tag) {
        List<Character> r = new ArrayList<>();
        for (ValType v : m.typeSection().getType(tagTypeIdx(tag)).params()) r.add(letter(v));
        return r;
    }

    // ---- the output: little-endian 32-bit words; strings and byte runs padded to a word ----
    static final class Out {
        byte[] b = new byte[256];   // small: one Out per function body (the front: ~25k), grown by doubling
        int n;

        void need(int k) {
            if (n + k > b.length) b = Arrays.copyOf(b, Math.max(b.length * 2, n + k));
        }

        void u32(long v) {
            need(4);
            b[n] = (byte) v;
            b[n + 1] = (byte) (v >> 8);
            b[n + 2] = (byte) (v >> 16);
            b[n + 3] = (byte) (v >> 24);
            n += 4;
        }

        void u64(long v) {
            u32(v);
            u32(v >>> 32);
        }

        void bytes(byte[] x) {
            u32(x.length);
            need(x.length + 3);
            System.arraycopy(x, 0, b, n, x.length);
            n += x.length;
            while ((n & 3) != 0) b[n++] = 0;
        }

        void str(String s) {
            byte[] x = s.getBytes(StandardCharsets.UTF_8);
            int nul = 0;
            for (byte c : x) if (c == 0) nul++;
            if (nul == 0) { bytes(x); return; }
            byte[] y = new byte[x.length + nul];   // a NUL as C0 80, as ModC.cstr writes it: the loader reads C strings
            int k = 0;
            for (byte c : x) if (c == 0) { y[k++] = (byte) 0xc0; y[k++] = (byte) 0x80; } else y[k++] = c;
            bytes(y);
        }

        void words(int[] w, int k) {
            need(4 * k);
            for (int i = 0; i < k; i++) u32(w[i]);
        }
    }

    // a constant expression: kind 0 = bits, 1 = global.get g, 2 = ref.null, 3 = ref.func f
    void constExpr(Out o, List<Instruction> ins) {
        if (ins.isEmpty()) throw new Unsupported("empty constant expression");
        Instruction i = ins.get(0);
        switch (i.opcode()) {
            case I32_CONST: case F32_CONST: o.u32(0); o.u64(i.operand(0) & 0xffffffffL); return;
            case I64_CONST: case F64_CONST: o.u32(0); o.u64(i.operand(0)); return;
            case GLOBAL_GET: o.u32(1); o.u64(i.operand(0)); return;
            case REF_NULL: o.u32(2); o.u64(0); return;
            case REF_FUNC: o.u32(3); o.u64(i.operand(0)); return;
            default: throw new Unsupported("constant expression " + i.opcode());
        }
    }

    byte[] emit() {
        Out o = new Out();
        o.need(4);
        o.b[0] = 'V'; o.b[1] = 'S'; o.b[2] = 'I'; o.b[3] = '2';
        o.n = 4;
        o.u32(ISA.size());
        for (String s : ISA) o.str(s);
        // every function's signature first, so its index space is stable
        int nfi = fimports.size(), nfd = m.functionSection().functionCount();
        int[] fsig = new int[nfi + nfd];
        for (int f = 0; f < nfi + nfd; f++) fsig[f] = sigOf(sig(ftype(f)));
        // the bodies (they may add call_indirect signatures)
        List<Out> bodies = new ArrayList<>();
        for (int i = 0; i < nfd; i++) {
            Out b = new Out();
            int idx = nfi + i;
            try {
                Fn fn = new Fn(idx, ftype(idx), m.codeSection().getFunctionBody(i));
                fn.translate();
                if (idx == DIS) fn.dis();
                fn.write(b);
            } catch (Unsupported e) {
                b = new Out();
                b.u32(1);
                b.str(e.getMessage());
                refused++;
                if (refusals.size() < 20) refusals.add("f" + idx + ": " + e.getMessage());
            }
            bodies.add(b);
        }
        o.u32(sigs.size());
        for (String s : sigs) o.str(s);
        // imports, in the module's order (vsmod.h's vsmod_import)
        o.u32(allImports.size());
        int fi = 0, gi = 0;
        for (Import im : allImports) {
            o.str(im.module());
            o.str(im.name());
            switch (im.importType()) {
                case FUNCTION: o.u32(0); o.str(sig(ftype(fi++))); break;
                case TABLE: o.u32(1); o.str(""); break;
                case MEMORY: o.u32(2); o.str(""); break;
                case GLOBAL: {
                    GlobalImport g = gimports.get(gi++);
                    o.u32(3);
                    o.str("" + letter(g.type()) + (g.mutabilityType().name().startsWith("Var") || g.mutabilityType().id() == 1 ? "m" : ""));
                    break;
                }
                default: {
                    o.u32(4);
                    StringBuilder t = new StringBuilder();
                    for (char c : tagTypes(tagimports.indexOf((TagImport) im))) t.append(c);
                    o.str(t.toString());
                }
            }
        }
        o.u32(m.exportSection().exportCount());
        for (int e = 0; e < m.exportSection().exportCount(); e++) {
            var ex = m.exportSection().getExport(e);
            int kind;
            switch (ex.exportType()) {
                case FUNCTION: kind = 0; break;
                case TABLE: kind = 1; break;
                case MEMORY: kind = 2; break;
                case GLOBAL: kind = 3; break;
                case TAG: kind = 4; break;
                default: throw new Unsupported("an export of a " + ex.exportType());
            }
            o.str(ex.name());
            o.u32(kind);
            o.u32(ex.index());
        }
        o.u32(nfi);
        o.u32(nfi + nfd);
        for (int f = 0; f < nfi + nfd; f++) o.u32(fsig[f]);
        int ng = m.globalSection().globalCount();
        o.u32(ngi());
        o.u32(ngi() + ng);
        for (int g = 0; g < ng; g++) {
            Global gl = m.globalSection().getGlobal(g);
            // the letter, with bit 8 set when the global is mutable (vs-interp builds ABI 4's gsigs from it)
            o.u32(letter(gl.valueType()) | (gl.mutabilityType() == run.endive.wasm.types.MutabilityType.Var ? 0x100 : 0));
            constExpr(o, gl.initInstructions());
        }
        o.u32(timports.size());
        o.u32(timports.size() + m.tableSection().tableCount());
        for (TableImport t : timports) {
            if (!t.entryType().equals(ValType.FuncRef)) throw new Unsupported("an imported table of " + t.entryType());
            o.u32(t.limits().min());
            o.u32(Math.min(t.limits().max(), 0xffffffffL));
        }
        for (int t = 0; t < m.tableSection().tableCount(); t++) {
            var tb = m.tableSection().getTable(t);
            if (!tb.elementType().equals(ValType.FuncRef)) throw new Unsupported("a table of " + tb.elementType());
            o.u32(tb.limits().min());
            o.u32(Math.min(tb.limits().max(), 0xffffffffL));
        }
        o.u32(tagimports.size());
        o.u32(ntags());
        for (int t = 0; t < ntags(); t++) {
            StringBuilder s = new StringBuilder();
            for (char c : tagTypes(t)) s.append(c);
            o.str(s.toString());
        }
        int nmi = mimports.size();
        int nmem = nmi + (m.memorySection().isPresent() ? m.memorySection().get().memoryCount() : 0);
        o.u32(nmi);
        o.u32(nmem);
        for (int k = 0; k < nmem; k++) {
            MemoryLimits ml = k < nmi ? mimports.get(k).limits() : m.memorySection().get().getMemory(k - nmi).limits();
            o.u32(ml.initialPages());
            o.u32((int) Math.min(ml.maximumPages(), 65536L));
            o.u32(ml.shared() ? 1 : 0);
        }
        DataSegment[] segs = m.dataSection().dataSegments();
        o.u32(segs.length);
        for (DataSegment s : segs) {
            if (s instanceof ActiveDataSegment) {
                ActiveDataSegment a = (ActiveDataSegment) s;
                o.u32(1);
                o.u32((int) a.index());
                constExpr(o, a.offsetInstructions());
            } else if (s instanceof PassiveDataSegment) {
                o.u32(0);
                o.u32(0);
                o.u32(0);
                o.u64(0);
            } else {
                throw new Unsupported("data segment kind " + s.getClass().getSimpleName());
            }
            o.bytes(s.data());
        }
        o.u32(m.elementSection().elementCount());
        for (int e = 0; e < m.elementSection().elementCount(); e++) {
            Element el = m.elementSection().getElement(e);
            if (el instanceof ActiveElement) {
                ActiveElement ae = (ActiveElement) el;
                o.u32(0);
                o.u32(ae.tableIndex());
                constExpr(o, ae.offset());
            } else {
                o.u32(el instanceof DeclarativeElement ? 2 : 1);
                o.u32(0);
                o.u32(0);
                o.u64(0);
            }
            o.u32(el.initializers().size());
            for (List<Instruction> init : el.initializers()) {
                Instruction i = init.get(0);
                if (i.opcode() == OpCode.REF_FUNC) o.u32(i.operand(0));
                else if (i.opcode() == OpCode.REF_NULL) o.u32(-1);
                else throw new Unsupported("element initializer " + i.opcode());
            }
        }
        o.u32(m.startSection().isPresent() ? (int) m.startSection().get().startIndex() : -1);
        o.u32(nfd);
        for (Out b : bodies) {
            o.need(b.n);
            System.arraycopy(b.b, 0, o.b, o.n, b.n);
            o.n += b.n;
        }
        return Arrays.copyOf(o.b, o.n);
    }

    public static void main(String[] a) throws IOException {
        if (a.length == 4 && a[2].equals("--dis")) DIS = Integer.parseInt(a[3]);
        else if (a.length != 2) {
            System.err.println("usage: ModI <module.wasm> <out.vsi>");
            System.exit(64);
        }
        long t0 = System.nanoTime();
        byte[] bytes = Files.readAllBytes(Path.of(a[0]));
        WasmModule module = Parser.parse(bytes);
        long t1 = System.nanoTime();
        ModI mi;
        byte[] ir;
        try {
            mi = new ModI(module);
            ir = mi.emit();
        } catch (Unsupported e) {
            System.err.println("emit-i: not translated: " + e.getMessage());
            System.exit(3);
            return;
        }
        long t2 = System.nanoTime();
        Files.write(Path.of(a[1]), ir);
        System.err.printf("emit-i: %s %d B -> %s %d B (%d code words, %d functions refused, widest frame %d slots); "
                        + "parse+validate %.1f ms, translate %.1f ms%n",
                a[0], bytes.length, a[1], ir.length, mi.words, mi.refused, mi.slotsMax, (t1 - t0) / 1e6, (t2 - t1) / 1e6);
        for (String r : mi.refusals) System.err.println("emit-i: refused " + r);
    }

    // ---- one function ----
    static final class IntList {
        int[] a = new int[64];
        int n;

        void add(int v) {
            if (n == a.length) a = Arrays.copyOf(a, n * 2);
            a[n++] = v;
        }
    }

    final class Fn {
        final int idx;
        final FunctionType type;
        final FunctionBody body;
        final List<Character> locals = new ArrayList<>();
        final int nloc;
        // the operand stack: per entry its type, where its value is (a slot, or CONST), and the constant
        static final int CONST = -1;
        final List<Character> stack = new ArrayList<>();
        final IntList src = new IntList();
        final List<Long> cval = new ArrayList<>();
        final List<Ctrl> ctrls = new ArrayList<>();
        final IntList code = new IntList();
        final LinkedHashSet<Integer> callSigs = new LinkedHashSet<>();
        int maxDepth;
        int tryDepth;
        int lastDst = -1; // the code index of the last instruction's destination operand, while it may be retargeted
        final IntList scratch = new IntList(); // operands naming the frame's scratch slot (a void call's result)
        final IntList starts = new IntList(); // each instruction's first word (the --dis listing)

        // ModI <m.wasm> <out.vsi> --dis <function index>: the function's bytecode on stderr, one instruction a line
        void dis() {
            System.err.printf("f%d: %d params, %d locals, %d slots%n", idx, type.params().size(), nloc, nloc + maxDepth + 1);
            for (int k = 0; k < starts.n; k++) {
                int a = starts.a[k], b = k + 1 < starts.n ? starts.a[k + 1] : code.n;
                StringBuilder s = new StringBuilder(String.format("%5d  %-12s", a, ISA.get(code.a[a])));
                for (int j = a + 1; j < b; j++) s.append(' ').append(code.a[j]);
                System.err.println(s);
            }
        }

        Fn(int idx, FunctionType type, FunctionBody body) {
            this.idx = idx;
            this.type = type;
            this.body = body;
            for (ValType p : type.params()) locals.add(letter(p));
            for (ValType l : body.localTypes()) locals.add(letter(l));
            nloc = locals.size();
        }

        final class Ctrl {
            final String kind; // func, block, loop, if, try
            final int height;
            final List<Character> params, results;
            final int labelDepth; // the try depth at this construct's label (its end; a loop's head)
            final IntList fixups = new IntList(); // code indices to patch with the end label
            int loopPc = -1;
            int elseFixup = -1;
            boolean unreachable, sawElse;

            Ctrl(String kind, int height, List<Character> params, List<Character> results, int labelDepth) {
                this.kind = kind;
                this.height = height;
                this.params = params;
                this.results = results;
                this.labelDepth = labelDepth;
            }

            List<Character> branchTypes() {
                return kind.equals("loop") ? params : results;
            }
        }

        int canon(int depth) {
            return nloc + depth;
        }

        void grew() {
            if (stack.size() > maxDepth) maxDepth = stack.size();
        }

        int pushCanon(char k) {
            stack.add(k);
            src.add(canon(stack.size() - 1));
            cval.add(0L);
            grew();
            return canon(stack.size() - 1);
        }

        void pushLocal(char k, int l) {
            stack.add(k);
            src.add(l);
            cval.add(0L);
            grew();
        }

        void pushConst(char k, long bits) {
            stack.add(k);
            src.add(CONST);
            cval.add(bits);
            grew();
        }

        void pop() {
            stack.remove(stack.size() - 1);
            src.n--;
            cval.remove(cval.size() - 1);
        }

        int depthOf(int fromTop) {
            return stack.size() - 1 - fromTop;
        }

        boolean isConst(int fromTop) {
            return src.a[depthOf(fromTop)] == CONST;
        }

        long constOf(int fromTop) {
            return cval.get(depthOf(fromTop));
        }

        // ---- code ----
        int pc() {
            return code.n;
        }

        // emit an instruction; dstAt: the operand index (0-based) of a retargetable destination, or -1
        void emit(int dstAt, int op, int... operands) {
            int at = code.n;
            starts.add(at);
            code.add(op);
            for (int v : operands) code.add(v);
            lastDst = dstAt >= 0 ? at + 1 + dstAt : -1;
        }

        void label() {
            lastDst = -1;
        }

        void constInto(int slot, char k, long bits) {
            if (k == 'l' || k == 'd') {
                emit(0, op("CONST64"), slot, (int) bits, (int) (bits >>> 32));
            } else if (k == 'r') {
                emit(0, op("CONST64"), slot, 0, 0);
            } else {
                emit(0, op("CONST32"), slot, (int) bits);
            }
        }

        // the entry at `depth` put in its own slot
        void materialize(int depth) {
            int s = src.a[depth];
            int c = canon(depth);
            if (s == c) return;
            if (s == CONST) constInto(c, stack.get(depth), cval.get(depth));
            else emit(0, op("MOV"), c, s);
            src.a[depth] = c;
        }

        void materializeAll() {
            for (int d = 0; d < stack.size(); d++) materialize(d);
        }

        // a block, loop, if or try_table opens: its params go in their own slots; an entry below it that names a local
        // the construct writes anywhere in its body gets its own slot too (a write on some path inside cannot be
        // compensated where it happens); every other entry stays lazy — a constant, or a local the body never writes,
        // holds its value across every label inside
        void materializeFor(int height) {
            java.util.BitSet w = writes[insAt];
            for (int d = 0; d < stack.size(); d++) {
                int s = src.a[d];
                if (d >= height || (s >= 0 && s < nloc && (w == null || w.get(s)))) materialize(d);
            }
        }

        // the locals each block-like instruction's body writes (local.set / local.tee), nested bodies included
        java.util.BitSet[] writes;
        int insAt;

        void writesOf(List<AnnotatedInstruction> ins) {
            writes = new java.util.BitSet[ins.size()];
            IntList open = new IntList();
            for (int i = 0; i < ins.size(); i++) {
                switch (ins.get(i).opcode()) {
                    case BLOCK: case LOOP: case IF: case TRY_TABLE:
                        writes[i] = new java.util.BitSet();
                        open.add(i);
                        break;
                    case LOCAL_SET: case LOCAL_TEE:
                        if (open.n > 0) writes[open.a[open.n - 1]].set((int) ins.get(i).operand(0));
                        break;
                    case END:
                        if (open.n > 0) {
                            int b = open.a[--open.n];
                            if (open.n > 0) writes[open.a[open.n - 1]].or(writes[b]);
                        }
                        break;
                    default:
                        break;
                }
            }
        }

        // a conditional branch on an i32 slot (ifTrue: taken when nonzero), fused with the instruction that computed
        // the condition when that is the last one emitted and the branch is its only reader: a compare becomes
        // BR_<cmp>[_I] a b t (negated for ifTrue false), i32.eqz flips the polarity, global.get becomes BRG/BRGNOT.
        // Returns the code index of the target operand, for its fixup.
        int condBranch(boolean ifTrue, int cond, int target) {
            if (cond >= nloc && lastDst >= 0 && code.a[lastDst] == cond) {
                int st = lastDst - 1;
                String o = ISA.get(code.a[st]);
                if (o.equals("I32_EQZ")) {
                    int a = code.a[st + 2];
                    dropLast(st);
                    emit(-1, op(ifTrue ? "BRIFNOT" : "BRIF"), a, target);
                    return code.n - 1;
                }
                boolean imm = o.endsWith("_I");
                String base = imm ? o.substring(0, o.length() - 2) : o;
                if (base.startsWith("I32_") && NEG.containsKey(base.substring(4))) {
                    String c = base.substring(4);
                    int a = code.a[st + 2], b = code.a[st + 3];
                    dropLast(st);
                    emit(-1, op("BR_" + (ifTrue ? c : NEG.get(c)) + (imm ? "_I" : "")), a, b, target);
                    return code.n - 1;
                }
                if (o.equals("GGET")) {
                    int g = code.a[st + 2];
                    dropLast(st);
                    emit(-1, op(ifTrue ? "BRG" : "BRGNOT"), g, target);
                    return code.n - 1;
                }
            }
            emit(-1, op(ifTrue ? "BRIF" : "BRIFNOT"), cond, target);
            return code.n - 1;
        }

        void dropLast(int st) {
            code.n = st;
            starts.n--;
            lastDst = -1;
        }

        // a slot holding the entry's value (a constant is put in its own slot)
        int use(int fromTop) {
            int d = depthOf(fromTop);
            if (src.a[d] == CONST) materialize(d);
            return src.a[d];
        }

        // before local l is written: every entry still naming it gets its own slot
        void spillLocal(int l, int except) {
            for (int d = 0; d < stack.size(); d++) if (d != except && src.a[d] == l) materialize(d);
        }

        // copy the top n values (types ts) to the canonical slots base..base+n-1 (a branch's carried values)
        void moveTo(List<Character> ts, int base) {
            int n = ts.size();
            int from = stack.size() - n;
            for (int i = 0; i < n; i++) {
                int d = from + i;
                int dst = canon(base + i);
                int s = src.a[d];
                if (s == dst) continue;
                if (s == CONST) constInto(dst, stack.get(d), cval.get(d));
                else emit(0, op("MOV"), dst, s);
            }
        }

        boolean inPlace(List<Character> ts, int base) {
            int n = ts.size();
            int from = stack.size() - n;
            for (int i = 0; i < n; i++) if (src.a[from + i] != canon(base + i)) return false;
            return true;
        }

        // ---- branches ----
        Ctrl target(int depth) {
            return ctrls.get(ctrls.size() - 1 - depth);
        }

        // a jump to ctrl t's label, the values already in place
        void jumpTo(Ctrl t) {
            int tgt;
            if (t.kind.equals("loop")) tgt = t.loopPc;
            else tgt = -1;
            if (t.labelDepth < tryDepth) {
                emit(-1, op("BROUT"), tgt, t.labelDepth);
            } else {
                emit(-1, op("BR"), tgt);
            }
            if (tgt < 0) t.fixups.add(code.n - (t.labelDepth < tryDepth ? 2 : 1));
        }

        void branchTo(int depth) {
            Ctrl t = target(depth);
            if (t.kind.equals("func") && tryDepth == 0) {
                emitReturn();
                return;
            }
            moveTo(t.branchTypes(), t.height);
            jumpTo(t);
        }

        // a return on this path only: a constant is put in its slot here without changing the entry, since the
        // path may be a conditional one (br_if, a br_table stub) and the fall-through still holds the entry lazily
        void emitReturn() {
            if (type.returns().isEmpty()) {
                emit(-1, op("RET0"));
                return;
            }
            int nr = type.returns().size();
            if (nr > 1) { // the values in their own (consecutive) slots, then RETN; the entries are left as they were
                int base = stack.size() - nr;
                moveTo(letters(type.returns()), base);
                emit(-1, op("RETN"), canon(base), nr);
                return;
            }
            int d = stack.size() - 1;
            int s = src.a[d];
            if (s == CONST) {
                constInto(canon(d), stack.get(d), cval.get(d));
                s = canon(d);
            }
            emit(-1, op("RET"), s);
        }

        // ---- the walk ----
        void translate() {
            Ctrl f = new Ctrl("func", 0, new ArrayList<>(), letters(type.returns()), 0);
            ctrls.add(f);
            List<AnnotatedInstruction> ins = body.instructions();
            writesOf(ins);
            for (insAt = 0; insAt < ins.size(); insAt++) step(ins.get(insAt));
            // the return stub: a return from inside a try_table, or a catch whose label is the function, lands here
            // with its value in the first stack slot
            int stub = pc();
            label();
            int nr = type.returns().size();
            if (nr == 0) emit(-1, op("RET0"));
            else if (nr == 1) emit(-1, op("RET"), canon(0));
            else emit(-1, op("RETN"), canon(0), nr);
            for (int k = 0; k < f.fixups.n; k++) code.a[f.fixups.a[k]] = stub;
            if (maxDepth < nr) maxDepth = nr;
        }

        // the frame: locals, the stack's depths, then one scratch slot a void call writes its (absent) result to
        void write(Out o) {
            int nslots = nloc + maxDepth + 1;
            for (int k = 0; k < scratch.n; k++) code.a[scratch.a[k]] = nslots - 1;
            o.u32(0); // translated
            o.u32(type.params().size());
            o.u32(nloc);
            o.u32(nslots);
            o.u32(callSigs.size());
            for (int s : callSigs) o.u32(s);
            o.u32(code.n);
            o.words(code.a, code.n);
            words += code.n;
            if (nslots > slotsMax) slotsMax = nslots;
        }

        List<Character> letters(List<ValType> ts) {
            List<Character> r = new ArrayList<>();
            for (ValType t : ts) r.add(letter(t));
            return r;
        }

        @SuppressWarnings("unchecked")
        List<Character>[] blockSig(long bt) {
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

        Ctrl cur() {
            return ctrls.get(ctrls.size() - 1);
        }

        void endOfBlock(Ctrl b) {
            // the stack is exactly b.height + results (Wasm validation): the results go in their own slots
            if (!b.unreachable) for (int d = b.height; d < stack.size(); d++) materialize(d);
            while (stack.size() > b.height) pop();
            for (char k : b.results) pushCanon(k);
        }

        void step(AnnotatedInstruction in) {
            OpCode opc = in.opcode();
            Ctrl c = cur();
            if (c.unreachable) { // skip to this block's end, keeping nested structure balanced
                switch (opc) {
                    case BLOCK: case LOOP: case IF: case TRY_TABLE: {
                        Ctrl dead = new Ctrl("block", stack.size(), new ArrayList<>(), new ArrayList<>(), tryDepth);
                        dead.unreachable = true;
                        ctrls.add(dead);
                        return;
                    }
                    case ELSE:
                        if (!c.kind.equals("if")) return;
                        break;
                    case END:
                        break;
                    default:
                        return;
                }
            }
            switch (opc) {
                case NOP: return;
                case UNREACHABLE:
                    emit(-1, op("UNREACHABLE"));
                    c.unreachable = true;
                    return;
                case BLOCK: case LOOP: case IF: {
                    List<Character>[] s = blockSig(in.operand(0));
                    int cond = -1;
                    if (opc == OpCode.IF) {
                        cond = use(0);
                        pop();
                    }
                    int height = stack.size() - s[0].size();
                    materializeFor(height);
                    Ctrl b = new Ctrl(opc == OpCode.BLOCK ? "block" : opc == OpCode.LOOP ? "loop" : "if",
                            height, s[0], s[1], tryDepth);
                    ctrls.add(b);
                    if (opc == OpCode.LOOP) {
                        label();
                        b.loopPc = pc();
                        emit(-1, op("LOOP"));
                    } else if (opc == OpCode.IF) {
                        b.elseFixup = condBranch(false, cond, -1);
                    }
                    return;
                }
                case ELSE: {
                    Ctrl b = cur();
                    if (!b.unreachable) {
                        for (int d = b.height; d < stack.size(); d++) materialize(d);
                        emit(-1, op("BR"), -1);
                        b.fixups.add(code.n - 1);
                    }
                    label();
                    code.a[b.elseFixup] = pc();
                    b.elseFixup = -1;
                    b.sawElse = true;
                    b.unreachable = false;
                    while (stack.size() > b.height) pop();
                    for (char k : b.params) pushCanon(k);
                    return;
                }
                case END: {
                    Ctrl b = ctrls.get(ctrls.size() - 1);
                    if (b.kind.equals("func")) { // the function's end: translate() adds the return stub after it
                        if (!b.unreachable) emitReturn();
                        return;
                    }
                    ctrls.remove(ctrls.size() - 1);
                    if (b.kind.equals("try")) {
                        tryDepth--;
                        if (!b.unreachable) {
                            for (int d = b.height; d < stack.size(); d++) materialize(d);
                            emit(-1, op("BROUT"), -1, tryDepth);
                            b.fixups.add(code.n - 2);
                        }
                        endOfBlock(b);
                        b.unreachable = false;
                    } else {
                        endOfBlock(b);
                        if (b.elseFixup >= 0) { // an if with no else: its false path lands here
                            code.a[b.elseFixup] = pc();
                        }
                    }
                    label();
                    int end = pc();
                    for (int k = 0; k < b.fixups.n; k++) code.a[b.fixups.a[k]] = end;
                    return;
                }
                case BR:
                    branchTo((int) in.operand(0));
                    c.unreachable = true;
                    return;
                case BR_IF: {
                    int cond = use(0);
                    pop();
                    Ctrl t = target((int) in.operand(0));
                    if (t.kind.equals("func") && tryDepth == 0) {
                        int skip = condBranch(false, cond, -1);
                        emitReturn();
                        label();
                        code.a[skip] = pc();
                        return;
                    }
                    if (t.labelDepth == tryDepth && inPlace(t.branchTypes(), t.height)) {
                        int at = condBranch(true, cond, t.kind.equals("loop") ? t.loopPc : -1);
                        if (!t.kind.equals("loop")) t.fixups.add(at);
                        return;
                    }
                    int skip = condBranch(false, cond, -1);
                    branchTo((int) in.operand(0));
                    label();
                    code.a[skip] = pc();
                    return;
                }
                case BR_TABLE: {
                    int ix = use(0);
                    pop();
                    long[] ops = in.operands(); // targets..., default last
                    int n = ops.length - 1;
                    int at = pc();
                    starts.add(code.n);
                    code.add(op("BRTABLE"));
                    code.add(ix);
                    code.add(n);
                    for (int k = 0; k <= n; k++) code.add(-1);
                    lastDst = -1;
                    for (int k = 0; k <= n; k++) {
                        int slot = at + 3 + k;
                        Ctrl t = target((int) ops[k]);
                        if (!(t.kind.equals("func") && tryDepth == 0) && t.labelDepth == tryDepth
                                && inPlace(t.branchTypes(), t.height)) {
                            if (t.kind.equals("loop")) code.a[slot] = t.loopPc;
                            else t.fixups.add(slot);
                        } else { // a stub: the moves, then the jump
                            label();
                            code.a[slot] = pc();
                            branchTo((int) ops[k]);
                        }
                    }
                    c.unreachable = true;
                    return;
                }
                case RETURN:
                    branchTo(ctrls.size() - 1);
                    c.unreachable = true;
                    return;
                case CALL: {
                    int f = (int) in.operand(0);
                    FunctionType t = ftype(f);
                    int n = t.params().size();
                    int[] opr = new int[3 + n];
                    opr[0] = canon(stack.size() - n);
                    opr[1] = f;
                    opr[2] = n;
                    for (int p = 0; p < n; p++) opr[3 + p] = use(n - 1 - p);
                    for (int p = 0; p < n; p++) pop();
                    callSigs.add(sigOf(sig(t)));
                    if (t.returns().isEmpty()) scratch.add(code.n + 1); // after the operands: use() may emit
                    // more than one result: CALLN, its destination fixed (the results' consecutive slots)
                    int nr = t.returns().size();
                    emit(nr == 1 ? 0 : -1, op(nr > 1 ? "CALLN" : "CALL"), opr);
                    for (ValType r : t.returns()) pushCanon(letter(r));
                    return;
                }
                case CALL_INDIRECT: {
                    int ti = (int) in.operand(0);
                    int tb = (int) in.operand(1);
                    FunctionType t = m.typeSection().getType(ti);
                    int ix = use(0);
                    pop();
                    int n = t.params().size();
                    int[] opr = new int[5 + n];
                    opr[0] = canon(stack.size() - n);
                    opr[1] = tb;
                    opr[2] = sigOf(sig(t));
                    opr[3] = ix;
                    opr[4] = n;
                    for (int p = 0; p < n; p++) opr[5 + p] = use(n - 1 - p);
                    for (int p = 0; p < n; p++) pop();
                    callSigs.add(opr[2]);
                    if (t.returns().isEmpty()) scratch.add(code.n + 1); // after the operands: use() may emit
                    int nr = t.returns().size();
                    emit(nr == 1 ? 0 : -1, op(nr > 1 ? "CALLIN" : "CALLI"), opr);
                    for (ValType r : t.returns()) pushCanon(letter(r));
                    return;
                }
                case DROP:
                    pop();
                    return;
                case TRY_TABLE: {
                    List<Character>[] sg = blockSig(in.operand(0));
                    materializeFor(stack.size() - sg[0].size());
                    List<CatchOpCode.Catch> cs = in.catches();
                    int at = pc();
                    starts.add(code.n);
                    code.add(op("TRY"));
                    code.add(cs.size());
                    for (CatchOpCode.Catch k : cs) {
                        int kind = k.opcode() == CatchOpCode.CATCH ? 0 : k.opcode() == CatchOpCode.CATCH_REF ? 1
                                : k.opcode() == CatchOpCode.CATCH_ALL ? 2 : 3;
                        boolean all = kind >= 2;
                        Ctrl t = target(k.label()); // relative to the try_table's enclosing context
                        int npay = (all ? 0 : tagTypes(k.tag()).size()) + (kind == 1 || kind == 3 ? 1 : 0);
                        code.add(kind);
                        code.add(all ? 0 : k.tag());
                        int slot = code.n;
                        if (t.kind.equals("loop")) code.add(t.loopPc);
                        else {
                            code.add(-1);
                            t.fixups.add(slot);
                        }
                        code.add(t.kind.equals("func") ? 0 : t.labelDepth);
                        code.add(canon(t.height));
                        if (t.height + npay > maxDepth) maxDepth = t.height + npay;
                    }
                    lastDst = -1;
                    Ctrl b = new Ctrl("try", stack.size() - sg[0].size(), sg[0], sg[1], tryDepth);
                    ctrls.add(b);
                    tryDepth++;
                    return;
                }
                case THROW: {
                    int tag = (int) in.operand(0);
                    int n = tagTypes(tag).size();
                    int[] opr = new int[2 + n];
                    opr[0] = tag;
                    opr[1] = n;
                    for (int v = 0; v < n; v++) opr[2 + v] = use(n - 1 - v);
                    for (int v = 0; v < n; v++) pop();
                    emit(-1, op("THROW"), opr);
                    c.unreachable = true;
                    return;
                }
                case THROW_REF: {
                    int e = use(0);
                    pop();
                    emit(-1, op("THROWREF"), e);
                    c.unreachable = true;
                    return;
                }
                case REF_NULL:
                    pushConst('r', 0);
                    return;
                case REF_IS_NULL: {
                    int r = use(0);
                    pop();
                    int d = canon(stack.size());
                    emit(0, op("I64_EQZ"), d, r);
                    pushCanon('i');
                    return;
                }
                case REF_FUNC: {
                    int d = canon(stack.size());
                    emit(0, op("REFFUNC"), d, (int) in.operand(0));
                    pushCanon('r');
                    return;
                }
                case ATOMIC_FENCE:
                    emit(-1, op("AFENCE"));
                    return;
                case SELECT: case SELECT_T: {
                    int cnd = use(0), b = use(1), a = use(2);
                    char k = stack.get(depthOf(2));
                    pop();
                    pop();
                    pop();
                    int d = canon(stack.size());
                    emit(0, op("SELECT"), d, a, b, cnd);
                    pushCanon(k);
                    return;
                }
                case LOCAL_GET: {
                    int l = (int) in.operand(0);
                    pushLocal(locals.get(l), l);
                    return;
                }
                case LOCAL_SET: case LOCAL_TEE: {
                    int l = (int) in.operand(0);
                    int top = stack.size() - 1;
                    spillLocal(l, top);
                    int s = src.a[top];
                    if (s == canon(top) && lastDst >= 0 && code.a[lastDst] == s) {
                        code.a[lastDst] = l; // the producer writes the local itself
                        lastDst = -1;
                        src.a[top] = l;
                    } else if (s == CONST) {
                        constInto(l, stack.get(top), cval.get(top));
                        lastDst = -1;
                    } else if (s != l) {
                        emit(-1, op("MOV"), l, s);
                    }
                    if (opc == OpCode.LOCAL_SET) pop();
                    return;
                }
                case GLOBAL_GET: {
                    int g = (int) in.operand(0);
                    if (g >= ngi()) { // an immutable global with a constant initializer is that constant
                        Global gl = m.globalSection().getGlobal(g - ngi());
                        boolean mut = gl.mutabilityType().name().startsWith("Var") || gl.mutabilityType().id() == 1;
                        Instruction init = gl.initInstructions().isEmpty() ? null : gl.initInstructions().get(0);
                        if (!mut && init != null) {
                            switch (init.opcode()) {
                                case I32_CONST: case F32_CONST:
                                    pushConst(letter(gl.valueType()), init.operand(0) & 0xffffffffL);
                                    return;
                                case I64_CONST: case F64_CONST:
                                    pushConst(letter(gl.valueType()), init.operand(0));
                                    return;
                                default:
                                    break;
                            }
                        }
                    }
                    int d = canon(stack.size());
                    emit(0, op("GGET"), d, g);
                    pushCanon(letter(gtype(g)));
                    return;
                }
                case GLOBAL_SET: {
                    int g = (int) in.operand(0);
                    int s = use(0);
                    pop();
                    emit(-1, op("GSET"), g, s);
                    return;
                }
                case I32_CONST: pushConst('i', in.operand(0) & 0xffffffffL); return;
                case I64_CONST: pushConst('l', in.operand(0)); return;
                case F32_CONST: pushConst('f', in.operand(0) & 0xffffffffL); return;
                case F64_CONST: pushConst('d', in.operand(0)); return;
                case I32_REINTERPRET_F32: retype('i'); return;
                case F32_REINTERPRET_I32: retype('f'); return;
                case I64_REINTERPRET_F64: retype('l'); return;
                case F64_REINTERPRET_I64: retype('d'); return;
                case MEMORY_SIZE: {
                    int d = canon(stack.size());
                    emit(0, op("MSIZE"), d);
                    pushCanon('i');
                    return;
                }
                case MEMORY_GROW: {
                    int s = use(0);
                    pop();
                    int d = canon(stack.size());
                    emit(0, op("MGROW"), d, s);
                    pushCanon('i');
                    return;
                }
                case MEMORY_FILL: {
                    int n = use(0), v = use(1), d = use(2);
                    pop(); pop(); pop();
                    emit(-1, op("MFILL"), d, v, n);
                    return;
                }
                case MEMORY_COPY: {
                    int n = use(0), s = use(1), d = use(2);
                    pop(); pop(); pop();
                    emit(-1, op("MCOPY"), d, s, n);
                    return;
                }
                case MEMORY_INIT: {
                    int n = use(0), s = use(1), d = use(2);
                    pop(); pop(); pop();
                    emit(-1, op("MINIT"), (int) in.operand(0), d, s, n);
                    return;
                }
                case DATA_DROP:
                    emit(-1, op("DDROP"), (int) in.operand(0));
                    return;
                case TABLE_GET: {
                    int i = use(0);
                    pop();
                    int d = canon(stack.size());
                    emit(0, op("TGET"), d, (int) in.operand(0), i);
                    pushCanon('r');
                    return;
                }
                case TABLE_SET: {
                    int v = use(0), i = use(1);
                    pop(); pop();
                    emit(-1, op("TSET"), (int) in.operand(0), i, v);
                    return;
                }
                case TABLE_SIZE: {
                    int d = canon(stack.size());
                    emit(0, op("TSIZE"), d, (int) in.operand(0));
                    pushCanon('i');
                    return;
                }
                case TABLE_GROW: {
                    int n = use(0), v = use(1);
                    pop(); pop();
                    int d = canon(stack.size());
                    emit(0, op("TGROW"), d, (int) in.operand(0), v, n);
                    pushCanon('i');
                    return;
                }
                case TABLE_FILL: {
                    int n = use(0), v = use(1), i = use(2);
                    pop(); pop(); pop();
                    emit(-1, op("TFILL"), (int) in.operand(0), i, v, n);
                    return;
                }
                case TABLE_COPY: {
                    int n = use(0), s = use(1), d = use(2);
                    pop(); pop(); pop();
                    // operands: destination table, source table
                    emit(-1, op("TCOPY"), (int) in.operand(0), (int) in.operand(1), d, s, n);
                    return;
                }
                case TABLE_INIT: {
                    int n = use(0), s = use(1), d = use(2);
                    pop(); pop(); pop();
                    // operands: element segment, table
                    emit(-1, op("TINIT"), (int) in.operand(1), (int) in.operand(0), d, s, n);
                    return;
                }
                case ELEM_DROP:
                    emit(-1, op("EDROP"), (int) in.operand(0));
                    return;
                default:
                    if (load(opc, in) || store(opc, in) || atomic(opc, in) || numeric(opc)) return;
                    throw new Unsupported("opcode " + opc + " in function " + idx);
            }
        }

        void retype(char k) {
            stack.set(stack.size() - 1, k);
        }

        boolean load(OpCode opc, AnnotatedInstruction in) {
            String o;
            char k;
            switch (opc) {
                case I32_LOAD: o = "LD32"; k = 'i'; break;
                case F32_LOAD: o = "LD32"; k = 'f'; break;
                case I64_LOAD: o = "LD64"; k = 'l'; break;
                case F64_LOAD: o = "LD64"; k = 'd'; break;
                case I32_LOAD8_S: o = "LD8S32"; k = 'i'; break;
                case I32_LOAD8_U: o = "LD8U"; k = 'i'; break;
                case I32_LOAD16_S: o = "LD16S32"; k = 'i'; break;
                case I32_LOAD16_U: o = "LD16U"; k = 'i'; break;
                case I64_LOAD8_S: o = "LD8S64"; k = 'l'; break;
                case I64_LOAD8_U: o = "LD8U"; k = 'l'; break;
                case I64_LOAD16_S: o = "LD16S64"; k = 'l'; break;
                case I64_LOAD16_U: o = "LD16U"; k = 'l'; break;
                case I64_LOAD32_S: o = "LD32S64"; k = 'l'; break;
                case I64_LOAD32_U: o = "LD32U"; k = 'l'; break;
                default: return false;
            }
            int a = use(0);
            pop();
            int d = canon(stack.size());
            emit(0, op(o), d, a, (int) in.operand(1));
            pushCanon(k);
            return true;
        }

        boolean store(OpCode opc, AnnotatedInstruction in) {
            String o;
            switch (opc) {
                case I32_STORE: case F32_STORE: case I64_STORE32: o = "ST32"; break;
                case I64_STORE: case F64_STORE: o = "ST64"; break;
                case I32_STORE8: case I64_STORE8: o = "ST8"; break;
                case I32_STORE16: case I64_STORE16: o = "ST16"; break;
                default: return false;
            }
            int v = use(0), a = use(1);
            pop();
            pop();
            emit(-1, op(o), a, v, (int) in.operand(1));
            return true;
        }

        boolean atomic(OpCode opc, AnnotatedInstruction in) {
            String n = opc.name();
            if (!n.startsWith("MEM_ATOMIC_") && !n.contains("_ATOMIC_")) return false;
            int off = (int) in.operand(1);
            if (n.equals("MEM_ATOMIC_WAIT32") || n.equals("MEM_ATOMIC_WAIT64")) {
                int to = use(0), exp = use(1), a = use(2);
                pop(); pop(); pop();
                int d = canon(stack.size());
                emit(0, op(n.endsWith("64") ? "AWAIT64" : "AWAIT32"), d, a, exp, to, off);
                pushCanon('i');
                return true;
            }
            if (n.equals("MEM_ATOMIC_NOTIFY")) {
                int cnt = use(0), a = use(1);
                pop(); pop();
                int d = canon(stack.size());
                emit(0, op("ANOTIFY"), d, a, cnt, off);
                pushCanon('i');
                return true;
            }
            java.util.regex.Matcher mm = java.util.regex.Pattern
                    .compile("(I32|I64)_ATOMIC_(LOAD|STORE|RMW)(8|16|32)?(?:_(ADD|SUB|AND|OR|XOR|XCHG|CMPXCHG))?(_U)?").matcher(n);
            if (!mm.matches()) return false;
            boolean wide = mm.group(1).equals("I64");
            int w = mm.group(3) != null ? Integer.parseInt(mm.group(3)) : wide ? 64 : 32;
            char rk = wide ? 'l' : 'i';
            switch (mm.group(2)) {
                case "LOAD": {
                    int a = use(0);
                    pop();
                    int d = canon(stack.size());
                    emit(0, op("ALD" + w), d, a, off);
                    pushCanon(rk);
                    return true;
                }
                case "STORE": {
                    int v = use(0), a = use(1);
                    pop(); pop();
                    emit(-1, op("AST" + w), a, v, off);
                    return true;
                }
                default: {
                    String rmw = mm.group(4);
                    if (rmw.equals("CMPXCHG")) {
                        int repl = use(0), exp = use(1), a = use(2);
                        pop(); pop(); pop();
                        int d = canon(stack.size());
                        emit(0, op("ACMPXCHG" + w), d, a, exp, repl, off);
                        pushCanon(rk);
                        return true;
                    }
                    int v = use(0), a = use(1);
                    pop(); pop();
                    int d = canon(stack.size());
                    emit(0, op("A" + rmw + w), d, a, v, off);
                    pushCanon(rk);
                    return true;
                }
            }
        }

        boolean numeric(OpCode opc) {
            String name = opc.name();
            Integer o = OP.get(name);
            if (o == null || !NUMERIC_SET.contains(name)) return false;
            char res = resultOf(name);
            boolean unary = isUnary(name);
            if (unary) {
                int a = use(0);
                pop();
                int d = canon(stack.size());
                emit(0, o, d, a);
                pushCanon(res);
                return true;
            }
            String pfx = name.substring(0, 4); // I32_ / I64_
            String base = name.substring(4);
            // a 32-bit constant operand: the immediate form
            if (pfx.equals("I32_") || pfx.equals("I64_")) {
                boolean wide = pfx.equals("I64_");
                String immOp = null;
                long k = 0;
                boolean swapped = false;
                if (isConst(0)) {
                    k = constOf(0);
                    if (base.equals("SUB")) {
                        immOp = pfx + "ADD";
                        k = wide ? -k : (-(int) k) & 0xffffffffL;
                    } else {
                        immOp = name;
                    }
                } else if (isConst(1) && SWAP.containsKey(base)) {
                    immOp = pfx + SWAP.get(base);
                    k = constOf(1);
                    swapped = true;
                }
                if (immOp != null && OP.containsKey(immOp + "_I") && (!wide || k == (int) k)) {
                    int a = swapped ? use(0) : use(1);
                    pop();
                    pop();
                    int d = canon(stack.size());
                    emit(0, op(immOp + "_I"), d, a, (int) k);
                    pushCanon(res);
                    return true;
                }
            }
            int b = use(0), a = use(1);
            pop();
            pop();
            int d = canon(stack.size());
            emit(0, o, d, a, b);
            pushCanon(res);
            return true;
        }
    }

    static boolean isUnary(String n) {
        if (n.endsWith("_EQZ") || n.endsWith("_CLZ") || n.endsWith("_CTZ") || n.endsWith("_POPCNT")) return true;
        String[] un = {"_ABS", "_NEG", "_CEIL", "_FLOOR", "_TRUNC", "_NEAREST", "_SQRT"};
        for (String u : un) if (n.endsWith(u) && n.startsWith("F")) return true;
        // conversions: anything with a source type in its name
        return n.contains("_WRAP_") || n.contains("_EXTEND") || n.contains("_TRUNC_") || n.contains("_CONVERT_")
                || n.contains("_DEMOTE_") || n.contains("_PROMOTE_");
    }

    static char resultOf(String n) {
        String[] cmp = {"_EQZ", "_EQ", "_NE", "_LT", "_GT", "_LE", "_GE", "_LT_S", "_LT_U", "_GT_S", "_GT_U", "_LE_S",
            "_LE_U", "_GE_S", "_GE_U"};
        for (String c : cmp) if (n.endsWith(c)) return 'i';
        switch (n.charAt(0) == 'I' ? n.substring(0, 3) : n.substring(0, 3)) {
            case "I32": return 'i';
            case "I64": return 'l';
            case "F32": return 'f';
            default: return 'd';
        }
    }
}
