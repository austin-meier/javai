import java.util.function.Function;
import java.util.function.Supplier;

public class NestedClasses {
    static final Function<Integer, Integer> SQUARE = x -> x * x;
    final Supplier<String> greeting = () -> "hi " + label();

    String label() {
        return "edge";
    }

    static class Holder<T> {
        T value;

        Holder(T value) {
            this.value = value;
        }

        class View {
            T peek() {
                return value;
            }
        }
    }

    class Base {
        String who() {
            return "base of " + label();
        }
    }

    class Derived extends Base {
        String who() {
            return "derived/" + super.who();
        }
    }

    static <T> Supplier<String> describe(T item, int times) {
        class Repeater {
            String run() {
                String result = "";
                for (int i = 0; i < times; i++) result = result + item;
                return result;
            }
        }
        return () -> new Repeater().run();
    }

    public static void main(String[] args) {
        System.out.println(SQUARE.apply(9));
        NestedClasses edge = new NestedClasses();
        System.out.println(edge.greeting.get());
        Holder<String> holder = new Holder<>("held");
        Holder<String>.View view = holder.new View();
        System.out.println(view.peek().length());
        System.out.println(edge.new Derived().who());
        System.out.println(describe("ab", 3).get());

        Supplier<?>[] suppliers = new Supplier<?>[3];
        int index = 0;
        for (String word : new String[] {"x", "y", "z"}) {
            suppliers[index++] = () -> word + word;
        }
        for (Supplier<?> supplier : suppliers) System.out.println(supplier.get());

        int seed = 7;
        class First {
            int value() {
                return seed;
            }
        }
        String tag = "#";
        class Second extends First {
            String show() {
                return tag + value();
            }
        }
        System.out.println(new Second().show());

        Object anonymous = new Object() {
            int count;

            {
                count = seed * 2;
            }

            public String toString() {
                return "anon " + count;
            }
        };
        System.out.println(anonymous);
        System.out.println(anonymous.getClass().getName());
    }
}
