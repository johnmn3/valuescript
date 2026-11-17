package spike;
// The body's file system (k-h #55, pin11): TeaVM's VirtualFileSystemProvider.create() answers
// this instead of a bare in-memory tree. A path the in-memory tree holds is served from it
// (files a body writes stay writable, as before); otherwise an absolute path whose name, minus
// the leading slash, is a compiled-in resource (spike.Resources, the build's RESOURCES) is a
// read-only file with those bytes. That is the plane boot!'s :root slurp reads through:
// (slurp "/cohost-res/clojure-1.12.0/clojure/core.clj") -> clojure.java.io -> new File ->
// FileInputStream -> here, the same bytes ClassLoader.getResource serves under the same name.
// A name the table does not hold stays absent (FileNotFoundException), never an empty file.
import org.teavm.runtime.fs.VirtualFile;
import org.teavm.runtime.fs.VirtualFileAccessor;
import org.teavm.runtime.fs.VirtualFileSystem;
import org.teavm.runtime.fs.memory.InMemoryVirtualFileSystem;

public final class ResourceFileSystem implements VirtualFileSystem {
  private final InMemoryVirtualFileSystem memory = new InMemoryVirtualFileSystem();

  public static VirtualFileSystem create() {
    return new ResourceFileSystem();
  }

  @Override public String getUserDir() { return memory.getUserDir(); }
  @Override public boolean isWindows() { return false; }
  @Override public String canonicalize(String path) { return memory.canonicalize(path); }
  @Override public String[] getRoots() { return memory.getRoots(); }

  @Override
  public VirtualFile getFile(String path) {
    VirtualFile f = memory.getFile(path);
    if (f.exists()) return f;
    String name = path.startsWith("/") ? path.substring(1) : path;
    if (!name.isEmpty() && Resources.has(name)) return new ResourceFile(name);
    return f;
  }

  static final class ResourceFile implements VirtualFile {
    private final String name;
    private byte[] bytes;
    ResourceFile(String name) { this.name = name; }

    byte[] bytes() {
      if (bytes == null) {
        try (java.io.InputStream in = Resources.open(name)) {
          java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
          byte[] buf = new byte[8192];
          for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
          bytes = out.toByteArray();
        } catch (java.io.IOException e) {
          throw new IllegalStateException("compiled-in resource unreadable: " + name, e);
        }
      }
      return bytes;
    }

    @Override public String getName() { int i = name.lastIndexOf('/'); return i < 0 ? name : name.substring(i + 1); }
    @Override public boolean isDirectory() { return false; }
    @Override public boolean isFile() { return true; }
    @Override public String[] listFiles() { return null; }
    @Override public boolean createFile(String fileName) { return false; }
    @Override public boolean createDirectory(String fileName) { return false; }
    @Override public boolean delete() { return false; }
    @Override public boolean adopt(VirtualFile file, String fileName) { return false; }
    @Override public boolean canRead() { return true; }
    @Override public boolean canWrite() { return false; }
    @Override public long lastModified() { return 0; }
    @Override public boolean setLastModified(long lastModified) { return false; }
    @Override public boolean setReadOnly(boolean readOnly) { return readOnly; }
    @Override public int length() { return bytes().length; }

    @Override
    public VirtualFileAccessor createAccessor(boolean readable, boolean writable, boolean append) {
      if (writable || append) return null;   // read-only: FileOutputStream on it is FileNotFoundException
      final byte[] data = bytes();
      return new VirtualFileAccessor() {
        int pos;
        @Override public int read(byte[] buffer, int offset, int limit) {
          int n = Math.min(limit, data.length - pos);
          if (n <= 0) return -1;
          System.arraycopy(data, pos, buffer, offset, n);
          pos += n;
          return n;
        }
        @Override public void write(byte[] buffer, int offset, int limit) throws java.io.IOException { throw new java.io.IOException("read-only resource file"); }
        @Override public int tell() { return pos; }
        @Override public void seek(int target) { pos = Math.max(0, Math.min(target, data.length)); }
        @Override public void skip(int amount) { seek(pos + amount); }
        @Override public int size() { return data.length; }
        @Override public void resize(int size) throws java.io.IOException { throw new java.io.IOException("read-only resource file"); }
        @Override public void close() { }
        @Override public void flush() { }
      };
    }
  }
}
