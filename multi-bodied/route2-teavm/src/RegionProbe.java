/** Two TeaVM bodies share one Route 2 buffer. Each contend role
 *  CAS-increments the counter n times. read/join print the word. */
public class RegionProbe {
    public static void main(String[] args) {
        String role = args.length > 0 ? args[0] : "read";
        int n = args.length > 1 ? Integer.parseInt(args[1]) : 300;
        long base = ThreadUnsafeRegionReq.open("counter", 4);
        if (base < 0) {
            System.out.println("REFUSED");
            return;
        }
        if (role.equals("contend")) {
            for (int i = 0; i < n; i++) {
                for (;;) {
                    int v = EveRegion.i32Load(base);
                    if (EveRegion.i32Cas(base, v, v + 1) == v) break;
                }
            }
            System.out.println("DONE=" + n);
            if (args.length > 2 && args[2].equals("force")) {
                System.out.println("N=" + EveRegion.i32Load(base));
                System.out.println("FORCED=" + EveRegion.force());
            }
        } else if (role.equals("force")) {
            System.out.println("N=" + EveRegion.i32Load(base));
            System.out.println("FORCED=" + EveRegion.force());
        } else {
            int v = EveRegion.i32Load(base);
            byte[] b = new byte[] { (byte) v, (byte) (v >>> 8), (byte) (v >>> 16), (byte) (v >>> 24) };
            System.out.println("N=" + v);
            System.out.println("DIGEST=" + Sha256.hex(Sha256.digest(b)));
            System.out.println("DIGEST-EMPTY=" + Sha256.hex(Sha256.digest(new byte[0])));
        }
    }
}
