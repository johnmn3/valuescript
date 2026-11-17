package e2;
import org.teavm.interop.Export;
public class Main {
  public static void main(String[] args) {
    Object a = new A(); Object b = new Base();
    System.out.println("isI=" + (a instanceof I) + " isA=" + (a instanceof A) + " isBase=" + (a instanceof Base));
    System.out.println("callF(A)=" + ((I) a).f());
    System.out.println("callG(A)=" + ((Base) a).g());
    System.out.println("castA(A)=" + ((A) a).f());
    System.out.println("callG(Base)=" + ((Base) b).g());
    System.out.println("aIsInstance=" + A.class.isInstance(a) + " iAssignable=" + I.class.isAssignableFrom(a.getClass()));
  }
  @Export(name="isI") public static boolean isI(Object o) { return o instanceof I; }
  @Export(name="isA") public static boolean isA(Object o) { return o instanceof A; }
  @Export(name="isBase") public static boolean isBase(Object o) { return o instanceof Base; }
  @Export(name="callF") public static int callF(Object o) { return ((I) o).f(); }
  @Export(name="callG") public static int callG(Object o) { return ((Base) o).g(); }
  @Export(name="castA") public static int castA(Object o) { return ((A) o).f(); }
  @Export(name="newA") public static Object newA() { return new A(); }
  @Export(name="newBase") public static Object newBase() { return new Base(); }
  @Export(name="aIsInstance") public static boolean aIsInstance(Object o) { return A.class.isInstance(o); }
  @Export(name="assignable") public static boolean assignable(Object o) { return A.class.isAssignableFrom(o.getClass()); }
  @Export(name="iAssignable") public static boolean iAssignable(Object o) { return I.class.isAssignableFrom(o.getClass()); }
  @Export(name="className") public static String className(Object o) { return o.getClass().getName(); }
}
