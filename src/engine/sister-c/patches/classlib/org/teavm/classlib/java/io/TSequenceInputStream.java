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
// THE SISTER'S: java.io.SequenceInputStream, which TeaVM 0.14.1 lacks.
package org.teavm.classlib.java.io;

import java.io.IOException;
import org.teavm.classlib.java.util.TEnumeration;

public class TSequenceInputStream extends TInputStream {
    private final TEnumeration<? extends TInputStream> rest;
    private TInputStream second;
    private TInputStream in;

    public TSequenceInputStream(TEnumeration<? extends TInputStream> e) {
        rest = e;
        in = following();
    }

    public TSequenceInputStream(TInputStream s1, TInputStream s2) {
        rest = null;
        second = s2;
        in = given(s1);
    }

    private static TInputStream given(TInputStream s) {
        if (s == null) {
            throw new NullPointerException();
        }
        return s;
    }

    private TInputStream following() {
        if (rest != null) {
            return rest.hasMoreElements() ? given(rest.nextElement()) : null;
        }
        TInputStream s = second;
        second = null;
        return s;
    }

    private void advance() throws IOException {
        in.close();
        in = following();
    }

    @Override
    public int available() throws IOException {
        return in == null ? 0 : in.available();
    }

    @Override
    public int read() throws IOException {
        while (in != null) {
            int c = in.read();
            if (c != -1) {
                return c;
            }
            advance();
        }
        return -1;
    }

    @Override
    public int read(byte[] b, int off, int len) throws IOException {
        if (off < 0 || len < 0 || len > b.length - off) {
            throw new IndexOutOfBoundsException();
        }
        if (len == 0 && in != null) {
            return 0;
        }
        while (in != null) {
            int n = in.read(b, off, len);
            if (n > 0) {
                return n;
            }
            advance();
        }
        return -1;
    }

    @Override
    public void close() throws IOException {
        while (in != null) {
            advance();
        }
    }
}
