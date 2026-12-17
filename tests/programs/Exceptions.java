public class Exceptions {
    static class InsufficientFunds extends Exception {
        final int shortBy;

        InsufficientFunds(int shortBy) {
            super("short by " + shortBy);
            this.shortBy = shortBy;
        }
    }

    static class Account {
        private int balance;

        Account(int balance) {
            this.balance = balance;
        }

        void withdraw(int amount) throws InsufficientFunds {
            if (amount > balance) throw new InsufficientFunds(amount - balance);
            balance -= amount;
        }
    }

    static int depth = 0;

    static int recurse(int n) {
        depth++;
        return recurse(n + 1) + 1;
    }

    static String tryFinally(int mode) {
        String log = "";
        try {
            log += "try ";
            if (mode == 1) return log + "returned";
            if (mode == 2) throw new IllegalStateException("boom");
            log += "end ";
        } catch (IllegalStateException e) {
            log += "caught " + e.getMessage() + " ";
        } finally {
            log += "finally";
        }
        return log;
    }

    static int finallyOverrides() {
        int x = 1;
        try {
            return x;
        } finally {
            x = 2;
        }
    }

    public static void main(String[] args) {
        Account account = new Account(50);
        try {
            account.withdraw(30);
            System.out.println("withdrew 30");
            account.withdraw(30);
            System.out.println("unreachable");
        } catch (InsufficientFunds e) {
            System.out.println("failed: " + e.getMessage() + " (" + e.shortBy + ")");
            System.out.println(e);
        }

        try {
            int[] values = new int[2];
            values[5] = 1;
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("index: " + e.getMessage());
        }

        try {
            Object text = "string";
            Account bad = (Account) text;
            System.out.println(bad);
        } catch (ClassCastException e) {
            System.out.println("cast failed");
        }

        try {
            String nothing = null;
            nothing.length();
        } catch (NullPointerException e) {
            System.out.println("npe caught");
        }

        try {
            System.out.println(10 / (args.length));
        } catch (ArithmeticException | IllegalStateException e) {
            System.out.println("multi: " + e.getMessage());
        }

        try {
            recurse(0);
        } catch (StackOverflowError e) {
            System.out.println("stack overflow after deep recursion: " + (depth > 1000));
        }

        System.out.println(tryFinally(0));
        System.out.println(tryFinally(1));
        System.out.println(tryFinally(2));
        System.out.println("finally overrides? " + finallyOverrides());

        outer:
        for (int i = 0; i < 3; i++) {
            try {
                if (i == 1) continue;
                if (i == 2) break outer;
                System.out.println("loop body " + i);
            } finally {
                System.out.println("loop finally " + i);
            }
        }

        try {
            try {
                throw new RuntimeException("inner");
            } finally {
                System.out.println("inner finally");
            }
        } catch (RuntimeException e) {
            System.out.println("outer caught " + e.getMessage());
        }

        RuntimeException wrapped = new RuntimeException("wrapper", new IllegalArgumentException("root cause"));
        System.out.println(wrapped.getCause().getMessage());
        System.out.println(new IllegalArgumentException(new ArithmeticException("x")).getMessage());

        try {
            throw new UnsupportedOperationException();
        } catch (RuntimeException e) {
            System.out.println("message is " + e.getMessage() + ", class " + e.getClass().getSimpleName());
        }
        System.out.println("done");
    }
}
