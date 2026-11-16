package org.teavm.classlib.java.lang.invoke;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.List;

// C0 fix (was a throwing stub): the one MethodHandle shape Clojure's compiled
// code links against is Reflector's canAccess predicate,
// (Method, Object) -> boolean. A handle produced by Lookup.findVirtual either
// wraps a resolved Method (invoked reflectively on the receiver) or, for
// AccessibleObject.canAccess — which TeaVM's classlib does not implement as a
// Method at all — implements canAccess directly on this platform's own
// accessibility model: TAccessibleObject.isAccessible() is unconditionally
// true and TMethod.invoke performs no access check, i.e. in this body every
// member Reflector can resolve is one it may call.
//
// pin13 (C2 G2.8): direct handles a :clj branch makes at run time — virtual,
// static, constructor, getter, plus bindTo — over the image's reflection.
// invokeWithArguments runs the member and rethrows the target's own exception.
// invokeExact/invoke(Object...) are signature-polymorphic on the JVM: see SITE.
public class TMethodHandle {
  static final int CAN_ACCESS = -1;
  static final int VIRTUAL = 0;
  static final int STATIC = 1;
  static final int CTOR = 2;
  static final int GETTER = 3;
  static final int STATIC_GETTER = 4;

  private final Method resolved;
  private final boolean canAccess;
  private final int kind;
  private final Object member;
  private final TMethodType mtype;   // the handle's type after binding
  private final Object[] bound;

  public TMethodHandle() {
    this(null, false);
  }

  TMethodHandle(Method resolved, boolean canAccess) {
    this(canAccess ? CAN_ACCESS : VIRTUAL, resolved, canAccess
        ? TMethodType.methodType(boolean.class, Method.class, Object.class)
        : resolved == null ? TMethodType.methodType(void.class)
        : TMethodType.methodType(resolved.getReturnType(), resolved.getParameterTypes())
            .insertParameterTypes(0, resolved.getDeclaringClass()), new Object[0]);
  }

  TMethodHandle(int kind, Object member, TMethodType mtype, Object[] bound) {
    this.kind = kind;
    this.member = member;
    this.mtype = mtype;
    this.bound = bound;
    this.canAccess = kind == CAN_ACCESS;
    this.resolved = kind == VIRTUAL || kind == STATIC ? (Method) member : null;
  }

  public final boolean invoke(Method m, Object target) {
    if (canAccess) {
      if (m == null) {
        throw new NullPointerException("method");
      }
      // JDK AccessibleObject.canAccess semantics: the receiver must be an
      // instance for instance members; then access holds iff the override
      // flag is set OR the member is public and its declaring class is
      // public (there are no modules in this body to further restrict it).
      // Returning just m.isAccessible() here was a measured bug: Reflector
      // read "no access" for String.length, detoured to the accessible-base
      // search, and invoked CharSequence.length — an abstract interface
      // method with no generated caller — trapping in Method.invoke.
      if (!Modifier.isStatic(m.getModifiers())
          && (target == null || !m.getDeclaringClass().isInstance(target))) {
        return false;
      }
      if (m.isAccessible()) {
        return true;
      }
      return Modifier.isPublic(m.getModifiers())
          && Modifier.isPublic(m.getDeclaringClass().getModifiers());
    }
    if (resolved == null) {
      throw new UnsupportedOperationException("MethodHandle.invoke");
    }
    try {
      return (Boolean) resolved.invoke(m, new Object[] { target });
    } catch (InvocationTargetException e) {
      throw TMethodHandle.<RuntimeException>sneaky(e.getCause());
    } catch (IllegalAccessException e) {
      throw TMethodHandle.<RuntimeException>sneaky(e);
    }
  }

  // A Clojure call site reaches these two with the descriptor ([Object)Object.
  // Compiled (a typed handle) the JVM links that call-site type against the
  // handle's: invokeExact needs it equal, invoke converts it like asType. A
  // reflective call is refused before it gets here (Late.reflectInvoke), with
  // the JVM's "cannot be invoked reflectively".
  private static final TMethodType SITE = TMethodType.methodType(Object.class, new Class<?>[] { Object[].class });

  public final Object invokeExact(Object... args) throws Throwable {
    if (!mtype.equals(SITE)) {
      throw new java.lang.invoke.WrongMethodTypeException("handle's method type " + mtype + " but found " + SITE);
    }
    return invokeWithArguments(new Object[] { args });
  }

  public final Object invoke(Object... args) throws Throwable {
    if (mtype.parameterCount() != 1 || mtype.parameterType(0).isPrimitive()) {
      throw new java.lang.invoke.WrongMethodTypeException("cannot convert " + this + " to " + SITE);
    }
    Class<?> p = mtype.parameterType(0);
    if (args != null && !p.isInstance(args)) {
      throw new ClassCastException("Cannot cast " + args.getClass().getName() + " to " + p.getName());
    }
    return invokeWithArguments(new Object[] { args });
  }

  public java.lang.invoke.MethodType type() {
    return (java.lang.invoke.MethodType) (Object) mtype;
  }

  public Object invokeWithArguments(Object... arguments) throws Throwable {
    Object[] args = arguments == null ? new Object[0] : arguments;
    if (args.length != mtype.parameterCount()) {
      throw new IllegalArgumentException("wrong number of arguments: " + args.length + " for " + this);
    }
    if (bound.length > 0) {
      Object[] all = new Object[bound.length + args.length];
      System.arraycopy(bound, 0, all, 0, bound.length);
      System.arraycopy(args, 0, all, bound.length, args.length);
      args = all;
    }
    try {
      switch (kind) {
        case CAN_ACCESS:
          return invoke((Method) args[0], args[1]);
        case VIRTUAL: {
          if (args[0] == null) {
            throw new NullPointerException();
          }
          Object[] rest = new Object[args.length - 1];
          System.arraycopy(args, 1, rest, 0, rest.length);
          return ((Method) member).invoke(args[0], rest);
        }
        case STATIC:
          return ((Method) member).invoke(null, args);
        case CTOR:
          return ((Constructor<?>) member).newInstance(args);
        case GETTER:
          return ((Field) member).get(args[0]);
        case STATIC_GETTER:
          return ((Field) member).get(null);
        default:
          throw new IllegalStateException();
      }
    } catch (InvocationTargetException e) {
      throw e.getCause();
    }
  }

  public Object invokeWithArguments(List<?> arguments) throws Throwable {
    return invokeWithArguments(arguments.toArray());
  }

  public java.lang.invoke.MethodHandle bindTo(Object x) {
    if (mtype.parameterCount() == 0 || mtype.parameterType(0).isPrimitive()) {
      throw new IllegalArgumentException("no leading reference parameter to bind: " + this);
    }
    if (x != null && !mtype.parameterType(0).isInstance(x)) {
      throw new ClassCastException("Cannot cast " + x.getClass().getName() + " to "
          + mtype.parameterType(0).getName());
    }
    Object[] b = new Object[bound.length + 1];
    System.arraycopy(bound, 0, b, 0, bound.length);
    b[bound.length] = x;
    return (java.lang.invoke.MethodHandle) (Object) new TMethodHandle(kind, member,
        mtype.dropParameterTypes(0, 1), b);
  }

  @Override public String toString() {
    return "MethodHandle" + mtype;
  }

  @SuppressWarnings("unchecked")
  private static <T extends Throwable> RuntimeException sneaky(Throwable t) throws T {
    throw (T) t;
  }
}
