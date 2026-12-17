import java.util.*;
import java.util.function.*;

public class TargetTyping {
    public static void main(String[] args) {
        Comparator<Integer> a = Comparator.reverseOrder();
        Comparator<String> b = Comparator.comparing(String::length);
        var c = Comparator.comparing(String::length);
        TreeSet<Integer> d = new TreeSet<>(Comparator.reverseOrder());
        List<String> e = new ArrayList<>(Collections.emptyList());
        Function<String, Integer> f = String::length;
        System.out.println(a.compare(1, 2) + " " + b.compare("a", "bb") + " " + c.compare("aa", "b") + " " + d + e + f.apply("abc"));
    }
}
