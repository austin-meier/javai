import java.util.ArrayList;
import java.util.List;
import java.util.TreeMap;

public class ThreadLocals {
    static final ThreadLocal<StringBuilder> buffer = ThreadLocal.withInitial(StringBuilder::new);
    static final ThreadLocal<Integer> plain = new ThreadLocal<>();
    static int created;
    static final ThreadLocal<String> counted = new ThreadLocal<>() {
        protected String initialValue() {
            return "made " + ++created;
        }
    };

    public static void main(String[] args) throws Exception {
        System.out.println(plain.get() + " " + counted.get() + " " + counted.get());
        plain.set(7);
        System.out.println(plain.get());
        plain.remove();
        System.out.println(plain.get());
        counted.remove();
        System.out.println(counted.get());

        TreeMap<String, String> results = new TreeMap<>();
        List<Thread> threads = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
            int index = i;
            threads.add(Thread.ofPlatform().name("t" + i).start(() -> {
                for (int k = 0; k <= index; k++) {
                    buffer.get().append(k);
                    Thread.yield();
                }
                plain.set(index * 100);
                synchronized (results) {
                    results.put(Thread.currentThread().getName(), buffer.get() + " " + plain.get());
                }
            }));
        }
        for (Thread thread : threads) thread.join();
        System.out.println(results + " main still has \"" + buffer.get() + "\" and " + plain.get());
    }
}
