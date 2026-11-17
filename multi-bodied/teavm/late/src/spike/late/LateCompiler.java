package spike.late;

import clojure.asm.ClassReader;
import clojure.asm.ClassVisitor;
import clojure.asm.FieldVisitor;
import clojure.asm.Handle;
import clojure.asm.Label;
import clojure.asm.MethodVisitor;
import clojure.asm.Opcodes;
import clojure.asm.Type;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;

/**
 * 3a, one-class compile: the JVM class bytes the Clojure compiler emitted, translated
 * method by method into the functions of one Wasm GC module (the "late object" blob the
 * host links against the frozen base). Operand-stack bytecode maps onto the Wasm value
 * stack; control flow goes through a per-method block dispatcher; base members are calls
 * to exported bridges; exception tables become try/catch on the base's exception tag.
 */
final class LateCompiler implements Opcodes {
  static final int KO = 0, KI = 1, KJ = 2, KF = 3, KD = 4, KU = 5;
  static final String OBJ = "java/lang/Object";

  static final class Insn {
    int op, a, b; String s1, s2, s3; Object cst; boolean itf;
    Label lab; Label[] labs; int[] keys; Label dflt;
    int t = -1; int[] ts; int dt = -1;
  }
  static final class TC { Label s, e, h; String type; int si, ei, hi; }
  static final class M {
    String name, desc; int access; boolean isStatic;
    final ArrayList<Insn> ins = new ArrayList<>();
    final IdentityHashMap<Label, Integer> lab = new IdentityHashMap<>();
    final ArrayList<TC> tcs = new ArrayList<>();
    int func;
  }
  static final class St {
    int[] k = new int[16]; String[] u = new String[16]; int[] uid = new int[16]; int n;
    St copy() { St s = new St(); s.k = k.clone(); s.u = u.clone(); s.uid = uid.clone(); s.n = n; return s; }
    void push(int kind) { grow(); k[n] = kind; u[n] = null; n++; }
    void pushU(String cls, int id) { grow(); k[n] = KU; u[n] = cls; uid[n] = id; n++; }
    int pop() { return k[--n]; }
    int top() { return k[n - 1]; }
    void grow() { if (n == k.length) { k = java.util.Arrays.copyOf(k, n * 2); u = java.util.Arrays.copyOf(u, n * 2); uid = java.util.Arrays.copyOf(uid, n * 2); } }
  }

  final byte[] bytes;
  LateClass lc;
  String self, superName;
  String[] itfs = new String[0];
  int access;
  final ArrayList<String> abstracts = new ArrayList<>();
  final ArrayList<M> methods = new ArrayList<>();
  final HashMap<String, M> byKey = new HashMap<>();
  final ArrayList<String[]> fields = new ArrayList<>();
  final HashMap<String, Integer> globalIdx = new HashMap<>();
  final ArrayList<Integer> globalKinds = new ArrayList<>();
  final LinkedHashMap<String, Integer> imports = new LinkedHashMap<>();
  final ArrayList<String> importList = new ArrayList<>();
  final ArrayList<Object> consts = new ArrayList<>();
  final HashMap<String, Integer> constIdx = new HashMap<>();
  int nImportsFinal;

  LateCompiler(byte[] bytes) { this.bytes = bytes; }

  static UnsupportedOperationException refuse(String why) { return new UnsupportedOperationException("late: " + why); }

  // ------------------------------------------------------------------ reading
  WBuf compile() {
    new ClassReader(bytes).accept(new ClassVisitor(ASM5) {
      public void visit(int v, int acc, String name, String sig, String sup, String[] is) { self = name; superName = sup; access = acc; if (is != null) itfs = is; }
      public FieldVisitor visitField(int acc, String name, String desc, String sig, Object val) {
        fields.add(new String[] {name, desc, (acc & ACC_STATIC) != 0 ? "s" : "i", Integer.toString(acc)});
        return null;
      }
      public MethodVisitor visitMethod(int acc, String name, String desc, String sig, String[] exc) {
        if ((acc & ACC_ABSTRACT) != 0) { abstracts.add(name + desc); return null; }
        if ((acc & ACC_NATIVE) != 0) return null;
        final M m = new M(); m.name = name; m.desc = desc; m.access = acc; m.isStatic = (acc & ACC_STATIC) != 0;
        methods.add(m); byKey.put(name + desc, m);
        return new Rec(m);
      }
    }, ClassReader.SKIP_FRAMES | ClassReader.SKIP_DEBUG);
    boolean rest = false;
    int kind;
    if ((access & ACC_INTERFACE) != 0) kind = LateClass.IFACE;
    else if ("clojure/lang/AFunction".equals(superName)) kind = LateClass.FN;
    else if ("clojure/lang/RestFn".equals(superName)) { kind = LateClass.FN; rest = true; }
    else if (OBJ.equals(superName)) kind = LateClass.OBJ;   // deftype / reify / defrecord / their compile stubs
    else throw refuse(self + " extends " + superName + ": run-time classes extend AFunction/RestFn (fn) or Object (deftype/reify/defrecord); proxy / gen-class are not in this cut");
    if (kind == LateClass.IFACE) {
      for (M m : methods) if (!m.name.equals("<clinit>")) throw refuse(self + ": interface with a concrete method " + m.name + m.desc);
    }
    lc = Late.newClass(self);
    lc.rest = rest;
    lc.kind = kind;
    lc.superInternal = superName;
    lc.ifaces = itfs;
    lc.access = access;
    lc.abstracts.addAll(abstracts);
    for (String[] f : fields) {
      if (f[2].equals("i")) { lc.fieldIdx.put(f[0], lc.nFields++); lc.fieldDesc.put(f[0], f[1]); lc.fieldList.add(new String[] {f[0], f[1], f[3]}); }
      else { globalIdx.put(f[0], globalKinds.size()); globalKinds.add(kindOf(f[1].charAt(0))); }
    }
    if (lc.fwd != null) {
      // classes compiled against the forward declaration use its field indices
      boolean same = lc.fwd.fieldList.size() == lc.fieldList.size();
      for (int i = 0; same && i < lc.fieldList.size(); i++) same = lc.fwd.fieldList.get(i)[0].equals(lc.fieldList.get(i)[0]);
      if (!same) throw refuse(self + ": fields differ from its compile stub's");
    }
    Late.assignHost(lc);   // the Class this run-time class answers to (self class constants need it now)
    // ctors: the shape Clojure emits (store each parameter into a field) maps to lr_new + lr_pf.
    for (M m : methods) if (m.name.equals("<init>")) ctorMap(m);
    ArrayList<M> fns = new ArrayList<>();
    for (M m : methods) if (!m.name.equals("<init>")) { m.func = fns.size(); fns.add(m); }
    for (M m : fns) tables(m);
    // pass A collects imports and constants; pass B emits with final indices
    for (M m : fns) translate(m, true);
    nImportsFinal = importList.size();
    ArrayList<WBuf> bodies = new ArrayList<>();
    for (M m : fns) bodies.add(translate(m, false));
    if (importList.size() != nImportsFinal) throw refuse("internal: import set changed between passes");
    lc.consts = consts.toArray();
    WBuf out = new WBuf();
    out.uleb(importList.size());
    for (String s : importList) out.str(s);
    out.uleb(globalKinds.size());
    for (int k : globalKinds) out.u8(k);
    out.uleb(fns.size());
    for (int i = 0; i < fns.size(); i++) {
      M m = fns.get(i);
      out.str(sig(m));
      out.uleb(bodies.get(i).n);
      out.bytes(bodies.get(i));
    }
    return out;
  }

  final class Rec extends MethodVisitor {
    final M m;
    Rec(M m) { super(ASM5); this.m = m; }
    Insn add(int op) { Insn i = new Insn(); i.op = op; m.ins.add(i); return i; }
    public void visitInsn(int op) { add(op); }
    public void visitIntInsn(int op, int v) { add(op).a = v; }
    public void visitVarInsn(int op, int v) { add(op).a = v; }
    public void visitTypeInsn(int op, String t) { add(op).s1 = t; }
    public void visitFieldInsn(int op, String o, String n, String d) { Insn i = add(op); i.s1 = o; i.s2 = n; i.s3 = d; }
    public void visitMethodInsn(int op, String o, String n, String d, boolean itf) { Insn i = add(op); i.s1 = o; i.s2 = n; i.s3 = d; i.itf = itf; }
    public void visitMethodInsn(int op, String o, String n, String d) { visitMethodInsn(op, o, n, d, op == INVOKEINTERFACE); }
    public void visitInvokeDynamicInsn(String n, String d, Handle h, Object... a) {
      Insn x = add(INVOKEDYNAMIC); x.s2 = n; x.s3 = d;
      // pin13: the Compiler's FI adapter (Compiler$FISupport): LambdaMetafactory.metafactory with an FnInvokers impl
      if (h.getOwner().equals("java/lang/invoke/LambdaMetafactory") && h.getName().equals("metafactory") && a.length >= 2
          && a[1] instanceof Handle && ((Handle) a[1]).getOwner().equals("clojure/lang/FnInvokers")) x.s1 = ((Handle) a[1]).getName();
    }
    public void visitJumpInsn(int op, Label l) { add(op).lab = l; }
    public void visitLabel(Label l) { m.lab.put(l, m.ins.size()); }
    public void visitLdcInsn(Object c) { add(LDC).cst = c; }
    public void visitIincInsn(int v, int inc) { Insn i = add(IINC); i.a = v; i.b = inc; }
    public void visitTableSwitchInsn(int min, int max, Label d, Label... ls) {
      Insn i = add(TABLESWITCH); i.dflt = d; i.labs = ls; i.keys = new int[ls.length];
      for (int k = 0; k < ls.length; k++) i.keys[k] = min + k;
    }
    public void visitLookupSwitchInsn(Label d, int[] keys, Label[] ls) { Insn i = add(LOOKUPSWITCH); i.dflt = d; i.labs = ls; i.keys = keys; }
    public void visitMultiANewArrayInsn(String d, int dims) { add(MULTIANEWARRAY).s1 = d; }
    public void visitTryCatchBlock(Label s, Label e, Label h, String t) { TC tc = new TC(); tc.s = s; tc.e = e; tc.h = h; tc.type = t; m.tcs.add(tc); }
  }

  static int kindOf(char c) {
    switch (c) {
      case 'J': return KJ;
      case 'F': return KF;
      case 'D': return KD;
      case 'L': case '[': return KO;
      default: return KI;
    }
  }
  static int[] paramKinds(String desc) {
    Type[] ts = Type.getArgumentTypes(desc);
    int[] r = new int[ts.length];
    for (int i = 0; i < ts.length; i++) r[i] = kindOf(ts[i].getDescriptor().charAt(0));
    return r;
  }
  static int retKind(String desc) {
    char c = desc.charAt(desc.indexOf(')') + 1);
    return c == 'V' ? -1 : kindOf(c);
  }
  static final char[] KC = {'O', 'I', 'J', 'F', 'D'};
  static String sig(M m) {
    StringBuilder sb = new StringBuilder();
    if (!m.isStatic) sb.append('O');
    for (int k : paramKinds(m.desc)) sb.append(KC[k]);
    sb.append('>');
    int r = retKind(m.desc);
    if (r >= 0) sb.append(KC[r]);
    return sb.toString();
  }

  void ctorMap(M m) {
    ArrayList<Insn> xs = m.ins;
    int[] kinds = paramKinds(m.desc);
    int[] slotParam = new int[256];
    java.util.Arrays.fill(slotParam, -1);
    int slot = 1;
    for (int i = 0; i < kinds.length; i++) { slotParam[slot] = i; slot += (kinds[i] == KJ || kinds[i] == KD) ? 2 : 1; }
    int[] map = new int[kinds.length];
    java.util.Arrays.fill(map, -1);
    int p = 0;
    if (p < xs.size() && xs.get(p).op == ALOAD && xs.get(p).a == 0) p++; else throw refuse(self + ".<init>" + m.desc + " is not a field-store ctor");
    // delegating ctor: this(args-or-nulls) on the own class
    int q = p; ArrayList<Integer> argSrc = new ArrayList<>();
    while (q < xs.size() && (constPush(xs.get(q).op) || (xs.get(q).op >= ILOAD && xs.get(q).op <= ALOAD))) {
      argSrc.add(constPush(xs.get(q).op) ? -1 : slotParam[xs.get(q).a]); q++;
    }
    if (q < xs.size() && xs.get(q).op == INVOKESPECIAL && "<init>".equals(xs.get(q).s2) && self.equals(xs.get(q).s1)) {
      M target = byKey.get("<init>" + xs.get(q).s3);
      if (target == null || target == m) throw refuse(self + ": ctor delegation");
      if (!lc.ctors.containsKey(target.desc)) ctorMap(target);
      int[] tm = lc.ctors.get(target.desc);
      for (int i = 0; i < argSrc.size() && i < tm.length; i++) if (argSrc.get(i) >= 0) map[argSrc.get(i)] = tm[i];
      lc.ctors.put(m.desc, map);
      return;
    }
    if (p < xs.size() && xs.get(p).op == INVOKESPECIAL && "<init>".equals(xs.get(p).s2) && superName.equals(xs.get(p).s1) && xs.get(p).s3.equals("()V")) p++;
    else throw refuse(self + ".<init>" + m.desc + ": super ctor shape");
    while (p + 2 < xs.size() && xs.get(p).op == ALOAD && xs.get(p).a == 0 && xs.get(p + 1).op >= ILOAD && xs.get(p + 1).op <= ALOAD
        && xs.get(p + 2).op == PUTFIELD && self.equals(xs.get(p + 2).s1)) {
      int pi = slotParam[xs.get(p + 1).a];
      Integer fi = lc.fieldIdx.get(xs.get(p + 2).s2);
      if (pi < 0 || fi == null) throw refuse(self + ".<init>: field store shape");
      map[pi] = fi;
      p += 3;
    }
    if (p < xs.size() && xs.get(p).op == RETURN) { lc.ctors.put(m.desc, map); return; }
    throw refuse(self + ".<init>" + m.desc + ": ctor body beyond field stores");
  }

  /** a default value a delegating ctor passes for a dropped field (records: __meta, __extmap, __hash, __hasheq) */
  static boolean constPush(int op) { return op == ACONST_NULL || (op >= ICONST_M1 && op <= DCONST_1) || op == BIPUSH || op == SIPUSH; }

  void tables(M m) {
    if (m.name.equals("<clinit>")) { lc.clinit = m.func; return; }
    if (m.isStatic) { lc.statics.put(m.name + m.desc, m.func); return; }
    lc.methods.put(m.name + m.desc, m.func);
    if (m.name.equals("equals") && m.desc.equals("(Ljava/lang/Object;)Z")) lc.mEquals = m.func;
    if (m.name.equals("hashCode") && m.desc.equals("()I")) lc.mHash = m.func;
    if (m.name.equals("toString") && m.desc.equals("()Ljava/lang/String;")) lc.mString = m.func;
    if (lc.kind != LateClass.FN) return;
    if (m.name.equals("invokePrim")) for (int j = 0; j < lc.primDescs.length; j++) if (m.desc.equals(lc.primDescs[j])) lc.primM[j] = m.func;   // pin18/19: the prim host's bodies
    boolean allObj = m.desc.endsWith(")Ljava/lang/Object;");
    int[] pk = paramKinds(m.desc);
    for (int k : pk) if (k != KO) allObj = false;
    if (allObj && m.desc.replace("Ljava/lang/Object;", "").equals("()")) {
      if (m.name.equals("invoke") && pk.length <= 20) lc.inv[pk.length] = m.func;
      else if (m.name.equals("doInvoke") && pk.length <= 21) lc.doInv[pk.length] = m.func;
    }
    if (m.name.equals("getRequiredArity") && m.desc.equals("()I")) {
      Insn i = m.ins.get(0);
      if (i.op >= ICONST_M1 && i.op <= ICONST_5) lc.reqArity = i.op - ICONST_0;
      else if (i.op == BIPUSH || i.op == SIPUSH) lc.reqArity = i.a;
      else throw refuse(self + ".getRequiredArity shape");
    }
    if (m.name.equals("meta") && m.desc.equals("()Lclojure/lang/IPersistentMap;")) lc.meta = m.func;
    if (m.name.equals("withMeta") && m.desc.equals("(Lclojure/lang/IPersistentMap;)Lclojure/lang/IObj;")) lc.withMeta = m.func;
  }

  // ------------------------------------------------------------------ imports / constants
  int imp(String name) {
    Integer i = imports.get(name);
    if (i == null) { i = importList.size(); imports.put(name, i); importList.add(name); }
    return i;
  }
  int bridge(String key) {
    Integer b = Late.bridgeIdx.get(key);
    if (b == null) return -1;
    return imp("lb" + b);
  }
  int bridgeOrRefuse(String key) {
    int i = bridge(key);
    if (i < 0) throw refuse(self + ": no base bridge for {" + key + "} (contract census miss)");
    return i;
  }
  int cidx(String key, Object v) {
    Integer i = constIdx.get(key);
    if (i == null) { i = consts.size(); consts.add(v); constIdx.put(key, i); }
    return i;
  }

  // ------------------------------------------------------------------ method translation
  WBuf code;          // null while analysing
  boolean dry;
  M cur;
  ArrayList<Integer> localKinds;
  int nParams;
  HashMap<Integer, Integer> slotLocal;
  HashMap<Integer, Integer> spillLocal;
  int pcLocal;
  int[] order;        // insn index of block start -> block order (or -1)
  int nBlocks, curBlock, depthBase;
  int uidSeq;

  void op(int b) { if (code != null) code.u8(b); }
  void u(long v) { if (code != null) code.uleb(v); }
  void s(long v) { if (code != null) code.sleb(v); }
  int fn(int ownFunc) { return nImportsFinal + ownFunc; }
  void call(int idx) { op(0x10); u(idx); }

  int newLocal(int kind) { localKinds.add(kind); return nParams + localKinds.size() - 1; }
  int local(int slot, int kind) {
    if (code == null) return 0;
    Integer k = slotLocal.get(slot * 8 + kind);
    if (k == null) { k = newLocal(kind); slotLocal.put(slot * 8 + kind, k); }
    return k;
  }
  int spill(int pos, int kind) {
    if (code == null) return 0;
    Integer k = spillLocal.get(pos * 8 + kind);
    if (k == null) { k = newLocal(kind); spillLocal.put(pos * 8 + kind, k); }
    return k;
  }
  int tmp(int kind) { return code == null ? 0 : newLocal(kind); }
  void lget(int l) { op(0x20); u(l); }
  void lset(int l) { op(0x21); u(l); }
  void ltee(int l) { op(0x22); u(l); }
  void i32(int v) { op(0x41); s(v); }

  WBuf translate(M m, boolean passA) {
    cur = m; dry = passA;
    ArrayList<Insn> xs = m.ins;
    int n = xs.size();
    for (Insn i : xs) {
      if (i.lab != null) i.t = m.lab.get(i.lab);
      if (i.labs != null) { i.ts = new int[i.labs.length]; for (int k = 0; k < i.labs.length; k++) i.ts[k] = m.lab.get(i.labs[k]); i.dt = m.lab.get(i.dflt); }
    }
    for (TC tc : m.tcs) { tc.si = m.lab.get(tc.s); tc.ei = m.lab.get(tc.e); tc.hi = m.lab.get(tc.h); }
    boolean[] lead = new boolean[n + 1];
    lead[0] = true;
    for (int i = 0; i < n; i++) {
      Insn x = xs.get(i);
      if (x.t >= 0) { lead[x.t] = true; lead[i + 1] = true; }
      if (x.ts != null) { for (int t : x.ts) lead[t] = true; lead[x.dt] = true; lead[i + 1] = true; }
      if (terminal(x.op)) lead[i + 1] = true;
    }
    for (TC tc : m.tcs) { lead[tc.si] = true; lead[tc.ei] = true; lead[tc.hi] = true; }
    // blocks
    int[] blockOf = new int[n + 1];
    ArrayList<Integer> starts = new ArrayList<>();
    for (int i = 0; i < n; i++) { if (lead[i]) starts.add(i); blockOf[i] = starts.size() - 1; }
    int nb = starts.size();
    St[] entry = new St[nb];
    entry[0] = new St();
    // analysis: entry stack kinds per block
    code = null;
    ArrayList<Integer> work = new ArrayList<>();
    work.add(0);
    while (!work.isEmpty()) {
      int b = work.remove(work.size() - 1);
      int s0 = starts.get(b), e0 = b + 1 < nb ? starts.get(b + 1) : n;
      St st = entry[b].copy();
      for (TC tc : m.tcs) if (s0 >= tc.si && s0 < tc.ei) { St h = new St(); h.push(KO); if (merge(entry, blockOf[tc.hi], h)) work.add(blockOf[tc.hi]); }
      boolean fall = true;
      for (int i = s0; i < e0; i++) {
        Insn x = xs.get(i);
        step(x, st, i);
        if (x.t >= 0) { if (merge(entry, blockOf[x.t], st)) work.add(blockOf[x.t]); }
        if (x.ts != null) { for (int t : x.ts) if (merge(entry, blockOf[t], st)) work.add(blockOf[t]); if (merge(entry, blockOf[x.dt], st)) work.add(blockOf[x.dt]); }
        if (terminal(x.op) || x.op == GOTO) fall = false;
      }
      if (fall && e0 < n) { if (merge(entry, b + 1, st)) work.add(b + 1); }
    }
    // emission
    order = new int[nb];
    nBlocks = 0;
    for (int b = 0; b < nb; b++) order[b] = entry[b] != null ? nBlocks++ : -1;
    code = new WBuf();
    localKinds = new ArrayList<>();
    slotLocal = new HashMap<>();
    spillLocal = new HashMap<>();
    int[] pk = paramKinds(m.desc);
    nParams = pk.length + (m.isStatic ? 0 : 1);
    int slot = 0, pi = 0;
    if (!m.isStatic) { slotLocal.put(0 * 8 + KO, 0); slot = 1; pi = 1; }
    for (int k : pk) { slotLocal.put(slot * 8 + k, pi++); slot += (k == KJ || k == KD) ? 2 : 1; }
    pcLocal = newLocal(KI);
    op(0x03); op(0x40);                      // loop
    for (int i = 0; i < nBlocks; i++) { op(0x02); op(0x40); }
    lget(pcLocal);
    op(0x0e); u(nBlocks); for (int i = 0; i < nBlocks; i++) u(i); u(0);
    for (int b = 0; b < nb; b++) {
      if (order[b] < 0) continue;
      curBlock = order[b];
      op(0x0b);                               // end of this block's label: its code follows
      int s0 = starts.get(b), e0 = b + 1 < nb ? starts.get(b + 1) : n;
      St st = entry[b].copy();
      ArrayList<TC> hs = new ArrayList<>();
      for (TC tc : m.tcs) if (s0 >= tc.si && s0 < tc.ei) hs.add(tc);
      depthBase = nBlocks - 1 - curBlock;
      if (!hs.isEmpty()) {
        // Lower legacy try/catch to try_table (same shape as
        // WasmBinaryRenderingVisitor) so stock wasmtime 50 can compile
        // late modules. V8 traps on a ref-typed try_table block type;
        // the table itself is empty and $handler carries the exception.
        op(0x02); op(0x40);                 // block $after
        op(0x02); op(0x63); s(Late.objIdx); // block $handler (ex)
        op(0x1f); op(0x40);                 // try_table, empty type
        u(1);                               // one catch
        op(0x00); u(0); u(0);               // catch $javaException -> $handler
        depthBase += 3;                     // $after + $handler + try_table
      }
      // an uninitialized `new` (KU) has no Wasm value until its <init>: it crosses blocks as a marker only
      for (int p = 0; p < st.n; p++) { if (st.k[p] != KU) lget(spill(p, st.k[p])); }
      boolean fall = true, through = false;   // through: the code can reach the block's end without falling
      for (int i = s0; i < e0; i++) {
        Insn x = xs.get(i);
        // a conditional branch not taken runs on into the next block (branch()'s last line): only GOTO and the
        // switches always leave
        if (x.t >= 0 || x.ts != null || x.op == GOTO) { branch(x, st, blockOf); fall = false; through = x.op != GOTO && x.ts == null; break; }
        step(x, st, i);
        if (terminal(x.op)) { fall = false; break; }
      }
      if (fall) { spillAll(st); if (b + 1 < nb && order[b + 1] != curBlock + 1) throw refuse("internal: fallthrough order"); }
      if (!hs.isEmpty()) {
        // br $after when the body reaches its end (a plain fallthrough, or a conditional branch not taken: without
        // this the not-taken path ran into the unreachable below — 'RuntimeError: unreachable' in cohost's battery)
        if (fall || through) { op(0x0c); u(2); }
        op(0x0b);                             // end try_table
        op(0x00);                             // unreachable (exception path taken by catch)
        op(0x0b);                             // end $handler; exception on the stack
        int exc = tmp(KO);
        lset(exc);
        int d = depthBase - 2;                // catch lives in $after only
        for (TC tc : hs) {
          if (tc.type == null || tc.type.equals("java/lang/Throwable")) {
            lget(exc); lset(spill(0, KO)); jump(order[blockOf[tc.hi]], d);
          } else {
            lget(exc); isa(tc.type);
            op(0x04); op(0x40);
            lget(exc); lset(spill(0, KO)); jump(order[blockOf[tc.hi]], d + 1);
            op(0x0b);
          }
        }
        lget(exc); call(imp("lr_thr")); op(0x00);
        op(0x0b);                             // end $after
      }
    }
    op(0x0b);                                 // end loop
    op(0x00);                                 // unreachable
    op(0x0b);                                 // end func
    WBuf body = new WBuf();
    // locals: run-length groups
    ArrayList<int[]> groups = new ArrayList<>();
    for (int k : localKinds) { if (!groups.isEmpty() && groups.get(groups.size() - 1)[0] == k) groups.get(groups.size() - 1)[1]++; else groups.add(new int[] {k, 1}); }
    body.uleb(groups.size());
    for (int[] g : groups) { body.uleb(g[1]); valtype(body, g[0]); }
    body.bytes(code);
    code = null;
    return body;
  }

  static boolean merge(St[] entry, int b, St st) {
    if (entry[b] == null) { entry[b] = st.copy(); return true; }
    if (entry[b].n != st.n) throw refuse("stack height mismatch at a join");
    return false;
  }
  static boolean terminal(int op) {
    return op == GOTO || (op >= IRETURN && op <= RETURN) || op == ATHROW || op == TABLESWITCH || op == LOOKUPSWITCH || op == JSR || op == RET;
  }
  void valtype(WBuf w, int k) {
    switch (k) {
      case KO: w.u8(0x63); w.sleb(Late.objIdx); break;
      case KI: w.u8(0x7f); break;
      case KJ: w.u8(0x7e); break;
      case KF: w.u8(0x7d); break;
      default: w.u8(0x7c);
    }
  }
  void jump(int targetOrder, int depth) { i32(targetOrder); lset(pcLocal); op(0x0c); u(depth); }
  void spillAll(St st) {
    for (int p = st.n - 1; p >= 0; p--) {
      if (st.k[p] != KU) lset(spill(p, st.k[p]));
    }
  }
  void isa(String type) {
    LateClass lt = type.equals(self) ? lc : Late.find(type);
    int b = lt == null ? bridge("I " + type) : -1;
    if (b >= 0) { call(b); return; }
    Class<?> c;
    if (lt != null) c = lt.cls;
    else try { c = Class.forName(type.replace('/', '.')); } catch (Throwable t) { throw refuse(self + ": catch/instanceof type " + type + " unresolvable"); }
    int ci = cidx("c" + type, c);
    int t = tmp(KO); lset(t);
    lget(t); i32(lc.id); i32(ci); call(imp("lr_isa"));
  }

  /** Conditional / unconditional / switch branch ending a block (operands on the stack). */
  void branch(Insn x, St st, int[] blockOf) {
    int op = x.op;
    if (op == GOTO) { spillAll(st); jump(order[blockOf[x.t]], depthBase); return; }
    if (op == TABLESWITCH || op == LOOKUPSWITCH) {
      st.pop();
      int key = tmp(KI); lset(key);
      spillAll(st);
      for (int k = 0; k < x.keys.length; k++) {
        lget(key); i32(x.keys[k]); op(0x46);
        op(0x04); op(0x40); jump(order[blockOf[x.ts[k]]], depthBase + 1); op(0x0b);
      }
      jump(order[blockOf[x.dt]], depthBase);
      return;
    }
    // compute an i32 condition
    switch (op) {
      case IFEQ: st.pop(); op(0x45); break;
      case IFNE: st.pop(); break;
      case IFLT: st.pop(); i32(0); op(0x48); break;
      case IFGE: st.pop(); i32(0); op(0x4e); break;
      case IFGT: st.pop(); i32(0); op(0x4a); break;
      case IFLE: st.pop(); i32(0); op(0x4c); break;
      case IF_ICMPEQ: st.pop(); st.pop(); op(0x46); break;
      case IF_ICMPNE: st.pop(); st.pop(); op(0x47); break;
      case IF_ICMPLT: st.pop(); st.pop(); op(0x48); break;
      case IF_ICMPGE: st.pop(); st.pop(); op(0x4e); break;
      case IF_ICMPGT: st.pop(); st.pop(); op(0x4a); break;
      case IF_ICMPLE: st.pop(); st.pop(); op(0x4c); break;
      case IF_ACMPEQ: st.pop(); st.pop(); op(0xd3); break;
      case IF_ACMPNE: st.pop(); st.pop(); op(0xd3); op(0x45); break;
      case IFNULL: st.pop(); op(0xd1); break;
      case IFNONNULL: st.pop(); op(0xd1); op(0x45); break;
      default: throw refuse(self + ": branch op " + op);
    }
    int c = tmp(KI); lset(c);
    spillAll(st);
    lget(c);
    op(0x04); op(0x40); jump(order[blockOf[x.t]], depthBase + 1); op(0x0b);
    // fall through to the next block (its entry stack is the spilled stack)
  }

  /** Stack effect (always) and Wasm emission (when code != null) of one non-branch instruction. */
  void step(Insn x, St st, int at) {
    int op = x.op;
    if (code == null && (x.t >= 0 || x.ts != null || op == GOTO)) { branchEffect(x, st); return; }
    switch (op) {
      case NOP: return;
      case ACONST_NULL: op(0xd0); s(Late.objIdx); st.push(KO); return;
      case ICONST_M1: case ICONST_0: case ICONST_1: case ICONST_2: case ICONST_3: case ICONST_4: case ICONST_5:
        i32(op - ICONST_0); st.push(KI); return;
      case LCONST_0: case LCONST_1: op(0x42); s(op - LCONST_0); st.push(KJ); return;
      case FCONST_0: case FCONST_1: case FCONST_2: op(0x43); if (code != null) code.f32(op - FCONST_0); st.push(KF); return;
      case DCONST_0: case DCONST_1: op(0x44); if (code != null) code.f64(op - DCONST_0); st.push(KD); return;
      case BIPUSH: case SIPUSH: i32(x.a); st.push(KI); return;
      case LDC: ldc(x.cst, st); return;
      case ILOAD: lget(local(x.a, KI)); st.push(KI); return;
      case LLOAD: lget(local(x.a, KJ)); st.push(KJ); return;
      case FLOAD: lget(local(x.a, KF)); st.push(KF); return;
      case DLOAD: lget(local(x.a, KD)); st.push(KD); return;
      case ALOAD: lget(local(x.a, KO)); st.push(KO); return;
      case ISTORE: st.pop(); lset(local(x.a, KI)); return;
      case LSTORE: st.pop(); lset(local(x.a, KJ)); return;
      case FSTORE: st.pop(); lset(local(x.a, KF)); return;
      case DSTORE: st.pop(); lset(local(x.a, KD)); return;
      case ASTORE: if (st.top() == KU) throw refuse(self + ": store of uninitialized object"); st.pop(); lset(local(x.a, KO)); return;
      case IINC: { int l = local(x.a, KI); lget(l); i32(x.b); op(0x6a); lset(l); return; }
      case IALOAD: arr(st, "lr_ial", KI); return;
      case LALOAD: arr(st, "lr_lal", KJ); return;
      case FALOAD: arr(st, "lr_fal", KF); return;
      case DALOAD: arr(st, "lr_dal", KD); return;
      case AALOAD: arr(st, "lr_aal", KO); return;
      case BALOAD: arr(st, "lr_bal", KI); return;
      case CALOAD: arr(st, "lr_cal", KI); return;
      case SALOAD: arr(st, "lr_sal", KI); return;
      case IASTORE: arrs(st, "lr_ias"); return;
      case LASTORE: arrs(st, "lr_las"); return;
      case FASTORE: arrs(st, "lr_fas"); return;
      case DASTORE: arrs(st, "lr_das"); return;
      case AASTORE: arrs(st, "lr_aas"); return;
      case BASTORE: arrs(st, "lr_bas"); return;
      case CASTORE: arrs(st, "lr_cas"); return;
      case SASTORE: arrs(st, "lr_sas"); return;
      case POP: { int k = st.pop(); if (k != KU) op(0x1a); return; }
      case POP2: { int k = st.pop(); if (k == KJ || k == KD) { op(0x1a); return; } op(0x1a); st.pop(); op(0x1a); return; }
      case DUP: {
        if (st.top() == KU) { st.pushU(st.u[st.n - 1], st.uid[st.n - 1]); return; }
        int k = st.top(); int t = tmp(k); ltee(t); lget(t); st.push(k); return;
      }
      case DUP_X1: { int a = st.pop(), b = st.pop(); noU(a, b); int ta = tmp(a), tb = tmp(b); lset(ta); lset(tb); lget(ta); lget(tb); lget(ta); st.push(a); st.push(b); st.push(a); return; }
      case DUP_X2: {
        int a = st.pop(), b = st.pop(); noU(a, b);
        if (cat2(b)) { int ta = tmp(a), tb = tmp(b); lset(ta); lset(tb); lget(ta); lget(tb); lget(ta); st.push(a); st.push(b); st.push(a); return; }
        int c = st.pop(); noU(c, c); int ta = tmp(a), tb = tmp(b), tc = tmp(c); lset(ta); lset(tb); lset(tc); lget(ta); lget(tc); lget(tb); lget(ta);
        st.push(a); st.push(c); st.push(b); st.push(a); return;
      }
      case DUP2: {
        int a = st.pop(); noU(a, a);
        if (cat2(a)) { int t = tmp(a); ltee(t); lget(t); st.push(a); st.push(a); return; }
        int b = st.pop(); noU(b, b); int ta = tmp(a), tb = tmp(b); lset(ta); ltee(tb); lget(ta); lget(tb); lget(ta);
        st.push(b); st.push(a); st.push(b); st.push(a); return;
      }
      case DUP2_X1: {
        int a = st.pop(); noU(a, a);
        if (cat2(a)) { int b = st.pop(); noU(b, b); int ta = tmp(a), tb = tmp(b); lset(ta); lset(tb); lget(ta); lget(tb); lget(ta); st.push(a); st.push(b); st.push(a); return; }
        int b = st.pop(), c = st.pop(); noU(b, c); int ta = tmp(a), tb = tmp(b), tc = tmp(c);
        lset(ta); lset(tb); lset(tc); lget(tb); lget(ta); lget(tc); lget(tb); lget(ta);
        st.push(b); st.push(a); st.push(c); st.push(b); st.push(a); return;
      }
      case DUP2_X2: throw refuse(self + ": dup2_x2");
      case SWAP: { int a = st.pop(), b = st.pop(); noU(a, b); int ta = tmp(a), tb = tmp(b); lset(ta); lset(tb); lget(ta); lget(tb); st.push(a); st.push(b); return; }
      case IADD: bin(st, 0x6a); return;
      case LADD: bin(st, 0x7c); return;
      case FADD: bin(st, 0x92); return;
      case DADD: bin(st, 0xa0); return;
      case ISUB: bin(st, 0x6b); return;
      case LSUB: bin(st, 0x7d); return;
      case FSUB: bin(st, 0x93); return;
      case DSUB: bin(st, 0xa1); return;
      case IMUL: bin(st, 0x6c); return;
      case LMUL: bin(st, 0x7e); return;
      case FMUL: bin(st, 0x94); return;
      case DMUL: bin(st, 0xa2); return;
      case IDIV: rt(st, "lr_idiv", 2, KI); return;
      case LDIV: rt(st, "lr_ldiv", 2, KJ); return;
      case FDIV: bin(st, 0x95); return;
      case DDIV: bin(st, 0xa3); return;
      case IREM: rt(st, "lr_irem", 2, KI); return;
      case LREM: rt(st, "lr_lrem", 2, KJ); return;
      case FREM: rt(st, "lr_frem", 2, KF); return;
      case DREM: rt(st, "lr_drem", 2, KD); return;
      case INEG: { int t = tmp(KI); lset(t); i32(0); lget(t); op(0x6b); return; }
      case LNEG: { int t = tmp(KJ); lset(t); op(0x42); s(0); lget(t); op(0x7d); return; }
      case FNEG: op(0x8c); return;
      case DNEG: op(0x9a); return;
      case ISHL: bin(st, 0x74); return;
      case ISHR: bin(st, 0x75); return;
      case IUSHR: bin(st, 0x76); return;
      case LSHL: lshift(st, 0x86); return;
      case LSHR: lshift(st, 0x87); return;
      case LUSHR: lshift(st, 0x88); return;
      case IAND: bin(st, 0x71); return;
      case LAND: bin(st, 0x83); return;
      case IOR: bin(st, 0x72); return;
      case LOR: bin(st, 0x84); return;
      case IXOR: bin(st, 0x73); return;
      case LXOR: bin(st, 0x85); return;
      case I2L: cvt(st, 0xac, KJ); return;
      case I2F: cvt(st, 0xb2, KF); return;
      case I2D: cvt(st, 0xb7, KD); return;
      case L2I: cvt(st, 0xa7, KI); return;
      case L2F: cvt(st, 0xb4, KF); return;
      case L2D: cvt(st, 0xb9, KD); return;
      case F2I: st.pop(); op(0xfc); u(0); st.push(KI); return;
      case F2L: st.pop(); op(0xfc); u(4); st.push(KJ); return;
      case F2D: cvt(st, 0xbb, KD); return;
      case D2I: st.pop(); op(0xfc); u(2); st.push(KI); return;
      case D2L: st.pop(); op(0xfc); u(6); st.push(KJ); return;
      case D2F: cvt(st, 0xb6, KF); return;
      case I2B: cvt(st, 0xc0, KI); return;
      case I2C: st.pop(); i32(0xffff); op(0x71); st.push(KI); return;
      case I2S: cvt(st, 0xc1, KI); return;
      case LCMP: { st.pop(); st.pop(); int b = tmp(KJ), a = tmp(KJ); lset(b); lset(a); lget(a); lget(b); op(0x55); lget(a); lget(b); op(0x53); op(0x6b); st.push(KI); return; }
      case FCMPL: case FCMPG: case DCMPL: case DCMPG: {
        boolean d = op == DCMPL || op == DCMPG, g = op == FCMPG || op == DCMPG;
        st.pop(); st.pop();
        int k = d ? KD : KF; int b = tmp(k), a = tmp(k), r = tmp(KI);
        lset(b); lset(a);
        lget(a); lget(b); op(d ? 0x64 : 0x5e); lget(a); lget(b); op(d ? 0x63 : 0x5d); op(0x6b); lset(r);
        i32(g ? 1 : -1); lget(r);
        lget(a); lget(a); op(d ? 0x62 : 0x5c); lget(b); lget(b); op(d ? 0x62 : 0x5c); op(0x72);
        op(0x1b);
        st.push(KI); return;
      }
      case IRETURN: case LRETURN: case FRETURN: case DRETURN: case ARETURN: st.pop(); op(0x0f); return;
      case RETURN: op(0x0f); return;
      case GETSTATIC: getstatic(x, st); return;
      case PUTSTATIC: putstatic(x, st); return;
      case GETFIELD: getfield(x, st); return;
      case PUTFIELD: putfield(x, st); return;
      case INVOKEVIRTUAL: case INVOKESPECIAL: case INVOKESTATIC: case INVOKEINTERFACE: invoke(x, st); return;
      case INVOKEDYNAMIC: fiAdapter(x, st); return;
      case NEW: st.pushU(x.s1, ++uidSeq); return;
      case NEWARRAY: { st.pop(); int t = tmp(KI); lset(t); i32(x.a); lget(t); call(imp("lr_newarr")); st.push(KO); return; }
      case ANEWARRAY: {
        st.pop();
        if (x.s1.equals(OBJ)) call(imp("lr_anew"));
        else call(bridgeOrRefuse("A " + x.s1));
        st.push(KO); return;
      }
      case ARRAYLENGTH: st.pop(); call(imp("lr_alen")); st.push(KI); return;
      case ATHROW: st.pop(); call(imp("lr_thr")); op(0x00); return;
      case CHECKCAST: if (st.top() == KU) throw refuse(self + ": checkcast of uninitialized"); return;
      case INSTANCEOF: st.pop(); isa(x.s1); st.push(KI); return;
      case MONITORENTER: case MONITOREXIT: st.pop(); op(0x1a); return;
      case MULTIANEWARRAY: throw refuse(self + ": multianewarray");
      case JSR: case RET: throw refuse(self + ": jsr/ret");
      default: throw refuse(self + ": opcode " + op);
    }
  }

  void branchEffect(Insn x, St st) {
    switch (x.op) {
      case GOTO: return;
      case IFEQ: case IFNE: case IFLT: case IFGE: case IFGT: case IFLE: case IFNULL: case IFNONNULL: case TABLESWITCH: case LOOKUPSWITCH: st.pop(); return;
      default: st.pop(); st.pop();
    }
  }
  static boolean cat2(int k) { return k == KJ || k == KD; }
  void noU(int a, int b) { if (a == KU || b == KU) throw refuse(self + ": stack shuffle of uninitialized object"); }
  void bin(St st, int wop) { st.pop(); int k = st.pop(); op(wop); st.push(k); }
  void cvt(St st, int wop, int to) { st.pop(); op(wop); st.push(to); }
  void lshift(St st, int wop) { st.pop(); st.pop(); op(0xac); op(wop); st.push(KJ); }
  void rt(St st, String name, int nargs, int res) { for (int i = 0; i < nargs; i++) st.pop(); call(imp(name)); st.push(res); }
  void arr(St st, String name, int res) { st.pop(); st.pop(); call(imp(name)); st.push(res); }
  void arrs(St st, String name) { st.pop(); st.pop(); st.pop(); call(imp(name)); }

  void ldc(Object c, St st) {
    if (c instanceof Integer) { i32((Integer) c); st.push(KI); }
    else if (c instanceof Long) { op(0x42); s((Long) c); st.push(KJ); }
    else if (c instanceof Float) { op(0x43); if (code != null) code.f32((Float) c); st.push(KF); }
    else if (c instanceof Double) { op(0x44); if (code != null) code.f64((Double) c); st.push(KD); }
    else if (c instanceof String) { int k = cidx("s" + c, c); i32(lc.id); i32(k); call(imp("lr_k")); st.push(KO); }
    else if (c instanceof Type) {
      String nm = ((Type) c).getClassName();
      int k;
      LateClass l = Late.byName.get(nm);
      if (nm.equals(lc.name)) k = cidx("c" + nm, lc.cls);
      else if (l != null) k = cidx("c" + nm, l.cls);
      else {
        Class<?> cl;
        try { cl = Class.forName(nm); } catch (Throwable t) { throw refuse(self + ": class constant " + nm + " unresolvable in-image"); }
        k = cidx("c" + nm, cl);
      }
      i32(lc.id); i32(k); call(imp("lr_k")); st.push(KO);
    } else throw refuse(self + ": ldc " + c.getClass().getName());
  }

  void getstatic(Insn x, St st) {
    if (x.s1.equals(self)) {
      Integer g = globalIdx.get(x.s2);
      if (g == null) throw refuse(self + ": static field " + x.s2);
      op(0x23); u(g); st.push(kindOf(x.s3.charAt(0))); return;
    }
    call(bridgeOrRefuse("G " + x.s1 + " " + x.s2 + " " + x.s3));
    st.push(kindOf(x.s3.charAt(0)));
  }
  void putstatic(Insn x, St st) {
    if (!x.s1.equals(self)) throw refuse(self + ": putstatic on " + x.s1);
    Integer g = globalIdx.get(x.s2);
    if (g == null) throw refuse(self + ": static field " + x.s2);
    st.pop(); op(0x24); u(g);
  }
  static final String[] GF = {"lr_gf", "lr_gfI", "lr_gfJ", "lr_gfF", "lr_gfD"};
  static final String[] PF = {"lr_pf", "lr_pfI", "lr_pfJ", "lr_pfF", "lr_pfD"};
  int fieldIndex(Insn x) {
    LateClass owner = x.s1.equals(self) ? lc : Late.find(x.s1);
    Integer f = owner == null ? null : owner.fieldIdx.get(x.s2);
    if (f == null) throw refuse(self + ": field " + x.s1 + "." + x.s2 + " (base instance fields not bridged)");
    return f;
  }
  boolean lateField(Insn x) {
    LateClass owner = x.s1.equals(self) ? lc : Late.find(x.s1);
    return owner != null && owner.fieldIdx.containsKey(x.s2);
  }
  String baseOwner(String o) { return o.equals(self) || Late.find(o) != null ? superName : o; }
  void getfield(Insn x, St st) {
    int k = kindOf(x.s3.charAt(0));
    if (!lateField(x)) { st.pop(); call(bridgeOrRefuse("F " + baseOwner(x.s1) + " " + x.s2 + " " + x.s3)); st.push(k); return; }
    int f = fieldIndex(x);
    st.pop(); i32(f); call(imp(GF[k])); st.push(k);
  }
  void putfield(Insn x, St st) {
    int k = kindOf(x.s3.charAt(0));
    if (!lateField(x)) { st.pop(); st.pop(); call(bridgeOrRefuse("P " + baseOwner(x.s1) + " " + x.s2 + " " + x.s3)); return; }
    int f = fieldIndex(x);
    st.pop(); st.pop();
    int t = tmp(k); lset(t); i32(f); lget(t); call(imp(PF[k]));
  }

  void invoke(Insn x, St st) {
    int[] pk = paramKinds(x.s3);
    int rk = retKind(x.s3);
    if (x.op == INVOKESPECIAL && x.s2.equals("<init>")) { construct(x, st, pk); return; }
    for (int i = 0; i < pk.length; i++) { int k = st.pop(); if (k == KU) throw refuse(self + ": uninitialized object as argument"); }
    if (x.op != INVOKESTATIC) { if (st.pop() == KU) throw refuse(self + ": call on uninitialized object"); }
    M own = x.s1.equals(self) ? byKey.get(x.s2 + x.s3) : null;
    LateClass lo = x.s1.equals(self) ? null : Late.find(x.s1);
    if (own != null && !own.name.equals("<init>")) {
      if (own.isStatic != (x.op == INVOKESTATIC)) throw refuse(self + ": static/instance mismatch on " + x.s2);
      call(fn(own.func));
    } else if (lo != null && x.op == INVOKESTATIC) {
      // static method of another run-time class: its module and function are known now
      Integer f = lo.statics.get(x.s2 + x.s3);
      if (f == null) throw refuse(self + ": no static " + x.s1 + "." + x.s2 + x.s3);
      i32(lo.id); i32(f);
      call(imp("late:s:" + sigOf(x.s3, true) + "II>" + retCh(rk)));
    } else if (lo != null && lo.kind != LateClass.FN && x.op != INVOKESPECIAL && lateDispatch(lo, x.s2 + x.s3)) {
      // instance method through a run-time interface / class: resolved per receiver (lr_vt)
      int key = cidx("k" + x.s2 + x.s3, x.s2 + x.s3);
      i32(lc.id); i32(key);
      call(imp("late:d:O" + sigOf(x.s3, true) + "II>" + retCh(rk)));
    } else if (lo != null && lo.kind != LateClass.FN && x.op != INVOKESPECIAL) {
      // a base member reached through a run-time type (Object / base-interface methods)
      int b = baseBridge(lo, x.s2, x.s3);
      if (b < 0) throw refuse(self + ": no base bridge for " + x.s1 + "." + x.s2 + x.s3 + " (run-time type's base supertypes)");
      call(b);
    } else if (x.op == INVOKEINTERFACE && x.s1.startsWith("clojure/lang/IFn$") && x.s2.equals("invokePrim")) {
      primInvoke(x, pk, rk);
    } else if (x.op == INVOKESTATIC) {
      call(bridgeOrRefuse("S " + x.s1 + " " + x.s2 + " " + x.s3));
    } else {
      String owner = x.s1.equals(self) || Late.find(x.s1) != null ? superName : x.s1;
      int b = bridge("V " + owner + " " + x.s2 + " " + x.s3);
      if (b < 0 && x.op == INVOKEVIRTUAL && !owner.equals("clojure/lang/AFn")) b = bridge("V clojure/lang/AFn " + x.s2 + " " + x.s3);
      if (b < 0 && x.op == INVOKEVIRTUAL) b = bridge("V " + OBJ + " " + x.s2 + " " + x.s3);
      if (b < 0) throw refuse(self + ": no base bridge for {V " + owner + " " + x.s2 + " " + x.s3 + "} (contract census miss)");
      if (x.op == INVOKESPECIAL) throw refuse(self + ": super call " + x.s1 + "." + x.s2);
      call(b);
    }
    if (rk >= 0) st.push(rk);
  }

  /** pin13 (G2.4): a fn passed where a Java functional interface is expected. The Compiler emits
   *  invokedynamic <sam>(IFn)<iface> on LambdaMetafactory with impl FnInvokers.<invoker>; the census holds a
   *  prebuilt adapter for each (iface, sam, invoker) the contract's members take (GenBridges "Y" keys). */
  void fiAdapter(Insn x, St st) {
    if (x.s1 == null) throw refuse(self + ": invokedynamic " + x.s2 + x.s3 + " (not the Compiler's FnInvokers FI adapter)");
    Type[] at = Type.getArgumentTypes(x.s3);
    Type rt = Type.getReturnType(x.s3);
    if (at.length != 1 || !at[0].getDescriptor().equals("Lclojure/lang/IFn;") || rt.getSort() != Type.OBJECT)
      throw refuse(self + ": invokedynamic " + x.s2 + x.s3 + " (unexpected FI adapter shape)");
    if (st.pop() == KU) throw refuse(self + ": FI adapter of an uninitialized object");
    call(bridgeOrRefuse("Y " + rt.getInternalName() + " " + x.s2 + " " + x.s1));
    st.push(KO);
  }

  /** pin12: IFn$<O|L|D...>.invokePrim, the Compiler's call to a prim-hinted fn (core.clj's hash-ordered-coll ->
   *  mix-collection-hash, IFn$LLL) and every prim fn's own boxed invoke wrapper (invokePrim on this). Run-time fns
   *  are LateFn instances, which implement no prim interface, so a base bridge's cast would fail on them: the call
   *  boxes its arguments (Numbers.num) and goes through IFn.invoke (the callee's boxed wrapper unboxes and runs its
   *  invokePrim), unboxing the result (RT.longCast / RT.doubleCast); base prim fns answer IFn.invoke the same way.
   *  A class defining this invokePrim calling it on this (its boxed wrapper) calls its own function directly. */
  void primInvoke(Insn x, int[] pk, int rk) {
    int[] t = new int[pk.length];
    for (int i = pk.length - 1; i >= 0; i--) { t[i] = tmp(pk[i]); lset(t[i]); }
    int recv = tmp(KO); lset(recv);
    int res = rk >= 0 ? tmp(rk) : -1;
    M own = cur.isStatic ? null : byKey.get(x.s2 + x.s3);
    if (own != null && !own.isStatic) {
      lget(recv); lget(0); op(0xd3);                          // receiver == this
      op(0x04); op(0x40);
      lget(recv); for (int l : t) lget(l); call(fn(own.func)); if (rk >= 0) lset(res);
      op(0x05);
      primOther(x, recv, t, pk, rk, res);
      op(0x0b);
    } else {
      primOther(x, recv, t, pk, rk, res);
    }
    if (rk >= 0) lget(res);
  }
  /** pin18: a receiver that implements the prim interface (a base prim fn, or a run-time prim fn on its LatePrims
   *  host) is called through the interface (raw long/double, no boxing); any other goes boxed through IFn.invoke. */
  void primOther(Insn x, int recv, int[] t, int[] pk, int rk, int res) {
    int vb = bridge("V " + x.s1 + " " + x.s2 + " " + x.s3);
    if (vb < 0) { boxedInvoke(recv, t, pk, rk); if (rk >= 0) lset(res); return; }
    lget(recv); isa(x.s1);
    op(0x04); op(0x40);
    lget(recv); for (int l : t) lget(l); call(vb); if (rk >= 0) lset(res);
    op(0x05);
    boxedInvoke(recv, t, pk, rk); if (rk >= 0) lset(res);
    op(0x0b);
  }
  void boxedInvoke(int recv, int[] t, int[] pk, int rk) {
    lget(recv);
    StringBuilder d = new StringBuilder("(");
    for (int i = 0; i < t.length; i++) {
      lget(t[i]);
      if (pk[i] == KJ) call(bridgeOrRefuse("S clojure/lang/Numbers num (J)Ljava/lang/Number;"));
      else if (pk[i] == KD) call(bridgeOrRefuse("S clojure/lang/Numbers num (D)Ljava/lang/Number;"));
      else if (pk[i] != KO) throw refuse(self + ": invokePrim argument kind " + KC[pk[i]]);
      d.append("Ljava/lang/Object;");
    }
    call(bridgeOrRefuse("V clojure/lang/IFn invoke " + d + ")Ljava/lang/Object;"));
    if (rk == KJ) call(bridgeOrRefuse("S clojure/lang/RT longCast (Ljava/lang/Object;)J"));
    else if (rk == KD) call(bridgeOrRefuse("S clojure/lang/RT doubleCast (Ljava/lang/Object;)D"));
    else if (rk >= 0 && rk != KO) throw refuse(self + ": invokePrim result kind " + KC[rk]);
  }

  static String sigOf(String desc, boolean paramsOnly) {
    StringBuilder sb = new StringBuilder();
    for (int k : paramKinds(desc)) sb.append(KC[k]);
    return sb.toString();
  }
  static String retCh(int rk) { return rk < 0 ? "" : String.valueOf(KC[rk]); }
  /** does a run-time type (or its run-time supertypes) declare name+desc? */
  static boolean lateDispatch(LateClass l, String key) {
    if (l.methods.containsKey(key) || l.abstracts.contains(key)) return true;
    for (String i : l.ifaces) { LateClass li = Late.find(i); if (li != null && lateDispatch(li, key)) return true; }
    return false;
  }
  int baseBridge(LateClass l, String name, String desc) {
    for (String i : l.ifaces) {
      LateClass li = Late.find(i);
      int b = li != null ? baseBridge(li, name, desc) : bridge("V " + i + " " + name + " " + desc);
      if (b >= 0) return b;
    }
    return bridge("V " + OBJ + " " + name + " " + desc);
  }

  void construct(Insn x, St st, int[] pk) {
    for (int i = 0; i < pk.length; i++) if (st.pop() == KU) throw refuse(self + ": uninitialized object as ctor argument");
    if (st.top() != KU) {
      // super(...) / this(...) inside a ctor body: ctors are not translated, so this is a stray shape
      throw refuse(self + ": invokespecial <init> without new");
    }
    String cls = st.u[st.n - 1]; int id = st.uid[st.n - 1];
    st.pop();
    boolean dupd = st.n > 0 && st.k[st.n - 1] == KU && st.uid[st.n - 1] == id;
    LateClass target = cls.equals(self) ? lc : Late.find(cls);
    if (target != null) {
      int[] map = target.ctors.get(x.s3);
      if (map == null) throw refuse(self + ": no ctor map for " + cls + x.s3);
      int[] ts = new int[pk.length];
      for (int i = pk.length - 1; i >= 0; i--) { ts[i] = tmp(pk[i]); lset(ts[i]); }
      int o = tmp(KO);
      i32(target.id); call(imp("lr_new")); lset(o);
      for (int i = 0; i < pk.length; i++) {
        if (map[i] < 0) continue;
        lget(o); i32(map[i]); lget(ts[i]); call(imp(PF[pk[i]]));
      }
      if (dupd) { st.pop(); lget(o); st.push(KO); }
      return;
    }
    call(bridgeOrRefuse("N " + cls + " " + x.s3));
    if (dupd) { st.pop(); st.push(KO); } else op(0x1a);
  }
}
