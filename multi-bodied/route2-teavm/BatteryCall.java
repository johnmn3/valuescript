/** Invoke one prebuilt battery case class. No Compiler.eval. */
public class BatteryCall {
    public static Object call(String name) throws Exception {
        Class<?> c = Class.forName(name);
        Object f = c.getDeclaredConstructor().newInstance();
        return f.getClass().getMethod("invoke").invoke(f);
    }
}
