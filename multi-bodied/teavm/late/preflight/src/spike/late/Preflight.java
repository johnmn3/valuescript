package spike.late;
/** C2 3a static preflight: runs the in-image LateCompiler on the JVM over the classes the Compiler defined
 *  for a form set (recorded in definition order by gap.Agent), against a census's bridge keys and host
 *  shapes, so every "no base bridge" / host-shape refusal shows up in seconds instead of one per venue run.
 *  pin24: also rebadge's type resolution (Late.resolveTypes), which the image runs at defineClass.
 *  usage: Preflight <rec-dir>   (rec-dir/order.txt: "<file> <binary name>" lines) */
public final class Preflight {
  public static void main(String[] a) throws Exception {
    java.util.HashMap<String, Integer> m = new java.util.HashMap<>();
    for (int i = 0; i < Bridges.KEYS.length; i++) m.put(Bridges.KEYS[i], i);
    Late.bridgeIdx = m;
    java.io.File d = new java.io.File(a[0]);
    int ok = 0, bad = 0;
    java.util.TreeMap<String, Integer> causes = new java.util.TreeMap<>();
    for (String line : java.nio.file.Files.readAllLines(new java.io.File(d, "order.txt").toPath())) {
      String[] p = line.split(" ", 2);
      byte[] b = java.nio.file.Files.readAllBytes(new java.io.File(d, p[0]).toPath());
      try {
        LateCompiler c = new LateCompiler(b);
        c.compile();
        LateClass lc = c.lc;
        Late.resolveTypes(lc, c);   // pin24: rebadge's type resolution (#63: defrecord R's create(IPersistentMap) returns R)
        Late.byName.put(lc.name, lc);
        if (lc.kind == LateClass.OBJ) Late.bindSlots(lc);
        if (lc.kind == LateClass.OBJ && lc.name.startsWith(Late.STUB) && (java.util.Arrays.asList(lc.ifaces).contains("clojure/lang/IType") || java.util.Arrays.asList(lc.ifaces).contains("clojure/lang/IRecord"))) Late.declareForward(lc);
        ok++;
      } catch (Throwable t) {
        bad++;
        String msg = String.valueOf(t.getMessage());
        String cause = msg.replaceFirst("^[^:]*: ", "");
        causes.merge(t.getClass().getSimpleName() + " " + cause, 1, Integer::sum);
        System.out.println("PREFLIGHT-REFUSE " + p[1] + " | " + t);
      }
    }
    for (java.util.Map.Entry<String, Integer> e : causes.entrySet()) System.out.println("PREFLIGHT-CAUSE x" + e.getValue() + " " + e.getKey());
    System.out.println((bad == 0 ? "PREFLIGHT-PASS" : "PREFLIGHT-FAIL") + " classes=" + (ok + bad) + " compiled=" + ok + " refused=" + bad + " keys=" + m.size());
    if (bad != 0) System.exit(1);
  }
}
