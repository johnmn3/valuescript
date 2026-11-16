package org.teavm.classlib.java.lang;
public abstract class TProcess { public abstract int waitFor() throws InterruptedException; public abstract java.io.InputStream getInputStream(); public abstract java.io.InputStream getErrorStream(); public abstract java.io.OutputStream getOutputStream(); public abstract int exitValue(); public abstract void destroy();
  // Added 2026-11-10 (c0-conformance chunk-06 build): the timed waitFor
  // was referenced by clojure.java.process compiled code and missing
  // ("Method java.lang.Process.waitFor(JLjava/util/concurrent/TimeUnit;)Z
  // was not found"). No process ever runs in the spike body, so a timed
  // wait is immediately expired-or-done; report not-finished (false)
  // only if the process has no exit value, else finished.
  public boolean waitFor(long timeout, java.util.concurrent.TimeUnit unit) throws InterruptedException { try { exitValue(); return true; } catch (IllegalThreadStateException e) { return false; } }
  public boolean isAlive() { try { exitValue(); return false; } catch (IllegalThreadStateException e) { return true; } } }
