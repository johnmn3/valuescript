package ejt.guest;

/** Differential-test guest for the per-method slice: each method stresses one area of Java semantics. */
public final class SliceOps {
    private SliceOps() {
    }

    public static int fib(int n) {
        return n < 2 ? n : fib(n - 1) + fib(n - 2);
    }

    public static int idiv(int a, int b) {
        return a / b;
    }

    public static int irem(int a, int b) {
        return a % b;
    }

    public static long ldiv(long a, long b) {
        return a / b;
    }

    public static long lrem(long a, long b) {
        return a % b;
    }

    public static int lcmp(long a, long b) {
        if (a > b) {
            return 1;
        }
        return a == b ? 0 : -1;
    }

    public static int dcmp(double a, double b, int nan) {
        double x = nan != 0 ? 0.0 / 0.0 : a;
        int r = 0;
        if (x < b) {
            r += 1;
        }
        if (x > b) {
            r += 2;
        }
        if (x == b) {
            r += 4;
        }
        if (x >= b) {
            r += 8;
        }
        if (x <= b) {
            r += 16;
        }
        if (x != b) {
            r += 32;
        }
        return r;
    }

    public static int fcmp(float a, float b, int nan) {
        float x = nan != 0 ? 0.0f / 0.0f : a;
        int r = 0;
        if (x < b) {
            r += 1;
        }
        if (!(x > b)) {
            r += 2;
        }
        if (x == b) {
            r += 4;
        }
        return r;
    }

    public static long casts(double d, int nan) {
        double x = nan != 0 ? 0.0 / 0.0 : d;
        int i = (int) x;
        long l = (long) x;
        float f = (float) x;
        int fi = (int) f;
        return l * 31 + i * 7L + fi + (long) (float) i;
    }

    public static int narrow(int x) {
        byte b = (byte) x;
        short s = (short) x;
        char c = (char) x;
        return b + s * 3 + c * 7 + (int) (long) x;
    }

    public static long shifts(long a, int s) {
        int ia = (int) a;
        return (a << s) ^ (a >> s) ^ (a >>> s) ^ (ia << s) ^ (ia >> s) ^ (ia >>> s);
    }

    public static int loops(int n) {
        int sum = 0;
        outer:
        for (int i = 0; i < n; i++) {
            if (i % 3 == 0) {
                continue;
            }
            for (int j = 0; j < i; j++) {
                if (j * i > 500) {
                    break outer;
                }
                if ((j & 1) == 0) {
                    continue;
                }
                sum += i ^ j;
            }
        }
        int k = 0;
        do {
            sum = sum * 3 + k;
            k++;
        } while (k < (n & 7));
        return sum;
    }

    public static int sw(int x) {
        int r = 0;
        switch (x) {
            case -3:
                r += 1;
            case 0:
                r += 10;
                break;
            case 1:
            case 2:
                r += 100;
            case 7:
                r += 1000;
                break;
            case 9:
                return -9;
            default:
                r = x * 2;
        }
        return r;
    }

    public static long collatz(long n) {
        long steps = 0;
        while (n != 1) {
            n = (n & 1) == 0 ? n / 2 : 3 * n + 1;
            steps++;
        }
        return steps;
    }

    public static long gcd(long a, long b) {
        return b == 0 ? a : gcd(b, a % b);
    }

    public static long lcm(long a, long b) {
        return a / gcd(a, b) * b;
    }

    public static int logic(int a, int b) {
        boolean p = a > 0 && b > 0;
        boolean q = a < 0 || b < 0;
        boolean r = !p && (a == b || q);
        return (p ? 1 : 0) + (q ? 2 : 0) + (r ? 4 : 0) + (a > b ^ q ? 8 : 0);
    }

    public static int floats(int n) {
        float acc = 0;
        double dacc = 1;
        for (int i = 1; i <= n; i++) {
            acc += 1.0f / i;
            dacc = dacc * 1.0001 - acc / 3.0;
        }
        return (int) (acc * 1000) + (int) (dacc * 10) + (int) (-acc);
    }

    public static long mix(long seed, int rounds) {
        long h = seed;
        for (int i = 0; i < rounds; i++) {
            h ^= h >>> 33;
            h *= 0xff51afd7ed558ccdL;
            h ^= h >>> 33;
            h += i;
        }
        return h;
    }
}
