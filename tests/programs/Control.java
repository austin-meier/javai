public class Control {
    static int counter = start("Control.counter");
    static final int LIMIT;

    static {
        LIMIT = 3;
        System.out.println("Control static block, LIMIT=" + LIMIT);
    }

    static int start(String name) {
        System.out.println("init " + name);
        return 100;
    }

    static int gcd(int a, int b) {
        return b == 0 ? a : gcd(b, a % b);
    }

    static long factorial(int n) {
        long result = 1;
        while (n > 1) {
            result *= n--;
        }
        return result;
    }

    static int ackermann(int m, int n) {
        if (m == 0) return n + 1;
        if (n == 0) return ackermann(m - 1, 1);
        return ackermann(m - 1, ackermann(m, n - 1));
    }

    static boolean isPrime(int n) {
        if (n < 2) return false;
        for (int d = 2; d * d <= n; d++) {
            if (n % d == 0) return false;
        }
        return true;
    }

    static int sideEffects = 0;

    static boolean touch(boolean value) {
        sideEffects++;
        return value;
    }

    public static void main(String[] args) {
        System.out.println("main starts, counter=" + counter);
        System.out.println("gcd " + gcd(1071, 462));
        System.out.println("20! = " + factorial(20));
        System.out.println("ackermann(2, 3) = " + ackermann(2, 3));
        String primes = "";
        for (int n = 0; n < 30; n++) {
            if (isPrime(n)) primes += n + " ";
        }
        System.out.println(primes);

        outer:
        for (int i = 0; i < 5; i++) {
            for (int j = 0; j < 5; j++) {
                if (j == 3) continue outer;
                if (i == 3) break outer;
                System.out.print(i * 10 + j + " ");
            }
        }
        System.out.println();

        int n = 0;
        do {
            n += 2;
        } while (n < 7);
        System.out.println("do-while " + n);

        int steps = 0;
        for (long x = 27; x != 1; steps++) {
            x = x % 2 == 0 ? x / 2 : 3 * x + 1;
        }
        System.out.println("collatz 27 steps " + steps);

        block:
        {
            System.out.println("in block");
            if (steps > 0) break block;
            System.out.println("never printed");
        }

        int total = 0;
        for (int i = 0, j = 10; i < j; i++, j--) {
            total += i * j;
        }
        System.out.println("total " + total);

        boolean shortCircuit = touch(false) && touch(true);
        boolean orCircuit = touch(true) || touch(false);
        boolean eager = touch(false) & touch(true);
        System.out.println(shortCircuit + " " + orCircuit + " " + eager + " " + sideEffects);

        var inferred = 41;
        inferred++;
        System.out.println("var " + inferred);

        while (true) {
            if (++n > 20) break;
        }
        System.out.println("n " + n);

        System.out.println("first other access:");
        System.out.println(Other.VALUE);
        System.out.println(Other.VALUE);
        Other.hello();
        System.out.println("max " + Math.max(3, 7) + " " + Math.max(2.5, -1) + " " + Math.min(-4L, 9L));
        System.out.println("abs " + Math.abs(-5) + " " + Math.abs(-2147483648) + " " + Math.abs(-0.5));
        System.out.println("sqrt " + Math.sqrt(2) + " pow " + Math.pow(2, 10));
        System.out.println(Math.max(-0.0, 0.0) + " " + Math.min(-0.0, 0.0));
    }
}

class Other {
    static int VALUE = compute();

    static int compute() {
        System.out.println("Other initializing");
        return 42;
    }

    static void hello() {
        System.out.println("hello from Other");
    }
}
