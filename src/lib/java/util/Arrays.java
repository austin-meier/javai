package java.util;

public final class Arrays {
    private Arrays() {}

    public static String toString(int[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(long[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(short[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(byte[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(char[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(double[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(float[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(boolean[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(a[i]);
        }
        return text.append(']').toString();
    }

    public static String toString(Object[] a) {
        if (a == null) return "null";
        if (a.length == 0) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            text.append(String.valueOf(a[i]));
        }
        return text.append(']').toString();
    }

    public static String deepToString(Object[] a) {
        if (a == null) return "null";
        StringBuilder text = new StringBuilder();
        text.append('[');
        for (int i = 0; i < a.length; i++) {
            if (i > 0) text.append(", ");
            Object element = a[i];
            if (element instanceof Object[] nested) text.append(deepToString(nested));
            else if (element instanceof int[] ints) text.append(toString(ints));
            else if (element instanceof long[] longs) text.append(toString(longs));
            else if (element instanceof double[] doubles) text.append(toString(doubles));
            else if (element instanceof char[] chars) text.append(toString(chars));
            else if (element instanceof boolean[] booleans) text.append(toString(booleans));
            else text.append(String.valueOf(element));
        }
        return text.append(']').toString();
    }

    public static int hashCode(int[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + a[i];
        return result;
    }

    public static int hashCode(long[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + Long.hashCode(a[i]);
        return result;
    }

    public static int hashCode(short[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + a[i];
        return result;
    }

    public static int hashCode(byte[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + a[i];
        return result;
    }

    public static int hashCode(char[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + a[i];
        return result;
    }

    public static int hashCode(double[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + Double.hashCode(a[i]);
        return result;
    }

    public static int hashCode(float[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + Float.hashCode(a[i]);
        return result;
    }

    public static int hashCode(boolean[] a) {
        if (a == null) return 0;
        int result = 1;
        for (int i = 0; i < a.length; i++) result = 31 * result + (a[i] ? 1231 : 1237);
        return result;
    }

    public static int hashCode(Object[] a) {
        if (a == null) return 0;
        int result = 1;
        for (Object element : a) result = 31 * result + Objects.hashCode(element);
        return result;
    }

    public static boolean equals(int[] a, int[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    public static boolean equals(long[] a, long[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    public static boolean equals(short[] a, short[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    public static boolean equals(byte[] a, byte[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    public static boolean equals(char[] a, char[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    public static boolean equals(double[] a, double[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (Double.doubleToLongBits(a[i]) != Double.doubleToLongBits(b[i])) return false;
        }
        return true;
    }

    public static boolean equals(float[] a, float[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (Float.floatToIntBits(a[i]) != Float.floatToIntBits(b[i])) return false;
        }
        return true;
    }

    public static boolean equals(boolean[] a, boolean[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    public static boolean equals(Object[] a, Object[] b) {
        if (a == b) return true;
        if (a == null || b == null || a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) {
            if (!Objects.equals(a[i], b[i])) return false;
        }
        return true;
    }

    public static void fill(int[] a, int value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(int[] a, int fromIndex, int toIndex, int value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(long[] a, long value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(long[] a, int fromIndex, int toIndex, long value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(short[] a, short value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(short[] a, int fromIndex, int toIndex, short value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(byte[] a, byte value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(byte[] a, int fromIndex, int toIndex, byte value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(char[] a, char value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(char[] a, int fromIndex, int toIndex, char value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(double[] a, double value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(double[] a, int fromIndex, int toIndex, double value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(float[] a, float value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(float[] a, int fromIndex, int toIndex, float value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(boolean[] a, boolean value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(boolean[] a, int fromIndex, int toIndex, boolean value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static void fill(Object[] a, Object value) {
        for (int i = 0; i < a.length; i++) a[i] = value;
    }

    public static void fill(Object[] a, int fromIndex, int toIndex, Object value) {
        rangeCheck(a.length, fromIndex, toIndex);
        for (int i = fromIndex; i < toIndex; i++) a[i] = value;
    }

    public static int[] copyOf(int[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static int[] copyOfRange(int[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        int[] copy = new int[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static long[] copyOf(long[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static long[] copyOfRange(long[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        long[] copy = new long[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static short[] copyOf(short[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static short[] copyOfRange(short[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        short[] copy = new short[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static byte[] copyOf(byte[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static byte[] copyOfRange(byte[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        byte[] copy = new byte[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static char[] copyOf(char[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static char[] copyOfRange(char[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        char[] copy = new char[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static double[] copyOf(double[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static double[] copyOfRange(double[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        double[] copy = new double[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static float[] copyOf(float[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static float[] copyOfRange(float[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        float[] copy = new float[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static boolean[] copyOf(boolean[] original, int newLength) {
        return copyOfRange(original, 0, newLength);
    }

    public static boolean[] copyOfRange(boolean[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        boolean[] copy = new boolean[to - from];
        int end = Math.min(to, original.length);
        for (int i = from; i < end; i++) copy[i - from] = original[i];
        return copy;
    }

    public static <T> T[] copyOf(T[] original, int newLength) {
        if (newLength < 0) throw new NegativeArraySizeException(String.valueOf(newLength));
        return copyOfArray(original, 0, newLength);
    }

    public static <T> T[] copyOfRange(T[] original, int from, int to) {
        if (from > to) throw new IllegalArgumentException(from + " > " + to);
        if (from < 0 || from > original.length) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + from);
        return copyOfArray(original, from, to - from);
    }

    private static native <T> T[] copyOfArray(T[] original, int from, int length);

    static void rangeCheck(int arrayLength, int fromIndex, int toIndex) {
        if (fromIndex > toIndex) throw new IllegalArgumentException("fromIndex(" + fromIndex + ") > toIndex(" + toIndex + ")");
        if (fromIndex < 0) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + fromIndex);
        if (toIndex > arrayLength) throw new ArrayIndexOutOfBoundsException("Array index out of range: " + toIndex);
    }

    public static void sort(int[] a) {
        sort(a, 0, a.length);
    }

    public static void sort(int[] a, int fromIndex, int toIndex) {
        rangeCheck(a.length, fromIndex, toIndex);
        int[] buffer = new int[toIndex - fromIndex];
        mergeSort(a, buffer, fromIndex, toIndex);
    }

    private static void mergeSort(int[] a, int[] buffer, int from, int to) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        mergeSort(a, buffer, from, middle);
        mergeSort(a, buffer, middle, to);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) buffer[out++] = a[right] < a[left] ? a[right++] : a[left++];
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static void sort(long[] a) {
        sort(a, 0, a.length);
    }

    public static void sort(long[] a, int fromIndex, int toIndex) {
        rangeCheck(a.length, fromIndex, toIndex);
        long[] buffer = new long[toIndex - fromIndex];
        mergeSort(a, buffer, fromIndex, toIndex);
    }

    private static void mergeSort(long[] a, long[] buffer, int from, int to) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        mergeSort(a, buffer, from, middle);
        mergeSort(a, buffer, middle, to);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) buffer[out++] = a[right] < a[left] ? a[right++] : a[left++];
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static void sort(short[] a) {
        sort(a, 0, a.length);
    }

    public static void sort(short[] a, int fromIndex, int toIndex) {
        rangeCheck(a.length, fromIndex, toIndex);
        short[] buffer = new short[toIndex - fromIndex];
        mergeSort(a, buffer, fromIndex, toIndex);
    }

    private static void mergeSort(short[] a, short[] buffer, int from, int to) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        mergeSort(a, buffer, from, middle);
        mergeSort(a, buffer, middle, to);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) buffer[out++] = a[right] < a[left] ? a[right++] : a[left++];
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static void sort(byte[] a) {
        sort(a, 0, a.length);
    }

    public static void sort(byte[] a, int fromIndex, int toIndex) {
        rangeCheck(a.length, fromIndex, toIndex);
        byte[] buffer = new byte[toIndex - fromIndex];
        mergeSort(a, buffer, fromIndex, toIndex);
    }

    private static void mergeSort(byte[] a, byte[] buffer, int from, int to) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        mergeSort(a, buffer, from, middle);
        mergeSort(a, buffer, middle, to);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) buffer[out++] = a[right] < a[left] ? a[right++] : a[left++];
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static void sort(char[] a) {
        sort(a, 0, a.length);
    }

    public static void sort(char[] a, int fromIndex, int toIndex) {
        rangeCheck(a.length, fromIndex, toIndex);
        char[] buffer = new char[toIndex - fromIndex];
        mergeSort(a, buffer, fromIndex, toIndex);
    }

    private static void mergeSort(char[] a, char[] buffer, int from, int to) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        mergeSort(a, buffer, from, middle);
        mergeSort(a, buffer, middle, to);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) buffer[out++] = a[right] < a[left] ? a[right++] : a[left++];
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static void sort(double[] a) {
        sort(a, 0, a.length);
    }

    public static void sort(double[] a, int fromIndex, int toIndex) {
        rangeCheck(a.length, fromIndex, toIndex);
        double[] buffer = new double[toIndex - fromIndex];
        mergeSort(a, buffer, fromIndex, toIndex);
    }

    private static void mergeSort(double[] a, double[] buffer, int from, int to) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        mergeSort(a, buffer, from, middle);
        mergeSort(a, buffer, middle, to);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) buffer[out++] = Double.compare(a[right], a[left]) < 0 ? a[right++] : a[left++];
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static void sort(float[] a) {
        sort(a, 0, a.length);
    }

    public static void sort(float[] a, int fromIndex, int toIndex) {
        rangeCheck(a.length, fromIndex, toIndex);
        float[] buffer = new float[toIndex - fromIndex];
        mergeSort(a, buffer, fromIndex, toIndex);
    }

    private static void mergeSort(float[] a, float[] buffer, int from, int to) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        mergeSort(a, buffer, from, middle);
        mergeSort(a, buffer, middle, to);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) buffer[out++] = Float.compare(a[right], a[left]) < 0 ? a[right++] : a[left++];
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static <T extends Comparable<? super T>> void sort(T[] a) {
        sort(a, 0, a.length);
    }

    public static <T extends Comparable<? super T>> void sort(T[] a, int fromIndex, int toIndex) {
        Comparator<T> natural = (x, y) -> x.compareTo(y);
        sort(a, fromIndex, toIndex, natural);
    }

    public static <T> void sort(T[] a, Comparator<? super T> c) {
        sort(a, 0, a.length, c);
    }

    public static <T> void sort(T[] a, int fromIndex, int toIndex, Comparator<? super T> c) {
        rangeCheck(a.length, fromIndex, toIndex);
        Arrays.<T>sortRange(a, fromIndex, toIndex, c);
    }

    static <T> void sortObjects(Object[] a, Comparator<? super T> c) {
        Arrays.<T>sortRange(a, 0, a.length, c);
    }

    static <T> void sortRange(Object[] a, int from, int to, Comparator<? super T> c) {
        if (c == null) throw new UnsupportedOperationException("javai can't sort by natural order without a Comparator yet");
        Object[] buffer = new Object[to - from];
        Arrays.<T>mergeSort(a, buffer, from, to, c);
    }

    private static <T> void mergeSort(Object[] a, Object[] buffer, int from, int to, Comparator<? super T> c) {
        if (to - from < 2) return;
        int middle = (from + to) >>> 1;
        Arrays.<T>mergeSort(a, buffer, from, middle, c);
        Arrays.<T>mergeSort(a, buffer, middle, to, c);
        int left = from;
        int right = middle;
        int out = 0;
        while (left < middle && right < to) {
            buffer[out++] = c.compare((T) a[right], (T) a[left]) < 0 ? a[right++] : a[left++];
        }
        while (left < middle) buffer[out++] = a[left++];
        while (right < to) buffer[out++] = a[right++];
        for (int i = 0; i < out; i++) a[from + i] = buffer[i];
    }

    public static int binarySearch(int[] a, int key) {
        int low = 0;
        int high = a.length - 1;
        while (low <= high) {
            int middle = (low + high) >>> 1;
            if (a[middle] < key) low = middle + 1;
            else if (a[middle] > key) high = middle - 1;
            else return middle;
        }
        return -(low + 1);
    }

    @SafeVarargs
    public static <T> List<T> asList(T... a) {
        return new ArrayList<>(a);
    }

    private static final class ArrayList<E> extends AbstractList<E> {
        private final E[] a;

        ArrayList(E[] array) {
            a = Objects.requireNonNull(array);
        }

        public int size() {
            return a.length;
        }

        public E get(int index) {
            return a[index];
        }

        public E set(int index, E element) {
            E old = a[index];
            a[index] = element;
            return old;
        }

        public Object[] toArray() {
            Object[] copy = new Object[a.length];
            for (int i = 0; i < a.length; i++) copy[i] = a[i];
            return copy;
        }

        public void sort(Comparator<? super E> c) {
            Arrays.sort(a, c);
        }
    }
}
