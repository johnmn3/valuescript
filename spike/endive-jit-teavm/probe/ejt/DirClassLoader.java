package ejt;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.List;

/**
 * The class loader TeaVM's pipeline is handed in place of the JVM's: it answers getResourceAsStream from the same
 * class-path directories the class source reads (TeaVM's plugins read their data files, e.g. the CLDR zip, through
 * the class loader). It loads no classes: a plugin that needs Class.forName on compile-time code (the
 * metaprogramming plugin) is not installed, and loadClass says so.
 */
final class DirClassLoader extends ClassLoader {
    private final List<File> entries;

    DirClassLoader(List<File> entries) {
        super(null);
        this.entries = entries;
    }

    @Override
    public InputStream getResourceAsStream(String name) {
        for (File entry : entries) {
            File f = new File(entry, name);
            if (f.isFile()) {
                try {
                    return new FileInputStream(f);
                } catch (IOException e) {
                    return null;
                }
            }
        }
        return null;
    }

    @Override
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
        throw new ClassNotFoundException("DirClassLoader loads no classes (asked for " + name + ")");
    }
}
