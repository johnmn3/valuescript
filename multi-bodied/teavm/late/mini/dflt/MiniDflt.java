// default-package base class (like cohost's prebuilt Aes256/Crc32): Java source in spike.late
// cannot name it, so its bridges are emitted as bytecode (BridgesX)
public class MiniDflt {
  public static long twice(long x) { return 2 * x; }
  public long k;
  public MiniDflt(long k) { this.k = k; }
  public long plus(long x) { return k + x; }
}
