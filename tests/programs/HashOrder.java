import java.util.*;

public class HashOrder {
    static long seed = 12345;

    static int next(int bound) {
        seed = (seed * 6364136223846793005L + 1442695040888963407L);
        return (int) ((seed >>> 33) % bound);
    }

    record Point(int x, int y) {}

    static final class Collide {
        final int id;
        Collide(int id) { this.id = id; }
        public int hashCode() { return id % 3; }
        public boolean equals(Object o) { return o instanceof Collide c && c.id == id; }
        public String toString() { return "c" + id; }
    }

    public static void main(String[] args) {
        Map<Integer, Integer> map = new HashMap<>();
        for (int round = 0; round < 2000; round++) {
            int key = next(500) - 100;
            switch (next(6)) {
                case 0, 1, 2 -> map.put(key, round);
                case 3 -> map.remove(key);
                case 4 -> map.merge(key, 1, Integer::sum);
                default -> map.computeIfAbsent(key, k -> k * 2);
            }
        }
        System.out.println(map.size() + " " + map.hashCode());
        System.out.println(map);
        Map<Integer, Integer> copy = new HashMap<>(map);
        System.out.println(copy.equals(map) + " " + copy.keySet().equals(map.keySet()));
        Iterator<Integer> keys = copy.keySet().iterator();
        while (keys.hasNext()) if (keys.next() % 2 == 0) keys.remove();
        System.out.println(copy);

        Map<String, Integer> words = new HashMap<>(4);
        for (int i = 0; i < 100; i++) words.put("w" + (i * 7919 % 1000), i);
        System.out.println(words);

        Map<Collide, String> collisions = new HashMap<>();
        for (int i = 0; i < 6; i++) collisions.put(new Collide(i), "v" + i);
        System.out.println(collisions);

        Set<Point> points = new HashSet<>();
        for (int i = 0; i < 50; i++) points.add(new Point(next(10), next(10)));
        System.out.println(points.size() + " " + points);
        Set<Integer> fromList = new HashSet<>(List.of(50, 3, 1000, 17, 99, 64, 128, 4096, 33));
        System.out.println(fromList);
        Set<String> linked = new LinkedHashSet<>(List.of("q", "w", "e", "r", "t", "y"));
        linked.remove("e");
        linked.add("e");
        System.out.println(linked);

        LinkedHashMap<String, Integer> lru = new LinkedHashMap<String, Integer>(16, 0.75f, true) {
            protected boolean removeEldestEntry(Map.Entry<String, Integer> eldest) {
                return size() > 3;
            }
        };
        lru.put("a", 1);
        lru.put("b", 2);
        lru.put("c", 3);
        lru.get("a");
        lru.put("d", 4);
        System.out.println(lru);
        Map<String, Integer> sorted = new TreeLike().sorted(words);
        System.out.println(sorted.size());
        List<Map.Entry<String, Integer>> entries = new ArrayList<>(words.entrySet());
        entries.sort(Map.Entry.comparingByValue());
        System.out.println(entries.subList(0, 5));
        Map<Character, Integer> letters = new HashMap<>();
        for (char ch : "abracadabra".toCharArray()) letters.put(ch, letters.getOrDefault(ch, 0) + 1);
        System.out.println(letters);
        Map<Long, String> longs = new HashMap<>();
        for (long i = 1; i < 1L << 40; i *= 37) longs.put(i, Long.toHexString(i));
        System.out.println(longs);
        Map<Double, Boolean> doubles = new HashMap<>();
        for (int i = 0; i < 20; i++) doubles.put(i / 3.0, i % 2 == 0);
        System.out.println(doubles);
    }

    static final class TreeLike {
        Map<String, Integer> sorted(Map<String, Integer> source) {
            List<String> keys = new ArrayList<>(source.keySet());
            Collections.sort(keys);
            Map<String, Integer> result = new LinkedHashMap<>();
            for (String key : keys) result.put(key, source.get(key));
            return result;
        }
    }
}
