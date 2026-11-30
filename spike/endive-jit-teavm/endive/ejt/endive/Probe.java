package ejt.endive;

import run.endive.runtime.Instance;
import run.endive.runtime.Memory;

/**
 * Called from the prologue SliceEquiv adds to every endive-generated {@code func_N}: {@link #hit} counts the call and
 * says whether to capture it; {@link #check} then compares the method with its slice at this real call, on the live
 * memory and globals (see {@link SliceEquiv}).
 */
public final class Probe {
    static long[] calls = new long[0];
    static boolean[] selected = new boolean[0];
    static int[] checks = new int[0];
    static int checksPerFunction;
    static Checker checker;
    private static final ThreadLocal<Boolean> CHECKING = ThreadLocal.withInitial(() -> false);

    interface Checker {
        void check(int func, long[] args, Memory memory, Instance instance) throws Exception;
    }

    private Probe() {
    }

    public static boolean hit(int func) {
        if (CHECKING.get()) {
            return false; // calls made by a check run on a fork: neither counted nor checked
        }
        long c = ++calls[func];
        // checks at calls 1, 2, 4, 8, ...: early and late calls of the same run
        return selected[func] && checks[func] < checksPerFunction && Long.bitCount(c) == 1;
    }

    public static void check(int func, long[] args, Memory memory, Instance instance) {
        checks[func]++;
        CHECKING.set(true);
        try {
            checker.check(func, args, memory, instance);
        } catch (Throwable t) {
            System.err.println("SliceEquiv: check of func_" + func + " failed to run: " + t);
            SliceEquiv.failures++;
        } finally {
            CHECKING.set(false);
        }
    }

    static boolean checking() {
        return CHECKING.get();
    }
}
