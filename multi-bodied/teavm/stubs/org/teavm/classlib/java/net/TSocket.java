package org.teavm.classlib.java.net;
import org.teavm.classlib.java.io.TInputStream;
import org.teavm.classlib.java.io.TOutputStream;
// spike stub: no sockets in a TeaVM body
public class TSocket {
  public TSocket(String host, int port) { throw no(); }
  public TInputStream getInputStream() { throw no(); }
  public TOutputStream getOutputStream() { throw no(); }
  public void close() { throw no(); }
  static RuntimeException no() { return new UnsupportedOperationException("Socket: no sockets in a TeaVM body"); }
}
