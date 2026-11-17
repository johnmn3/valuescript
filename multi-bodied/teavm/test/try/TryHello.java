public class TryHello {
    public static void main(String[] args) {
        String mark = "miss";
        try {
            if (args.length >= 0) {
                throw new IllegalStateException("boom");
            }
            mark = "no-throw";
        } catch (IllegalStateException e) {
            mark = "caught-ok";
        }
        System.out.println(mark);
    }
}
