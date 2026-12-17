package java.lang;

public final class Math {
    public static final double PI = 3.141592653589793;
    public static final double E = 2.718281828459045;

    private Math() {}

    public static int abs(int a) {
        return a < 0 ? -a : a;
    }

    public static long abs(long a) {
        return a < 0 ? -a : a;
    }

    public static double rint(double a) {
        double limit = 4503599627370496.0;
        if (!(abs(a) < limit)) return a;
        double shifted = abs(a) + limit - limit;
        return a < 0 || 1 / a < 0 ? -shifted : shifted;
    }

    public static double abs(double a) {
        return a <= 0.0 ? 0.0 - a : a;
    }

    public static int max(int a, int b) {
        return a >= b ? a : b;
    }

    public static long max(long a, long b) {
        return a >= b ? a : b;
    }

    public static native double max(double a, double b);

    public static int min(int a, int b) {
        return a <= b ? a : b;
    }

    public static long min(long a, long b) {
        return a <= b ? a : b;
    }

    public static native double min(double a, double b);

    public static native double sqrt(double a);

    public static native double pow(double a, double b);

    public static native double floor(double a);

    public static native double ceil(double a);

    public static native double log(double a);

    public static native double log10(double a);

    public static native double exp(double a);

    public static native double sin(double a);

    public static native double cos(double a);

    public static native double tan(double a);

    public static native double atan(double a);

    public static native double atan2(double y, double x);

    public static double cbrt(double a) {
        return a < 0 ? -pow(-a, 1.0 / 3.0) : pow(a, 1.0 / 3.0);
    }

    public static double hypot(double x, double y) {
        return sqrt(x * x + y * y);
    }

    public static float abs(float a) {
        return a <= 0.0F ? 0.0F - a : a;
    }

    public static float max(float a, float b) {
        return (float) max((double) a, (double) b);
    }

    public static float min(float a, float b) {
        return (float) min((double) a, (double) b);
    }

    public static long round(double a) {
        if (Double.isNaN(a)) return 0;
        double floored = floor(a);
        long result = (long) floored;
        return a - floored >= 0.5 ? result + 1 : result;
    }

    public static int round(float a) {
        if (Float.isNaN(a)) return 0;
        double floored = floor(a);
        int result = (int) floored;
        return a - floored >= 0.5 ? result + 1 : result;
    }

    public static double signum(double d) {
        return d > 0 ? 1.0 : d < 0 ? -1.0 : d;
    }

    public static int floorDiv(int x, int y) {
        int q = x / y;
        return (x % y != 0 && ((x ^ y) < 0)) ? q - 1 : q;
    }

    public static long floorDiv(long x, long y) {
        long q = x / y;
        return (x % y != 0 && ((x ^ y) < 0)) ? q - 1 : q;
    }

    public static int floorMod(int x, int y) {
        int m = x % y;
        return (m != 0 && ((m ^ y) < 0)) ? m + y : m;
    }

    public static long floorMod(long x, long y) {
        long m = x % y;
        return (m != 0 && ((m ^ y) < 0)) ? m + y : m;
    }

    public static int addExact(int x, int y) {
        int r = x + y;
        if (((x ^ r) & (y ^ r)) < 0) throw new ArithmeticException("integer overflow");
        return r;
    }

    public static int multiplyExact(int x, int y) {
        long r = (long) x * (long) y;
        if ((int) r != r) throw new ArithmeticException("integer overflow");
        return (int) r;
    }

    public static int toIntExact(long value) {
        if ((int) value != value) throw new ArithmeticException("integer overflow");
        return (int) value;
    }
}
