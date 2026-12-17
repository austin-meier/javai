import java.util.function.Supplier;

public class Reified {
    static class Box<T> {
        final T value;

        Box(T value) {
            this.value = value;
        }

        @SuppressWarnings("unchecked")
        T coerce(Object other) {
            return (T) other;
        }
    }

    static class Named extends Box<String> {
        Named(String value) {
            super(value);
        }
    }

    static <T> T first(T[] items) {
        return items[0];
    }

    static <T> Box<T> wrap(T value) {
        return new Box<>(value);
    }

    static <T> Supplier<Box<T>> later(T value) {
        return () -> wrap(value);
    }

    public static void main(String[] args) {
        Box<String> box = new Box<>("x");
        System.out.println(box.getClass().getName());
        System.out.println(box.getClass() == Box.class);
        System.out.println(String.class.getName());
        System.out.println(Box.class.getSimpleName());
        System.out.println(new String[0].getClass().getName());
        System.out.println(new int[0].getClass().getName());
        System.out.println(box.coerce("ok").length());
        Object object = box;
        System.out.println(object instanceof Box<?>);
        String[] words = {"a", "b"};
        System.out.println(first(words));
        Box<Box<Integer>> nested = wrap(wrap(5));
        System.out.println(nested.value.value + 1);
        System.out.println(later("deferred").get().value);
        Box<String> named = new Named("named");
        System.out.println(named.coerce("fine"));
        System.out.println(named instanceof Named);
    }
}
