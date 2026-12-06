package spike.modc;
// ModC over one (merged) module: usage MergeC <in.wasm> <out.c> [split] -> prints parse/emit/write ms.
import java.nio.file.*;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;
public final class MergeC {
    public static void main(String[] a) throws Exception {
        byte[] b = Files.readAllBytes(Path.of(a[0]));
        long t0 = System.nanoTime(); WasmModule m = Parser.parse(b); long t1 = System.nanoTime();
        ModC mc = new ModC(m); mc.split = a.length > 2 ? Integer.parseInt(a[2]) : 1; mc.emit(); long t2 = System.nanoTime();
        long n = mc.write(Path.of(a[1])); long t3 = System.nanoTime();
        System.out.printf("MERGE-C %s %d B wasm · parse %.0f ms · ModC emit %.0f ms · write %.0f ms · %d B C%n", a[0], b.length, (t1-t0)/1e6, (t2-t1)/1e6, (t3-t2)/1e6, n);
    }
}
