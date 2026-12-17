import java.util.Iterator;

public class Generics {
    interface Shape {
        double area();
    }

    record Circle(double r) implements Shape {
        public double area() {
            return 3 * r * r;
        }
    }

    record Square(double side) implements Shape {
        public double area() {
            return side * side;
        }
    }

    interface Mapper<A, B> {
        B apply(A value);
    }

    static class Length implements Mapper<String, Integer> {
        public Integer apply(String value) {
            return value.length();
        }
    }

    static class Box<T> {
        private T value;

        Box(T value) {
            this.value = value;
        }

        T get() {
            return value;
        }

        void set(T value) {
            this.value = value;
        }

        <R> Box<R> map(Mapper<? super T, ? extends R> mapper) {
            return new Box<>(mapper.apply(value));
        }

        public String toString() {
            return "Box(" + value + ")";
        }
    }

    static class Pair<A, B> {
        final A first;
        final B second;

        Pair(A first, B second) {
            this.first = first;
            this.second = second;
        }

        Pair<B, A> swap() {
            return new Pair<>(second, first);
        }

        public String toString() {
            return "(" + first + ", " + second + ")";
        }
    }

    abstract static class Handler<T> {
        abstract String handle(T value);

        String run(T value) {
            return "[" + handle(value) + "]";
        }
    }

    static class Doubler extends Handler<Integer> {
        String handle(Integer value) {
            return "doubled " + value * 2;
        }
    }

    static class Node<T> {
        final T value;
        final Node<T> next;

        Node(T value, Node<T> next) {
            this.value = value;
            this.next = next;
        }
    }

    static class NodeIterator<T> implements Iterator<T> {
        private Node<T> current;

        NodeIterator(Node<T> first) {
            this.current = first;
        }

        public boolean hasNext() {
            return current != null;
        }

        public T next() {
            T value = current.value;
            current = current.next;
            return value;
        }
    }

    static class Stack<T> implements Iterable<T> {
        private Node<T> top;

        void push(T item) {
            top = new Node<>(item, top);
        }

        public Iterator<T> iterator() {
            return new NodeIterator<>(top);
        }
    }

    static <T extends Comparable<T>> T max(T a, T b) {
        return a.compareTo(b) >= 0 ? a : b;
    }

    static <T> T firstNonNull(T a, T b) {
        return a != null ? a : b;
    }

    static <T> Pair<T, T> twin(T value) {
        return new Pair<>(value, value);
    }

    static double area(Box<? extends Shape> box) {
        return box.get().area();
    }

    static void fill(Box<? super Integer> box) {
        box.set(42);
    }

    static <T extends Comparable<T>> T largest(Iterable<T> items) {
        T best = null;
        for (T item : items) {
            if (best == null || item.compareTo(best) > 0) best = item;
        }
        return best;
    }

    static int sum(Iterable<Integer> numbers) {
        int total = 0;
        for (int n : numbers) total = total + n;
        return total;
    }

    public static void main(String[] args) {
        Box<String> word = new Box<>("hi");
        System.out.println(word.get().length());
        word.set("hello");
        System.out.println(word);

        Box<Integer> length = word.map(new Length());
        int unboxed = length.get();
        System.out.println(unboxed + 1);
        System.out.println(length.get() * 10);

        Pair<String, Integer> pair = new Pair<>("a", 1);
        System.out.println(pair.swap());
        System.out.println(pair.swap().first + 1);

        System.out.println(max("apple", "banana"));
        System.out.println(max(3, 7));
        System.out.println(max(2.5, 1.5));
        System.out.println(max('x', 'q'));
        System.out.println(firstNonNull(null, "fallback"));
        System.out.println(Generics.<String>firstNonNull(null, null));
        System.out.println(twin(5));

        System.out.println(area(new Box<>(new Circle(1))));
        System.out.println(area(new Box<Shape>(new Square(3))));

        Box<Number> number = new Box<>(1);
        fill(number);
        System.out.println(number);
        Box<Object> anything = new Box<>("x");
        fill(anything);
        System.out.println(anything.get());

        Handler<Integer> handler = new Doubler();
        System.out.println(handler.run(21));

        Stack<String> stack = new Stack<>();
        stack.push("one");
        stack.push("two");
        stack.push("three");
        for (String item : stack) System.out.println(item);
        System.out.println(largest(stack));

        Stack<Integer> numbers = new Stack<>();
        for (int i = 1; i <= 10; i++) numbers.push(i);
        System.out.println(sum(numbers));
        System.out.println(largest(numbers));

        Integer a = 1000;
        Integer b = 1000;
        System.out.println(a.equals(b));
        System.out.println(a + b);
        System.out.println(a < b);
        System.out.println(a.compareTo(2000));
        Long big = 5L;
        double mixed = big + 0.5;
        System.out.println(mixed);
        Character letter = 'z';
        System.out.println(letter);
        Boolean flag = true;
        if (flag) System.out.println("flag " + !flag);
        Object boxed = 3;
        System.out.println(boxed instanceof Integer i ? i + 1 : -1);
        System.out.println(Integer.parseInt("-123") + Integer.MAX_VALUE);
        System.out.println(Double.compare(0.0, -0.0) + " " + Double.valueOf(Double.NaN).equals(Double.NaN));
        Comparable<String> comparable = "b";
        System.out.println(comparable.compareTo("a"));
        Mapper<String, Integer> mapper = new Length();
        System.out.println(mapper.apply("four"));
    }
}
