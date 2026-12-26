import java.util.concurrent.Callable;

/**
 * What TeaVM 0.14.1's C target got wrong and sister-c corrects (patches/core: DominatorWalker, PhiUpdater,
 * BoundCheckInsertion, DependencyGraphBuilder; driver/sister/Division): a catch handler uses a value as it was before the
 * instruction that threw, an array index keeps its check where a path that never compared it joins, a handler knows the
 * class of what such a check throws, and a division by zero throws. Each claim prints one PROBE line; the last is
 * PROBE ok or how many failed. It runs on the JVM as it is.
 */
public final class HandlerProbe {
    static int notes;
    static int failures;
    static int zero;

    public static void main(String[] args) throws Exception {
        // 1. commons-lang3's stop, 0.14.1: "Variable used before definition: @27 at $9" while the seat was compiled
        Object lock = new Object();
        int[] failed = new int[1];
        check("a handler takes the lock its try block never reached", "boom 1", locked(() -> {
            throw new IllegalStateException("boom");
        }, lock, failed) + " " + failed[0]);
        check("the lock is taken and let go when nothing throws", "v 1", locked(() -> "v", lock, failed) + " " + failed[0]);
        Thread t = new Thread(() -> {
            synchronized (lock) {
                notes += 10;
            }
        });
        t.start();
        t.join();
        check("another thread takes the lock after both", "10", "" + notes);

        // 2. the same where nothing suspends: it compiled, and the handler read a variable never set
        check("a handler reads a parameter the try block would have checked", "103", "" + length("abc", true));
        check("the try block's own answer", "3", "" + length("abc", false));
        check("a null parameter in the handler throws there", "NullPointerException", thrown(() -> length(null, true)));

        // 3. a branch's target that another path joins
        int[] a = {5, 6, 7};
        check("an index within", "7", "" + at(a, 2));
        check("an index past the end, after the comparison that noticed it", "ArrayIndexOutOfBoundsException",
                thrown(() -> at(a, 3)));
        check("a negative index, after the comparison that noticed it", "ArrayIndexOutOfBoundsException",
                thrown(() -> from(a, -1)));

        // 4. integer division: 0.14.1's C target left it to C, where wasm's division traps
        check("an int by zero", "ArithmeticException", thrown(() -> 7 / a[0] / zero));
        check("a long's remainder by zero", "ArithmeticException", thrown(() -> (int) (7L % zero)));
        check("the least int by -1", "-2147483648 0", (Integer.MIN_VALUE / (zero - 1)) + " " + (Integer.MIN_VALUE % (zero - 1)));
        check("a constant by zero", "ArithmeticException", thrown(() -> constant()));

        // 5. tries within tries around calls that park the fiber: each level catches its own, before and after a resume.
        // sister-c gives a frame one jump buffer a level, and keeps the values of a method of many tries in memory
        StringBuilder all = new StringBuilder();
        for (int i = 0; i < 9; i++) {
            all.append(nested(i)).append(' ');
        }
        check("nested tries that park", "abcdeIMO aIMO abIMO abcIMO abcdIMO abcdeIMO abcdefMO abcdeIgO abcdeIMhO ", all.toString());
        check("one try that parks in a loop", "0:1 2:3 4:5 6:7 ", looped(8));
        System.out.println(failures == 0 ? "PROBE ok" : "PROBE " + failures + " FAILED");
        System.out.flush();
    }

    /** Throws at the step `at` (0: nowhere), a letter for each step and each handler it came through. */
    static String nested(int at) throws Exception {
        StringBuilder b = new StringBuilder();
        String kept = "O";
        try {
            try {
                try {
                    park(b, 'a', at == 1);
                    park(b, 'b', at == 2);
                    park(b, 'c', at == 3);
                    park(b, 'd', at == 4);
                    park(b, 'e', at == 5);
                } finally {
                    if (at == 6) {
                        park(b, 'f', true);
                    }
                    b.append('I');
                }
            } catch (IllegalStateException e) {
                notes++;
            } finally {
                if (at == 7) {
                    park(b, 'g', true);
                }
                b.append('M');
            }
            if (at == 8) {
                park(b, 'h', true);
            }
        } catch (IllegalStateException e) {
            Thread.sleep(1);
        }
        return b.append(kept).toString();
    }

    static void park(StringBuilder b, char c, boolean boom) throws InterruptedException {
        Thread.sleep(1);
        b.append(c);
        if (boom) {
            throw new IllegalStateException("" + c);
        }
    }

    static String looped(int n) throws Exception {
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < n; i++) {
            int was = i;
            try {
                Thread.sleep(1);
                if (i % 2 == 1) {
                    throw new IllegalStateException("odd");
                }
                b.append(was);
            } catch (IllegalStateException e) {
                b.append(':').append(was).append(' ');
            }
        }
        return b.toString();
    }

    static int constant() {
        int none = 0;
        return 7 / none;
    }

    static String locked(Callable<String> body, Object lock, int[] failed) {
        try {
            String v = body.call();
            synchronized (lock) {
                lock.notifyAll();
            }
            return v;
        } catch (Throwable e) {
            synchronized (lock) {
                failed[0]++;
                lock.notifyAll();
            }
            return e.getMessage();
        }
    }

    static int length(String s, boolean boom) {
        try {
            step(boom);
            return s.length();
        } catch (IllegalStateException e) {
            return s.length() + 100;
        }
    }

    static void step(boolean boom) {
        notes++;
        if (boom) {
            throw new IllegalStateException("step");
        }
    }

    static int at(int[] a, int i) {
        if (i >= a.length) {
            notes++;
        }
        return a[i];
    }

    static int from(int[] a, int i) {
        if (i < 0) {
            notes++;
        }
        return a[i];
    }

    static String thrown(Callable<Integer> c) {
        try {
            return "answered " + c.call();
        } catch (Throwable e) {
            return e.getClass().getSimpleName();
        }
    }

    static void check(String what, String want, String got) {
        if (!want.equals(got)) {
            failures++;
            System.out.println("PROBE FAIL " + what + ": want " + want + ", got " + got);
            System.out.flush();
            return;
        }
        System.out.println("PROBE pass " + what);
    }
}
