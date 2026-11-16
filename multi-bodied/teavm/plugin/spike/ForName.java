package spike;
// Class.forName as Clojure's own classes call it, answered from the
// build-time table (spike.NsTable) whose class literals TeaVM can see.
public final class ForName {
  public static Class<?> forName1(String name) throws ClassNotFoundException {
    try {
      return NsTable.forName(name, true);
    } catch (ClassNotFoundException e) {
      return name != null && name.startsWith("[") ? array(name) : jdk(name);
    }
  }
  public static Class<?> forName3(String name, boolean init, ClassLoader loader) throws ClassNotFoundException {
    try {
      return NsTable.forName(name, init);
    } catch (ClassNotFoundException e) {
      return name != null && name.startsWith("[") ? array(name) : jdk(name);
    }
  }

  /** pin17: an array binary name ("[[Lu.r$f;", "[J"), the element resolved as a plain name is here
   *  (run-time classes included), the array classes made on demand. */
  static Class<?> array(String name) throws ClassNotFoundException {
    try { return jdk(name); } catch (ClassNotFoundException e) { }
    int d = 0;
    while (d < name.length() && name.charAt(d) == '[') d++;
    String r = name.substring(d);
    Class<?> c;
    if (d > 255 || r.isEmpty()) throw new ClassNotFoundException(name);
    if (r.length() == 1) {
      switch (r.charAt(0)) {
        case 'Z': c = boolean.class; break; case 'B': c = byte.class; break; case 'C': c = char.class; break;
        case 'S': c = short.class; break; case 'I': c = int.class; break; case 'J': c = long.class; break;
        case 'F': c = float.class; break; case 'D': c = double.class; break;
        default: throw new ClassNotFoundException(name);
      }
    } else {
      if (r.length() < 3 || r.charAt(0) != 'L' || r.charAt(r.length() - 1) != ';') throw new ClassNotFoundException(name);
      String en = r.substring(1, r.length() - 1);
      if (en.indexOf('/') >= 0 || en.indexOf('[') >= 0 || en.indexOf(';') >= 0) throw new ClassNotFoundException(name);
      c = forName1(en);
    }
    for (int i = 0; i < d; i++) c = java.lang.reflect.Array.newInstance(c, 0).getClass();
    return c;
  }

  /** JDK classes the reader resolves by name (Byte/TYPE and the #= print
   *  forms). NsTable only lists names seen as class literals at build time. */
  public static Class<?> jdk(String name) throws ClassNotFoundException {
    switch (name) {
      case "java.lang.Byte": return Byte.class;
      case "java.lang.Short": return Short.class;
      case "java.lang.Integer": return Integer.class;
      case "java.lang.Long": return Long.class;
      case "java.lang.Float": return Float.class;
      case "java.lang.Double": return Double.class;
      case "java.lang.Boolean": return Boolean.class;
      case "java.lang.Character": return Character.class;
      case "java.lang.String": return String.class;
      case "java.lang.Object": return Object.class;
      case "java.lang.Class": return Class.class;
      case "java.lang.Void": return Void.class;
      case "java.lang.Math": return Math.class;
      case "java.lang.Number": return Number.class;
      case "[B": return byte[].class;
      case "[S": return short[].class;
      case "[I": return int[].class;
      case "[J": return long[].class;
      case "[F": return float[].class;
      case "[D": return double[].class;
      case "[Z": return boolean[].class;
      case "[C": return char[].class;
      case "[Ljava.lang.Object;": return Object[].class;
      case "[Ljava.lang.String;": return String[].class;
      default: throw new ClassNotFoundException(name);
    }
  }
}
