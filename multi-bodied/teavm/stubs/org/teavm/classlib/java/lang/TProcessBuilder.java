package org.teavm.classlib.java.lang;
public final class TProcessBuilder {
  public TProcessBuilder(String... a){}
  // Added 2026-11-10 (c0-conformance chunk-04 build): the (List)
  // constructor and the Redirect class were referenced by
  // clojure.java.process/shell compiled code and missing ("Method
  // java.lang.ProcessBuilder.<init>(Ljava/util/List;)V was not found",
  // "Class java.lang.ProcessBuilder$Redirect was not found").
  public TProcessBuilder(java.util.List<String> a){}
  public static class Redirect {
    public static final Redirect PIPE = new Redirect();
    public static final Redirect INHERIT = new Redirect();
    private Redirect() {}
    public static Redirect from(java.io.File f) { return new Redirect(); }
    public static Redirect to(java.io.File f) { return new Redirect(); }
    public static Redirect appendTo(java.io.File f) { return new Redirect(); }
  }
  public TProcessBuilder redirectOutput(Redirect r) { throw new UnsupportedOperationException("ProcessBuilder: no processes in spike classlib"); }
  public TProcessBuilder redirectError(Redirect r) { throw new UnsupportedOperationException("ProcessBuilder: no processes in spike classlib"); }
  public TProcessBuilder redirectInput(Redirect r) { throw new UnsupportedOperationException("ProcessBuilder: no processes in spike classlib"); }
  public java.lang.Process start() { throw new UnsupportedOperationException("ProcessBuilder: no processes in spike classlib"); }
  // Added 2026-11-10 (c0-conformance chunk-06 build): these methods were
  // referenced by clojure.java.process/shell compiled code and missing
  // ("Method java.lang.ProcessBuilder.directory(Ljava/io/File;)...",
  // "environment()Ljava/util/Map;", "redirectErrorStream(Z)...").
  private java.io.File dir;
  private final java.util.Map<String, String> env = new java.util.HashMap<>();
  public TProcessBuilder directory(java.io.File d) { this.dir = d; return this; }
  public java.io.File directory() { return dir; }
  public java.util.Map<String, String> environment() { return env; }
  public TProcessBuilder redirectErrorStream(boolean b) { return this; }
  public boolean redirectErrorStream() { return false; }
  public TProcessBuilder redirectOutput(java.io.File f) { return this; }
  public TProcessBuilder redirectError(java.io.File f) { return this; }
  public TProcessBuilder redirectInput(java.io.File f) { return this; }
  public TProcessBuilder command(java.util.List<String> c) { return this; }
  public TProcessBuilder command(String... c) { return this; }
  public java.util.List<String> command() { return java.util.Collections.emptyList(); }
}
