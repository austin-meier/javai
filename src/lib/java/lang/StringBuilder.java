package java.lang;

public final class StringBuilder implements CharSequence, Appendable, Comparable<StringBuilder> {
    private char[] value;
    private int count;

    public StringBuilder() {
        value = new char[16];
    }

    public StringBuilder(int capacity) {
        if (capacity < 0) throw new NegativeArraySizeException(String.valueOf(capacity));
        value = new char[capacity];
    }

    public StringBuilder(String text) {
        value = new char[text.length() + 16];
        append(text);
    }

    public StringBuilder(CharSequence text) {
        value = new char[text.length() + 16];
        append(text);
    }

    public int length() {
        return count;
    }

    public int capacity() {
        return value.length;
    }

    public void ensureCapacity(int minimumCapacity) {
        if (minimumCapacity > value.length) grow(minimumCapacity);
    }

    private void grow(int minimumCapacity) {
        int capacity = Math.max(value.length * 2 + 2, minimumCapacity);
        char[] larger = new char[capacity];
        for (int i = 0; i < count; i++) larger[i] = value[i];
        value = larger;
    }

    public char charAt(int index) {
        checkIndex(index);
        return value[index];
    }

    public void setCharAt(int index, char ch) {
        checkIndex(index);
        value[index] = ch;
    }

    private void checkIndex(int index) {
        if (index < 0 || index >= count) throw new StringIndexOutOfBoundsException("index " + index + ",length " + count);
    }

    public void setLength(int newLength) {
        if (newLength < 0) throw new StringIndexOutOfBoundsException(newLength);
        ensureCapacity(newLength);
        for (int i = count; i < newLength; i++) value[i] = '\0';
        count = newLength;
    }

    public StringBuilder append(String text) {
        if (text == null) return append("null");
        int length = text.length();
        ensureCapacity(count + length);
        text.getChars(0, length, value, count);
        count += length;
        return this;
    }

    public StringBuilder append(CharSequence text) {
        if (text == null) return append("null");
        return append(text.toString());
    }

    public StringBuilder append(CharSequence text, int start, int end) {
        if (text == null) return append("null", start, end);
        if (start < 0 || start > end || end > text.length()) {
            throw new IndexOutOfBoundsException("start " + start + ", end " + end + ", length " + text.length());
        }
        ensureCapacity(count + end - start);
        for (int i = start; i < end; i++) value[count++] = text.charAt(i);
        return this;
    }

    public StringBuilder append(Object object) {
        return append(String.valueOf(object));
    }

    public StringBuilder append(StringBuilder other) {
        if (other == null) return append("null");
        ensureCapacity(count + other.count);
        for (int i = 0; i < other.count; i++) value[count++] = other.value[i];
        return this;
    }

    public StringBuilder append(char[] chars) {
        ensureCapacity(count + chars.length);
        System.arraycopy(chars, 0, value, count, chars.length);
        count += chars.length;
        return this;
    }

    public StringBuilder append(char[] chars, int offset, int length) {
        java.util.Objects.checkFromIndexSize(offset, length, chars.length);
        ensureCapacity(count + length);
        System.arraycopy(chars, offset, value, count, length);
        count += length;
        return this;
    }

    public StringBuilder append(char c) {
        ensureCapacity(count + 1);
        value[count++] = c;
        return this;
    }

    public StringBuilder append(boolean b) {
        return append(b ? "true" : "false");
    }

    public StringBuilder append(int i) {
        return append(String.valueOf(i));
    }

    public StringBuilder append(long l) {
        return append(String.valueOf(l));
    }

    public StringBuilder append(float f) {
        return append(String.valueOf(f));
    }

    public StringBuilder append(double d) {
        return append(String.valueOf(d));
    }

    public StringBuilder insert(int offset, String text) {
        if (offset < 0 || offset > count) throw new StringIndexOutOfBoundsException("offset " + offset + ", length " + count);
        String inserted = text == null ? "null" : text;
        int length = inserted.length();
        ensureCapacity(count + length);
        for (int i = count - 1; i >= offset; i--) value[i + length] = value[i];
        inserted.getChars(0, length, value, offset);
        count += length;
        return this;
    }

    public StringBuilder insert(int offset, char c) {
        return insert(offset, String.valueOf(c));
    }

    public StringBuilder insert(int offset, int i) {
        return insert(offset, String.valueOf(i));
    }

    public StringBuilder insert(int offset, long l) {
        return insert(offset, String.valueOf(l));
    }

    public StringBuilder insert(int offset, boolean b) {
        return insert(offset, String.valueOf(b));
    }

    public StringBuilder insert(int offset, double d) {
        return insert(offset, String.valueOf(d));
    }

    public StringBuilder insert(int offset, Object object) {
        return insert(offset, String.valueOf(object));
    }

    public StringBuilder delete(int start, int end) {
        int stop = Math.min(end, count);
        if (start < 0 || start > stop) throw new StringIndexOutOfBoundsException("start " + start + ", end " + end + ", length " + count);
        int removed = stop - start;
        for (int i = stop; i < count; i++) value[i - removed] = value[i];
        count -= removed;
        return this;
    }

    public StringBuilder deleteCharAt(int index) {
        checkIndex(index);
        return delete(index, index + 1);
    }

    public StringBuilder replace(int start, int end, String text) {
        if (start < 0 || start > count || start > end) throw new StringIndexOutOfBoundsException("start " + start + ", end " + end + ", length " + count);
        delete(start, Math.min(end, count));
        return insert(start, text);
    }

    public StringBuilder reverse() {
        for (int i = 0, j = count - 1; i < j; i++, j--) {
            char swap = value[i];
            value[i] = value[j];
            value[j] = swap;
        }
        return this;
    }

    public int indexOf(String str) {
        return toString().indexOf(str);
    }

    public int indexOf(String str, int fromIndex) {
        return toString().indexOf(str, fromIndex);
    }

    public int lastIndexOf(String str) {
        return toString().lastIndexOf(str);
    }

    public String substring(int start) {
        return substring(start, count);
    }

    public String substring(int start, int end) {
        if (start < 0 || start > end || end > count) throw new StringIndexOutOfBoundsException("start " + start + ", end " + end + ", length " + count);
        return new String(value, start, end - start);
    }

    public CharSequence subSequence(int start, int end) {
        return substring(start, end);
    }

    public int compareTo(StringBuilder other) {
        return toString().compareTo(other.toString());
    }

    public String toString() {
        return new String(value, 0, count);
    }
}
