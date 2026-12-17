import java.util.*;

public class CollectionsDemo {
    public static void main(String[] args) {
        List<String> names = new ArrayList<>();
        names.add("delta");
        names.add("alpha");
        names.add("charlie");
        names.add(1, "bravo");
        System.out.println(names + " " + names.size());
        System.out.println(names.get(2) + " " + names.indexOf("charlie") + " " + names.contains("echo"));
        names.sort(Comparator.naturalOrder());
        System.out.println(names);
        names.remove("alpha");
        names.remove(0);
        System.out.println(names);
        for (String name : names) System.out.print(name.toUpperCase() + ";");
        System.out.println();

        Map<String, Integer> counts = new HashMap<>();
        for (String word : "the quick brown fox jumps over the lazy dog the end".split(" ")) {
            counts.merge(word, 1, Integer::sum);
        }
        System.out.println(counts);
        System.out.println(counts.get("the") + " " + counts.get("cat") + " " + counts.getOrDefault("cat", 0));
        for (Map.Entry<String, Integer> entry : counts.entrySet()) {
            if (entry.getValue() > 1) System.out.println(entry.getKey() + " -> " + entry.getValue());
        }
        Map<Integer, String> numbers = new HashMap<>();
        for (int i = 0; i < 40; i += 3) numbers.put(i * 7, "n" + i);
        System.out.println(numbers);
        System.out.println(numbers.keySet());
        System.out.println(numbers.values());
        numbers.remove(21);
        System.out.println(numbers.containsKey(21) + " " + numbers.size());

        Map<String, List<Integer>> groups = new LinkedHashMap<>();
        for (int i = 0; i < 10; i++) groups.computeIfAbsent(i % 3 == 0 ? "three" : i % 2 == 0 ? "even" : "odd", k -> new ArrayList<>()).add(i);
        System.out.println(groups);

        Set<Integer> seen = new HashSet<>();
        for (int i = 0; i < 20; i++) seen.add((i * 37) % 23);
        System.out.println(seen + " " + seen.contains(14));
        Set<String> ordered = new LinkedHashSet<>(List.of("z", "y", "x", "y"));
        System.out.println(ordered);

        StringBuilder builder = new StringBuilder();
        builder.append("abc").append(1).append('x').append(2.5).append(true).insert(0, "[").append(']');
        System.out.println(builder + " " + builder.length() + " " + builder.reverse());
        System.out.println(String.join(", ", List.of("a", "b", "c")) + " " + String.join("-", "x", "y"));
        System.out.println(java.util.Objects.equals(null, null) + " " + java.util.Objects.hash(1, "a", null) + " " + java.util.Objects.requireNonNullElse(null, "fallback"));
        int[] values = { 5, 3, 9, 1, 7 };
        Arrays.sort(values);
        System.out.println(Arrays.toString(values) + " " + Arrays.binarySearch(values, 7));
        List<Integer> fixed = Arrays.asList(3, 1, 2);
        Collections.sort(fixed);
        System.out.println(fixed + " " + Collections.max(fixed) + " " + List.of(1, 2).equals(Arrays.asList(1, 2)));
        System.out.println(String.format("%5d|%-5s|%05.2f|%x|%,d|%s", 42, "ab", 3.14159, 255, 1234567, List.of(1)));
        System.out.printf("%.3f %b %c %%%n", 2.0 / 3, null, 'q');
        String text = "  Hello, World  ";
        System.out.println("[" + text.trim() + "] [" + text.strip() + "] " + text.indexOf("World") + " " + text.replace("l", "L") + " " + "a,b,,c,,".split(",").length);
        System.out.println(new String(new char[] { 'h', 'i' }) + " " + "abc".substring(1) + " " + "x".repeat(3) + " " + "Mississippi".lastIndexOf("ss"));
        Iterator<String> each = new ArrayList<>(List.of("a", "b", "c")).iterator();
        each.next();
        each.remove();
        try {
            List.of(1).add(2);
        } catch (UnsupportedOperationException e) {
            System.out.println("immutable " + e.getMessage());
        }
        try {
            new ArrayList<String>().get(0);
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        List<String> broken = new ArrayList<>(List.of("a", "b"));
        try {
            for (String s : broken) broken.add(s);
        } catch (ConcurrentModificationException e) {
            System.out.println("cme " + e);
        }
        Integer a = 127, b = 127, c = 128, d = 128;
        System.out.println(a.equals(b) + " " + c.equals(d));
    }
}
