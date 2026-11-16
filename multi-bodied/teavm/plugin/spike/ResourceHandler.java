package spike;
// The URLStreamHandler behind the spike-resource: URLs that
// spike.ResourceUrls hands out for compiled-in class-path resources.
// openConnection serves the resource's bytes from spike.Resources.
public final class ResourceHandler extends java.net.URLStreamHandler {
  @Override
  protected java.net.URLConnection openConnection(java.net.URL u) {
    return new ResourceConnection(u);
  }
}
