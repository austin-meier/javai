public class Strings {
    static String greet(String name) {
        return "Hello, " + name + "!";
    }

    public static void main(String[] args) {
        System.out.println(greet("javai"));
        String s = "abc";
        System.out.println(s.length());
        System.out.println(s.charAt(1));
        System.out.println(s.isEmpty());
        System.out.println("".isEmpty());
        System.out.println(s.equals("abc"));
        System.out.println(s.equals("abd"));
        System.out.println(s.equals(null));
        System.out.println("x" + 1 + 2);
        System.out.println(1 + 2 + "x");
        System.out.println('a' + 'b' + "c");
        System.out.println("c" + 'a' + 'b');
        System.out.println("long " + 10000000000L + " float " + 1.5f + " double " + 2.5 + " bool " + true);
        System.out.println("char " + 'z' + " byte " + (byte) -1);
        String nothing = null;
        System.out.println("null? " + nothing);
        System.out.println(nothing + "!");
        String built = "";
        for (int i = 0; i < 5; i++) {
            built += i;
        }
        System.out.println(built);
        String grow = "a";
        grow += 'b';
        grow += 1.0;
        grow += null;
        System.out.println(grow);
        System.out.println("tab\there \"quoted\" back\\slash");
        System.out.println("unicode: caf\u00e9 \u2603");
        System.out.println("emoji: \uD83D\uDE00");
        System.out.println("café ☃ 😀");
        String block = """
            Dear reader,
              indented line
            trailing\s
            done""";
        System.out.println(block);
        String withNewline = """
            one
            two
            """;
        System.out.print(withNewline);
        System.out.println("abc" == "abc");
        int count = 0;
        String word = "mississippi";
        for (int i = 0; i < word.length(); i++) {
            if (word.charAt(i) == 's') {
                count++;
            }
        }
        System.out.println("s count: " + count);
        System.out.print('x');
        System.out.print(1);
        System.out.print(2L);
        System.out.print(3.0);
        System.out.print(true);
        System.out.println();
    }
}
