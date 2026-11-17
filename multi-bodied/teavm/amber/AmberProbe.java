public class AmberProbe {
    public static int take(Shape s) {
        return switch (s) {
            case Box b -> b.n();
        };
    }

    public static void main(String[] args) {
        System.out.println("AMBER=" + take(new Box(7)));
    }
}
