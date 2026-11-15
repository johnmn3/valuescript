/* fannkuch-redux — Track 1 (optional row). Variant:
 * rules-faithful. The Benchmarks Game task per the C
 * reference's spec: rotation-counter permutation order,
 * prefix flips until the first element is 1, alternating
 * checksum, maximum flips.
 */
public class Fannkuch {
    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 7;
        int[] perm = new int[n];
        int[] work = new int[n];
        int[] count = new int[n];
        for (int i = 0; i < n; i++) perm[i] = i;

        long checksum = 0;
        int maxflips = 0;
        int sign = 1;
        while (true) {
            int first = perm[0];
            if (first != 0) {
                System.arraycopy(perm, 0, work, 0, n);
                int flips = 0;
                int f = first;
                while (f != 0) {
                    for (int lo = 0, hi = f; lo < hi; lo++, hi--) {
                        int t = work[lo]; work[lo] = work[hi]; work[hi] = t;
                    }
                    flips++;
                    f = work[0];
                }
                checksum += sign * flips;
                if (flips > maxflips) maxflips = flips;
            }
            sign = -sign;
            int i = 1;
            while (true) {
                int head = perm[0];
                for (int k = 0; k < i; k++) perm[k] = perm[k + 1];
                perm[i] = head;
                count[i]++;
                if (count[i] <= i) break;
                count[i] = 0;
                i++;
                if (i >= n) {
                    System.out.println("checksum = " + checksum);
                    System.out.println("Pfannkuchen(" + n + ") = " + maxflips);
                    return;
                }
            }
        }
    }
}
