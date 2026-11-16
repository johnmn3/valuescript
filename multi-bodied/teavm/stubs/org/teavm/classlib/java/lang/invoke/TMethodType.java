package org.teavm.classlib.java.lang.invoke;

import java.util.Arrays;
import java.util.List;

// C0 fix (was a throwing stub): a real value object. Reflector.<clinit> calls
// MethodType.methodType(boolean.class, Object.class) while building its
// canAccess predicate handle; the throwing body made <clinit> fail even after
// the java.vm.specification.version property was supplied.
public final class TMethodType implements java.io.Serializable {
  private final Class<?> rtype;
  private final Class<?>[] ptypes;

  private TMethodType(Class<?> r, Class<?>[] p) {
    this.rtype = r;
    this.ptypes = p.clone();
  }

  public static TMethodType methodType(Class<?> r, Class<?>[] p) {
    return new TMethodType(r, p == null ? new Class<?>[0] : p);
  }

  public static TMethodType methodType(Class<?> r, Class<?> p) {
    return new TMethodType(r, new Class<?>[] { p });
  }

  // pin13 (C2 G2.8): the remaining public factories and derivations a :clj branch reaches.
  public static TMethodType methodType(Class<?> r) {
    return new TMethodType(r, new Class<?>[0]);
  }

  public static TMethodType methodType(Class<?> r, Class<?> p0, Class<?>... ps) {
    Class<?>[] all = new Class<?>[1 + (ps == null ? 0 : ps.length)];
    all[0] = p0;
    if (ps != null) System.arraycopy(ps, 0, all, 1, ps.length);
    return new TMethodType(r, all);
  }

  public static TMethodType methodType(Class<?> r, TMethodType ptypes) {
    return new TMethodType(r, ptypes.ptypes);
  }

  public TMethodType changeReturnType(Class<?> r) { return new TMethodType(r, ptypes); }

  public TMethodType changeParameterType(int i, Class<?> c) {
    Class<?>[] p = ptypes.clone();
    p[i] = c;
    return new TMethodType(rtype, p);
  }

  public TMethodType insertParameterTypes(int at, Class<?>... ins) {
    Class<?>[] p = new Class<?>[ptypes.length + ins.length];
    System.arraycopy(ptypes, 0, p, 0, at);
    System.arraycopy(ins, 0, p, at, ins.length);
    System.arraycopy(ptypes, at, p, at + ins.length, ptypes.length - at);
    return new TMethodType(rtype, p);
  }

  public TMethodType appendParameterTypes(Class<?>... ins) { return insertParameterTypes(ptypes.length, ins); }

  public TMethodType dropParameterTypes(int start, int end) {
    Class<?>[] p = new Class<?>[ptypes.length - (end - start)];
    System.arraycopy(ptypes, 0, p, 0, start);
    System.arraycopy(ptypes, end, p, start, ptypes.length - end);
    return new TMethodType(rtype, p);
  }

  public static TMethodType methodType(Class<?> r, List<Class<?>> p) {
    return new TMethodType(r, p.toArray(new Class<?>[0]));
  }

  public Class<?> returnType() { return rtype; }

  public Class<?>[] parameterArray() { return ptypes.clone(); }

  public Class<?> parameterType(int i) { return ptypes[i]; }

  public int parameterCount() { return ptypes.length; }

  public List<Class<?>> parameterList() { return Arrays.asList(ptypes.clone()); }

  @Override public boolean equals(Object o) {
    if (!(o instanceof TMethodType)) return false;
    TMethodType other = (TMethodType) o;
    return rtype == other.rtype && Arrays.equals(ptypes, other.ptypes);
  }

  @Override public int hashCode() {
    return 31 * rtype.hashCode() + Arrays.hashCode(ptypes);
  }

  @Override public String toString() {
    StringBuilder sb = new StringBuilder("(");
    for (int i = 0; i < ptypes.length; ++i) {
      if (i > 0) sb.append(',');
      sb.append(ptypes[i].getSimpleName());
    }
    return sb.append(')').append(rtype.getSimpleName()).toString();
  }

  public String toMethodDescriptorString() {
    StringBuilder sb = new StringBuilder("(");
    for (Class<?> p : ptypes) appendDescriptor(sb, p);
    sb.append(')');
    appendDescriptor(sb, rtype);
    return sb.toString();
  }

  private static void appendDescriptor(StringBuilder sb, Class<?> c) {
    if (c == void.class) sb.append('V');
    else if (c == boolean.class) sb.append('Z');
    else if (c == byte.class) sb.append('B');
    else if (c == char.class) sb.append('C');
    else if (c == short.class) sb.append('S');
    else if (c == int.class) sb.append('I');
    else if (c == long.class) sb.append('J');
    else if (c == float.class) sb.append('F');
    else if (c == double.class) sb.append('D');
    else if (c.isArray()) sb.append(c.getName().replace('.', '/'));
    else sb.append('L').append(c.getName().replace('.', '/')).append(';');
  }
}
