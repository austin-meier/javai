public class Switches {
    static final int ONE = 1;
    static final int TWO = ONE + 1;
    static final String GREETING = "hello";

    static String classic(int value) {
        String result = "";
        switch (value) {
            case ONE:
                result += "one ";
            case TWO:
                result += "two ";
                break;
            case 3:
            case 4:
                result += "three-or-four ";
                break;
            default:
                result += "other ";
        }
        return result;
    }

    static int arrow(char c) {
        return switch (c) {
            case 'a', 'e', 'i', 'o', 'u' -> 1;
            case ' ' -> 0;
            default -> {
                int code = c;
                yield code > 'm' ? 3 : 2;
            }
        };
    }

    static String strings(String word) {
        switch (word) {
            case GREETING -> {
                return "greeting";
            }
            case "bye", "later" -> {
                return "farewell";
            }
            default -> {
                return "unknown " + word;
            }
        }
    }

    static class Box {
        final int value;

        Box(int value) {
            this.value = value;
        }
    }

    static String patterns(Object value) {
        return switch (value) {
            case null -> "null!";
            case Box box -> "box of " + box.value;
            case String s when s.length() > 3 -> "long string " + s;
            case String s -> "short string " + s;
            case int[] array -> "int array of " + array.length;
            default -> "object";
        };
    }

    public static void main(String[] args) {
        for (int i = 0; i <= 5; i++) System.out.println(i + ": " + classic(i));
        int score = 0;
        String text = "java is fun";
        for (int i = 0; i < text.length(); i++) score += arrow(text.charAt(i));
        System.out.println("score " + score);
        System.out.println(strings("hello") + " " + strings("later") + " " + strings("what"));
        System.out.println(patterns(null) + " | " +  patterns(new Box(7)) + " | " + patterns("hi") + " | " + patterns("hello there") + " | " + patterns(new int[3]) + " | " + patterns(new Object()));
        int day = 3;
        String name = switch (day) {
            case 1, 7 -> "weekend";
            case 2, 3, 4, 5, 6 -> {
                String prefix = "week";
                yield prefix + "day";
            }
            default -> "invalid";
        };
        System.out.println(name);
        int fallthrough = 0;
        switch (2) {
            case 1:
                fallthrough += 1;
            case 2:
                fallthrough += 2;
            case 3:
                fallthrough += 3;
        }
        System.out.println("fallthrough " + fallthrough);
        long big = switch ((byte) 2) {
            case 1 -> 10L;
            case 2 -> 20;
            default -> 0;
        };
        System.out.println(big);
        loop:
        for (int i = 0; i < 10; i++) {
            switch (i % 3) {
                case 0:
                    continue;
                case 1:
                    if (i > 5) break loop;
                    break;
            }
            System.out.print(i + " ");
        }
        System.out.println();
    }
}
