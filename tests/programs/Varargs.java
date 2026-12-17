import java.util.function.Function;

public class Varargs {
    static int sum(int... values) {
        int total = 0;
        for (int value : values) total += value;
        return total;
    }

    static String join(String separator, Object... parts) {
        String result = "";
        for (int i = 0; i < parts.length; i++) {
            if (i > 0) result += separator;
            result += parts[i];
        }
        return result;
    }

    @SafeVarargs
    static <T> T[] arrayOf(T... items) {
        return items;
    }

    static String pick(int value) { return "fixed"; }
    static String pick(int... values) { return "variable"; }

    static class Base {
        final String text;
        Base(String... words) { text = join("+", (Object[]) words); }
    }

    public static void main(String[] args) {
        System.out.println(sum());
        System.out.println(sum(1));
        System.out.println(sum(1, 2, 3));
        System.out.println(sum(new int[] { 4, 5 }));
        System.out.println(join(", ", "a", 1, 'c', 2.5));
        String[] strings = arrayOf("x", "y");
        System.out.println(strings.length + strings[1]);
        System.out.println(pick(1));
        System.out.println(pick(1, 2));
        System.out.println(new Base("p", "q").text);
        Base anonymous = new Base("r", "s", "t") {};
        System.out.println(anonymous.text);
        Function<String, Integer> length = String::length;
        System.out.println(length.apply("four"));
    }
}
