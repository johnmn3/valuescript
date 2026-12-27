package spike.modc;

// The module compiler's C emitter (docs/chicory-selfhost/MODULES-SCOPE.md, M1): one Wasm module in, one C file out,
// against aot/vsmod.h. Endive is the front end — its parser decodes and validates the module and gives each
// function's instructions with their operands resolved — and this class is the back end: one pass per function
// over those instructions, with a type stack (each operand-stack depth is a typed C local, s<type><depth>) and a
// control stack (blocks, loops and ifs become labels and gotos; a branch copies its arity of values down to its
// target's height). Unreachable code after a branch is skipped to its block's end, as Wasm's typing allows.
//
// Scope (M1-M3, vsmod.h ABI 3): numeric ops, memory (defined or imported), atomics with wait/notify, locals and
// globals (defined or imported), structured control, calls (an import through its bound vs_ref, in its own instance),
// call_indirect, table.get/set/size/grow/fill/copy/init and elem.drop over funcref tables (defined or imported) and
// element segments (active, passive, declarative),
// exceptions (exnref: tags defined or imported, throw, throw_ref, try_table with all four catch kinds), references
// (ref.null, ref.is_null, ref.func), select/drop, data segments, the start function, every import and export kind,
// multi-value (functions, calls and call_indirect with more than one result: a struct vs_r_<letters> returned by
// value, vsmod.h; blocks, loops and ifs with parameters and results). Refused, named: SIMD, GC types. A module this
// class cannot
// compile stays on the interpreter tier.
//
//   ModC <module.wasm> <out.c> [--split K] [--names <file>]
//   ModC --records <list> <out dir>
//
// --records (`vs run` from a program's stored records): the list holds one record module's path a line; the directory gets
// r<k>.c, GROUP records each, every record's descriptor exported as vsmod_describe_<its module's sha256, the first 16>.
// Each record is first rewritten so that a call by name is bound once, when the record is loaded (class Records).
//
// --names (C2, docs/chicory-selfhost/STATUS.md "C2: the incremental native build"): the link's names file
// (`<index>\t<label>`, boot.vs §8.5) makes every emitted file's text independent of where a landing put things, so a
// file's text alone decides its object and an unchanged file is never compiled twice (vs-aot's object cache). A
// defined function is the symbol of its label (F_<mangled>, an ordinal for a repeated label; U_<index> without one);
// a global pl:init fills from a literal is the literal's content (G_<hash>); a data segment is its bytes (D_<hash>);
// the indices they stand for are `extern const`s the main file defines. Functions are grouped by namespace (the
// label's part before '/'), a large namespace in stable hash buckets of about 16, a giant in a file of its own, and
// every file carries exactly the declarations it uses — no shared header.

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;
import run.endive.wasm.types.ActiveDataSegment;
import run.endive.wasm.types.ActiveElement;
import run.endive.wasm.types.CatchOpCode;
import run.endive.wasm.types.Element;
import run.endive.wasm.types.MemoryImport;
import run.endive.wasm.types.AnnotatedInstruction;
import run.endive.wasm.types.BlockType;
import run.endive.wasm.types.DataSegment;
import run.endive.wasm.types.ExternalType;
import run.endive.wasm.types.FunctionBody;
import run.endive.wasm.types.FunctionImport;
import run.endive.wasm.types.FunctionType;
import run.endive.wasm.types.Global;
import run.endive.wasm.types.GlobalImport;
import run.endive.wasm.types.TableImport;
import run.endive.wasm.types.TagImport;
import run.endive.wasm.types.PassiveElement;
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
    private final StringBuilder out = new StringBuilder();  // the tail: init, start, import/export tables, descriptor
    private final StringBuilder hdr = new StringBuilder();  // prelude, import trampolines, prototypes (+ externs: split)
    private final StringBuilder defs = new StringBuilder(); // data segments, tags, tables
    private final List<String> bodies = new ArrayList<>();
    int files; // written by write()
    int split = 1; // > 1: functions are hidden-visibility symbols shared through a header, bodies across files
    String fq() { return split > 1 || named ? "VS_HIDDEN " : "static "; }
    String dq() { return split > 1 ? "VS_HIDDEN " : "static "; }
    private final List<FunctionImport> fimports = new ArrayList<>();
    private final List<GlobalImport> gimports = new ArrayList<>();
    private final List<TableImport> timports = new ArrayList<>();
    private final List<TagImport> tagimports = new ArrayList<>();
    private final List<Import> allImports = new ArrayList<>();
    private final List<MemoryImport> mimports = new ArrayList<>();

    // a signature's code: the same function as vsmod.h's vs_sigcode, so call_indirect compares one word
    static long sigcode(String s) {
        if (s.length() <= 20) {
            long c = 1;
            for (char ch : s.toCharArray()) {
                int p = "ilfdr:".indexOf(ch);
                c = (c << 3) | (p >= 0 ? p + 1 : 7);
            }
            return c;
        }
        long h = 0xcbf29ce484222325L;
        for (byte b : s.getBytes(StandardCharsets.UTF_8)) {
            h ^= (b & 0xff);
            h *= 0x100000001b3L;
        }
        return h | (1L << 63);
    }

    static String sigLit(String sig) {
        return "0x" + Long.toHexString(sigcode(sig)) + "ull";
    }

    // the index spaces: imports first
    int ngi() { return gimports.size(); }
    static String gsig(ValType t, run.endive.wasm.types.MutabilityType mu) {
        return "" + letter(t) + (mu == run.endive.wasm.types.MutabilityType.Var ? "m" : "");
    }
    ValType gtype(int g) { return g < ngi() ? gimports.get(g).type() : m.globalSection().getGlobal(g - ngi()).valueType(); }
    String gslot(int g) {
        if (g >= ngi() && named && gsym[g - ngi()] != null) {
            if (cur != null) cur.consts.add(gsym[g - ngi()]);
            return "(I->globals + " + gsym[g - ngi()] + ")";
        }
        return g < ngi() ? "I->gimp[" + g + "]" : "(I->globals + " + (g - ngi()) + ")";
    }
    // a data segment's bytes, and its index in I->dropped (a body's: through the main file's constant)
    String dname(int seg) {
        if (!named) return "data" + seg;
        if (cur != null) cur.datas.add(seg);
        return dsym[seg];
    }
    String dropIdx(int seg) {
        if (!named || cur == null) return "" + seg;
        cur.consts.add("N" + dsym[seg]);
        return "N" + dsym[seg];
    }
    String fref(int f) {
        if (named && cur != null && f >= fimports.size()) { // a body: the index through its main-file constant
            String k = "IX" + fsym[f - fimports.size()];
            cur.consts.add(k);
            ixUsed.add(fimports.size() + canon[f - fimports.size()]);
            return "(&I->frefs[" + k + "])";
        }
        return "(&I->" + (f < fimports.size() ? "fimp[" + f + "]" : "frefs[" + (f - fimports.size()) + "]") + ")";
    }
    int tagTypeIdx(int tag) {
        return tag < tagimports.size() ? tagimports.get(tag).tagType().typeIdx()
                : m.tagSection().get().getTag(tag - tagimports.size()).typeIdx();
    }
    int ntags() { return tagimports.size() + (m.tagSection().isPresent() ? m.tagSection().get().tagCount() : 0); }
    int ntables() { return timports.size() + m.tableSection().tableCount(); }
    int nmemories() { return mimports.size() + (m.memorySection().isPresent() ? m.memorySection().get().memoryCount() : 0); }

    ModC(WasmModule m) {
        this.m = m;
        for (int i = 0; i < m.importSection().importCount(); i++) {
            Import im = m.importSection().getImport(i);
            allImports.add(im);
            if (im.importType() == ExternalType.FUNCTION) {
                fimports.add((FunctionImport) im);
            } else if (im.importType() == ExternalType.MEMORY) {
                mimports.add((MemoryImport) im);
            } else if (im.importType() == ExternalType.GLOBAL) {
                gimports.add((GlobalImport) im);
            } else if (im.importType() == ExternalType.TABLE) {
                TableImport ti = (TableImport) im;
                if (!ti.entryType().equals(ValType.FuncRef)) throw new Unsupported("an imported table of " + ti.entryType());
                timports.add(ti);
            } else if (im.importType() == ExternalType.TAG) {
                tagimports.add((TagImport) im);
            } else {
                throw new Unsupported("import of a " + im.importType() + " (" + im.module() + "." + im.name() + ")");
            }
        }
    }

    public static void main(String[] a) throws IOException {
        if (a.length == 3 && a[0].equals("--records")) {
            System.exit(Records.run(Path.of(a[1]), Path.of(a[2])));
            return;
        }
        long t0 = System.nanoTime();
        byte[] bytes = Files.readAllBytes(Path.of(a[0]));
        WasmModule module = Parser.parse(bytes);
        long t1 = System.nanoTime();
        int split = 1;
        Path names = null;
        for (int i = 2; i + 1 < a.length; i += 2) {
            if (a[i].equals("--split")) split = Integer.parseInt(a[i + 1]);
            else if (a[i].equals("--names")) names = Path.of(a[i + 1]);
            else throw new IllegalArgumentException("ModC: unknown option " + a[i]);
        }
        ModC mc;
        try {
            mc = new ModC(module);
            mc.split = split;
            if (names != null) mc.readNames(names);
            mc.emit();
        } catch (Unsupported e) {
            System.err.println("emit-c: not compiled: " + e.getMessage());
            System.exit(3);
            return;
        }
        long t2 = System.nanoTime();
        long total = mc.write(Path.of(a[1]));
        System.err.printf(
                "emit-c: %s %d B -> %s (%d file%s) %d B; parse+validate %.1f ms, emit %.1f ms%n",
                a[0], bytes.length, a[1], mc.files, mc.files > 1 ? "s" : "", total, (t1 - t0) / 1e6,
                (t2 - t1) / 1e6);
    }

    // A giant function (over BIG_LINES lines of C) is compiled with its own options. GCC's passes over a function's
    // whole flow graph are superlinear in its size; MEASURED on the builder's two giants (this box, 2026-11-23, -ftime-
    // report): `pl:init` (89,916 lines) 552 s at -O2, 267 s at -O1 (156 s "tree PTA"); `invoke/d1` (134,780 lines) 205 s
    // at -O2, 169 s at -O1 (115 s "dominator optimization"), and with points-to off at -O2 the value-range passes took
    // 880 s of 1,144. At -O1 with dominator opts and points-to off: `invoke/d1` 27 s, `pl:init` 36 s — under an ordinary
    // part's 40-64 s. So the body is wrapped in a GCC-only pragma setting exactly that, for it alone, and under --split
    // it gets a part file of its own. The policy is in the C, so every recipe stays one set of flags and the emitter's
    // hash (the cache key) carries it; clang never sees it. A file compiled at -O0 (vs-aot's file_opt, a giant's level by
    // default) never sees it either (__OPTIMIZE__): the pragma raised the giant back to -O1 there, whatever the command said
    // (docs/receipts/2026-12-23-first-run.md)
    static final int BIG_LINES = 40000;
    static final long PART_CAP = 16L << 20; // chars of bodies in one split part (write)
    static final String BIG_OPT = "\"O1\", \"no-tree-dominator-opts\", \"no-tree-pta\"";

    // A straight one is a giant from STRAIGHT_LINES: a label in 200 lines or fewer, so it is text the program runs through
    // once (its start's parts, the link's image adopt and publish) and no level above -O0 pays for its compile.
    static final int STRAIGHT_LINES = 10000;

    static boolean big(String body) {
        int n = 0, labels = 0;
        for (int i = 0; i < body.length() && n <= BIG_LINES; i++) {
            if (body.charAt(i) != '\n') continue;
            n++;
            if (i > 2 && body.charAt(i - 1) == ';' && body.charAt(i - 2) == ' ' && body.charAt(i - 3) == ':') labels++;
        }
        return n > BIG_LINES || (n > STRAIGHT_LINES && labels * 200 < n);
    }

    static String wrapBig(String body) {
        return "#if defined(__GNUC__) && !defined(__clang__) && defined(__OPTIMIZE__)\n#pragma GCC push_options\n#pragma GCC optimize (" + BIG_OPT
                + ")\n#endif\n" + body + "#if defined(__GNUC__) && !defined(__clang__) && defined(__OPTIMIZE__)\n#pragma GCC pop_options\n#endif\n";
    }

    /** an emitted module's C as one text (the single file `write` makes), and its part before anything of the module's own */
    String text() {
        StringBuilder all = new StringBuilder();
        for (String b : bodies) all.append(big(b) ? wrapBig(b) : b);
        return hdr.toString() + defs + all + out;
    }
    String prologue() { return hdr.substring(0, hdr.indexOf(PRELUDE) + PRELUDE.length()); }

    // single: <out.c>. split K: <base>.h, <base>.c (definitions + tail), <base>.p<k>.c (bodies, balanced by size)
    // and <base>.big<k>.c (one giant function each)
    long write(Path outC) throws IOException {
        if (named) return writeNamed(outC);
        if (split <= 1) {
            String c = text();
            Files.write(outC, c.getBytes(StandardCharsets.UTF_8));
            files = 1;
            return c.length();
        }
        String base = outC.getFileName().toString().replaceFirst("\\.c$", "");
        Path dir = outC.toAbsolutePath().getParent();
        long total = 0;
        Files.write(dir.resolve(base + ".h"), hdr.toString().getBytes(StandardCharsets.UTF_8));
        files = 2; // the header and the main file
        total += hdr.length();
        String main = "#include \"" + base + ".h\"\n" + defs + out;
        Files.write(outC, main.getBytes(StandardCharsets.UTF_8));
        total += main.length();
        List<String> order = new ArrayList<>();
        int nbig = 0;
        long body = 0;
        for (String b : bodies) {
            if (!big(b)) { order.add(b); body += b.length(); continue; }
            String bc = "#include \"" + base + ".h\"\n" + wrapBig(b);
            Files.write(dir.resolve(base + ".big" + (nbig++) + ".c"), bc.getBytes(StandardCharsets.UTF_8));
            files++;
            total += bc.length();
        }
        // K parts at least, more when a part would pass PART_CAP: the dev image's 348 MB of C split 8 made 38 MB parts,
        // and clang.wasm (the default compiler, a 4 GB wasm memory) ran out of memory on one ("LLVM ERROR: out of
        // memory", 2026-12-08). A module under K * PART_CAP splits exactly as before.
        int n = (int) Math.max(split, (body + PART_CAP - 1) / PART_CAP);
        StringBuilder[] parts = new StringBuilder[n];
        long[] sizes = new long[n];
        for (int k = 0; k < n; k++) parts[k] = new StringBuilder("#include \"" + base + ".h\"\n");
        order.sort((x, y) -> Integer.compare(y.length(), x.length())); // largest first, to the lightest part
        for (String b : order) {
            int k = 0;
            for (int j = 1; j < n; j++) if (sizes[j] < sizes[k]) k = j;
            parts[k].append(b);
            sizes[k] += b.length();
        }
        // a part with no bodies is not written (each part is a cc process: a 2-function module split 8 wrote 7 empty
        // ones, ~22 ms each); the written parts are numbered p0..p<n-1> without gaps
        int w = 0;
        for (int k = 0; k < n; k++) {
            if (sizes[k] == 0) continue;
            Files.write(dir.resolve(base + ".p" + (w++) + ".c"), parts[k].toString().getBytes(StandardCharsets.UTF_8));
            files++;
            total += parts[k].length();
        }
        return total;
    }

    // named: <base>.c (every prototype, the index constants, the data, the tail), <base>.n.<k>.c (a run of the module's
    // functions in link order, near BUCKET of them, cut after each one whose symbol's hash says so) and <base>.big<k>.c (a
    // giant each). The link lays the system's definitions down first and in one order whatever the program adds, so a run
    // holds the same functions in every program that has them, and a definition more or less changes its own run only: a
    // hash bucket per namespace, their number a power of two of its functions, gave a larger program other files for the
    // same functions. A file's declarations are exactly what its bodies use, sorted: no index, no order of the module's,
    // reaches a bundle's text.
    // A function the link left out (its body one trap) is in a run of such functions, near TRAPS of them: it costs no compile
    // to speak of, and which are left out is the program's. One of ALONE characters or more is a file by itself.
    static final int BUCKET = 8, TRAPS = 512, ALONE = 24 << 10;

    long writeNamed(Path outC) throws IOException {
        String base = outC.getFileName().toString().replaceFirst("\\.c$", "");
        Path dir = outC.toAbsolutePath().getParent();
        int nfi = fimports.size();
        String head = "/* emitted by emit-c (spike.modc.ModC --names) — docs/chicory-selfhost/MODULES-SCOPE.md */\n"
                + "#include \"vsmod.h\"\n#include <math.h>\n#define VS_HIDDEN __attribute__((visibility(\"hidden\")))\n\n"
                + PRELUDE + resultStructs() + "\n";
        files = 0;
        StringBuilder main = new StringBuilder(head).append('\n');
        for (Body b : nbodies) main.append("VS_HIDDEN ").append(decl(b.idx)).append(";\n");
        for (int g = 0; g < gsym.length; g++) {
            if (gsym[g] != null) main.append("VS_HIDDEN const uint32_t ").append(gsym[g]).append(" = ").append(g).append("u;\n");
        }
        for (int f : ixUsed) main.append("VS_HIDDEN const uint32_t IX").append(fsym[f - nfi]).append(" = ").append(f - nfi).append("u;\n");
        main.append(defs).append(out);
        Files.write(outC, main.toString().getBytes(StandardCharsets.UTF_8));
        files++;
        long total = main.length();
        List<Body> giants = new ArrayList<>(), live = new ArrayList<>(), trap = new ArrayList<>();
        for (Body b : nbodies) {
            if (big(b.text)) giants.add(b);
            else if (m.codeSection().getFunctionBody(b.idx - nfi).instructions().get(0).opcode() == OpCode.UNREACHABLE) trap.add(b);
            else live.add(b);
        }
        int runs = 0;
        for (List<Body> l : List.of(live, trap)) {
            int near = l == live ? BUCKET : TRAPS;
            List<Body> run = new ArrayList<>();
            for (Body b : l) {
                if (b.text.length() >= ALONE) {
                    total += writeBundle(dir.resolve(base + ".n." + runs++ + ".c"), head, List.of(b), false);
                    continue;
                }
                run.add(b);
                if (Long.remainderUnsigned(mix(fnv(fsym[b.idx - nfi]), 1), near) != 0) continue;
                total += writeBundle(dir.resolve(base + ".n." + runs++ + ".c"), head, run, false);
                run.clear();
            }
            if (!run.isEmpty()) total += writeBundle(dir.resolve(base + ".n." + runs++ + ".c"), head, run, false);
        }
        giants.sort((x, y) -> fsym[x.idx - nfi].compareTo(fsym[y.idx - nfi]));
        for (int k = 0; k < giants.size(); k++) total += writeBundle(dir.resolve(base + ".big" + k + ".c"), head, List.of(giants.get(k)), true);
        return total;
    }

    long writeBundle(Path file, String head, List<Body> bs, boolean giant) throws IOException {
        int nfi = fimports.size();
        List<Body> sorted = new ArrayList<>(bs);
        sorted.sort((x, y) -> fsym[x.idx - nfi].compareTo(fsym[y.idx - nfi]));
        TreeSet<Integer> imps = new TreeSet<>();
        TreeSet<String> consts = new TreeSet<>(), datas = new TreeSet<>();
        TreeMap<String, Integer> protos = new TreeMap<>();
        for (Body b : sorted) {
            imps.addAll(b.imps);
            consts.addAll(b.consts);
            for (int d : b.datas) datas.add(dsym[d]);
            protos.put(fsym[b.idx - nfi], b.idx);
            for (int f : b.calls) protos.put(fsym[f - nfi], f);
        }
        StringBuilder c = new StringBuilder(head).append('\n');
        for (int i : imps) c.append(importMacro(i));
        for (String k : consts) c.append("extern VS_HIDDEN const uint32_t ").append(k).append(";\n");
        for (String d : datas) c.append("extern VS_HIDDEN const uint8_t ").append(d).append("[];\n");
        for (int f : protos.values()) c.append("VS_HIDDEN ").append(decl(f)).append(";\n");
        c.append('\n');
        for (Body b : sorted) c.append(giant ? wrapBig(b.text) : b.text);
        Files.write(file, c.toString().getBytes(StandardCharsets.UTF_8));
        files++;
        return c.length();
    }

    // ---- types ----

    static char letter(ValType t) {
        if (t.isReference()) return 'r';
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
            case 'r': return "void *";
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
        if (t.returns().size() > 1) return "vs_r_" + results(t);
        return t.returns().isEmpty() ? "void" : ctype(letter(t.returns().get(0)));
    }

    static String results(FunctionType t) {
        StringBuilder s = new StringBuilder();
        for (ValType r : t.returns()) s.append(letter(r));
        return s.toString();
    }

    // more than one result (vsmod.h): returned by value as a struct of them in order, members r0, r1, ...; named by
    // the result letters, so every file and every module spells one layout one way (each definition guarded)
    static String resultStruct(String rs) {
        StringBuilder b = new StringBuilder("#ifndef VS_R_").append(rs).append("\n#define VS_R_").append(rs)
                .append("\ntypedef struct { ");
        for (int k = 0; k < rs.length(); k++) b.append(ctype(rs.charAt(k))).append(" r").append(k).append("; ");
        return b.append("} vs_r_").append(rs).append(";\n#endif\n").toString();
    }

    // every multi-result type of the module's type section (a function's, an import's, a call_indirect's), sorted
    String resultStructs() {
        TreeSet<String> rs = new TreeSet<>();
        for (int t = 0; t < m.typeSection().typeCount(); t++) {
            FunctionType ft = m.typeSection().getType(t);
            if (ft.returns().size() > 1) rs.add(results(ft));
        }
        StringBuilder b = new StringBuilder();
        for (String r : rs) b.append(resultStruct(r));
        return b.toString();
    }

    FunctionType ftype(int funcIdx) {
        if (funcIdx < fimports.size()) return m.typeSection().getType(fimports.get(funcIdx).typeIndex());
        return m.typeSection().getType(m.functionSection().getFunctionType(funcIdx - fimports.size()));
    }

    String fname(int funcIdx) {
        if (cur != null) (funcIdx < fimports.size() ? cur.imps : cur.calls).add(funcIdx);
        return named && funcIdx >= fimports.size() ? fsym[funcIdx - fimports.size()] : "f" + funcIdx;
    }

    // ---- named mode (--names) ----

    boolean named;
    String[] label;  // defined function -> its label; null: unnamed
    String[] fsym;   // defined function -> its C symbol
    String[] gsym;   // defined global -> its offset's constant (G_…), null: by index (the template's own)
    String[] dsym;   // data segment -> its bytes' symbol (D_…); N<dsym> is its index
    final TreeSet<Integer> ixUsed = new TreeSet<>(); // functions a body takes ref.func of: IX<fsym> in the main file
    Body cur;        // the body being emitted: what it references, for its file's declarations

    static final class Body {
        final int idx;
        String text;
        final TreeSet<Integer> calls = new TreeSet<>(), imps = new TreeSet<>(), datas = new TreeSet<>();
        final TreeSet<String> consts = new TreeSet<>();
        Body(int idx) { this.idx = idx; }
    }
    final List<Body> nbodies = new ArrayList<>();

    static String hex16(byte[] b) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-1").digest(b)).substring(0, 16);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    // a label as a C identifier: [A-Za-z0-9] kept, '_' doubled, every other byte _<hex>; a long one cut and hashed
    static String mangle(String l) {
        StringBuilder b = new StringBuilder();
        for (byte x : l.getBytes(StandardCharsets.UTF_8)) {
            int c = x & 0xff;
            if (c < 128 && Character.isLetterOrDigit(c)) b.append((char) c);
            else if (c == '_') b.append("__");
            else b.append('_').append(String.format("%02x", c));
        }
        return b.length() <= 120 ? b.toString() : b.substring(0, 80) + "_h" + hex16(l.getBytes(StandardCharsets.UTF_8));
    }

    static long fnv(String s) {
        long h = 0xcbf29ce484222325L;
        for (byte b : s.getBytes(StandardCharsets.UTF_8)) {
            h ^= (b & 0xff);
            h *= 0x100000001b3L;
        }
        return h;
    }

    void readNames(Path p) throws IOException {
        int nfi = fimports.size(), nf = m.functionSection().functionCount();
        TreeMap<Integer, String> raw = new TreeMap<>();
        for (String l : Files.readAllLines(p, StandardCharsets.UTF_8)) {
            int t = l.indexOf('\t');
            if (t <= 0) continue;
            int ix;
            try { ix = Integer.parseInt(l.substring(0, t)); } catch (NumberFormatException e) { continue; }
            if (ix >= nfi && ix < nfi + nf && !l.substring(t + 1).isEmpty()) raw.put(ix, l.substring(t + 1));
        }
        label = new String[nf];
        fsym = new String[nf];
        for (var e : raw.entrySet()) label[e.getKey() - nfi] = e.getValue();
        // data segments by content
        DataSegment[] segs = m.dataSection().dataSegments();
        dsym = new String[segs.length];
        Map<String, Integer> dseen = new HashMap<>();
        for (int s = 0; s < segs.length; s++) {
            String k = "D_" + hex16(segs[s].data());
            int o = dseen.merge(k, 1, Integer::sum) - 1;
            dsym[s] = o == 0 ? k : k + "_" + o;
        }
        // globals filled from a literal: a memory.init of a segment, then (within 6 instructions, calls by label) the
        // global.set — named by the segment's bytes and those instructions; a global set so twice keeps its index
        int ng = m.globalSection().globalCount();
        gsym = new String[ng];
        String[] key = new String[ng];
        boolean[] twice = new boolean[ng];
        for (int i = 0; i < nf; i++) {
            int at = -100, n = 0, seg = -1;
            StringBuilder between = new StringBuilder();
            for (AnnotatedInstruction in : m.codeSection().getFunctionBody(i).instructions()) {
                OpCode op = in.opcode();
                if (op == OpCode.MEMORY_INIT) { seg = (int) in.operand(0); at = n; between.setLength(0); }
                else if (op == OpCode.GLOBAL_SET && n - at <= 6 && in.operand(0) >= ngi()) {
                    int g = (int) in.operand(0) - ngi();
                    byte[] d = segs[seg].data(), t = between.toString().getBytes(StandardCharsets.UTF_8);
                    byte[] both = new byte[d.length + 1 + t.length];
                    System.arraycopy(d, 0, both, 0, d.length);
                    both[d.length] = '|';
                    System.arraycopy(t, 0, both, d.length + 1, t.length);
                    if (key[g] != null) twice[g] = true;
                    key[g] = "G_" + hex16(both);
                    at = -100;
                } else if (n - at <= 6) {
                    between.append(op.name());
                    if (op == OpCode.CALL) {
                        int f = (int) in.operand(0);
                        between.append(' ').append(f < nfi ? "f" + f : label[f - nfi] != null ? label[f - nfi] : "#" + f);
                    } else for (long x : in.operands()) between.append(' ').append(x);
                    between.append(';');
                }
                n++;
            }
        }
        Map<String, Integer> gseen = new HashMap<>();
        for (int g = 0; g < ng; g++) {
            if (key[g] == null || twice[g]) continue;
            int o = gseen.merge(key[g], 1, Integer::sum) - 1;
            gsym[g] = o == 0 ? key[g] : key[g] + "_" + o;
        }
        nameFunctions();
        named = true;
    }

    // A FUNCTION'S SYMBOL IS ITS DEFINITION'S, NOT ITS PLACE'S. A definition's functions are named by its label, a later one of
    // the same label (an arity, a closure's twin) with its ordinal. Three labels name a pool every definition of the program
    // adds to: the linker's "form<k>", k the form's number in its session, and the ROW/ and TYPED/ rows. Those are named by
    // what they are: a hash of the signature, the locals and the instructions, a callee by its label. They were numbered in
    // link order, so a program with one more form renamed every later one, in its own text and its callers', and the object
    // cache served almost none of the system's files to it (docs/receipts/2026-12-23-first-run.md).
    // Of a pool's functions, equal ones — the same instructions, equal callees all the way down (the classes refined until
    // none splits) — are one C function: every form's module carries the same trap stubs, every definition the same rows.
    int[] canon; // defined function -> the one its C is emitted for (itself, or the first of its equals)

    static long mix(long h, long x) {
        h = (h ^ x) * 0x9e3779b97f4a7c15L;
        return h ^ (h >>> 29);
    }

    void nameFunctions() {
        int nfi = fimports.size(), nf = label.length;
        Map<String, Integer> seen = new HashMap<>();
        String[] base = new String[nf];
        boolean[] own = new boolean[nf]; // named by its label (or, with none, by its index)
        for (int i = 0; i < nf; i++) {
            String l = label[i];
            own[i] = l == null || !(l.matches("form[0-9]+") || l.startsWith("ROW/") || l.startsWith("TYPED/"));
            if (l == null) continue;
            int o = own[i] ? seen.merge(l, 1, Integer::sum) - 1 : 0;
            base[i] = !own[i] && l.startsWith("form") ? "form" : o == 0 ? l : l + "~" + o;
        }
        // what: everything but the callees; said: with each callee's label. callees: the defined ones, in order
        long[] what = new long[nf], what2 = new long[nf], said = new long[nf];
        int[][] callees = new int[nf][];
        int[] cs = new int[16];
        for (int i = 0; i < nf; i++) {
            FunctionBody fb = m.codeSection().getFunctionBody(i);
            long h = fnv(sig(ftype(nfi + i))), s = 7;
            for (ValType t : fb.localTypes()) h = mix(h, letter(t));
            int nc = 0;
            for (AnnotatedInstruction in : fb.instructions()) {
                OpCode op = in.opcode();
                h = mix(h, op.ordinal());
                long[] xs = in.operands();
                switch (op) {
                    case CALL: case REF_FUNC: {
                        int f = (int) xs[0];
                        if (f < nfi) { h = mix(h, ~f); break; }
                        f -= nfi;
                        if (nc == cs.length) cs = java.util.Arrays.copyOf(cs, nc * 2);
                        cs[nc++] = f;
                        s = mix(s, base[f] == null ? f : fnv(base[f]));
                        break;
                    }
                    case CALL_INDIRECT:
                        h = mix(mix(h, fnv(sig(m.typeSection().getType((int) xs[0])))), xs[1]);
                        break;
                    case GLOBAL_GET: case GLOBAL_SET: {
                        int g = (int) xs[0];
                        h = mix(h, g >= ngi() && gsym[g - ngi()] != null ? fnv(gsym[g - ngi()]) : g);
                        break;
                    }
                    case DATA_DROP: h = mix(h, fnv(dsym[(int) xs[0]])); break;
                    case MEMORY_INIT:
                        h = mix(h, fnv(dsym[(int) xs[0]]));
                        for (int k = 1; k < xs.length; k++) h = mix(h, xs[k]);
                        break;
                    case BLOCK: case LOOP: case IF: case TRY_TABLE:
                        if (!BlockType.isEmpty(xs[0]) && !BlockType.isValueType(xs[0])) h = mix(h, fnv(sig(m.typeSection().getType((int) BlockType.typeIndex(xs[0])))));
                        else h = mix(h, xs[0]);
                        if (op == OpCode.TRY_TABLE)
                            for (var c : in.catches()) h = mix(mix(mix(h, c.opcode().ordinal()), c.tag()), c.label());
                        break;
                    default:
                        for (long x : xs) h = mix(h, x);
                }
            }
            what[i] = h;
            said[i] = mix(h, s);
            callees[i] = java.util.Arrays.copyOf(cs, nc);
        }
        // the classes: a function whose label is its own is only itself; the others start as what they are and split until
        // no round splits one. Two hashes a class: these decide what is one function
        for (int i = 0; i < nf; i++) {
            if (own[i]) what[i] = mix(11, i);
            else what[i] = mix(what[i], fnv(base[i]));
            what2[i] = mix(what[i] ^ 0x5bd1e995973a1f27L, 5);
        }
        long[] a = what, b = what2;
        for (int classes = 0;;) {
            Set<Long> now = new HashSet<>();
            long[] a2 = new long[nf], b2 = new long[nf];
            for (int i = 0; i < nf; i++) {
                a2[i] = what[i];
                b2[i] = what2[i];
                if (!own[i]) for (int f : callees[i]) { a2[i] = mix(a2[i], a[f]); b2[i] = mix(b2[i], b[f] ^ 0x2545f4914f6cdd1dL); }
                now.add(a2[i]);
            }
            a = a2;
            b = b2;
            if (now.size() == classes) break;
            classes = now.size();
        }
        canon = new int[nf];
        Map<String, Integer> first = new HashMap<>(), again = new HashMap<>();
        for (int i = 0; i < nf; i++) {
            canon[i] = i;
            if (own[i]) {
                fsym[i] = base[i] != null ? "F_" + mangle(base[i]) : "U_" + (nfi + i);
                continue;
            }
            Integer c = first.putIfAbsent(a[i] + "," + b[i], i);
            if (c != null) {
                canon[i] = c;
                fsym[i] = fsym[c];
                continue;
            }
            String s = base[i] + "~" + String.format("%016x", said[i]);
            int o = again.merge(s, 1, Integer::sum) - 1;
            fsym[i] = "F_" + mangle(o == 0 ? s : s + "." + o);
        }
    }

    // ---- the module ----

    String emit() {
        hdr.append("/* emitted by emit-c (spike.modc.ModC) — docs/chicory-selfhost/MODULES-SCOPE.md */\n");
        hdr.append("#include \"vsmod.h\"\n#include <math.h>\n#define VS_HIDDEN __attribute__((visibility(\"hidden\")))\n\n");
        prelude();
        hdr.append(resultStructs());
        int nf = m.functionSection().functionCount();
        // import trampolines and forward declarations
        for (int i = 0; i < fimports.size(); i++) hdr.append(importMacro(i));
        for (int i = 0; i < nf; i++) {
            int idx = fimports.size() + i;
            hdr.append(fq()).append(decl(idx)).append(";\n");
        }
        hdr.append('\n');
        // globals: one 64-bit slot each
        int ng = m.globalSection().globalCount(); // defined globals
        for (int g = 0; g < ng; g++) letter(m.globalSection().getGlobal(g).valueType());
        for (GlobalImport gi : gimports) letter(gi.type());
        // data segments
        DataSegment[] segs = m.dataSection().dataSegments();
        for (int s = 0; s < segs.length; s++) {
            byte[] d = segs[s].data();
            int dl = Math.max(d.length, 1);
            (split > 1 || named ? defs : hdr).append(named ? "VS_HIDDEN " : dq()).append("const uint8_t ").append(dname(s))
                    .append("[").append(dl).append("] = {");
            StringBuilder db = split > 1 || named ? defs : hdr;
            for (int k = 0; k < d.length; k++) {
                if (k % 24 == 0) db.append("\n  ");
                db.append(d[k] & 0xff).append(',');
            }
            db.append("\n};\n");
            if (named) db.append("VS_HIDDEN const uint32_t N").append(dsym[s]).append(" = ").append(s).append("u;\n");
            if (split > 1 && !named) hdr.append("extern VS_HIDDEN const uint8_t data").append(s).append("[").append(dl).append("];\n");
        }
        // tags and tables are the instance's: the loader allocates defined ones from the descriptor (vsmod.h)
        for (int t = 0; t < ntags(); t++) for (ValType v : m.typeSection().getType(tagTypeIdx(t)).params()) letter(v);
        for (int t = 0; t < m.tableSection().tableCount(); t++) {
            var tb = m.tableSection().getTable(t);
            if (!tb.elementType().equals(ValType.FuncRef)) throw new Unsupported("a table of " + tb.elementType());
            if (tb.limits().min() > (1L << 24)) throw new Unsupported("a table of " + tb.limits().min() + " entries");
        }
        // bodies
        for (int i = 0; i < nf; i++) {
            int idx = fimports.size() + i;
            if (named && canon[i] != i) continue;
            if (named) cur = new Body(idx);
            new Fn(idx, ftype(idx), m.codeSection().getFunctionBody(i)).emit();
            if (named) {
                cur.text = bodies.get(bodies.size() - 1);
                nbodies.add(cur);
                cur = null;
            }
        }
        // init: globals, then active data segments
        // THE INIT IS DATA, NOT STATEMENTS. A run of constant i32 / i64 globals, and of an element segment's own functions, is a
        // const table the init walks in one loop: a linked program's init was one straight-line function of a statement a
        // global and a statement a table slot (70,893 lines of usermanager's module.c)
        // (docs/receipts/2026-12-23-first-run.md). The values, their order and the bounds test are the statements' own
        StringBuilder init_ = new StringBuilder(), idata = new StringBuilder();
        init_.append("static void vsmod_init(vs_inst *I) {\n");
        for (int g = 0; g < ng; g++) {
            Global gl = m.globalSection().getGlobal(g);
            int ge = constRun(g, ng);
            if (ge - g >= INIT_RUN) {
                char k = letter(gl.valueType());
                idata.append("static const ").append(k == 'i' ? "uint32_t" : "uint64_t").append(" GI").append(g).append("[] = {");
                for (int j = g; j < ge; j++) {
                    long v = m.globalSection().getGlobal(j).initInstructions().get(0).operand(0);
                    idata.append((j - g) % 12 == 0 ? "\n  " : " ").append("0x")
                            .append(k == 'i' ? Integer.toHexString((int) v) + "u" : Long.toHexString(v) + "ull").append(',');
                }
                idata.append("\n};\n");
                init_.append("  for (uint32_t k = 0; k < ").append(ge - g).append("u; k++) gset_").append(k).append("(I->globals + ")
                        .append(g).append(" + k, (").append(k == 'i' ? "int32_t" : "int64_t").append(") GI").append(g).append("[k]);\n");
                g = ge - 1;
                continue;
            }
            init_.append("  gset_").append(letter(gl.valueType())).append("(I->globals + ").append(g).append(", ")
                    .append(constExpr(gl.initInstructions(), letter(gl.valueType()))).append(");\n");
        }
        for (int e = 0; e < m.elementSection().elementCount(); e++) {
            Element el = m.elementSection().getElement(e);
            if (el instanceof PassiveElement) continue; // read by table.init (Fn.tableInit) until an elem.drop
            // an active segment is applied and then dropped, a declarative one dropped at once (the spec's instantiation)
            init_.append("  I->edropped[").append(e).append("] = 1;\n");
            if (!(el instanceof ActiveElement)) continue;
            ActiveElement ae = (ActiveElement) el;
            int t = ae.tableIndex();
            init_.append("  { uint32_t o = (uint32_t) ").append(constExpr(ae.offset(), 'i')).append("; vs_table *const tb = I->tables[")
                    .append(t).append("]; if ((uint64_t) o + ").append(ae.initializers().size())
                    .append(" > tb->size) vs_trap(I, \"out of bounds table access\");\n");
            for (int k = 0; k < ae.initializers().size(); k++) {
                Instruction init = ae.initializers().get(k).get(0);
                int ke = k; // the run of this module's own functions from slot k
                while (ke < ae.initializers().size() && ae.initializers().get(ke).get(0).opcode() == OpCode.REF_FUNC
                        && ae.initializers().get(ke).get(0).operand(0) >= fimports.size()) ke++;
                if (ke - k >= INIT_RUN) {
                    idata.append("static const uint32_t EI").append(e).append('_').append(k).append("[] = {");
                    for (int j = k; j < ke; j++)
                        idata.append((j - k) % 16 == 0 ? "\n  " : " ")
                                .append(ae.initializers().get(j).get(0).operand(0) - fimports.size()).append("u,");
                    idata.append("\n};\n");
                    init_.append("    for (uint32_t k = 0; k < ").append(ke - k).append("u; k++) tb->e[o + ").append(k)
                            .append(" + k] = &I->frefs[EI").append(e).append('_').append(k).append("[k]];\n");
                    k = ke - 1;
                    continue;
                }
                if (init.opcode() == OpCode.REF_FUNC) {
                    init_.append("    tb->e[o + ").append(k).append("] = ").append(fref((int) init.operand(0))).append(";\n");
                } else if (init.opcode() == OpCode.REF_NULL) {
                    init_.append("    tb->e[o + ").append(k).append("] = 0;\n");
                } else {
                    throw new Unsupported("element initializer " + init.opcode());
                }
            }
            init_.append("  }\n");
        }
        for (int s = 0; s < segs.length; s++) {
            if (segs[s] instanceof ActiveDataSegment) {
                ActiveDataSegment a = (ActiveDataSegment) segs[s];
                int mem = (int) a.index();
                init_.append("  { uint64_t o = (uint32_t) ").append(constExpr(a.offsetInstructions(), 'i'));
                if (mem == 0) {
                    init_.append("; VS_BCHECK(I, o, ").append(a.data().length).append("); memcpy(I->mem + o, ");
                } else {
                    init_.append("; vs_memory *const m_ = I->memories[").append(mem).append("]; VS_BCHECK_M(I, m_, o, ")
                            .append(a.data().length).append("); memcpy(m_->base + o, ");
                }
                init_.append(dname(s)).append(", ").append(a.data().length).append("); I->dropped[").append(s)
                        .append("] = 1; }\n");
            } else if (!(segs[s] instanceof PassiveDataSegment)) {
                throw new Unsupported("data segment kind " + segs[s].getClass().getSimpleName());
            }
        }
        out.append(idata).append(init_);
        out.append("}\n\n");
        int start = m.startSection().isPresent() ? (int) m.startSection().get().startIndex() : -1;
        // every import, every export, by kind and index (vsmod.h)
        out.append("static const vsmod_import IMPORTS[] = {\n");
        int fi = 0, gi = 0, ti = 0;
        for (Import im : allImports) {
            String kind, sg;
            switch (im.importType()) {
                case FUNCTION: kind = "VSMOD_FUNC"; sg = sig(ftype(fi++)); break;
                case GLOBAL: {
                    GlobalImport g = gimports.get(gi++);
                    kind = "VSMOD_GLOBAL";
                    sg = gsig(g.type(), g.mutabilityType());
                    break;
                }
                case TABLE: kind = "VSMOD_TABLE"; sg = ""; ti++; break;
                case MEMORY: kind = "VSMOD_MEMORY"; sg = ""; break;
                default: {
                    kind = "VSMOD_TAG";
                    StringBuilder t = new StringBuilder();
                    for (ValType v : m.typeSection().getType(((TagImport) im).tagType().typeIdx()).params()) t.append(letter(v));
                    sg = t.toString();
                }
            }
            out.append("  {").append(cstr(im.module())).append(", ").append(cstr(im.name())).append(", ").append(kind)
                    .append(", \"").append(sg).append("\"},\n");
        }
        out.append("  {0, 0, 0, 0}\n};\nstatic const vsmod_export EXPORTS[] = {\n");
        int nexp = 0;
        for (int e = 0; e < m.exportSection().exportCount(); e++) {
            var ex = m.exportSection().getExport(e);
            String kind;
            switch (ex.exportType()) {
                case FUNCTION: kind = "VSMOD_FUNC"; break;
                case TABLE: kind = "VSMOD_TABLE"; break;
                case MEMORY: kind = "VSMOD_MEMORY"; break;
                case GLOBAL: kind = "VSMOD_GLOBAL"; break;
                case TAG: kind = "VSMOD_TAG"; break;
                default: throw new Unsupported("an export of a " + ex.exportType());
            }
            out.append("  {").append(cstr(ex.name())).append(", ").append(kind).append(", ").append(ex.index()).append("u},\n");
            nexp++;
        }
        out.append("  {0, 0, 0}\n};\n");
        int nfi = fimports.size(), nfd = m.functionSection().functionCount();
        out.append("static void *const FUNCS[] = {");
        for (int i = 0; i < nfd; i++) out.append(i % 8 == 0 ? "\n  " : " ").append("(void *) ").append(fname(nfi + i)).append(',');
        out.append(nfd == 0 ? "0" : "").append("\n};\nstatic const uint64_t FSIGS[] = {");
        for (int i = 0; i < nfi + nfd; i++) out.append(i % 8 == 0 ? "\n  " : " ").append(sigLit(sig(ftype(i)))).append(',');
        out.append(nfi + nfd == 0 ? "0" : "").append("\n};\nstatic const char *const GSIGS[] = {");
        for (GlobalImport g : gimports) out.append('"').append(gsig(g.type(), g.mutabilityType())).append("\", ");
        for (int g = 0; g < ng; g++) {
            Global gl = m.globalSection().getGlobal(g);
            out.append('"').append(gsig(gl.valueType(), gl.mutabilityType())).append("\", ");
        }
        out.append("0};\n");
        StringBuilder tmin = new StringBuilder(), tmax = new StringBuilder();
        for (TableImport t : timports) {
            tmin.append(t.limits().min()).append("u, ");
            tmax.append(Math.min(t.limits().max(), 0xffffffffL)).append("u, ");
        }
        for (int t = 0; t < m.tableSection().tableCount(); t++) {
            var tl = m.tableSection().getTable(t).limits();
            tmin.append(tl.min()).append("u, ");
            tmax.append(Math.min(tl.max(), 0xffffffffL)).append("u, ");
        }
        StringBuilder tagn = new StringBuilder();
        for (int t = 0; t < ntags(); t++) tagn.append(m.typeSection().getType(tagTypeIdx(t)).params().size()).append("u, ");
        out.append("static const uint32_t TMIN[] = {").append(tmin).append("0}, TMAX[] = {").append(tmax)
                .append("0}, TAGN[] = {").append(tagn).append("0};\n");
        int nmem = nmemories(), nmi = mimports.size();
        int hasMem = nmem > 0 ? 1 : 0, memImported = nmi > 0 ? 1 : 0;
        long memInit = 0, memMax = 65536;
        int shared = 0;
        StringBuilder minit = new StringBuilder(), mmax = new StringBuilder(), mshared = new StringBuilder();
        for (int k = 0; k < nmem; k++) {
            MemoryLimits ml = k < nmi ? mimports.get(k).limits() : m.memorySection().get().getMemory(k - nmi).limits();
            long ini = ml.initialPages();
            long mx = Math.min(ml.maximumPages(), 65536L);
            int sh = ml.shared() ? 1 : 0;
            if (k == 0) { memInit = ini; memMax = mx; shared = sh; }
            minit.append(ini).append("u, ");
            mmax.append(mx).append("u, ");
            mshared.append(sh).append(", ");
        }
        out.append("static const uint32_t MINIT[] = {").append(minit).append("0}, MMAX[] = {").append(mmax)
                .append("0};\nstatic const int MSHARED[] = {").append(mshared).append("0};\n");
        out.append("static const vsmod_desc DESC = {VSMOD_ABI, ").append(allImports.size()).append(", IMPORTS, ")
                .append(nexp).append(", EXPORTS, ").append(nfi).append(", ").append(nfi + nfd).append(", FUNCS, FSIGS, ")
                .append(ngi()).append(", ").append(ngi() + ng).append(", GSIGS, ").append(timports.size()).append(", ")
                .append(ntables()).append(", TMIN, TMAX, ").append(tagimports.size()).append(", ").append(ntags())
                .append(", TAGN, ").append(hasMem).append(", ").append(memImported).append(", ").append(memInit)
                .append("u, ").append(memMax).append("u, ").append(shared).append(", ").append(segs.length)
                .append(", vsmod_init, ").append(start).append(", ").append(m.elementSection().elementCount())
                .append("u, ").append(nmi).append("u, ").append(nmem).append("u, MINIT, MMAX, MSHARED};\n");
        out.append("__attribute__((visibility(\"default\"))) const vsmod_desc *vsmod_describe(void) { return &DESC; }\n");
        return out.toString();
    }

    String importMacro(int i) {
        FunctionType t = ftype(i);
        StringBuilder h = new StringBuilder("#define f").append(i).append("(I, ...) ((").append(ret(t)).append(" (*)(vs_inst *");
        for (ValType p : t.params()) h.append(", ").append(ctype(letter(p)));
        return h.append(")) (I)->fimp[").append(i).append("].fn)((I)->fimp[").append(i).append("].inst, ##__VA_ARGS__)\n").toString();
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
            if (c == 0) b.append("\\300\\200"); // a NUL (a quoted symbol's text, between its namespace and its name): the bytes C0 80, no UTF-8
            // text's own; vs-embed-native.c's text_of puts the NUL back
            else if (c == '"' || c == '\\') b.append('\\').append((char) c);
            else if (c >= 32 && c < 127) b.append((char) c);
            else b.append(String.format("\\%03o", c));
        }
        return b.append('"').toString();
    }

    static final int INIT_RUN = 16; // shorter runs stay statements

    /** the end of the run of globals from g whose init is one i32.const (or one i64.const) of g's own type */
    int constRun(int g, int ng) {
        ValType ty = m.globalSection().getGlobal(g).valueType();
        char k = letter(ty);
        OpCode want = k == 'i' ? OpCode.I32_CONST : k == 'l' ? OpCode.I64_CONST : null;
        int e = g;
        while (want != null && e < ng && letter(m.globalSection().getGlobal(e).valueType()) == k
                && m.globalSection().getGlobal(e).initInstructions().get(0).opcode() == want) e++;
        return e;
    }

    String constExpr(List<Instruction> ins, char k) {
        if (ins.size() < 1) throw new Unsupported("empty constant expression");
        Instruction i = ins.get(0);
        switch (i.opcode()) {
            case I32_CONST: return lit('i', i.operand(0));
            case I64_CONST: return lit('l', i.operand(0));
            case F32_CONST: return lit('f', i.operand(0));
            case F64_CONST: return lit('d', i.operand(0));
            case GLOBAL_GET: return "gget_" + k + "(" + gslot((int) i.operand(0)) + ")";
            case REF_NULL: return "((void *) 0)";
            case REF_FUNC: return "((void *) " + fref((int) i.operand(0)) + ")";
            default: throw new Unsupported("constant expression " + i.opcode());
        }
    }

    static String lit(char k, long bits) {
        switch (k) {
            case 'i': return "((int32_t) 0x" + Integer.toHexString((int) bits) + "u)";
            case 'l': return "((int64_t) 0x" + Long.toHexString(bits) + "ull)";
            case 'f': return "f32_bits(0x" + Integer.toHexString((int) bits) + "u)";
            case 'd': return "f64_bits(0x" + Long.toHexString(bits) + "ull)";
            case 'r': return "((void *) 0)";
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
        final int[][] maxSlot = new int[1][5];
        int labels;
        boolean hasTry;
        int handlers;
        final Map<Ctrl, List<int[]>> cuts = new LinkedHashMap<>(); // a block's cuts (outline): {code's length, the text leaves}

        Fn(int idx, FunctionType type, FunctionBody body) {
            this.idx = idx;
            this.type = type;
            this.body = body;
            for (ValType p : type.params()) locals.add(letter(p));
            for (ValType l : body.localTypes()) locals.add(letter(l));
            for (AnnotatedInstruction in : body.instructions()) {
                if (in.opcode() == OpCode.TRY_TABLE) hasTry = true;
            }
        }

        final class Ctrl {
            final String kind; // func, block, loop, if
            final int height;
            final List<Character> params;
            final List<Character> results;
            final String endLabel;
            final String loopLabel;
            String elseLabel;
            String handler; // try: its vs_handler variable
            List<CatchOpCode.Catch> catches;
            boolean unreachable;
            boolean sawElse;
            boolean left; // the text since this block's last cut leaves it (leaves)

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
            int ki = "ilfdr".indexOf(k);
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

        // the try_tables a branch to ctrls[target] leaves: every try above it, and the target itself when it is a try
        // (its label is its end, outside its body)
        void popHandlers(int target) {
            for (int c = ctrls.size() - 1; c >= target; c--) {
                Ctrl k = ctrls.get(c);
                if (k.kind.equals("try")) line("I->thr->handlers = " + k.handler + ".prev;");
            }
        }

        void branchTo(int depth) {
            int ti = ctrls.size() - 1 - depth;
            Ctrl t = ctrls.get(ti);
            leaves(ti);
            if (t.kind.equals("func")) {
                emitReturn();
                return;
            }
            moveDown(t.branchTypes(), t.height);
            popHandlers(ti);
            line("goto " + t.branchLabel() + ";");
        }

        // a branch carrying given values (a catch clause's payload), from outside any try still on the chain
        void branchWith(int depth, List<String> vals, List<Character> ks) {
            int ti = ctrls.size() - 1 - depth;
            Ctrl t = ctrls.get(ti);
            leaves(ti);
            if (t.kind.equals("func")) {
                leaves(0);
                if (hasTry) line("I->thr->handlers = hsave;");
                line("VS_NOTAIL;");
                if (vals.isEmpty()) line("return;");
                else if (vals.size() == 1) line("return " + vals.get(0) + ";");
                else line("return (" + ret(type) + ") {" + String.join(", ", vals) + "};");
                return;
            }
            for (int i = 0; i < vals.size(); i++) line(slot(t.height + i, ks.get(i)) + " = " + vals.get(i) + ";");
            popHandlers(ti);
            line("goto " + t.branchLabel() + ";");
        }

        // a call with more than one result: its struct, then each member pushed in order
        String unpack(FunctionType t, String call) {
            StringBuilder b = new StringBuilder("{ const " + ret(t) + " r_ = " + call + ";");
            for (int k = 0; k < t.returns().size(); k++) {
                b.append(' ').append(push(letter(t.returns().get(k)))).append(" = r_.r").append(k).append(';');
            }
            return b.append(" }").toString();
        }

        void emitReturn() {
            leaves(0);
            if (hasTry) line("I->thr->handlers = hsave;");
            line("VS_NOTAIL;");
            int nr = type.returns().size();
            if (nr == 0) line("return;");
            else if (nr == 1) line("return " + top(0) + ";");
            else {
                List<String> vals = new ArrayList<>();
                for (int k = 0; k < nr; k++) vals.add(top(nr - 1 - k));
                line("return (" + ret(type) + ") {" + String.join(", ", vals) + "};");
            }
        }

        String encode(char k, String v) {
            switch (k) {
                case 'i': return "(uint64_t) (uint32_t) " + v;
                case 'l': return "(uint64_t) " + v;
                case 'f': return "(uint64_t) f32_to_bits(" + v + ")";
                case 'd': return "f64_to_bits(" + v + ")";
                default: return "(uint64_t) (uintptr_t) " + v;
            }
        }

        String decode(char k, String v) {
            switch (k) {
                case 'i': return "(int32_t) (uint32_t) " + v;
                case 'l': return "(int64_t) " + v;
                case 'f': return "f32_bits((uint32_t) " + v + ")";
                case 'd': return "f64_bits(" + v + ")";
                default: return "(void *) (uintptr_t) " + v;
            }
        }

        List<Character> tagTypes(int tag) {
            return letters(m.typeSection().getType(tagTypeIdx(tag)).params());
        }

        // the text now emitted leaves every open block from ctrls[target] in: a branch to it, a return (0), or a try's own handler
        void leaves(int target) {
            for (int c = target; c < ctrls.size(); c++) ctrls.get(c).left = true;
        }

        void unreachableNow() {
            cur().unreachable = true;
        }

        void emit() {
            ctrls.add(new Ctrl("func", 0, new ArrayList<>(), letters(type.returns())));
            for (AnnotatedInstruction in : body.instructions()) {
                step(in);
                if (!ctrls.isEmpty() && stack.size() == cur().height && !cur().unreachable) {
                    cuts.computeIfAbsent(cur(), k -> new ArrayList<>()).add(new int[] {code.length(), cur().left ? 1 : 0});
                    cur().left = false;
                }
            }
            String vol = hasTry ? "volatile " : ""; // C: locals live across setjmp must be volatile
            String head = decl(idx);
            if (hasTry) {
                for (int p = 0; p < type.params().size(); p++) head = head.replace(" l" + p + ",", " p" + p + ",").replace(" l" + p + ")", " p" + p + ")");
            }
            StringBuilder fo = new StringBuilder();
            if (big(code.toString()) && outline(fo, vol, head)) {
                bodies.add(fo.toString());
                return;
            }
            fo.append(fq()).append(head).append(" {\n");
            if (hasTry) {
                fo.append("  vs_handler *const hsave = I->thr->handlers;\n");
                for (int p = 0; p < type.params().size(); p++) {
                    fo.append("  ").append(vol).append(ctype(locals.get(p))).append(" l").append(p).append(" = p").append(p).append(";\n");
                }
                for (int h = 0; h < handlers; h++) fo.append("  vs_handler h").append(h).append(";\n");
            }
            for (int l = type.params().size(); l < locals.size(); l++) {
                fo.append("  ").append(vol).append(ctype(locals.get(l))).append(" l").append(l).append(" = 0;\n");
            }
            // Stack slots are never volatile: a catch truncates the operand stack to its try_table's entry height, so a
            // slot below that height is not written between the setjmp and a longjmp to it (Wasm validation keeps the
            // body above its entry height), which C 7.13.2.1 makes determinate, and a slot above it is dead after the
            // catch, which writes its payload there. Only the locals can change inside the body and be read after it.
            for (int ki = 0; ki < 5; ki++) {
                char k = "ilfdr".charAt(ki);
                for (int d = 0; d < maxSlot[0][ki]; d++) {
                    fo.append("  ").append(ctype(k)).append(" s").append(k).append(d).append(";\n");
                }
            }
            fo.append(code).append("}\n\n");
            bodies.add(fo.toString());
        }

        // A GIANT IN PARTS. A linked program's _start and its boot are straight lines of tens of thousands of statements in one
        // try_table, and a compiler's passes over one function are superlinear in its length even at -O0. So a giant is cut where
        // a block has nothing of its own on the operand stack (what is below it, it cannot read): in the block with the most
        // text between cuts that does not leave it (no branch to it or past it, no return, no handler of its own), each such
        // stretch of about PART_LINES lines is a function of its own over the instance and the giant's locals, called where it
        // stood; the rest stays. The locals are one struct for the whole giant (volatile where it has a try, as they were), so
        // a throw out of a part leaves them as the catch reads them. false: under two parts' text, the giant emitted whole
        static final int PART_LINES = 2000;

        boolean outline(StringBuilder fo, String vol, String head) {
            List<int[]> best = null;
            int most = 2 * PART_LINES - 1;
            for (List<int[]> c : cuts.values()) {
                int k = 0;
                for (int i = 1; i < c.size(); i++) if (c.get(i)[1] == 0) k += lines(c.get(i - 1)[0], c.get(i)[0]);
                if (k > most) { most = k; best = c; }
            }
            if (best == null) return false;
            String nm = fname(idx), ty = nm + "_L";
            StringBuilder slots = new StringBuilder(), parts = new StringBuilder(), main = new StringBuilder();
            for (int ki = 0; ki < 5; ki++)
                for (int d = 0; d < maxSlot[0][ki]; d++)
                    slots.append("  ").append(ctype("ilfdr".charAt(ki))).append(" s").append("ilfdr".charAt(ki)).append(d).append(";\n");
            int from = best.get(0)[0], at = from, n = 0;
            main.append(code, 0, from);
            for (int c = 1; c < best.size(); c++) {
                int to = best.get(c)[0];
                boolean left = best.get(c)[1] == 1;
                if (left || c == best.size() - 1 || lines(from, to) >= PART_LINES) {
                    int end = left ? at : to; // [from, end) is a part; [at, to) stays when it leaves the block
                    if (lines(from, end) > 64) {
                        String pn = nm + "_c" + n++;
                        parts.append("static __attribute__((noinline)) void ").append(pn).append("(vs_inst *I, ").append(ty).append(" *const L) {\n")
                                .append(slots).append(code, from, end).append("}\n");
                        main.append("  ").append(pn).append("(I, L);\n");
                    } else main.append(code, from, end);
                    if (left) main.append(code, at, to);
                    from = to;
                }
                at = to;
            }
            main.append(code, from, code.length());
            fo.append("typedef struct {");
            for (int p = 0; p < locals.size(); p++) fo.append(' ').append(vol).append(ctype(locals.get(p))).append(" l").append(p).append(';');
            fo.append(locals.isEmpty() ? " int32_t none;" : "").append(" } ").append(ty).append(";\n");
            fo.append(fq()).append(decl(idx)).append(";\n");
            StringBuilder defs = new StringBuilder(), undefs = new StringBuilder();
            for (int p = 0; p < locals.size(); p++) {
                defs.append("#define l").append(p).append(" (L->l").append(p).append(")\n");
                undefs.append("#undef l").append(p).append('\n');
            }
            int np = type.params().size();
            for (int p = 0; p < np; p++) head = head.replace(" l" + p + ",", " p" + p + ",").replace(" l" + p + ")", " p" + p + ")");
            fo.append(defs).append(parts).append(fq()).append(head).append(" {\n  ").append(ty).append(" L_, *const L = &L_;\n");
            if (hasTry) fo.append("  vs_handler *const hsave = I->thr->handlers;\n");
            for (int h = 0; h < handlers; h++) fo.append("  vs_handler h").append(h).append(";\n");
            for (int p = 0; p < locals.size(); p++) fo.append("  l").append(p).append(" = ").append(p < np ? "p" + p : "0").append(";\n");
            fo.append(slots).append(main).append("}\n").append(undefs).append('\n');
            return true;
        }

        int lines(int from, int to) {
            int k = 0;
            for (int i = from; i < to; i++) if (code.charAt(i) == '\n') k++;
            return k;
        }

        void step(AnnotatedInstruction in) {
            OpCode op = in.opcode();
            Ctrl c = cur();
            if (c.unreachable) { // skip to this block's end, keeping nested structure balanced
                switch (op) {
                    case BLOCK:
                    case LOOP:
                    case IF:
                    case TRY_TABLE:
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
                    b.left = true;
                    b.unreachable = false;
                    while (stack.size() > b.height) pop();
                    stack.addAll(b.params);
                    return;
                }
                case END: {
                    Ctrl b = ctrls.remove(ctrls.size() - 1);
                    if (b.kind.equals("try")) {
                        if (!b.unreachable) {
                            line("I->thr->handlers = " + b.handler + ".prev;");
                            line("goto " + b.endLabel + ";");
                        }
                        line(b.elseLabel + ": ;"); // the catch dispatch, entered from setjmp's second return
                        line("I->thr->handlers = " + b.handler + ".prev;");
                        line("{ vs_exn *const ex = I->thr->exn;");
                        for (CatchOpCode.Catch k : b.catches) {
                            boolean all = k.opcode() == CatchOpCode.CATCH_ALL || k.opcode() == CatchOpCode.CATCH_ALL_REF;
                            boolean ref = k.opcode() == CatchOpCode.CATCH_REF || k.opcode() == CatchOpCode.CATCH_ALL_REF;
                            List<String> vals = new ArrayList<>();
                            List<Character> ks = new ArrayList<>();
                            if (!all) {
                                List<Character> tt = tagTypes(k.tag());
                                for (int v = 0; v < tt.size(); v++) {
                                    vals.add(decode(tt.get(v), "ex->v[" + v + "]"));
                                    ks.add(tt.get(v));
                                }
                            }
                            if (ref) {
                                vals.add("(void *) ex");
                                ks.add('r');
                            }
                            code.append("  if (").append(all ? "1" : "ex->tag == I->tags[" + k.tag() + "]").append(") {\n");
                            branchWith(k.label(), vals, ks);
                            code.append("  }\n");
                        }
                        line("vs_throw(I, ex); }");
                        while (stack.size() > b.height) pop();
                        stack.addAll(b.results);
                        line(b.endLabel + ": ;");
                        return;
                    }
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
                    else line(unpack(t, call));
                    return;
                }
                case DROP:
                    pop();
                    return;
                case TRY_TABLE: {
                    List<Character>[] sg = blockSig(in.operand(0));
                    leaves(0); // its handler is the giant's own variable (outline)
                    Ctrl b = new Ctrl("try", stack.size() - sg[0].size(), sg[0], sg[1]);
                    b.handler = "h" + (handlers++);
                    b.elseLabel = "L" + (labels++);
                    b.catches = in.catches();
                    ctrls.add(b);
                    line(b.handler + ".prev = I->thr->handlers; I->thr->handlers = &" + b.handler + ";");
                    line("if (setjmp(" + b.handler + ".jb)) goto " + b.elseLabel + ";");
                    return;
                }
                case THROW: {
                    int tag = (int) in.operand(0);
                    List<Character> tt = tagTypes(tag);
                    int n = tt.size();
                    StringBuilder b = new StringBuilder("{ vs_exn *const ex = vs_exn_new(I, I->tags[" + tag + "], " + n + ");");
                    for (int v = 0; v < n; v++) b.append(" ex->v[").append(v).append("] = ").append(encode(tt.get(v), top(n - 1 - v))).append(';');
                    for (int v = 0; v < n; v++) pop();
                    line(b.append(" vs_throw(I, ex); }").toString());
                    unreachableNow();
                    return;
                }
                case THROW_REF: {
                    String e = top(0);
                    pop();
                    line("if (!" + e + ") vs_trap(I, \"null exception reference\"); vs_throw(I, (vs_exn *) " + e + ");");
                    unreachableNow();
                    return;
                }
                case CALL_INDIRECT: {
                    int ti = (int) in.operand(0);
                    int tb = (int) in.operand(1);
                    FunctionType t = m.typeSection().getType(ti);
                    String ix = top(0);
                    pop();
                    int n = t.params().size();
                    StringBuilder args = new StringBuilder();
                    StringBuilder ptype = new StringBuilder(ret(t) + " (*)(vs_inst *");
                    for (int q = 0; q < n; q++) {
                        args.append(", ").append(top(n - 1 - q));
                        ptype.append(", ").append(ctype(letter(t.params().get(q))));
                    }
                    ptype.append(')');
                    for (int q = 0; q < n; q++) pop();
                    line("{ vs_table *const tb_ = I->tables[" + tb + "]; uint32_t ci = (uint32_t) " + ix
                            + "; if (ci >= tb_->size) vs_trap(I, \"undefined element\"); const vs_ref *const rf = tb_->e[ci]; "
                            + "if (!rf) vs_trap(I, \"uninitialized element\"); if (rf->sig != " + sigLit(sig(t))
                            + ") vs_trap(I, \"indirect call type mismatch\");");
                    String call = "((" + ptype + ") rf->fn)(rf->inst" + args + ")";
                    if (t.returns().isEmpty()) line("  " + call + "; }");
                    else if (t.returns().size() == 1) line("  " + push(letter(t.returns().get(0))) + " = " + call + "; }");
                    else line("  " + unpack(t, call) + " }");
                    return;
                }
                case REF_NULL:
                    line(push('r') + " = (void *) 0;");
                    return;
                case REF_IS_NULL: {
                    String r = top(0);
                    pop();
                    line(push('i') + " = (" + r + " == 0);");
                    return;
                }
                case REF_FUNC: {
                    int f = (int) in.operand(0);
                    line(push('r') + " = (void *) " + fref(f) + ";");
                    return;
                }
                case ATOMIC_FENCE:
                    line("__atomic_thread_fence(__ATOMIC_SEQ_CST);");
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
                    char k = letter(gtype(g));
                    line(push(k) + " = gget_" + k + "(" + gslot(g) + ");");
                    return;
                }
                case GLOBAL_SET: {
                    int g = (int) in.operand(0);
                    char k = letter(gtype(g));
                    line("gset_" + k + "(" + gslot(g) + ", " + top(0) + ");");
                    pop();
                    return;
                }
                case I32_CONST: line(push('i') + " = " + lit('i', in.operand(0)) + ";"); return;
                case I64_CONST: line(push('l') + " = " + lit('l', in.operand(0)) + ";"); return;
                case F32_CONST: line(push('f') + " = " + lit('f', in.operand(0)) + ";"); return;
                case F64_CONST: line(push('d') + " = " + lit('d', in.operand(0)) + ";"); return;
                case MEMORY_SIZE: {
                    int mem = in.operandCount() > 0 ? (int) in.operand(0) : 0;
                    line(push('i') + " = (int32_t) " + (mem == 0 ? "I->memory->pages" : "I->memories[" + mem + "]->pages") + ";");
                    return;
                }
                case MEMORY_GROW: {
                    int mem = in.operandCount() > 0 ? (int) in.operand(0) : 0;
                    line(top(0) + " = " + (mem == 0 ? "vs_memory_grow(I, (uint32_t) " + top(0) + ")" : "vs_memory_grow_idx(I, " + mem + "u, (uint32_t) " + top(0) + ")") + ";");
                    return;
                }
                case MEMORY_FILL: {
                    int mem = in.operandCount() > 0 ? (int) in.operand(0) : 0;
                    String n = top(0), v = top(1), d = top(2);
                    pop(); pop(); pop();
                    if (mem == 0) {
                        line("VS_BCHECK(I, (uint32_t) " + d + ", (uint32_t) " + n + "); memset(I->mem + (uint32_t) " + d
                                + ", (int) " + v + ", (uint32_t) " + n + ");");
                    } else {
                        line("{ vs_memory *const m_ = I->memories[" + mem + "]; VS_BCHECK_M(I, m_, (uint32_t) " + d + ", (uint32_t) " + n + "); memset(m_->base + (uint32_t) " + d
                                + ", (int) " + v + ", (uint32_t) " + n + "); }");
                    }
                    return;
                }
                case MEMORY_COPY: {
                    int dmem = in.operandCount() > 0 ? (int) in.operand(0) : 0;
                    int smem = in.operandCount() > 1 ? (int) in.operand(1) : 0;
                    String n = top(0), s = top(1), d = top(2);
                    pop(); pop(); pop();
                    if (dmem == 0 && smem == 0) {
                        line("VS_BCHECK(I, (uint32_t) " + s + ", (uint32_t) " + n + "); VS_BCHECK(I, (uint32_t) " + d
                                + ", (uint32_t) " + n + "); memmove(I->mem + (uint32_t) " + d + ", I->mem + (uint32_t) "
                                + s + ", (uint32_t) " + n + ");");
                    } else {
                        line("{ vs_memory *const dm_ = I->memories[" + dmem + "], *const sm_ = I->memories[" + smem + "]; "
                                + "VS_BCHECK_M(I, sm_, (uint32_t) " + s + ", (uint32_t) " + n + "); VS_BCHECK_M(I, dm_, (uint32_t) " + d
                                + ", (uint32_t) " + n + "); memmove(dm_->base + (uint32_t) " + d + ", sm_->base + (uint32_t) "
                                + s + ", (uint32_t) " + n + "); }");
                    }
                    return;
                }
                case MEMORY_INIT: {
                    int seg = (int) in.operand(0);
                    int mem = in.operandCount() > 1 ? (int) in.operand(1) : 0;
                    String n = top(0), s = top(1), d = top(2);
                    pop(); pop(); pop();
                    int len = m.dataSection().getDataSegment(seg).data().length;
                    if (mem == 0) {
                        line("{ uint32_t sl = I->dropped[" + dropIdx(seg) + "] ? 0u : " + len + "u; if ((uint64_t)(uint32_t) " + s
                                + " + (uint32_t) " + n + " > sl) vs_trap(I, \"out of bounds memory access\"); VS_BCHECK(I, "
                                + "(uint32_t) " + d + ", (uint32_t) " + n + "); memcpy(I->mem + (uint32_t) " + d
                                + ", " + dname(seg) + " + (uint32_t) " + s + ", (uint32_t) " + n + "); }");
                    } else {
                        line("{ vs_memory *const m_ = I->memories[" + mem + "]; uint32_t sl = I->dropped[" + dropIdx(seg) + "] ? 0u : " + len + "u; if ((uint64_t)(uint32_t) " + s
                                + " + (uint32_t) " + n + " > sl) vs_trap(I, \"out of bounds memory access\"); VS_BCHECK_M(I, m_, "
                                + "(uint32_t) " + d + ", (uint32_t) " + n + "); memcpy(m_->base + (uint32_t) " + d
                                + ", " + dname(seg) + " + (uint32_t) " + s + ", (uint32_t) " + n + "); }");
                    }
                    return;
                }
                case DATA_DROP:
                    line("I->dropped[" + dropIdx((int) in.operand(0)) + "] = 1;");
                    return;
                case TABLE_GET: {
                    String ix = top(0);
                    pop();
                    line("{ vs_table *const tb_ = I->tables[" + in.operand(0) + "]; uint32_t ti = (uint32_t) " + ix
                            + "; if (ti >= tb_->size) vs_trap(I, \"out of bounds table access\"); " + push('r')
                            + " = (void *) tb_->e[ti]; }");
                    return;
                }
                case TABLE_SET: {
                    String v = top(0), ix = top(1);
                    pop();
                    pop();
                    line("{ vs_table *const tb_ = I->tables[" + in.operand(0) + "]; uint32_t ti = (uint32_t) " + ix
                            + "; if (ti >= tb_->size) vs_trap(I, \"out of bounds table access\"); tb_->e[ti] = (const vs_ref *) "
                            + v + "; }");
                    return;
                }
                case TABLE_SIZE:
                    line(push('i') + " = (int32_t) I->tables[" + in.operand(0) + "]->size;");
                    return;
                case TABLE_GROW: {
                    String d = top(0), v = top(1);
                    pop();
                    pop();
                    line(push('i') + " = vs_table_grow(I, I->tables[" + in.operand(0) + "], (uint32_t) " + d + ", (const vs_ref *) "
                            + v + ");");
                    return;
                }
                case TABLE_FILL: {
                    String n = top(0), v = top(1), d = top(2);
                    pop();
                    pop();
                    pop();
                    line("{ vs_table *const tb_ = I->tables[" + in.operand(0) + "]; uint32_t td = (uint32_t) " + d
                            + ", tn = (uint32_t) " + n + "; if ((uint64_t) td + tn > tb_->size) vs_trap(I, \"out of bounds table access\"); "
                            + "for (uint32_t k = 0; k < tn; k++) tb_->e[td + k] = (const vs_ref *) " + v + "; }");
                    return;
                }
                case TABLE_COPY: { // operands: destination table, source table; both ranges checked before any entry moves
                    String n = top(0), s = top(1), d = top(2);
                    pop();
                    pop();
                    pop();
                    line("{ vs_table *const td_ = I->tables[" + in.operand(0) + "], *const ts_ = I->tables[" + in.operand(1)
                            + "]; uint32_t td = (uint32_t) " + d + ", ts = (uint32_t) " + s + ", tn = (uint32_t) " + n
                            + "; if ((uint64_t) ts + tn > ts_->size || (uint64_t) td + tn > td_->size) "
                            + "vs_trap(I, \"out of bounds table access\"); "
                            + "memmove((void *) (td_->e + td), ts_->e + ts, (size_t) tn * sizeof *td_->e); }");
                    return;
                }
                case TABLE_INIT: { // operands: element segment, table
                    String n = top(0), s = top(1), d = top(2);
                    pop();
                    pop();
                    pop();
                    tableInit((int) in.operand(0), (int) in.operand(1), d, s, n);
                    return;
                }
                case ELEM_DROP:
                    line("I->edropped[" + in.operand(0) + "] = 1;");
                    return;
                default:
                    if (load(op, in) || store(op, in) || numeric(op) || atomic(op, in)) return;
                    throw new Unsupported("opcode " + op + " in function " + idx);
            }
        }

        // table.init: a passive segment's entries as this instance's refs (an active or declarative one is dropped from
        // instantiation on, so it has none); the source range is checked against the segment's length, 0 once dropped,
        // and the destination against the table, both before any entry is written
        void tableInit(int seg, int tab, String d, String s, String n) {
            Element el = m.elementSection().getElement(seg);
            StringBuilder b = new StringBuilder("{ vs_table *const tb_ = I->tables[" + tab + "]; uint32_t td = (uint32_t) " + d
                    + ", ts = (uint32_t) " + s + ", tn = (uint32_t) " + n + ", sl = I->edropped[" + seg + "] ? 0u : ");
            int len = el instanceof PassiveElement ? el.initializers().size() : 0;
            b.append(len).append("u; if ((uint64_t) ts + tn > sl || (uint64_t) td + tn > tb_->size) "
                    + "vs_trap(I, \"out of bounds table access\");");
            if (len > 0) {
                b.append(" const vs_ref *const it_[").append(len).append("] = {");
                for (int k = 0; k < len; k++) {
                    Instruction init = el.initializers().get(k).get(0);
                    if (init.opcode() == OpCode.REF_FUNC) b.append(fref((int) init.operand(0)));
                    else if (init.opcode() == OpCode.REF_NULL) b.append('0');
                    else throw new Unsupported("element initializer " + init.opcode());
                    b.append(k + 1 < len ? ", " : "");
                }
                b.append("}; for (uint32_t k = 0; k < tn; k++) tb_->e[td + k] = it_[ts + k];");
            }
            line(b.append(" }").toString());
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
            int mem = in.operandCount() > 2 ? (int) in.operand(2) : 0;
            if (mem == 0) line(push(k) + " = " + fn + "(I, (uint32_t) " + a + ", " + Long.toUnsignedString(in.operand(1)) + "u);");
            else line(push(k) + " = " + fn.replace("ld_", "ldm_") + "(I, I->memories[" + mem + "], (uint32_t) " + a + ", " + Long.toUnsignedString(in.operand(1)) + "u);");
            return true;
        }

        // (I32|I64)_ATOMIC_(LOAD|STORE)(8|16|32)?(_U)? and (I32|I64)_ATOMIC_RMW(8|16|32)?_<OP>(_U)?: sequentially
        // consistent __atomic builtins on the guest's memory, aligned or trapping; narrow results zero-extended
        boolean atomic(OpCode op, AnnotatedInstruction in) {
            String n = op.name();
            int mem = in.operandCount() > 2 ? (int) in.operand(2) : 0;
            java.util.function.BiFunction<String, String, String> ea = (addr, wid) -> mem == 0
                    ? "aea(I, (uint32_t) " + addr + ", " + Long.toUnsignedString(in.operand(1)) + "u, " + wid + ")"
                    : "aeam(I, I->memories[" + mem + "], (uint32_t) " + addr + ", " + Long.toUnsignedString(in.operand(1)) + "u, " + wid + ")";
            if (n.equals("MEM_ATOMIC_WAIT32") || n.equals("MEM_ATOMIC_WAIT64")) {
                boolean w64 = n.endsWith("64");
                String to = top(0), exp = top(1), a = top(2);
                pop();
                pop();
                pop();
                line(push('i') + " = vs_atomic_wait" + (w64 ? "64" : "32") + "(I, " + ea.apply(a, w64 ? "8" : "4")
                        + ", (" + (w64 ? "uint64_t" : "uint32_t") + ") " + exp + ", (int64_t) " + to + ");");
                return true;
            }
            if (n.equals("MEM_ATOMIC_NOTIFY")) {
                String c = top(0), a = top(1);
                pop();
                pop();
                line(push('i') + " = vs_atomic_notify(I, " + ea.apply(a, "4") + ", (uint32_t) " + c + ");");
                return true;
            }
            java.util.regex.Matcher mm = java.util.regex.Pattern
                    .compile("(I32|I64)_ATOMIC_(LOAD|STORE|RMW)(8|16|32)?(?:_(ADD|SUB|AND|OR|XOR|XCHG|CMPXCHG))?(_U)?").matcher(n);
            if (!mm.matches()) return false;
            boolean wide = mm.group(1).equals("I64");
            int w = mm.group(3) != null ? Integer.parseInt(mm.group(3)) / 8 : wide ? 8 : 4;
            String ut = w == 1 ? "uint8_t" : w == 2 ? "uint16_t" : w == 4 ? "uint32_t" : "uint64_t";
            char rk = wide ? 'l' : 'i';
            String res = wide ? "(int64_t) (uint64_t) " : "(int32_t) (uint32_t) ";
            String ws = Integer.toString(w);
            switch (mm.group(2)) {
                case "LOAD": {
                    String a = top(0);
                    pop();
                    line(push(rk) + " = " + res + "__atomic_load_n((" + ut + " *) " + ea.apply(a, ws) + ", __ATOMIC_SEQ_CST);");
                    return true;
                }
                case "STORE": {
                    String v = top(0), a = top(1);
                    pop();
                    pop();
                    line("__atomic_store_n((" + ut + " *) " + ea.apply(a, ws) + ", (" + ut + ") " + v + ", __ATOMIC_SEQ_CST);");
                    return true;
                }
                default: {
                    String rmw = mm.group(4);
                    if (rmw.equals("CMPXCHG")) {
                        String repl = top(0), exp = top(1), a = top(2);
                        pop();
                        pop();
                        pop();
                        String dst = push(rk);
                        line("{ " + ut + " ex = (" + ut + ") " + exp + "; __atomic_compare_exchange_n((" + ut + " *) " + ea.apply(a, ws)
                                + ", &ex, (" + ut + ") " + repl + ", 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); " + dst + " = " + res + "ex; }");
                        return true;
                    }
                    String fn = rmw.equals("XCHG") ? "__atomic_exchange_n" : "__atomic_fetch_" + rmw.toLowerCase();
                    String v = top(0), a = top(1);
                    pop();
                    pop();
                    line(push(rk) + " = " + res + fn + "((" + ut + " *) " + ea.apply(a, ws) + ", (" + ut + ") " + v + ", __ATOMIC_SEQ_CST);");
                    return true;
                }
            }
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
            int mem = in.operandCount() > 2 ? (int) in.operand(2) : 0;
            if (mem == 0) line(fn + "(I, (uint32_t) " + a + ", " + Long.toUnsignedString(in.operand(1)) + "u, " + v + ");");
            else line(fn.replace("st_", "stm_") + "(I, I->memories[" + mem + "], (uint32_t) " + a + ", " + Long.toUnsignedString(in.operand(1)) + "u, " + v + ");");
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
        hdr.append(PRELUDE);
    }

    static final String PRELUDE = String.join("\n",
            // VS_NOTAIL, before every return: a call is never the function's last act, so the C compiler cannot make it
            // a jump. Wasm has no tail calls (wasmtime exhausts the stack and traps on a recursion without end); GCC's
            // sibling-call and tail-recursion passes (accumulators included) made one a loop without end — MEASURED
            // (the M6 agent's traps case p, re-derived 2026-11-23): wasmtime rc 134, native killed after its timeout.
            // An empty volatile asm emits nothing; it only keeps the call from being last.
            "#define VS_NOTAIL __asm__ __volatile__(\"\")",
            "static inline void *aea(vs_inst *I, uint32_t a, uint32_t off, uint32_t w) { uint64_t e = (uint64_t) a + off; "
                    + "VS_BCHECK(I, e, w); if (e & (w - 1)) vs_trap(I, \"unaligned atomic\"); return I->mem + e; }",
            "static inline void *aeam(vs_inst *I, vs_memory *m, uint32_t a, uint32_t off, uint32_t w) { uint64_t e = (uint64_t) a + off; "
                    + "VS_BCHECK_M(I, m, e, w); if (e & (w - 1)) vs_trap(I, \"unaligned atomic\"); return m->base + e; }",
            "static inline float f32_bits(uint32_t b) { float f; memcpy(&f, &b, 4); return f; }",
            "static inline double f64_bits(uint64_t b) { double d; memcpy(&d, &b, 8); return d; }",
            "static inline uint32_t f32_to_bits(float f) { uint32_t b; memcpy(&b, &f, 4); return b; }",
            "static inline uint64_t f64_to_bits(double d) { uint64_t b; memcpy(&b, &d, 8); return b; }",
            // VS_GUARD: a load whose value is dropped must still trap past the end, so its value is forced to exist
            // (an empty asm reading it) or the C compiler deletes the load and the fault with it (wasm2c's FORCE_READ)
            "#ifdef VS_GUARD",
            "#define VS_FORCE_READ(v) __asm__(\"\" :: \"r\"(v))",
            "#else",
            "#define VS_FORCE_READ(v) ((void) 0)",
            "#endif",
            // the bytes are read as an unsigned integer of the access width (U), forced into a register, then
            // reinterpreted as T: "r", not "g", which GCC may satisfy with the guest location itself and read nothing
            "#define LDF(name, T, U, W, CAST) static inline CAST name(vs_inst *I, uint32_t a, uint32_t off) { "
                    + "uint64_t e = (uint64_t) a + off; VS_CHECK(I, e, W); U u; memcpy(&u, I->mem + e, W); VS_FORCE_READ(u); "
                    + "T v; memcpy(&v, &u, W); return (CAST) v; }",
            "LDF(ld_i32, int32_t, uint32_t, 4, int32_t) LDF(ld_i64, int64_t, uint64_t, 8, int64_t)",
            "LDF(ld_f32, float, uint32_t, 4, float) LDF(ld_f64, double, uint64_t, 8, double)",
            "LDF(ld_i32_8s, int8_t, uint8_t, 1, int32_t) LDF(ld_i32_8u, uint8_t, uint8_t, 1, int32_t)",
            "LDF(ld_i32_16s, int16_t, uint16_t, 2, int32_t) LDF(ld_i32_16u, uint16_t, uint16_t, 2, int32_t)",
            "LDF(ld_i64_8s, int8_t, uint8_t, 1, int64_t) LDF(ld_i64_8u, uint8_t, uint8_t, 1, int64_t)",
            "LDF(ld_i64_16s, int16_t, uint16_t, 2, int64_t) LDF(ld_i64_16u, uint16_t, uint16_t, 2, int64_t)",
            "LDF(ld_i64_32s, int32_t, uint32_t, 4, int64_t) LDF(ld_i64_32u, uint32_t, uint32_t, 4, int64_t)",
            "#define LDMF(name, T, U, W, CAST) static inline CAST name(vs_inst *I, vs_memory *m, uint32_t a, uint32_t off) { "
                    + "uint64_t e = (uint64_t) a + off; VS_CHECK_M(I, m, e, W); U u; memcpy(&u, m->base + e, W); VS_FORCE_READ(u); "
                    + "T v; memcpy(&v, &u, W); return (CAST) v; }",
            "LDMF(ldm_i32, int32_t, uint32_t, 4, int32_t) LDMF(ldm_i64, int64_t, uint64_t, 8, int64_t)",
            "LDMF(ldm_f32, float, uint32_t, 4, float) LDMF(ldm_f64, double, uint64_t, 8, double)",
            "LDMF(ldm_i32_8s, int8_t, uint8_t, 1, int32_t) LDMF(ldm_i32_8u, uint8_t, uint8_t, 1, int32_t)",
            "LDMF(ldm_i32_16s, int16_t, uint16_t, 2, int32_t) LDMF(ldm_i32_16u, uint16_t, uint16_t, 2, int32_t)",
            "LDMF(ldm_i64_8s, int8_t, uint8_t, 1, int64_t) LDMF(ldm_i64_8u, uint8_t, uint8_t, 1, int64_t)",
            "LDMF(ldm_i64_16s, int16_t, uint16_t, 2, int64_t) LDMF(ldm_i64_16u, uint16_t, uint16_t, 2, int64_t)",
            "LDMF(ldm_i64_32s, int32_t, uint32_t, 4, int64_t) LDMF(ldm_i64_32u, uint32_t, uint32_t, 4, int64_t)",
            "#define STF(name, T, W, ARG) static inline void name(vs_inst *I, uint32_t a, uint32_t off, ARG x) { "
                    + "uint64_t e = (uint64_t) a + off; VS_CHECK(I, e, W); T v = (T) x; memcpy(I->mem + e, &v, W); }",
            "STF(st_i32, int32_t, 4, int32_t) STF(st_i64, int64_t, 8, int64_t) STF(st_f32, float, 4, float)",
            "STF(st_f64, double, 8, double) STF(st_i32_8, uint8_t, 1, int32_t) STF(st_i32_16, uint16_t, 2, int32_t)",
            "STF(st_i64_8, uint8_t, 1, int64_t) STF(st_i64_16, uint16_t, 2, int64_t) STF(st_i64_32, uint32_t, 4, int64_t)",
            "#define STMF(name, T, W, ARG) static inline void name(vs_inst *I, vs_memory *m, uint32_t a, uint32_t off, ARG x) { "
                    + "uint64_t e = (uint64_t) a + off; VS_CHECK_M(I, m, e, W); T v = (T) x; memcpy(m->base + e, &v, W); }",
            "STMF(stm_i32, int32_t, 4, int32_t) STMF(stm_i64, int64_t, 8, int64_t) STMF(stm_f32, float, 4, float)",
            "STMF(stm_f64, double, 8, double) STMF(stm_i32_8, uint8_t, 1, int32_t) STMF(stm_i32_16, uint16_t, 2, int32_t)",
            "STMF(stm_i64_8, uint8_t, 1, int64_t) STMF(stm_i64_16, uint16_t, 2, int64_t) STMF(stm_i64_32, uint32_t, 4, int64_t)",
            "static inline int32_t gget_i(const uint64_t *p) { int32_t v; memcpy(&v, p, 4); return v; }",
            "static inline int64_t gget_l(const uint64_t *p) { int64_t v; memcpy(&v, p, 8); return v; }",
            "static inline float gget_f(const uint64_t *p) { float v; memcpy(&v, p, 4); return v; }",
            "static inline double gget_d(const uint64_t *p) { double v; memcpy(&v, p, 8); return v; }",
            "static inline void *gget_r(const uint64_t *p) { void *v; memcpy(&v, p, sizeof v); return v; }",
            "static inline void gset_i(uint64_t *p, int32_t v) { memcpy(p, &v, 4); }",
            "static inline void gset_l(uint64_t *p, int64_t v) { memcpy(p, &v, 8); }",
            "static inline void gset_f(uint64_t *p, float v) { memcpy(p, &v, 4); }",
            "static inline void gset_d(uint64_t *p, double v) { memcpy(p, &v, 8); }",
            "static inline void gset_r(uint64_t *p, void *v) { memcpy(p, &v, sizeof v); }",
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
            // the value converts through the unsigned type of its width (U): `(int32_t) 3e9` is out of int32_t's range
            // (MEASURED: 80000000 where Wasm gives b2d05e00; found by the M6 agent's ops case, re-derived 2026-11-23)
            "#define TRUNC(name, R, U, F, LO_OK, HI) static inline R name(vs_inst *I, F x) { if (x != x) "
                    + "vs_trap(I, \"invalid conversion to integer\"); if (!(LO_OK) || !(x < HI)) "
                    + "vs_trap(I, \"integer overflow\"); return (R) (U) x; }",
            "TRUNC(i32_trunc_f32_s, int32_t, int32_t, float, x >= -2147483648.0f, 2147483648.0f)",
            "TRUNC(i32_trunc_f32_u, int32_t, uint32_t, float, x > -1.0f, 4294967296.0f)",
            "TRUNC(i32_trunc_f64_s, int32_t, int32_t, double, x > -2147483649.0, 2147483648.0)",
            "TRUNC(i32_trunc_f64_u, int32_t, uint32_t, double, x > -1.0, 4294967296.0)",
            "TRUNC(i64_trunc_f32_s, int64_t, int64_t, float, x >= -9223372036854775808.0f, 9223372036854775808.0f)",
            "TRUNC(i64_trunc_f32_u, int64_t, uint64_t, float, x > -1.0f, 18446744073709551616.0f)",
            "TRUNC(i64_trunc_f64_s, int64_t, int64_t, double, x >= -9223372036854775808.0, 9223372036854775808.0)",
            "TRUNC(i64_trunc_f64_u, int64_t, uint64_t, double, x > -1.0, 18446744073709551616.0)",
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

    /** Many records to a file, and THE CALLS BY NAME of each made imports of its own.
     *
     * A record calls another definition as `args... (global.get l.NAME) (call u.d<n>)`: the runtime finds NAME at every call.
     * Here each (n, NAME) a record calls becomes one import, s."<n> NAME" of n arguments, and the record gains one function,
     * exported as "by <n> NAME", that is the call as it stood. The loader binds the import once, to the function that answers it
     * (the program's own, else the ready-made part's), or to that export of the same record where the runtime must decide. It
     * depends on the record alone, so its native code is keyed by the record's content whatever program holds it.
     *
     * AN ARITY THE RECORD HAS NOT: where an entry invoke.d<k> is `unreachable` (a trap no `try` catches) THE LINK writes the
     * arity error in a linked program (boot.vs $lk_rowfill); so does this: vs.core/rt-arity-throw with k, or a pack's count. */
    static final class Records {
        static final int GROUP = 64;
        private static final java.util.regex.Pattern STATIC = java.util.regex.Pattern.compile(
                "^(?:static|extern)[^\\n=;{]*?\\b([A-Za-z_]\\w*)\\s*(?:\\(|\\[|=)|^#define (\\w+)|\\b([A-Z]+|vsmod_describe)(?:\\[\\] = |\\(void\\))", java.util.regex.Pattern.MULTILINE);
        private static final java.util.regex.Pattern WORD = java.util.regex.Pattern.compile("\"(?:[^\"\\\\]|\\\\.)*\"|'(?:[^'\\\\]|\\\\.)*'|[A-Za-z_]\\w*");

        static int run(Path list, Path dir) throws IOException {
            List<String> in = Files.readAllLines(list);
            String common = null;
            StringBuilder group = new StringBuilder();
            Set<String> seen = new HashSet<>();
            int n = 0, files = 0;
            long sites = 0;
            for (String path : in) {
                if (path.isEmpty()) continue;
                byte[] w = Files.readAllBytes(Path.of(path));
                String sha = sha(w);
                if (!seen.add(sha)) continue;   // two definitions of the same bytes are one object
                String c, pre;
                try {
                    byte[] r = bound(w);
                    if (r != w) sites++;
                    ModC mc = new ModC(Parser.parse(r));
                    mc.emit();
                    c = mc.text();
                    pre = mc.prologue();
                } catch (Unsupported e) {
                    System.err.println("emit-c records: " + path + ": not compiled: " + e.getMessage());
                    return 3;
                }
                if (common == null) common = pre;
                if (!c.startsWith(common)) throw new IllegalStateException("a record with another prologue: " + path);
                if (group.length() == 0) group.append(common);
                group.append(own(c.substring(common.length()), "_" + sha.substring(0, 16)));
                if (++n % GROUP == 0) { put(dir, files++, group); group.setLength(0); }
            }
            if (group.length() > 0) put(dir, files++, group);
            System.err.println("emit-c records: " + n + " records (" + sites + " bound) in " + files + " files");
            return 0;
        }

        private static void put(Path dir, int k, StringBuilder b) throws IOException {
            Files.write(dir.resolve(String.format("r%03d.c", k)), b.toString().getBytes(StandardCharsets.UTF_8));
        }

        private static String sha(byte[] b) {
            try {
                StringBuilder h = new StringBuilder();
                for (byte x : java.security.MessageDigest.getInstance("SHA-256").digest(b)) h.append(String.format("%02x", x & 0xff));
                return h.toString();
            } catch (java.security.NoSuchAlgorithmException e) {
                throw new IllegalStateException(e);
            }
        }

        /** the names a record's text defines at file scope, each with the record's suffix: 64 records stand in one file */
        private static String own(String c, String sfx) {
            Set<String> mine = new HashSet<>();
            java.util.regex.Matcher d = STATIC.matcher(c);
            while (d.find()) mine.add(d.group(1) != null ? d.group(1) : d.group(2) != null ? d.group(2) : d.group(3));
            StringBuilder o = new StringBuilder(c.length() + c.length() / 4);
            java.util.regex.Matcher w = WORD.matcher(c);
            int at = 0;
            while (w.find()) {
                o.append(c, at, w.end());
                at = w.end();
                if (mine.contains(w.group())) o.append(sfx);
            }
            return o.append(c, at, c.length()).toString();
        }

        // ---- the rewrite, over the module's bytes ----

        private static final class In {
            final byte[] b;
            int p;
            In(byte[] b, int p) { this.b = b; this.p = p; }
            long u() {
                long v = 0;
                for (int s = 0;; s += 7) {
                    int x = b[p++];
                    v |= (long) (x & 0x7f) << s;
                    if (x >= 0) return v;
                }
            }
            int i() { return (int) u(); }
            void name() { int n = i(); p += n; }
        }

        private static final class Out extends java.io.ByteArrayOutputStream {
            Out u(long v) {
                do {
                    int x = (int) (v & 0x7f);
                    v >>>= 7;
                    write(v != 0 ? x | 0x80 : x);
                } while (v != 0);
                return this;
            }
            Out b(byte[] x) { write(x, 0, x.length); return this; }
            Out b(byte[] x, int from, int to) { write(x, from, to - from); return this; }
            Out s(byte[] x) { u(x.length); return b(x); }
        }

        /** a (n, NAME) this record calls: its leaf's global, its d<n> import */
        private static final class Site {
            final int n, leaf, via;
            final byte[] text;
            Site(int n, int leaf, int via, byte[] text) { this.n = n; this.leaf = leaf; this.via = via; this.text = text; }
        }

        /** the count of a call through invoke.d1: a pack's ('pak ' at its first word, its count at +16), else 1 */
        private static final byte[] PACKED = {0x20, 2, 0x41, (byte) 0x80, (byte) 0x80, 4, 0x49, 0x04, 0x7f, 0x41, 1, 0x05, 0x20, 2, 0x28, 2, 0, 0x41, (byte) 0xf0,
                (byte) 0xc2, (byte) 0xad, (byte) 0x83, 2, 0x46, 0x04, 0x7f, 0x20, 2, 0x28, 2, 16, 0x05, 0x41, 1, 0x0b, 0x0b};

        static byte[] bound(byte[] w) {
            WasmModule m = Parser.parse(w);
            int[] from = new int[13], to = new int[13];
            for (In in = new In(w, 8); in.p < w.length;) {
                int id = w[in.p++], n = in.i();
                if (id < 0 || id > 12) throw new Unsupported("section " + id);
                if (id != 0) { from[id] = in.p; to[id] = in.p + n; }
                in.p += n;
            }
            if (from[2] == 0 || from[10] == 0) return w;
            // the imports' own bytes: a leaf's name is any text
            int nf = 0, ng = 0;
            Map<Integer, Integer> via = new HashMap<>();
            Map<Integer, byte[]> leaf = new HashMap<>();
            In in = new In(w, from[2]);
            int ni = in.i(), importsAt = in.p;
            for (int k = 0; k < ni; k++) {
                Import im = m.importSection().getImport(k);
                in.name();
                int l = in.i(), at = in.p;
                in.p += l;
                int kind = w[in.p++];
                switch (kind) {
                    case 0:
                        in.u();
                        if (im.module().equals("u") && l == 2 && w[at] == 'd' && w[at + 1] >= '0' && w[at + 1] <= '9') via.put(nf, w[at + 1] - '0');
                        nf++;
                        break;
                    case 1: in.p++; if ((in.u() & 1) != 0) in.u(); in.u(); break;
                    case 2: if ((in.u() & 1) != 0) in.u(); in.u(); break;
                    case 3:
                        in.p += 2;
                        if (im.module().equals("l")) leaf.put(ng, java.util.Arrays.copyOfRange(w, at, at + l));
                        ng++;
                        break;
                    default: in.p++; in.u();
                }
            }
            if (from[9] != 0) throw new Unsupported("a record with an element section");
            Map<String, Integer> index = new HashMap<>();
            List<Site> all = new ArrayList<>();
            int n = m.functionSection().functionCount();
            for (int f = 0; f < n; f++) {
                List<? extends Instruction> is = m.codeSection().getFunctionBody(f).instructions();
                for (int k = 0; k + 1 < is.size(); k++) {
                    Site s = site(is, k, via, leaf);
                    if (s != null && index.putIfAbsent(s.n + ":" + s.leaf, all.size()) == null) all.add(s);
                }
            }
            Map<Integer, Integer> entry = new HashMap<>();   // a defined function that is invoke.d<k> -> k
            for (int e = 0; e < m.exportSection().exportCount(); e++) {
                var x = m.exportSection().getExport(e);
                if (x.exportType() == ExternalType.FUNCTION && x.name().matches("invoke\\.d[0-3]")) entry.put(x.index() - nf, x.name().charAt(8) - '0');
            }
            boolean miss = false;
            for (int f : entry.keySet())
                for (Instruction x : m.codeSection().getFunctionBody(f).instructions()) miss |= x.opcode() == OpCode.UNREACHABLE;
            int K = all.size(), A = K + (miss ? 1 : 0);   // the imports added: the calls by name, then the arity error
            if (A == 0) return w;
            Out code = new Out();
            in = new In(w, from[10]);
            code.u(in.i() + K);
            for (int f = 0; f < n; f++) {
                int size = in.i(), body = in.p, end = body + size;
                for (int g = in.i(); g > 0; g--) { in.u(); in.p++; }
                List<? extends Instruction> is = m.codeSection().getFunctionBody(f).instructions();
                int shift = in.p - is.get(0).address(), done = body;   // an instruction's address, from its section's start
                Out o = new Out();
                for (int k = 0; k < is.size(); k++) {
                    Instruction x = is.get(k);
                    int at = x.address() + shift;
                    Site s = k + 1 < is.size() ? site(is, k, via, leaf) : null;
                    if (s != null) {
                        o.b(w, done, at);
                        k++;
                        at = is.get(k).address() + shift;
                        if (w[at] != 0x10) throw new IllegalStateException("not a call at " + at);
                        o.write(0x10);
                        o.u(nf + index.get(s.n + ":" + s.leaf));
                    } else if (x.opcode() == OpCode.CALL || x.opcode() == OpCode.REF_FUNC) {
                        o.b(w, done, at + 1);
                        if ((w[at] & 0xff) != (x.opcode() == OpCode.CALL ? 0x10 : 0xd2)) throw new IllegalStateException("not a call at " + at);
                        int c = (int) x.operand(0);
                        o.u(c < nf ? c : c + A);
                    } else if (x.opcode() == OpCode.UNREACHABLE && entry.containsKey(f)) {
                        o.b(w, done, at);
                        int d = entry.get(f);
                        if (d == 1) o.b(PACKED); else { o.write(0x41); o.u(d); }
                        o.write(0x10);
                        o.u(nf + K);
                        o.write(0x0f);
                        done = at + 1;
                        continue;
                    } else continue;
                    In past = new In(w, at + 1);
                    past.u();
                    done = past.p;
                }
                o.b(w, done, end);
                code.s(o.toByteArray());
                in.p = end;
            }
            for (Site s : all) {   // the call as it stood
                Out o = new Out();
                o.write(0);
                for (int k = 0; k < s.n; k++) { o.write(0x20); o.u(k); }
                o.write(0x23);
                o.u(s.leaf);
                o.write(0x10);
                o.u(s.via);
                o.write(0x0b);
                code.s(o.toByteArray());
            }
            int nt = m.typeSection().typeCount();
            Map<Integer, Integer> type = new java.util.TreeMap<>();
            Out types = new Out();
            for (int k = 0; k < A; k++) {
                int params = k < K ? all.get(k).n : 1;
                if (type.containsKey(params)) continue;
                type.put(params, nt + type.size());
                types.write(0x60);
                types.u(params);
                for (int p = 0; p < params; p++) types.write(0x7f);
                types.write(1);
                types.write(0x7f);
            }
            Out out = new Out();
            out.b(w, 0, 8);
            for (int id = 1; id < 12; id++) {
                if (id == 10 && from[12] != 0) { out.write(12); out.s(java.util.Arrays.copyOfRange(w, from[12], to[12])); }   // the data count, before the code
                if (from[id] == 0) continue;
                Out o = new Out();
                in = new In(w, from[id]);
                switch (id) {
                    case 1: o.u(in.i() + type.size()).b(w, in.p, to[1]).b(types.toByteArray()); break;
                    case 2:
                        o.u(ni + A).b(w, importsAt, to[2]);
                        for (Site s : all) { o.u(1).write('s'); o.s(s.text).write(0); o.u(type.get(s.n)); }
                        if (miss) { o.u(1).write('c'); o.s("vs.core/rt-arity-throw".getBytes(StandardCharsets.UTF_8)).write(0); o.u(type.get(1)); }
                        break;
                    case 3:
                        o.u(in.i() + K).b(w, in.p, to[3]);
                        for (Site s : all) o.u(type.get(s.n));
                        break;
                    case 7: {
                        int ne = in.i();
                        o.u(ne + K);
                        for (int e = 0; e < ne; e++) {
                            int at = in.p;
                            in.name();
                            int kind = w[in.p++];
                            o.b(w, at, in.p);
                            int x = in.i();
                            o.u(kind == 0 && x >= nf ? x + A : x);
                        }
                        for (int k = 0; k < K; k++) {
                            byte[] t = all.get(k).text;
                            o.u(3 + t.length).b("by ".getBytes(StandardCharsets.UTF_8)).b(t).write(0);
                            o.u(nf + A + n + k);
                        }
                        break;
                    }
                    case 8: { int x = in.i(); o.u(x >= nf ? x + A : x); break; }
                    case 10: o.b(code.toByteArray()); break;
                    default: o.b(w, from[id], to[id]);
                }
                out.write(id);
                out.s(o.toByteArray());
            }
            return out.toByteArray();
        }

        private static Site site(List<? extends Instruction> is, int k, Map<Integer, Integer> via, Map<Integer, byte[]> leaf) {
            Instruction g = is.get(k), c = is.get(k + 1);
            if (g.opcode() != OpCode.GLOBAL_GET || c.opcode() != OpCode.CALL) return null;
            byte[] name = leaf.get((int) g.operand(0));
            Integer n = via.get((int) c.operand(0));
            if (name == null || n == null) return null;
            byte[] t = new byte[name.length + 2];
            t[0] = (byte) ('0' + n);
            t[1] = ' ';
            System.arraycopy(name, 0, t, 2, name.length);
            return new Site(n, (int) g.operand(0), (int) c.operand(0), t);
        }
    }
}
