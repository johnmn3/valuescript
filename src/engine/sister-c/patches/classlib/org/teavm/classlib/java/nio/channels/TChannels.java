/*
 *  Copyright 2025 Alexey Andreev.
 *
 *  Licensed under the Apache License, Version 2.0 (the "License");
 *  you may not use this file except in compliance with the License.
 *  You may obtain a copy of the License at
 *
 *       http://www.apache.org/licenses/LICENSE-2.0
 *
 *  Unless required by applicable law or agreed to in writing, software
 *  distributed under the License is distributed on an "AS IS" BASIS,
 *  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 *  See the License for the specific language governing permissions and
 *  limitations under the License.
 */
// THE SISTER'S: java.nio.channels.Channels, which TeaVM 0.14.1 lacks: a channel over a stream and a stream over a channel.
// newReader and newWriter are not here.
package org.teavm.classlib.java.nio.channels;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.ClosedChannelException;
import org.teavm.classlib.java.io.TInputStream;
import org.teavm.classlib.java.io.TOutputStream;
import org.teavm.classlib.java.util.TObjects;

public final class TChannels {
    private TChannels() {
    }

    public static TReadableByteChannel newChannel(TInputStream in) {
        TObjects.requireNonNull(in);
        return new TReadableByteChannel() {
            private boolean open = true;

            @Override
            public int read(ByteBuffer dst) throws IOException {
                if (!open) {
                    throw new ClosedChannelException();
                }
                if (!dst.hasRemaining()) {
                    return 0;
                }
                byte[] b = new byte[Math.min(dst.remaining(), 8192)];
                int all = 0;
                // the first read may wait for bytes; the next are asked for only while the stream says it has some
                while (dst.hasRemaining() && (all == 0 || in.available() > 0)) {
                    int n = in.read(b, 0, Math.min(dst.remaining(), b.length));
                    if (n <= 0) {
                        return all == 0 ? n : all;
                    }
                    dst.put(b, 0, n);
                    all += n;
                }
                return all;
            }

            @Override
            public boolean isOpen() {
                return open;
            }

            @Override
            public void close() throws IOException {
                if (open) {
                    open = false;
                    in.close();
                }
            }
        };
    }

    public static TWritableByteChannel newChannel(TOutputStream out) {
        TObjects.requireNonNull(out);
        return new TWritableByteChannel() {
            private boolean open = true;

            @Override
            public int write(ByteBuffer src) throws IOException {
                if (!open) {
                    throw new ClosedChannelException();
                }
                int all = src.remaining();
                byte[] b = new byte[Math.min(all, 8192)];
                while (src.hasRemaining()) {
                    int n = Math.min(src.remaining(), b.length);
                    src.get(b, 0, n);
                    out.write(b, 0, n);
                }
                return all;
            }

            @Override
            public boolean isOpen() {
                return open;
            }

            @Override
            public void close() throws IOException {
                if (open) {
                    open = false;
                    out.close();
                }
            }
        };
    }

    public static TInputStream newInputStream(TReadableByteChannel ch) {
        TObjects.requireNonNull(ch);
        return new TInputStream() {
            @Override
            public int read() throws IOException {
                byte[] b = new byte[1];
                int n;
                do {
                    n = read(b, 0, 1);
                } while (n == 0);
                return n < 0 ? -1 : b[0] & 0xFF;
            }

            @Override
            public int read(byte[] b, int off, int len) throws IOException {
                TObjects.checkFromIndexSize(off, len, b.length);
                return len == 0 ? 0 : ch.read(ByteBuffer.wrap(b, off, len));
            }

            @Override
            public void close() throws IOException {
                ch.close();
            }
        };
    }

    public static TOutputStream newOutputStream(TWritableByteChannel ch) {
        TObjects.requireNonNull(ch);
        return new TOutputStream() {
            @Override
            public void write(int b) throws IOException {
                write(new byte[] { (byte) b }, 0, 1);
            }

            @Override
            public void write(byte[] b, int off, int len) throws IOException {
                TObjects.checkFromIndexSize(off, len, b.length);
                ByteBuffer src = ByteBuffer.wrap(b, off, len);
                while (src.hasRemaining()) {
                    ch.write(src);
                }
            }

            @Override
            public void close() throws IOException {
                ch.close();
            }
        };
    }
}
