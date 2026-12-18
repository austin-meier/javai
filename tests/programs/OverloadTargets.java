import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.Callable;

public class OverloadTargets {
    interface Queue<E> {
        E first();
    }

    static class Base<E> implements Queue<E> {
        public E first() {
            return null;
        }
    }

    static class Leaf<E> extends Base<E> {}

    static class Holder<V> {
        final String how;

        Holder(Queue<List<V>> queue, String how) {
            this.how = how;
        }

        Holder() {
            this(new Leaf<>(), "diamond through this()");
        }

        Holder(Runnable task) {
            this(new Leaf<>(), "runnable");
            task.run();
        }
    }

    static String pick(Queue<String> queue, int x) {
        return "int";
    }

    static String pick(Queue<String> queue, String x) {
        return "string";
    }

    static String run(Runnable task) {
        task.run();
        return "Runnable";
    }

    static <T> String run(Callable<T> task) throws Exception {
        return "Callable " + task.call();
    }

    static int counter;

    public static void main(String[] args) throws Exception {
        System.out.println(pick(new Leaf<>(), 1) + " " + pick(new Leaf<>(), "s"));
        System.out.println(new Holder<String>().how + " " + new Holder<String>(() -> System.out.println("ran")).how);

        System.out.println(run(() -> System.out.println("void call")));
        System.out.println(run(() -> "value"));
        System.out.println(run(() -> counter++));
        System.out.println(run(() -> {
            counter++;
        }));
        System.out.println(run(() -> {
            return counter;
        }));
        try {
            run(() -> {
                throw new IllegalStateException("thrown from the Callable");
            });
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage());
        }
        System.out.println(run(() -> new ArrayList<String>()));

        int[] numbers = {3, 1, 2};
        int[] copy = numbers.clone();
        Arrays.sort(copy);
        String[] words = {"b", "a"};
        String[] wordsCopy = words.clone();
        wordsCopy[0] = "z";
        int[][] grid = {{1}, {2}};
        int[][] gridCopy = grid.clone();
        gridCopy[0][0] = 9;
        System.out.println(Arrays.toString(numbers) + " " + Arrays.toString(copy) + " " + Arrays.toString(words) + " " + Arrays.toString(wordsCopy) + " " + grid[0][0] + " " + (grid[0] == gridCopy[0]) + " " + (grid == gridCopy));
    }
}
