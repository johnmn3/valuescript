package org.teavm.classlib.java.lang.invoke;

import java.lang.invoke.MethodType;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;

// C0 fix (was a throwing stub): Lookup.findVirtual resolves the target method
// from the class's reflection metadata and returns a working handle.
// AccessibleObject.canAccess has no metadata entry in TeaVM's classlib (the
// method does not exist there), so that one target is synthesised as a
// canAccess handle instead of failing resolution — it is the only findVirtual
// target Clojure's Reflector.<clinit> requests.
//
// pin13 (C2 G2.8): findStatic / findConstructor / findGetter /
// findStaticGetter / unreflect / unreflectConstructor and publicLookup, over
// the same reflection metadata (public members only, as this body has no
// access model beyond public).
public class TMethodHandles {
  public static TMethodHandles.Lookup lookup() { return new Lookup(Object.class); }

  public static TMethodHandles.Lookup publicLookup() { return new Lookup(Object.class); }

  // The (Object) casts are how a stub hands its own T-classes to a caller
  // typed against java.lang.invoke.*: distinct to javac, the same class after
  // TeaVM's T-prefix classlib mapping.
  static java.lang.invoke.MethodHandle h(int kind, Object member, TMethodType t) {
    return (java.lang.invoke.MethodHandle) (Object) new TMethodHandle(kind, member, t, new Object[0]);
  }

  static TMethodType t(MethodType type) {
    return (TMethodType) (Object) type;
  }

  public static final class Lookup {
    private final Class<?> lookupClass;

    public Lookup() { this(Object.class); }

    Lookup(Class<?> c) { this.lookupClass = c; }

    public Class<?> lookupClass() { return lookupClass; }

    public Lookup in(Class<?> c) { return new Lookup(c); }

    public java.lang.invoke.MethodHandle findVirtual(Class<?> refc, String name,
        MethodType type) throws NoSuchMethodException, IllegalAccessException {
      try {
        Method m = refc.getMethod(name, type.parameterArray());
        if (Modifier.isStatic(m.getModifiers()) || m.getReturnType() != type.returnType()) {
          throw new NoSuchMethodException("no such method: " + refc.getName() + "." + name + type);
        }
        return h(TMethodHandle.VIRTUAL, m, t(type).insertParameterTypes(0, refc));
      } catch (NoSuchMethodException e) {
        if (name.equals("canAccess")
            && java.lang.reflect.AccessibleObject.class.isAssignableFrom(refc)) {
          return (java.lang.invoke.MethodHandle) (Object) new TMethodHandle(null, true);
        }
        throw e;
      }
    }

    public java.lang.invoke.MethodHandle findStatic(Class<?> refc, String name,
        MethodType type) throws NoSuchMethodException, IllegalAccessException {
      Method m = refc.getMethod(name, type.parameterArray());
      if (!Modifier.isStatic(m.getModifiers()) || m.getReturnType() != type.returnType()) {
        throw new NoSuchMethodException("no such method: " + refc.getName() + "." + name + type);
      }
      return h(TMethodHandle.STATIC, m, t(type));
    }

    public java.lang.invoke.MethodHandle findConstructor(Class<?> refc, MethodType type)
        throws NoSuchMethodException, IllegalAccessException {
      if (type.returnType() != void.class) {
        throw new NoSuchMethodException("no such constructor: " + refc.getName() + type);
      }
      Constructor<?> c = refc.getConstructor(type.parameterArray());
      return h(TMethodHandle.CTOR, c, t(type).changeReturnType(refc));
    }

    public java.lang.invoke.MethodHandle findGetter(Class<?> refc, String name, Class<?> type)
        throws NoSuchFieldException, IllegalAccessException {
      Field f = refc.getField(name);
      if (Modifier.isStatic(f.getModifiers()) || f.getType() != type) {
        throw new NoSuchFieldException(name);
      }
      return h(TMethodHandle.GETTER, f, TMethodType.methodType(type, refc));
    }

    public java.lang.invoke.MethodHandle findStaticGetter(Class<?> refc, String name, Class<?> type)
        throws NoSuchFieldException, IllegalAccessException {
      Field f = refc.getField(name);
      if (!Modifier.isStatic(f.getModifiers()) || f.getType() != type) {
        throw new NoSuchFieldException(name);
      }
      return h(TMethodHandle.STATIC_GETTER, f, TMethodType.methodType(type));
    }

    public java.lang.invoke.MethodHandle unreflect(Method m) throws IllegalAccessException {
      TMethodType mt = TMethodType.methodType(m.getReturnType(), m.getParameterTypes());
      if (Modifier.isStatic(m.getModifiers())) {
        return h(TMethodHandle.STATIC, m, mt);
      }
      return h(TMethodHandle.VIRTUAL, m, mt.insertParameterTypes(0, m.getDeclaringClass()));
    }

    public java.lang.invoke.MethodHandle unreflectConstructor(Constructor<?> c) throws IllegalAccessException {
      return h(TMethodHandle.CTOR, c, TMethodType.methodType(c.getDeclaringClass(), c.getParameterTypes()));
    }

    @Override public String toString() { return lookupClass.getName(); }
  }
}
