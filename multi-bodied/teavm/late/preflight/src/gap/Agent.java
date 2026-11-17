package gap;
// Records every class a clojure.lang.DynamicClassLoader defines, in definition order, as
// <dir>/<seq>.class + <dir>/order.txt (seq name): the classes the in-image Compiler would hand to Late.
public class Agent {
  public static void premain(String dir, java.lang.instrument.Instrumentation inst) throws Exception {
    java.io.File d = new java.io.File(dir); d.mkdirs();
    java.io.PrintWriter order = new java.io.PrintWriter(new java.io.FileWriter(new java.io.File(d, "order.txt")), true);
    int[] n = {0};
    inst.addTransformer(new java.lang.instrument.ClassFileTransformer() {
      public byte[] transform(ClassLoader l, String name, Class<?> c, java.security.ProtectionDomain pd, byte[] b) {
        if (l == null || c != null || !l.getClass().getName().equals("clojure.lang.DynamicClassLoader")) return null;
        try {
          synchronized (order) {
            String f = String.format("%06d.class", n[0]++);
            java.nio.file.Files.write(new java.io.File(d, f).toPath(), b);
            order.println(f + " " + name);
          }
        } catch (Exception e) { e.printStackTrace(); }
        return null;
      }
    });
  }
}
