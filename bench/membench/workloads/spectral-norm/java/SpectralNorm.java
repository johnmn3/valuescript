/* spectral-norm — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. Float protocol:
 * same operations, same order as the C reference.
 */
public class SpectralNorm {

    static double a(int i, int j) {
        int ij = i + j;
        return 1.0 / (double) ((ij * (ij + 1)) / 2 + i + 1);
    }

    static void multiplyAv(double[] v, double[] out) {
        int n = v.length;
        for (int i = 0; i < n; i++) {
            double sum = 0.0;
            for (int j = 0; j < n; j++) sum += a(i, j) * v[j];
            out[i] = sum;
        }
    }

    static void multiplyAtv(double[] v, double[] out) {
        int n = v.length;
        for (int i = 0; i < n; i++) {
            double sum = 0.0;
            for (int j = 0; j < n; j++) sum += a(j, i) * v[j];
            out[i] = sum;
        }
    }

    static void multiplyAtaV(double[] v, double[] out, double[] tmp) {
        multiplyAv(v, tmp);
        multiplyAtv(tmp, out);
    }

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 5500;
        double[] u = new double[n];
        double[] v = new double[n];
        double[] tmp = new double[n];
        java.util.Arrays.fill(u, 1.0);
        for (int it = 0; it < 10; it++) {
            multiplyAtaV(u, v, tmp);
            multiplyAtaV(v, u, tmp);
        }
        double uv = 0.0, vv = 0.0;
        for (int i = 0; i < n; i++) {
            uv += u[i] * v[i];
            vv += v[i] * v[i];
        }
        System.out.printf("%.9f%n", Math.sqrt(uv / vv));
    }
}
