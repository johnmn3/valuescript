package spike;
// The connection behind a spike-resource: URL: its stream is the
// compiled-in resource's bytes (spike.Resources.open), keyed by the
// URL's path with any leading slash stripped. A name the table does
// not hold is an honest IOException, never an empty stream.
public final class ResourceConnection extends java.net.URLConnection {
  ResourceConnection(java.net.URL url) {
    super(url);
  }

  @Override
  public void connect() {
    connected = true;
  }

  @Override
  public java.io.InputStream getInputStream() throws java.io.IOException {
    String name = url.getPath();
    if (name.startsWith("/")) {
      name = name.substring(1);
    }
    java.io.InputStream in = Resources.open(name);
    if (in == null) {
      throw new java.io.IOException("no compiled-in resource: " + name);
    }
    return in;
  }
}
