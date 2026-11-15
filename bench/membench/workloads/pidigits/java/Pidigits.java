/* pidigits — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. Exact digits.
 *
 * Row algorithm (see ../c/pidigits.c): Machin 16 arctan(1/5) -
 * 4 arctan(1/239) in scaled integers, scale 10^(N+15-1), terms by
 * repeated division; drop 15 guard digits; rows of 10 with the
 * game's "<digits>\t:<count>" format.
 */
import java.math.BigInteger;

public class Pidigits {

    static BigInteger arctanInv(BigInteger scale, int x) {
        BigInteger term = scale.divide(BigInteger.valueOf(x));
        BigInteger sum = BigInteger.ZERO;
        BigInteger x2 = BigInteger.valueOf((long) x * x);
        long k = 1;
        boolean negate = false;
        while (!term.equals(BigInteger.ZERO)) {
            BigInteger add = term.divide(BigInteger.valueOf(k));
            sum = negate ? sum.subtract(add) : sum.add(add);
            term = term.divide(x2);
            k += 2;
            negate = !negate;
        }
        return sum;
    }

    public static void main(String[] args) {
        int digits = args.length > 0 ? Integer.parseInt(args[0]) : 1000;
        int guard = 15;
        BigInteger scale = BigInteger.TEN.pow(digits + guard - 1);
        BigInteger pi = arctanInv(scale, 5).multiply(BigInteger.valueOf(16))
            .subtract(arctanInv(scale, 239).multiply(BigInteger.valueOf(4)));
        pi = pi.divide(BigInteger.TEN.pow(guard));
        String s = pi.toString();
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < digits; i += 10) {
            int take = Math.min(10, digits - i);
            out.append(s, i, i + take);
            for (int p = take; p < 10; p++) out.append(' ');
            out.append("\t:").append(i + take).append('\n');
        }
        System.out.print(out);
    }
}
