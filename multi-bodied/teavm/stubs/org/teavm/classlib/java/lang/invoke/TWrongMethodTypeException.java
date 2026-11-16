package org.teavm.classlib.java.lang.invoke;

// pin13 (C2 G2.8): thrown, as on the JVM, by a compiled invokeExact/invoke whose
// call-site type the handle cannot take.
public class TWrongMethodTypeException extends RuntimeException {
  public TWrongMethodTypeException() {
  }

  public TWrongMethodTypeException(String message) {
    super(message);
  }
}
