import java.util.*;

public class Boxing {
    record Sample(double x, float y, long z, boolean flag, char c, String name) {}

    static Integer total = 0;
    Integer count = 10;

    public static void main(String[] args) {
        Integer i = 5;
        Integer old = i++;
        System.out.println(old + " " + i + " " + (++i) + " " + i--);
        i += 10;
        i -= 3;
        i *= 2;
        i <<= 1;
        System.out.println(i);
        Long big = 1L;
        big += 41;
        Double d = 1.5;
        d++;
        d /= 2;
        Character ch = 'a';
        ch++;
        Short sh = 7;
        sh++;
        System.out.println(big + " " + d + " " + ch + " " + sh);
        total += 3;
        Boxing box = new Boxing();
        box.count++;
        box.count += 5;
        Integer[] cells = { 1, 2, 3 };
        cells[1] += 40;
        cells[2]++;
        System.out.println(total + " " + box.count + " " + Arrays.toString(cells));
        Map<String, Integer> map = new HashMap<>();
        map.put("k", 1);
        Integer value = map.get("k");
        value++;
        System.out.println(value);
        Integer code = 2;
        switch (code) {
            case 1 -> System.out.println("one");
            case 2 -> System.out.println("two");
            default -> System.out.println("other");
        }
        Character letter = 'b';
        String kind = switch (letter) {
            case 'a', 'e' -> "vowel";
            default -> "consonant";
        };
        System.out.println(kind);
        System.out.println(new Sample(1.5, 2.25f, 99L, true, 'x', "n").hashCode() + " " + new Sample(-0.0, Float.NaN, -1L, false, 'y', null).hashCode());
        Integer missing = null;
        try {
            missing++;
        } catch (NullPointerException e) {
            System.out.println("npe");
        }
    }
}
