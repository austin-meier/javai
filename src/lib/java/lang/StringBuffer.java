package java.lang;

public final class StringBuffer implements CharSequence, Appendable, Comparable<StringBuffer> {
    private final StringBuilder builder;

    public StringBuffer() {
        builder = new StringBuilder();
    }

    public StringBuffer(int capacity) {
        builder = new StringBuilder(capacity);
    }

    public StringBuffer(String text) {
        builder = new StringBuilder(text);
    }

    public StringBuffer(CharSequence text) {
        builder = new StringBuilder(text);
    }

    public int length() {
        return builder.length();
    }

    public int capacity() {
        return builder.capacity();
    }

    public void ensureCapacity(int minimumCapacity) {
        builder.ensureCapacity(minimumCapacity);
    }

    public char charAt(int index) {
        return builder.charAt(index);
    }

    public void setCharAt(int index, char ch) {
        builder.setCharAt(index, ch);
    }

    public void setLength(int newLength) {
        builder.setLength(newLength);
    }

    public StringBuffer append(String text) {
        builder.append(text);
        return this;
    }

    public StringBuffer append(CharSequence text) {
        builder.append(text);
        return this;
    }

    public StringBuffer append(CharSequence text, int start, int end) {
        builder.append(text, start, end);
        return this;
    }

    public StringBuffer append(Object object) {
        builder.append(object);
        return this;
    }

    public StringBuffer append(char[] chars) {
        builder.append(chars);
        return this;
    }

    public StringBuffer append(char c) {
        builder.append(c);
        return this;
    }

    public StringBuffer append(boolean b) {
        builder.append(b);
        return this;
    }

    public StringBuffer append(int i) {
        builder.append(i);
        return this;
    }

    public StringBuffer append(long l) {
        builder.append(l);
        return this;
    }

    public StringBuffer append(float f) {
        builder.append(f);
        return this;
    }

    public StringBuffer append(double d) {
        builder.append(d);
        return this;
    }

    public StringBuffer insert(int offset, String text) {
        builder.insert(offset, text);
        return this;
    }

    public StringBuffer insert(int offset, char c) {
        builder.insert(offset, c);
        return this;
    }

    public StringBuffer insert(int offset, int i) {
        builder.insert(offset, i);
        return this;
    }

    public StringBuffer insert(int offset, long l) {
        builder.insert(offset, l);
        return this;
    }

    public StringBuffer insert(int offset, boolean b) {
        builder.insert(offset, b);
        return this;
    }

    public StringBuffer insert(int offset, double d) {
        builder.insert(offset, d);
        return this;
    }

    public StringBuffer insert(int offset, Object object) {
        builder.insert(offset, object);
        return this;
    }

    public StringBuffer delete(int start, int end) {
        builder.delete(start, end);
        return this;
    }

    public StringBuffer deleteCharAt(int index) {
        builder.deleteCharAt(index);
        return this;
    }

    public StringBuffer replace(int start, int end, String text) {
        builder.replace(start, end, text);
        return this;
    }

    public StringBuffer reverse() {
        builder.reverse();
        return this;
    }

    public int indexOf(String str) {
        return builder.indexOf(str);
    }

    public int indexOf(String str, int fromIndex) {
        return builder.indexOf(str, fromIndex);
    }

    public int lastIndexOf(String str) {
        return builder.lastIndexOf(str);
    }

    public String substring(int start) {
        return builder.substring(start);
    }

    public String substring(int start, int end) {
        return builder.substring(start, end);
    }

    public CharSequence subSequence(int start, int end) {
        return builder.subSequence(start, end);
    }

    public String toString() {
        return builder.toString();
    }

    public StringBuffer append(char[] chars, int offset, int length) {
        builder.append(chars, offset, length);
        return this;
    }

    public StringBuffer append(StringBuffer other) {
        builder.append(other == null ? "null" : other.toString());
        return this;
    }

    public int compareTo(StringBuffer other) {
        return builder.compareTo(other.builder);
    }
}
