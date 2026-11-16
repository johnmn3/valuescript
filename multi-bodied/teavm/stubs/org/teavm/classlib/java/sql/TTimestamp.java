package org.teavm.classlib.java.sql;
// spike stub
public class TTimestamp extends org.teavm.classlib.java.util.TDate {
  private int nanos;
  public TTimestamp(long t) { super(t); }
  public int getNanos() { return nanos; }
  public void setNanos(int n) { nanos = n; }
}
