public class Hello {
    public static void main(String[] args) {
        // Longer than TeaVM's 32-byte console window. The unfixed
        // JsConsolePrintStream repeats the head and drops the tail.
        System.out.println(
                "c1-fork-ok 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef");
    }
}
