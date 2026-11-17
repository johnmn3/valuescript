package spike.late;

/** Growable byte buffer with the LEB128 encodings the Wasm binary format uses. */
final class WBuf {
  byte[] b = new byte[256];
  int n;

  void u8(int v) { if (n == b.length) grow(1); b[n++] = (byte) v; }
  void grow(int k) { int c = b.length * 2; while (c < n + k) c *= 2; byte[] nb = new byte[c]; System.arraycopy(b, 0, nb, 0, n); b = nb; }
  void uleb(long v) { do { int x = (int) (v & 0x7f); v >>>= 7; if (v != 0) x |= 0x80; u8(x); } while (v != 0); }
  void sleb(long v) {
    while (true) {
      int x = (int) (v & 0x7f); v >>= 7;
      if ((v == 0 && (x & 0x40) == 0) || (v == -1 && (x & 0x40) != 0)) { u8(x); return; }
      u8(x | 0x80);
    }
  }
  void f32(float f) { int i = Float.floatToRawIntBits(f); for (int k = 0; k < 4; k++) u8((i >>> (8 * k)) & 0xff); }
  void f64(double d) { long l = Double.doubleToRawLongBits(d); for (int k = 0; k < 8; k++) u8((int) ((l >>> (8 * k)) & 0xff)); }
  void bytes(WBuf o) { if (n + o.n > b.length) grow(o.n); System.arraycopy(o.b, 0, b, n, o.n); n += o.n; }
  void str(String s) { byte[] u = utf8(s); uleb(u.length); for (byte x : u) u8(x); }
  static byte[] utf8(String s) {
    // ASCII fast path; names here are bridge ids and JVM member names.
    int len = s.length(); byte[] out = new byte[len * 3]; int k = 0;
    for (int i = 0; i < len; i++) {
      char c = s.charAt(i);
      if (c < 0x80) out[k++] = (byte) c;
      else if (c < 0x800) { out[k++] = (byte) (0xc0 | (c >> 6)); out[k++] = (byte) (0x80 | (c & 0x3f)); }
      else { out[k++] = (byte) (0xe0 | (c >> 12)); out[k++] = (byte) (0x80 | ((c >> 6) & 0x3f)); out[k++] = (byte) (0x80 | (c & 0x3f)); }
    }
    byte[] r = new byte[k]; System.arraycopy(out, 0, r, 0, k); return r;
  }
}
