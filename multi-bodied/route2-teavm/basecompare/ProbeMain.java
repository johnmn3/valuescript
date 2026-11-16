/** Dispatch main for the Java steps of the BASE bucket base-compare.
 *  build.sh builds one module per Clojure main; basecompare.shim delegates
 *  here so RegionProbe (route2-teavm/src) and JournalProbe (basecompare/)
 *  ride in one small module. RECORD_ARGS=noop makes build.sh's JVM
 *  inits-recording run print and exit. */
public class ProbeMain {
    public static void main(String[] args) {
        if (args.length == 0 || args[0].equals("noop")) {
            System.out.println("PROBE NOOP");
            return;
        }
        String[] rest = new String[args.length - 1];
        System.arraycopy(args, 1, rest, 0, rest.length);
        if (args[0].equals("contend") || args[0].equals("read") || args[0].equals("force")) {
            // host.mjs's default mode drives RegionProbe's own arg shape.
            RegionProbe.main(args);
        } else if (args[0].equals("region")) {
            RegionProbe.main(rest);
        } else if (args[0].equals("journal")) {
            JournalProbe.main(rest);
        } else {
            System.out.println("PROBE UNKNOWN " + args[0]);
        }
    }
}
