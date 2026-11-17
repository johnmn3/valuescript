package spike.late;

import clojure.asm.ClassReader;
import clojure.asm.ClassVisitor;
import clojure.asm.FieldVisitor;
import clojure.asm.Handle;
import clojure.asm.Label;
import clojure.asm.MethodVisitor;
import clojure.asm.Opcodes;

/** G2.9 class reader (pin13): a canonical text of everything the run-time class reader (clojure.asm's ClassReader,
 *  the reader 3a's LateCompiler uses on run-time class bytes) parses out of a class file: header, fields, methods,
 *  every instruction with its operands, labels by position, try/catch ranges, maxs. digest() = CRC32 + length of
 *  that text. The build computes it on the JVM; the image recomputes it from the same bytes (compiled-in
 *  resources): equal digests = the in-image parse round-trips the build-time one.
 *  main (JVM): ClassDigest <class-resource-name>... prints "name crc len" lines from this JVM's class path. */
public final class ClassDigest {
  private ClassDigest() {}

  public static String text(byte[] b) {
    final StringBuilder sb = new StringBuilder();
    ClassReader cr = new ClassReader(b);
    cr.accept(new ClassVisitor(Opcodes.ASM5) {
      @Override public void visit(int v, int acc, String n, String sig, String sup, String[] is) {
        sb.append("C ").append(v).append(' ').append(acc).append(' ').append(n).append(' ').append(sup);
        if (is != null) for (String i : is) sb.append(' ').append(i);
        sb.append('\n');
      }
      @Override public FieldVisitor visitField(int acc, String n, String d, String sig, Object val) {
        sb.append("F ").append(acc).append(' ').append(n).append(' ').append(d).append(' ').append(val).append('\n');
        return null;
      }
      @Override public MethodVisitor visitMethod(int acc, String n, String d, String sig, String[] ex) {
        sb.append("M ").append(acc).append(' ').append(n).append(d);
        if (ex != null) for (String e : ex) sb.append(' ').append(e);
        sb.append('\n');
        return new MethodVisitor(Opcodes.ASM5) {
          final java.util.IdentityHashMap<Label, Integer> labels = new java.util.IdentityHashMap<>();
          String l(Label x) { Integer i = labels.get(x); if (i == null) { i = labels.size(); labels.put(x, i); } return "L" + i; }
          @Override public void visitLabel(Label x) { sb.append(' ').append(l(x)).append(':'); }
          @Override public void visitInsn(int op) { sb.append(' ').append(op); }
          @Override public void visitIntInsn(int op, int v) { sb.append(' ').append(op).append('/').append(v); }
          @Override public void visitVarInsn(int op, int v) { sb.append(' ').append(op).append('/').append(v); }
          @Override public void visitTypeInsn(int op, String t) { sb.append(' ').append(op).append('/').append(t); }
          @Override public void visitFieldInsn(int op, String o, String n, String d) { sb.append(' ').append(op).append('/').append(o).append('.').append(n).append(':').append(d); }
          @Override public void visitMethodInsn(int op, String o, String n, String d, boolean itf) { sb.append(' ').append(op).append('/').append(o).append('.').append(n).append(d).append(itf ? "!" : ""); }
          @Override public void visitInvokeDynamicInsn(String n, String d, Handle h, Object... a) {
            sb.append(" indy/").append(n).append(d).append('/').append(h.getOwner()).append('.').append(h.getName());
            for (Object x : a) sb.append('/').append(x);
          }
          @Override public void visitJumpInsn(int op, Label x) { sb.append(' ').append(op).append('>').append(l(x)); }
          @Override public void visitLdcInsn(Object c) { sb.append(" ldc/").append(c.getClass().getSimpleName()).append('/').append(c); }
          @Override public void visitIincInsn(int v, int inc) { sb.append(" iinc/").append(v).append('/').append(inc); }
          @Override public void visitTableSwitchInsn(int min, int max, Label dflt, Label... ls) {
            sb.append(" tswitch/").append(min).append('/').append(max).append('>').append(l(dflt));
            for (Label x : ls) sb.append(',').append(l(x));
          }
          @Override public void visitLookupSwitchInsn(Label dflt, int[] keys, Label[] ls) {
            sb.append(" lswitch>").append(l(dflt));
            for (int i = 0; i < keys.length; i++) sb.append(',').append(keys[i]).append('>').append(l(ls[i]));
          }
          @Override public void visitMultiANewArrayInsn(String d, int dims) { sb.append(" mana/").append(d).append('/').append(dims); }
          @Override public void visitTryCatchBlock(Label s, Label e, Label h, String t) { sb.append(" try/").append(l(s)).append('-').append(l(e)).append('>').append(l(h)).append('/').append(t); }
          @Override public void visitMaxs(int ms, int ml) { sb.append(" maxs/").append(ms).append('/').append(ml); }
          @Override public void visitEnd() { sb.append('\n'); }
        };
      }
    }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
    return sb.toString();
  }

  public static String digest(byte[] b) {
    String t = text(b);
    java.util.zip.CRC32 c = new java.util.zip.CRC32();
    byte[] u;
    try { u = t.getBytes("UTF-8"); } catch (java.io.UnsupportedEncodingException e) { throw new IllegalStateException(e); }
    c.update(u, 0, u.length);
    return Long.toHexString(c.getValue()) + " " + u.length;
  }

  public static void main(String[] a) throws Exception {
    for (String n : a) {
      try (java.io.InputStream in = ClassDigest.class.getClassLoader().getResourceAsStream(n)) {
        if (in == null) throw new java.io.FileNotFoundException(n);
        java.io.ByteArrayOutputStream o = new java.io.ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        for (int k; (k = in.read(buf)) > 0; ) o.write(buf, 0, k);
        System.out.println(n + " " + digest(o.toByteArray()));
      }
    }
  }
}
