import java.util.ArrayList;
import java.util.Comparator;
import java.util.Iterator;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.function.Function;
import java.util.function.Supplier;

public class Patterns {
    sealed interface Shape permits Circle, Rect, Group {}

    record Point(int x, int y) {}

    record Circle(Point center, double radius) implements Shape {}

    record Rect(Point from, Point to) implements Shape {}

    record Group(List<Shape> shapes, String label) implements Shape {}

    enum Level { LOW, MID, HIGH }

    sealed interface Expr<T> {}

    record Literal<T>(T value) implements Expr<T> {}

    record Negate(Expr<Integer> inner) implements Expr<Integer> {}

    record IsZero(Expr<Integer> inner) implements Expr<Boolean> {}

    record Choose<T>(Expr<Boolean> test, Expr<T> yes, Expr<T> no) implements Expr<T> {}

    sealed static abstract class Animal {
        final String name;

        Animal(String name) {
            this.name = name;
        }
    }

    static final class Dog extends Animal {
        Dog(String name) {
            super(name);
        }
    }

    static non-sealed class Cat extends Animal {
        Cat(String name) {
            super(name);
        }
    }

    record Pair<A, B>(A first, B second) {
        static int created;

        Pair {
            created++;
        }
    }

    static double area(Shape shape) {
        return switch (shape) {
            case Circle(_, var radius) -> 3 * radius * radius;
            case Rect(Point(var x1, var y1), Point(int x2, int y2)) -> Math.abs((x2 - x1) * (y2 - y1));
            case Group(var shapes, _) -> {
                double total = 0;
                for (Shape each : shapes) total += area(each);
                yield total;
            }
        };
    }

    static int evaluate(Expr<Integer> expr) {
        return switch (expr) {
            case Literal<Integer>(var value) -> value;
            case Negate(var inner) -> -evaluate(inner);
            case Choose<Integer>(var test, var yes, var no) -> holds(test) ? evaluate(yes) : evaluate(no);
        };
    }

    static boolean holds(Expr<Boolean> expr) {
        return switch (expr) {
            case Literal<Boolean>(Boolean value) -> value;
            case IsZero(var inner) -> evaluate(inner) == 0;
            case Choose<Boolean>(var test, var yes, var no) -> holds(test) ? holds(yes) : holds(no);
        };
    }

    static String classify(Object value) {
        return switch (value) {
            case null -> "null!";
            case Integer i when i > 100 -> "big " + i;
            case Integer i -> "int " + i;
            case Long _ -> "a long";
            case String s when s.isEmpty() -> "empty";
            case String s -> s.length() > 3 ? "long text" : "text " + s;
            case int[] numbers when numbers.length > 1 -> "ints " + numbers[1];
            case Pair(Pair(var a, var b), String c) when a.equals(b) -> "nested equal " + a + c;
            case Pair(Pair(var a, _), var c) -> "nested " + a + "/" + c;
            case Pair(String a, Integer b) -> a.repeat(b);
            case Pair(var a, var b) -> "pair " + a + b;
            case Level.HIGH -> "top";
            case Level level -> level.name().toLowerCase();
            case List<?> list -> "list of " + list.size();
            default -> value.getClass().getSimpleName();
        };
    }

    static int rank(Level level) {
        return switch (level) {
            case LOW -> 1;
            case MID -> 2;
            case HIGH -> 3;
        };
    }

    static String sound(Animal animal) {
        return switch (animal) {
            case Dog dog -> dog.name + " woofs";
            case Cat cat -> cat.name + " meows";
        };
    }

    static String both(Pair<Level, Shape> pair) {
        return switch (pair) {
            case Pair<Level, Shape>(Level level, Circle circle) -> level + " circle " + circle.radius();
            case Pair<Level, Shape>(var level, Rect _) -> level + " rect";
            case Pair<Level, Shape>(var level, Group(var shapes, var label)) -> level + " " + label + shapes.size();
        };
    }

    static class Base {
        static {
            System.out.println("base init");
        }
    }

    static class Derived extends Base {
        static int count = 7;

        static {
            System.out.println("derived init");
        }
    }

    static <T> Function<T, T> identity() {
        return value -> value;
    }

    static <T> Iterator<T> once(T value) {
        return new Iterator<T>() {
            boolean done;

            public boolean hasNext() {
                return !done;
            }

            public T next() {
                done = true;
                return value;
            }
        };
    }

    static void closuresKeepTheirTypes() {
        List<Comparator<String>> orders = new ArrayList<>();
        orders.add(Comparator.comparing(String::length));
        orders.add(orders.get(0).reversed());
        System.out.println(orders.get(0).compare("a", "bb") + " " + orders.get(1).compare("a", "bb"));
        List<Function<String, String>> functions = new ArrayList<>();
        functions.add(identity());
        functions.add(Function.<String>identity().andThen(text -> text + "!"));
        for (Function<String, String> function : functions) System.out.print(function.apply("hi") + " ");
        List<Iterator<String>> iterators = new ArrayList<>();
        iterators.add(once("last"));
        System.out.println(iterators.get(0).next());
        Supplier<List<String>> maker = ArrayList::new;
        List<String> made = maker.get();
        made.add("made");
        System.out.println(made);
    }

    static void casts() {
        Object five = 5;
        int number = (int) five;
        long wide = (long) (Object) 8L + (long) Integer.valueOf(3);
        System.out.println(number + " " + wide + " " + (Object) 7 + " " + (char) (Object) 'c');
        try {
            System.out.println((int) (Object) "five");
        } catch (ClassCastException problem) {
            System.out.println("not an int");
        }
        Integer missing = number > 9 ? 1 : null;
        Integer picked = switch (number) {
            case 5 -> null;
            default -> 4;
        };
        Shape either = number > 3 ? new Circle(new Point(0, 0), 1) : new Rect(new Point(0, 0), new Point(1, 1));
        System.out.println(missing + " " + picked + " " + either);
    }

    static void optionals() {
        Optional<String> name = Optional.of("ada");
        Optional<String> none = Optional.empty();
        System.out.println(name.map(String::length) + " " + none.map(String::length) + " " + name.filter(text -> text.length() > 5));
        System.out.println(none.orElse("nobody") + " " + name.orElseGet(() -> "nobody") + " " + none.or(() -> Optional.of("backup")).get());
        System.out.println(name.equals(Optional.of("ada")) + " " + name.hashCode() + " " + none.hashCode() + " " + Optional.ofNullable(null).isEmpty());
        name.ifPresentOrElse(text -> System.out.println("has " + text), () -> System.out.println("has none"));
        none.ifPresentOrElse(text -> System.out.println("has " + text), () -> System.out.println("has none"));
        try {
            none.orElseThrow();
        } catch (java.util.NoSuchElementException problem) {
            System.out.println(problem.getMessage());
        }
        try {
            none.orElseThrow(() -> new IllegalStateException("custom"));
        } catch (IllegalStateException problem) {
            System.out.println(problem.getMessage());
        }
    }

    static void copy(Object from, int at, Object to, int target, int count) {
        try {
            System.arraycopy(from, at, to, target, count);
            System.out.println("copied");
        } catch (ArrayIndexOutOfBoundsException | ArrayStoreException | NullPointerException problem) {
            System.out.println(problem.getClass().getSimpleName() + " " + (problem instanceof NullPointerException ? "" : problem.getMessage()));
        }
    }

    static void arrays() {
        int[] numbers = { 1, 2, 3, 4, 5 };
        System.arraycopy(numbers, 0, numbers, 1, 4);
        System.out.println(java.util.Arrays.toString(numbers));
        Object[] mixed = { "a", 1, "c" };
        String[] texts = new String[3];
        copy(mixed, 0, texts, 0, 3);
        System.out.println(java.util.Arrays.toString(texts));
        copy(numbers, 3, numbers, 0, 4);
        copy(numbers, -1, numbers, 0, 1);
        copy(numbers, 0, numbers, 4, 2);
        copy(numbers, 0, numbers, 0, -1);
        copy(numbers, 0, new long[5], 0, 1);
        copy(texts, 2, texts, 2, 2);
        copy("text", 0, numbers, 0, 1);
        copy(null, 0, numbers, 0, 1);
        for (double value : new double[] { 0.5, 1.5, 2.5, -0.5, -2.5, -0.0, 1e300, Double.NaN, 3.2 }) System.out.print(Math.rint(value) + " ");
        System.out.println();
    }

    public static void main(String[] args) {
        Shape circle = new Circle(new Point(1, 2), 2);
        Shape rect = new Rect(new Point(0, 0), new Point(3, -4));
        Shape group = new Group(List.of(circle, rect), "g");
        System.out.println(area(circle) + " " + area(rect) + " " + area(group));
        Expr<Integer> program = new Choose<>(new IsZero(new Literal<>(0)), new Negate(new Literal<>(5)), new Literal<>(9));
        System.out.println(evaluate(program) + " " + holds(new IsZero(program)));
        Object[] values = {
            null, 500, 5, 5L, "", "abc", "abcdef", new int[] { 1, 2 }, new int[0], new Pair<>(new Pair<>(1, 1), "!"), new Pair<>(new Pair<>(1, 2), 3),
            new Pair<>("ab", 3), new Pair<>(1, null), Level.HIGH, Level.LOW, List.of(1, 2), new Point(1, 2)
        };
        for (Object value : values) System.out.println(classify(value));
        for (Level level : Level.values()) System.out.print(rank(level));
        System.out.println(" " + sound(new Dog("rex")) + ", " + sound(new Cat("tom")));
        System.out.println(both(new Pair<>(Level.LOW, circle)) + ", " + both(new Pair<>(Level.MID, rect)) + ", " + both(new Pair<>(Level.HIGH, group)));
        Object nested = new Pair<>(new Pair<>("x", 2), new Circle(new Point(8, 9), 1));
        if (nested instanceof Pair<?, ?>(Pair<?, ?>(String text, var count), Circle(Point(var x, var y), _)) && x < y) System.out.println(text + count + x + y);
        if (!(nested instanceof Pair<?, ?>(Integer _, _))) System.out.println("first isn't an int");
        Pair<Integer, String> pair = new Pair<>(1, "one");
        System.out.println(pair.equals(new Pair<>(1, "one")) + " " + pair.equals(new Pair<>(1, "two")) + " " + pair.hashCode() + " " + pair + " " + Pair.created);
        System.out.println(new Derived() instanceof Base ? Derived.count : 0);
        closuresKeepTheirTypes();
        casts();
        optionals();
        arrays();
        System.out.println(Objects.equals(pair, null));
    }
}
