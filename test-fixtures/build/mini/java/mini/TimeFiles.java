package mini;

import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;

/** Miniature Java dep (IMPL-PLAN §4.2): java.time + java.nio.file. */
public final class TimeFiles {
  private TimeFiles() {}

  public static String stamp(Path path) throws Exception {
    Files.writeString(path, Instant.now().toString());
    return Files.readString(path);
  }
}
