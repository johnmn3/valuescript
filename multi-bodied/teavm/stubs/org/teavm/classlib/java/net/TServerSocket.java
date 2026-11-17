package org.teavm.classlib.java.net;
// spike stub
public class TServerSocket {
  public TServerSocket(int port, int backlog, TInetAddress addr) { throw no(); }
  public void close() { throw no(); }
  public boolean isClosed() { return true; }
  public TSocket accept() { throw no(); }
  public int getLocalPort() { throw no(); }
  static RuntimeException no() { return new UnsupportedOperationException("ServerSocket: no sockets in a TeaVM body"); }
}
