package org.teavm.classlib.java.net;
// spike stub: one class space; there is nothing to add a URL to
public class TURLClassLoader extends java.lang.ClassLoader {
  public TURLClassLoader(java.net.URL[] u, ClassLoader p) { super(p); }
  protected void addURL(java.net.URL u) { throw new UnsupportedOperationException("URLClassLoader.addURL in a TeaVM body"); }
}
