package java.lang;

import java.util.Formatter;
import java.util.Iterator;

public final class String implements CharSequence, Comparable<String> {
    private String() {}

    private static String $new() {
        return "";
    }

    private static String $new(String original) {
        return $fromChars(original.toCharArray(), 0, original.length());
    }

    private static String $new(char[] value) {
        return $fromChars(value, 0, value.length);
    }

    private static String $new(char[] value, int offset, int count) {
        return $fromChars(value, offset, count);
    }

    private static String $new(int[] codePoints, int offset, int count) {
        StringBuilder text = new StringBuilder();
        for (int i = offset; i < offset + count; i++) text.append(new String(Character.toChars(codePoints[i])));
        return text.toString();
    }

    private static String $new(StringBuilder builder) {
        return builder.toString();
    }

    private static String $new(byte[] bytes) {
        return $decode(bytes, 0, bytes.length, 0);
    }

    private static String $new(byte[] bytes, int offset, int length) {
        java.util.Objects.checkFromIndexSize(offset, length, bytes.length);
        return $decode(bytes, offset, length, 0);
    }

    private static String $new(byte[] bytes, java.nio.charset.Charset charset) {
        return $decode(bytes, 0, bytes.length, charsetId(charset));
    }

    private static String $new(byte[] bytes, int offset, int length, java.nio.charset.Charset charset) {
        java.util.Objects.checkFromIndexSize(offset, length, bytes.length);
        return $decode(bytes, offset, length, charsetId(charset));
    }

    private static String $new(byte[] bytes, String charsetName) throws java.io.UnsupportedEncodingException {
        return $decode(bytes, 0, bytes.length, charsetId(charsetNamed(charsetName)));
    }

    private static String $new(byte[] bytes, int offset, int length, String charsetName) throws java.io.UnsupportedEncodingException {
        java.util.Objects.checkFromIndexSize(offset, length, bytes.length);
        return $decode(bytes, offset, length, charsetId(charsetNamed(charsetName)));
    }

    private static native String $decode(byte[] bytes, int offset, int length, int charset);

    private native byte[] encode(int charset);

    private static int charsetId(java.nio.charset.Charset charset) {
        String name = charset.name();
        if (name.equals("UTF-8")) return 0;
        if (name.equals("ISO-8859-1")) return 1;
        return 2;
    }

    private static java.nio.charset.Charset charsetNamed(String charsetName) throws java.io.UnsupportedEncodingException {
        if (charsetName == null) throw new NullPointerException("charsetName");
        if (!java.nio.charset.Charset.isSupported(charsetName)) throw new java.io.UnsupportedEncodingException(charsetName);
        return java.nio.charset.Charset.forName(charsetName);
    }

    public byte[] getBytes() {
        return encode(0);
    }

    public byte[] getBytes(java.nio.charset.Charset charset) {
        return encode(charsetId(charset));
    }

    public byte[] getBytes(String charsetName) throws java.io.UnsupportedEncodingException {
        return encode(charsetId(charsetNamed(charsetName)));
    }

    public int codePointAt(int index) {
        char first = charAt(index);
        if (!Character.isHighSurrogate(first) || index + 1 >= length()) return first;
        char second = charAt(index + 1);
        return Character.isLowSurrogate(second) ? Character.toCodePoint(first, second) : first;
    }

    private static native String $fromChars(char[] value, int offset, int count);

    public native int length();

    public native char charAt(int index);

    public native boolean equals(Object other);

    public native int hashCode();

    public native void getChars(int srcBegin, int srcEnd, char[] dst, int dstBegin);

    public native String substring(int beginIndex, int endIndex);

    public String substring(int beginIndex) {
        return substring(beginIndex, length());
    }

    public CharSequence subSequence(int beginIndex, int endIndex) {
        return substring(beginIndex, endIndex);
    }

    public boolean isEmpty() {
        return length() == 0;
    }

    public boolean isBlank() {
        for (int i = 0; i < length(); i++) {
            if (!Character.isWhitespace(charAt(i))) return false;
        }
        return true;
    }

    public char[] toCharArray() {
        char[] result = new char[length()];
        getChars(0, length(), result, 0);
        return result;
    }

    public int indexOf(int ch) {
        return indexOf(ch, 0);
    }

    public int indexOf(int ch, int fromIndex) {
        for (int i = Math.max(fromIndex, 0); i < length(); i++) {
            if (charAt(i) == ch) return i;
        }
        return -1;
    }

    public int indexOf(String str) {
        return indexOf(str, 0);
    }

    public int indexOf(String str, int fromIndex) {
        int last = length() - str.length();
        for (int i = Math.max(fromIndex, 0); i <= last; i++) {
            if (regionMatches(i, str, 0, str.length())) return i;
        }
        return -1;
    }

    public int lastIndexOf(int ch) {
        return lastIndexOf(ch, length() - 1);
    }

    public int lastIndexOf(int ch, int fromIndex) {
        for (int i = Math.min(fromIndex, length() - 1); i >= 0; i--) {
            if (charAt(i) == ch) return i;
        }
        return -1;
    }

    public int lastIndexOf(String str) {
        return lastIndexOf(str, length());
    }

    public int lastIndexOf(String str, int fromIndex) {
        for (int i = Math.min(fromIndex, length() - str.length()); i >= 0; i--) {
            if (regionMatches(i, str, 0, str.length())) return i;
        }
        return -1;
    }

    public boolean regionMatches(int toffset, String other, int ooffset, int len) {
        if (ooffset < 0 || toffset < 0 || toffset > (long) length() - len || ooffset > (long) other.length() - len) return false;
        for (int i = 0; i < len; i++) {
            if (charAt(toffset + i) != other.charAt(ooffset + i)) return false;
        }
        return true;
    }

    public boolean contains(CharSequence s) {
        return indexOf(s.toString()) >= 0;
    }

    public boolean startsWith(String prefix) {
        return startsWith(prefix, 0);
    }

    public boolean startsWith(String prefix, int toffset) {
        return regionMatches(toffset, prefix, 0, prefix.length());
    }

    public boolean endsWith(String suffix) {
        return regionMatches(length() - suffix.length(), suffix, 0, suffix.length());
    }

    public String concat(String str) {
        if (str.isEmpty()) return this;
        return this + str;
    }

    public String trim() {
        int start = 0;
        int end = length();
        while (start < end && charAt(start) <= ' ') start++;
        while (end > start && charAt(end - 1) <= ' ') end--;
        return substring(start, end);
    }

    public String strip() {
        return stripTrailingFrom(leadingWhitespace());
    }

    public String stripLeading() {
        return substring(leadingWhitespace());
    }

    public String stripTrailing() {
        return stripTrailingFrom(0);
    }

    private int leadingWhitespace() {
        int start = 0;
        while (start < length() && Character.isWhitespace(charAt(start))) start++;
        return start;
    }

    private String stripTrailingFrom(int start) {
        int end = length();
        while (end > start && Character.isWhitespace(charAt(end - 1))) end--;
        return substring(start, end);
    }

    public String repeat(int count) {
        if (count < 0) throw new IllegalArgumentException("count is negative: " + count);
        StringBuilder builder = new StringBuilder(length() * count);
        for (int i = 0; i < count; i++) builder.append(this);
        return builder.toString();
    }

    public String replace(char oldChar, char newChar) {
        if (indexOf(oldChar) < 0) return this;
        char[] chars = toCharArray();
        for (int i = 0; i < chars.length; i++) {
            if (chars[i] == oldChar) chars[i] = newChar;
        }
        return new String(chars);
    }

    public String replace(CharSequence target, CharSequence replacement) {
        String from = target.toString();
        String to = replacement.toString();
        StringBuilder builder = new StringBuilder();
        if (from.isEmpty()) {
            for (int i = 0; i < length(); i++) builder.append(to).append(charAt(i));
            return builder.append(to).toString();
        }
        int start = 0;
        int found = indexOf(from);
        if (found < 0) return this;
        while (found >= 0) {
            builder.append(this, start, found).append(to);
            start = found + from.length();
            found = indexOf(from, start);
        }
        return builder.append(this, start, length()).toString();
    }

    public String[] split(String regex) {
        return split(regex, 0);
    }

    public String[] split(String regex, int limit) {
        Splitter splitter = Splitter.of(regex);
        String[] pieces = new String[length() + 1];
        int count = 0;
        int start = 0;
        int position = 0;
        while (position < length() && (limit <= 0 || count < limit - 1)) {
            int matched = splitter.matchAt(this, position);
            if (matched <= 0) {
                position++;
                continue;
            }
            pieces[count++] = substring(start, position);
            position += matched;
            start = position;
        }
        if (count == 0) return new String[] { this };
        pieces[count++] = substring(start, length());
        if (limit == 0) {
            while (count > 0 && pieces[count - 1].isEmpty()) count--;
        }
        String[] result = new String[count];
        for (int i = 0; i < count; i++) result[i] = pieces[i];
        return result;
    }

    private static final class Splitter {
        private final String literal;
        private final boolean whitespace;
        private final boolean repeated;

        private Splitter(String literal, boolean whitespace, boolean repeated) {
            this.literal = literal;
            this.whitespace = whitespace;
            this.repeated = repeated;
        }

        static Splitter of(String regex) {
            boolean repeated = regex.length() > 1 && regex.charAt(regex.length() - 1) == '+';
            String body = repeated ? regex.substring(0, regex.length() - 1) : regex;
            if (body.equals("\\s")) return new Splitter("", true, repeated);
            if (body.length() == 2 && body.charAt(0) == '\\' && !Character.isLetterOrDigit(body.charAt(1))) {
                return new Splitter(body.substring(1), false, repeated);
            }
            if (body.length() == 1 && ".$|()[{^?*+\\".indexOf(body.charAt(0)) < 0) return new Splitter(body, false, repeated);
            for (int i = 0; i < regex.length(); i++) {
                if (".$|()[{^?*+\\".indexOf(regex.charAt(i)) >= 0) {
                    throw new UnsupportedOperationException("javai's String.split only takes literal patterns and \\\\s+ for now: " + regex);
                }
            }
            return new Splitter(regex, false, false);
        }

        int matchAt(String text, int position) {
            int length = 0;
            while (position + length < text.length()) {
                int step = stepAt(text, position + length);
                if (step == 0) break;
                length += step;
                if (!repeated) break;
            }
            return length;
        }

        private int stepAt(String text, int position) {
            if (whitespace) return Character.isWhitespace(text.charAt(position)) ? 1 : 0;
            return text.startsWith(literal, position) ? literal.length() : 0;
        }
    }

    public static String join(CharSequence delimiter, CharSequence... elements) {
        StringBuilder builder = new StringBuilder();
        for (int i = 0; i < elements.length; i++) {
            if (i > 0) builder.append(delimiter);
            builder.append(elements[i]);
        }
        return builder.toString();
    }

    public static String join(CharSequence delimiter, Iterable<? extends CharSequence> elements) {
        StringBuilder builder = new StringBuilder();
        boolean first = true;
        for (CharSequence element : elements) {
            if (!first) builder.append(delimiter);
            builder.append(element);
            first = false;
        }
        return builder.toString();
    }

    public static String format(String format, Object... args) {
        return new Formatter().format(format, args).toString();
    }

    public String formatted(Object... args) {
        return format(this, args);
    }

    public int compareTo(String other) {
        int limit = Math.min(length(), other.length());
        for (int i = 0; i < limit; i++) {
            char a = charAt(i);
            char b = other.charAt(i);
            if (a != b) return a - b;
        }
        return length() - other.length();
    }

    public int compareToIgnoreCase(String other) {
        int limit = Math.min(length(), other.length());
        for (int i = 0; i < limit; i++) {
            char a = Character.toLowerCase(Character.toUpperCase(charAt(i)));
            char b = Character.toLowerCase(Character.toUpperCase(other.charAt(i)));
            if (a != b) return a - b;
        }
        return length() - other.length();
    }

    public String toUpperCase() {
        char[] chars = toCharArray();
        for (int i = 0; i < chars.length; i++) chars[i] = Character.toUpperCase(chars[i]);
        return new String(chars);
    }

    public String toLowerCase() {
        char[] chars = toCharArray();
        for (int i = 0; i < chars.length; i++) chars[i] = Character.toLowerCase(chars[i]);
        return new String(chars);
    }

    public boolean equalsIgnoreCase(String other) {
        if (other == null || other.length() != length()) return false;
        for (int i = 0; i < length(); i++) {
            if (Character.toLowerCase(charAt(i)) != Character.toLowerCase(other.charAt(i))) return false;
        }
        return true;
    }

    public boolean contentEquals(CharSequence cs) {
        return equals(cs.toString());
    }

    public String toString() {
        return this;
    }

    public static String valueOf(Object value) {
        return value == null ? "null" : value.toString();
    }

    public static String valueOf(char[] data) {
        return new String(data);
    }

    public static String copyValueOf(char[] data) {
        return new String(data);
    }

    public static String copyValueOf(char[] data, int offset, int count) {
        return new String(data, offset, count);
    }

    public static String valueOf(boolean value) {
        return value ? "true" : "false";
    }

    public static native String valueOf(char value);

    public static native String valueOf(int value);

    public static native String valueOf(long value);

    public static native String valueOf(float value);

    public static native String valueOf(double value);
}
