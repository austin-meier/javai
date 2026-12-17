import static java.lang.Math.*;
import static java.util.Objects.requireNonNull;
import java.util.Map.Entry;
import java.util.*;

public class StaticImports {
    public static void main(String[] args) {
        System.out.println(max(3, 7) + " " + abs(-2.5) + " " + PI);
        System.out.println(requireNonNull("ok"));
        Map<String, Integer> map = new LinkedHashMap<>();
        map.put("a", 1);
        for (Entry<String, Integer> entry : map.entrySet()) System.out.println(entry.getKey() + entry.getValue());
        AbstractMap.SimpleEntry<String, Integer> pair = new AbstractMap.SimpleEntry<>("k", 2);
        System.out.println(pair);
    }
}
