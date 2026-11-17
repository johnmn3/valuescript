package spike;
// The compiled-in class path's answer to ClassLoader.getResources(name):
// one URL per name the compiled-in table (spike.Resources) actually
// holds, none for a name it does not — enumeration tells the truth per
// name. (The plugin's former blanket empty enumeration silently
// disabled core.clj's data-reader discovery, which enumerates
// data_readers.clj / data_readers.cljc through exactly this method.)
// Each URL carries spike.ResourceHandler, whose connection serves the
// table's bytes; getFile/getPath answer the resource name, which covers
// everything core.clj's load-data-reader-file asks of a URL
// (openStream, getFile, getPath).
public final class ResourceUrls {
  private static final java.net.URLStreamHandler HANDLER = new ResourceHandler();

  public static java.util.Enumeration<java.net.URL> enumerate(String name) {
    if (!Resources.has(name)) {
      return java.util.Collections.emptyEnumeration();
    }
    return java.util.Collections.enumeration(
        java.util.Collections.singletonList(url(name)));
  }

  // The single-resource sibling (ClassLoader.getResource and
  // getSystemResource): the same handler-carried URL for a name the
  // table holds, null for a name it does not. ClassLoader's contract
  // is null-iff-absent, so absence stays honest and presence stops
  // being silently denied — RT.load and clojure.java.io/resource ask
  // through exactly these methods.
  public static java.net.URL lookup(String name) {
    if (!Resources.has(name)) {
      return null;
    }
    return url(name);
  }

  static java.net.URL url(String name) {
    try {
      return new java.net.URL("spike-resource", "", -1, name, HANDLER);
    } catch (java.net.MalformedURLException e) {
      throw new AssertionError(e);
    }
  }
}
