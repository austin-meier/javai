package java.util.concurrent.atomic;

public class LongAdder extends Number implements java.io.Serializable {
    private volatile long sum;

    public LongAdder() {}

    public void add(long x) {
        sum += x;
    }

    public void increment() {
        sum++;
    }

    public void decrement() {
        sum--;
    }

    public long sum() {
        return sum;
    }

    public void reset() {
        sum = 0;
    }

    public long sumThenReset() {
        long total = sum;
        sum = 0;
        return total;
    }

    public String toString() {
        return Long.toString(sum);
    }

    public long longValue() {
        return sum;
    }

    public int intValue() {
        return (int) sum;
    }

    public float floatValue() {
        return (float) sum;
    }

    public double doubleValue() {
        return (double) sum;
    }
}
