/* kostya-matmul — Track 2 port of vs/bench/kostya/matmul.js.
 * Variant: rules-faithful — the original's algorithm verbatim
 * (flat row-major, B transposed, dot products k ascending).
 */
public class KostyaMatmul {

    static double[] matGen(int n, double seed) {
        double[] m = new double[n * n];
        double tmp = seed / n / n;
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < n; j++) {
                m[i * n + j] = tmp * (i - j) * (i + j);
            }
        }
        return m;
    }

    static double[] matMul(double[] a, double[] b, int n) {
        double[] c = new double[n * n];
        double[] bt = new double[n * n];
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < n; j++) {
                bt[i * n + j] = b[j * n + i];
            }
        }
        for (int i = 0; i < n; i++) {
            int rowA = i * n;
            for (int j = 0; j < n; j++) {
                int rowBt = j * n;
                double sum = 0.0;
                for (int k = 0; k < n; k++) {
                    sum += a[rowA + k] * bt[rowBt + k];
                }
                c[rowA + j] = sum;
            }
        }
        return c;
    }

    static double[] calc(int n) {
        n = n >> 1 << 1;
        double[] a = matGen(n, 1.0);
        double[] b = matGen(n, 2.0);
        double[] c = matMul(a, b, n);
        double sum = 0.0;
        for (double x : c) sum += x;
        return new double[]{c[(n / 2) * n + (n / 2)], sum};
    }

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 1500;
        double[] r = calc(n);
        System.out.printf("center %.10f%n", r[0]);
        System.out.printf("sum %.10f%n", r[1]);
    }
}
