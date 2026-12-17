import java.util.Comparator;
import java.util.function.BiFunction;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.IntBinaryOperator;
import java.util.function.IntFunction;
import java.util.function.Predicate;
import java.util.function.Supplier;
import java.util.function.UnaryOperator;

public class Closures {
    private final String name;
    private int counter;

    Closures(String name) {
        this.name = name;
    }

    String shout(String text) {
        return text.toUpperCase() + "!";
    }

    class Greeter {
        private final String greeting;

        Greeter(String greeting) {
            this.greeting = greeting;
        }

        String greet(String who) {
            counter++;
            return greeting + ", " + who + " from " + name + " (" + counter + ")";
        }

        Closures owner() {
            return Closures.this;
        }

        class Echo {
            String echo() {
                return greeting + " " + name + " " + shout("echo");
            }
        }
    }

    abstract static class Shape {
        private final String label;

        Shape(String label) {
            this.label = label;
        }

        abstract double area();

        public String toString() {
            return label + " " + area();
        }
    }

    interface Visitor<R> {
        R visitNumber(int value);

        R visitAdd(Node left, Node right);
    }

    interface Node {
        <R> R accept(Visitor<R> visitor);
    }

    static Node number(int value) {
        return new Node() {
            public <R> R accept(Visitor<R> visitor) {
                return visitor.visitNumber(value);
            }
        };
    }

    static Node add(Node left, Node right) {
        return new Node() {
            public <R> R accept(Visitor<R> visitor) {
                return visitor.visitAdd(left, right);
            }
        };
    }

    record Person(String name, int age) {
    }

    static int twice(int value) {
        return value * 2;
    }

    static <T, R> R applyTo(T value, Function<T, R> function) {
        return function.apply(value);
    }

    static <T> int count(T[] items, Predicate<T> predicate) {
        int total = 0;
        for (T item : items) {
            if (predicate.test(item)) total++;
        }
        return total;
    }

    static Supplier<Integer> counterFrom(int start) {
        int[] state = {start};
        return () -> state[0]++;
    }

    Runnable announcer(String message) {
        return () -> System.out.println(name + " says " + message + " " + shout("hey") + " " + this.counter);
    }

    public static void main(String[] args) {
        Closures outer = new Closures("outer");
        Closures.Greeter greeter = outer.new Greeter("Hello");
        System.out.println(greeter.greet("Ada"));
        System.out.println(greeter.greet("Grace"));
        System.out.println(greeter.owner().name);
        Closures.Greeter.Echo echo = greeter.new Echo();
        System.out.println(echo.echo());

        int base = 10;
        String suffix = "!";
        class Adder {
            private final int extra;

            Adder(int extra) {
                this.extra = extra;
            }

            int add(int value) {
                return base + extra + value;
            }

            Adder bigger() {
                return new Adder(extra * 2);
            }

            String describe() {
                return "adds " + (base + extra) + suffix;
            }
        }
        Adder adder = new Adder(5);
        System.out.println(adder.add(1));
        System.out.println(adder.bigger().add(1));
        System.out.println(adder.bigger().describe());

        Shape square = new Shape("square") {
            double area() {
                return base * base;
            }
        };
        System.out.println(square);

        Comparator<String> byLength = new Comparator<String>() {
            public int compare(String a, String b) {
                return a.length() - b.length();
            }
        };
        System.out.println(byLength.compare("abc", "de"));

        Node expression = add(number(1), add(number(2), number(3)));
        int sum = expression.accept(new Visitor<Integer>() {
            public Integer visitNumber(int value) {
                return value;
            }

            public Integer visitAdd(Node left, Node right) {
                return left.accept(this) + right.accept(this);
            }
        });
        String printed = expression.accept(new Visitor<String>() {
            public String visitNumber(int value) {
                return String.valueOf(value);
            }

            public String visitAdd(Node left, Node right) {
                return "(" + left.accept(this) + " + " + right.accept(this) + ")";
            }
        });
        System.out.println(printed + " = " + sum);

        Function<Integer, Integer> plusBase = value -> value + base;
        System.out.println(plusBase.apply(5));
        Function<Integer, String> describe = plusBase.andThen(value -> "got " + value);
        System.out.println(describe.apply(1));
        BiFunction<String, Integer, String> repeat = (text, times) -> {
            String result = "";
            for (int i = 0; i < times; i++) result = result + text;
            return result;
        };
        System.out.println(repeat.apply("ab", 3));
        UnaryOperator<String> exclaim = text -> text + suffix;
        System.out.println(exclaim.apply("wow"));
        IntBinaryOperator multiply = (a, b) -> a * b;
        System.out.println(multiply.applyAsInt(6, 7));

        Supplier<Integer> next = counterFrom(100);
        next.get();
        System.out.println(next.get());

        Predicate<String> isEmpty = String::isEmpty;
        Predicate<String> hasText = isEmpty.negate();
        String[] words = {"a", "", "bc", "", "def"};
        System.out.println(count(words, hasText));
        System.out.println(count(words, word -> word.length() > 1));

        Function<Integer, Integer> doubler = Closures::twice;
        System.out.println(doubler.apply(21));
        Function<String, String> shouter = outer::shout;
        System.out.println(shouter.apply("quiet"));
        Function<String, Closures> maker = Closures::new;
        System.out.println(maker.apply("made").name);
        IntFunction<String[]> arrays = String[]::new;
        System.out.println(arrays.apply(4).length);
        System.out.println(applyTo("inference", String::length));
        Integer squared = applyTo(7, value -> value * value);
        System.out.println(squared);

        Consumer<String> printer = System.out::println;
        printer.andThen(text -> System.out.println(text.length())).accept("consumed");

        outer.counter = 41;
        outer.announcer("hi").run();

        Person[] people = {new Person("Linus", 54), new Person("Ada", 36), new Person("Grace", 85)};
        Comparator<Person> byAge = Comparator.comparingInt(Person::age);
        Comparator<Person> byName = Comparator.comparing(Person::name);
        System.out.println(byAge.compare(people[0], people[1]) > 0);
        System.out.println(byName.compare(people[0], people[1]) > 0);
        System.out.println(byName.reversed().compare(people[0], people[1]) > 0);
        Person oldest = people[0];
        for (Person person : people) {
            if (byAge.compare(person, oldest) > 0) oldest = person;
        }
        System.out.println(oldest);

        Runnable nested = () -> {
            Supplier<String> inner = () -> outer.name + suffix + base;
            System.out.println(inner.get());
        };
        nested.run();
        System.out.println(Function.<String>identity().apply("same"));
    }
}
