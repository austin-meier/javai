/*
 *  Copyright 2014 Alexey Andreev.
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

package java.io;

import java.io.IOException;
import java.util.Arrays;
import java.lang.Math;

public class ByteArrayInputStream extends InputStream {
    protected byte[] buf;
    protected int pos;
    protected int mark;
    protected int count;

    public ByteArrayInputStream(byte[] buf, int offset, int length) {
        this.buf = buf;
        pos = offset;
        mark = offset;
        count = offset + length;
    }

    public ByteArrayInputStream(byte[] buf) {
        this(buf, 0, buf.length);
    }

    @Override
    public int read() {
        return pos < count ? buf[pos++] & 0xFF : -1;
    }

    @Override
    public int read(byte[] b, int off, int len) {
        java.util.Objects.checkFromIndexSize(off, len, b.length);
        int bytesToRead = Math.min(len, count - pos);
        if (bytesToRead > 0) System.arraycopy(buf, pos, b, off, bytesToRead);
        pos += Math.max(bytesToRead, 0);
        return bytesToRead > 0 ? bytesToRead : len == 0 && pos < count ? 0 : -1;
    }

    @Override
    public long skip(long n) {
        int bytesSkipped = (int) Math.min(n, count - pos);
        pos += bytesSkipped;
        return bytesSkipped;
    }

    @Override
    public int available() {
        return count - pos;
    }

    @Override
    public boolean markSupported() {
        return true;
    }

    @Override
    public void mark(int readAheadLimit) {
        mark = pos;
    }

    @Override
    public void reset() {
        pos = mark;
    }

    @Override
    public void close() {
    }

    @Override
    public byte[] readAllBytes() throws IOException {
        return Arrays.copyOfRange(buf, pos, count);
    }

    @Override
    public byte[] readNBytes(int len) throws IOException {
        return Arrays.copyOfRange(buf, pos, Math.min(count, pos + len));
    }
}
