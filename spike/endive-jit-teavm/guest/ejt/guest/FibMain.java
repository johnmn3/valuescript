package ejt.guest;

/** The one method Track B's proof compiles: recursive fib, the same shape endive's fib bench runs. */
public final class FibMain {
    private FibMain() {
    }

    public static int fib(int n) {
        return n < 2 ? n : fib(n - 1) + fib(n - 2);
    }

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 30;
        System.out.println("fib(" + n + ") = " + fib(n));
    }
}
