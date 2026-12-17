import java.util.*;

public class Cloning {
    static class Point implements Cloneable {
        int x;
        String label;
        List<String> tags = new ArrayList<>();

        Point(int x, String label) {
            this.x = x;
            this.label = label;
        }

        @Override
        public Point clone() {
            try {
                return (Point) super.clone();
            } catch (CloneNotSupportedException e) {
                throw new AssertionError(e);
            }
        }
    }

    static class Plain {
        Object copy() throws CloneNotSupportedException {
            return clone();
        }
    }

    static class Base<V> {
        List<V> items;
    }

    static class Derived<W> extends Base<W> {
        void fill(List<W> given) {
            items = given;
        }
    }

    public static void main(String[] args) throws Exception {
        Point original = new Point(3, "a");
        original.tags.add("shared");
        Point copy = original.clone();
        copy.x = 4;
        copy.label = "b";
        copy.tags.add("both");
        System.out.println(original.x + original.label + original.tags + " " + copy.x + copy.label + copy.tags + " " + (copy != original) + " " + (copy.getClass() == Point.class));
        try {
            new Plain().copy();
        } catch (CloneNotSupportedException e) {
            System.out.println("refused " + e.getMessage());
        }
        TreeMap<String, Integer> tree = new TreeMap<>(Map.of("b", 2, "a", 1));
        @SuppressWarnings("unchecked")
        TreeMap<String, Integer> treeCopy = (TreeMap<String, Integer>) tree.clone();
        treeCopy.put("c", 3);
        System.out.println(tree + " " + treeCopy);
        Derived<String> derived = new Derived<>();
        derived.fill(List.of("x"));
        System.out.println(derived.items);
    }
}
