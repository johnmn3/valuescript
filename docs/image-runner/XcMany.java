package spike.modc;
import java.nio.file.*; import java.util.*;
public final class XcMany { public static void main(String[] a) throws Exception {
  List<String> ps = new ArrayList<>(); for (String l : Files.readAllLines(Path.of(a[1]))) if (!l.isBlank()) ps.add(l.split(" ")[0]);
  int step = Integer.parseInt(a[2]); Files.createDirectories(Path.of(a[3])); int n = 0; long t0 = System.nanoTime(), bytes = 0;
  for (int i = 0; i < ps.size(); i += step) { var m = run.endive.wasm.Parser.parse(Files.readAllBytes(Path.of(a[0] + "/" + ps.get(i))));
    ModC mc = new ModC(m); mc.split = 1; mc.emit(); bytes += mc.write(Path.of(a[3] + "/r" + i + ".c")); Files.copy(Path.of(a[0] + "/" + ps.get(i)), Path.of(a[3] + "/r" + i + ".wasm"), StandardCopyOption.REPLACE_EXISTING); n++; }
  System.out.println("XcMany " + n + " records, " + bytes + " C bytes, " + (System.nanoTime() - t0) / 1000000 + " ms"); } }
