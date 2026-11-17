package org.teavm.classlib.java.lang;

import org.teavm.backend.wasm.WasmRuntime;

/** Wasm-gc Math. In the module: no teavmMath import. */
final class TWasmGcMath {
    private static final double INF = TDouble.POSITIVE_INFINITY;
    private static final double NAN = TDouble.NaN;
    private static final double LN2_HI = 6.93147180369123816490e-01;
    private static final double LN2_LO = 1.90821492927058770002e-10;
    private static final double INV_LN2 = 1.44269504088896338700e+00;
    private static final double EXP_P1 = 1.66666666666666019037e-01;
    private static final double EXP_P2 = -2.77777777770155933842e-03;
    private static final double EXP_P3 = 6.61375632143793436117e-05;
    private static final double EXP_P4 = -1.65339022054652515390e-06;
    private static final double EXP_P5 = 4.13813679705723846039e-08;

    private static long bits(double v) { return TDouble.doubleToRawLongBits(v); }
    private static double fromBits(long b) { return TDouble.longBitsToDouble(b); }

    private static double twoTo(int n) {
        return fromBits(((long) (n + 1023)) << 52);
    }

    static double scalbn(double y, int n) {
        while (n > 500) { y *= twoTo(500); n -= 500; }
        while (n < -500) { y *= twoTo(-500); n += 500; }
        if (n != 0) y *= twoTo(n);
        return y;
    }

    public static double floor(double a) {
        if (a != a || a == INF || a == -INF) return a;
        if (a == 0) return a;
        if (a >= 0x1p52 || a <= -0x1p52) return a;
        double t = (double) (long) a;
        if (a < 0 && a != t) return t - 1;
        return t;
    }

    public static double ceil(double a) {
        if (a != a || a == INF || a == -INF) return a;
        if (a == 0) return a;
        if (a >= 0x1p52 || a <= -0x1p52) return a;
        double t = (double) (long) a;
        if (a > 0 && a != t) return t + 1;
        return t;
    }

    public static double sqrt(double x) {
        // the f64.sqrt instruction (WasmRuntime intrinsic): correctly rounded, as Java requires. The Newton
        // iteration this replaced was not (sqrt(2) came out one ulp low, 1.414213562373095).
        return WasmRuntime.sqrt(x);
    }

    public static double exp(double x) {
        if (x != x) return x;
        if (x > 709.78271289338397) return INF;
        if (x < -745.1332191019412) return 0;
        double ax = x < 0 ? -x : x;
        int k;
        double hi;
        double lo;
        if (ax > 0.34657359027997264) {
            if (ax < 1.0397207708399179) {
                if (x < 0) { hi = x + LN2_HI; lo = -LN2_LO; k = -1; }
                else { hi = x - LN2_HI; lo = LN2_LO; k = 1; }
            } else {
                k = (int) (INV_LN2 * x + (x < 0 ? -0.5 : 0.5));
                double t = k;
                hi = x - t * LN2_HI;
                lo = t * LN2_LO;
            }
            x = hi - lo;
        } else {
            if (ax < 3.725290298461914e-9) return 1 + x;
            k = 0;
            hi = x;
            lo = 0;
        }
        double t = x * x;
        double c = x - t * (EXP_P1 + t * (EXP_P2 + t * (EXP_P3 + t * (EXP_P4 + t * EXP_P5))));
        if (k == 0) return 1 - ((x * c) / (c - 2.0) - x);
        double y = 1 - ((lo - (x * c) / (2.0 - c)) - hi);
        return scalbn(y, k);
    }

    public static double log(double x) {
        if (x != x || x < 0) return NAN;
        if (x == 0) return -INF;
        if (x == INF) return INF;
        if (x < 0x1p-1022) return log(x * 0x1p54) - 54 * LN2_HI;
        long b = bits(x);
        int exp = (int) ((b >> 52) & 0x7ff) - 1023;
        // mantissa in [1, 2)
        double m = fromBits((b & 0x000fffffffffffffL) | (0x3ffL << 52));
        if (m > 1.4142135623730951) { m *= 0.5; exp += 1; }
        double z = (m - 1) / (m + 1);
        double z2 = z * z;
        // artanh series: log(m) = 2 (z + z^3/3 + z^5/5 + ...)
        double s = z;
        double p = z;
        for (int i = 1; i < 12; i++) {
            p *= z2;
            s += p / (2 * i + 1);
        }
        return 2 * s + exp * LN2_HI + exp * LN2_LO;
    }

    public static double pow(double x, double y) {
        if (y == 0) return 1;
        if (x == 1 || y == 1) return x;
        if (x != x || y != y) return NAN;
        // fdlibm e_pow.c's (= StrictMath.pow's) exact cases: y == -1 -> 1/x, y == 2 -> x*x, y == 0.5 and x >= +0
        // -> sqrt(x). exp(y * log(x)) below is not correctly rounded (pow(2, 0.5) came out 1.414213562373095).
        if (y == -1) return 1 / x;
        if (y == 2) return x * x;
        if (y == 0.5 && bits(x) >= 0) return sqrt(x);
        if (x == 0) {
            if (y < 0) return (y == floor(y) && ((long) y & 1L) != 0 && y > -0x1p53) ? copySign(INF, x) : INF;
            return (y == floor(y) && ((long) y & 1L) != 0 && y < 0x1p53) ? x : 0;
        }
        if (x == INF) return y < 0 ? 0 : INF;
        if (x == -INF) {
            boolean odd = y == floor(y) && ((long) y & 1L) != 0 && y > -0x1p53 && y < 0x1p53;
            return y < 0 ? (odd ? -0.0 : 0) : (odd ? -INF : INF);
        }
        if (x < 0) {
            if (y != floor(y) || y <= -0x1p53 || y >= 0x1p53) return NAN;
            double r = exp(y * log(-x));
            return ((long) y & 1L) != 0 ? -r : r;
        }
        return exp(y * log(x));
    }

    private static double copySign(double mag, double sign) {
        return fromBits((bits(mag) & 0x7fffffffffffffffL) | (bits(sign) & 0x8000000000000000L));
    }

    private static final double PI = 3.141592653589793;
    private static final double TWO_PI_HI = 6.283185307179586;
    private static final double TWO_PI_LO = 2.4492935982947064e-16;

    private static double sinTaylor(double r) {
        double z = r * r;
        double s = r;
        double p = r;
        for (int i = 1; i <= 10; i++) {
            p *= -z / ((2 * i) * (2 * i + 1.0));
            s += p;
        }
        return s;
    }

    public static double sin(double x) {
        if (x != x || x == INF || x == -INF) return NAN;
        if (x == 0) return x;
        double n = floor(x * 0.15915494309189535 + 0.5);
        double r = (x - n * TWO_PI_HI) - n * TWO_PI_LO;
        if (r > PI / 2) r = PI - r;
        else if (r < -PI / 2) r = -PI - r;
        return sinTaylor(r);
    }

    public static double cos(double x) {
        if (x != x || x == INF || x == -INF) return NAN;
        return sin(x + PI / 2);
    }

    public static double tan(double x) {
        double c = cos(x);
        if (c == 0) return copySign(INF, sin(x));
        return sin(x) / c;
    }

    public static double atan(double x) {
        if (x != x) return x;
        if (x == INF) return PI / 2;
        if (x == -INF) return -PI / 2;
        boolean neg = x < 0;
        if (neg) x = -x;
        boolean complement = false;
        if (x > 1) { x = 1 / x; complement = true; }
        // atan(x) = 4 atan(x2), x2 = half-angle twice, so the series argument is small
        double x1 = x / (1 + sqrt(1 + x * x));
        double x2 = x1 / (1 + sqrt(1 + x1 * x1));
        double z2 = x2 * x2;
        double s = x2;
        double p = x2;
        for (int i = 1; i <= 12; i++) {
            p *= -z2;
            s += p / (2 * i + 1.0);
        }
        s *= 4;
        if (complement) s = PI / 2 - s;
        return neg ? -s : s;
    }

    public static double atan2(double y, double x) {
        if (y != y || x != x) return NAN;
        if (x == INF) return y >= 0 ? 0 : -0.0;
        if (x == -INF) return y >= 0 ? PI : -PI;
        if (y == 0) return x >= 0 ? y : (y < 0 ? -PI : PI);
        if (x == 0) return y > 0 ? PI / 2 : -PI / 2;
        double a = atan(y / x);
        if (x < 0) return y >= 0 ? a + PI : a - PI;
        return a;
    }

    public static double asin(double x) {
        if (x != x || x < -1 || x > 1) return NAN;
        return atan2(x, sqrt(1 - x * x));
    }

    public static double acos(double x) {
        if (x != x || x < -1 || x > 1) return NAN;
        return atan2(sqrt(1 - x * x), x);
    }

    private static long rng = 0x123456789abcdefL;

    public static double random() {
        long z = rng;
        z ^= (z >>> 12);
        z ^= (z << 25);
        z ^= (z >>> 27);
        rng = z;
        long bits53 = (z * 0x2545F4914F6CDD1DL) >>> 11;
        return bits53 * (1.0 / (1L << 53));
    }
}
