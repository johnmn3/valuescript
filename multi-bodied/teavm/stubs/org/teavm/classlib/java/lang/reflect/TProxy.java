package org.teavm.classlib.java.lang.reflect;
public class TProxy { public static boolean isProxyClass(Class<?> c){ return false; }
  public static Object newProxyInstance(ClassLoader l, Class<?>[] i, java.lang.reflect.InvocationHandler h){ throw new UnsupportedOperationException("Proxy"); } }
