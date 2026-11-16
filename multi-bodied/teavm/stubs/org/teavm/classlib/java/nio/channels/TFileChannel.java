package org.teavm.classlib.java.nio.channels;
// spike stub
public abstract class TFileChannel implements TWritableByteChannel {
  public long size() { throw no(); }
  public long transferTo(long pos, long count, TWritableByteChannel target) { throw no(); }
  static RuntimeException no() { return new UnsupportedOperationException("FileChannel in a TeaVM body"); }
}
