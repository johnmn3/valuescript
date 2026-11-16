package org.teavm.classlib.java.lang;
/** JVM stand-in for the fork classlib's TLateOverlay: the preflight never rebadges (no image). */
public final class TLateOverlay {
  static RuntimeException no() { return new UnsupportedOperationException("preflight: TLateOverlay is image-only"); }
  public static void setInvoker(Object f) { }
  public static void setMemberSupplier(Object f) { }
  public static void setLookup(Object f) { }
  public static void rebadge(Object cls, String name, Object sup, Object[] ifaces, Object[] supers, int mods) { throw no(); }
  public static Object method(Object decl, String name, Object[] params, Object ret, int mods) { throw no(); }
  public static Object ctor(Object decl, Object[] params, int mods) { throw no(); }
  public static void members(Object cls, Object[] methods, Object[] ctors) { throw no(); }
  public static Object field(Object decl, String name, Object type, int mods) { throw no(); }
  public static void fields(Object cls, Object[] fields) { throw no(); }
  public static void setFieldData(Object field, Object data) { throw no(); }
  public static Object fieldData(Object field) { throw no(); }
  public static boolean inImage() { return false; }
  public static boolean isLate(Object cls) { return false; }
  /** pin17: the JVM preflight keeps the shared host (it never instantiates or rebadges). */
  public static Object freshFnClass(boolean rest) {
    try { return Class.forName(rest ? "spike.late.LateRestFn" : "spike.late.LateFn"); } catch (ClassNotFoundException e) { throw new IllegalStateException(e); }
  }
  public static void stamp(Object obj, Object cls) { }
  public static void setData(Object member, Object data) { throw no(); }
  public static Object data(Object member) { throw no(); }
  public static void setClassData(Object cls, Object data) { throw no(); }
  public static Object classData(Object cls) { return null; }
  public static Class<?> arrayOf(Class<?> c) { return java.lang.reflect.Array.newInstance(c, 0).getClass(); }
  public static Class<?> arrayClass(String name, java.util.function.Function<String, Class<?>> elem) {
    try { return Class.forName(name); } catch (ClassNotFoundException e) { return null; }
  }
}
