import java.util.*;

public class PortedCollections {
    public static void main(String[] args) {
        StringTokenizer words = new StringTokenizer("the quick  brown fox", " ");
        System.out.print(words.countTokens() + ":");
        while (words.hasMoreTokens()) System.out.print(" " + words.nextToken());
        System.out.println();

        StringJoiner joiner = new StringJoiner(", ", "[", "]").setEmptyValue("none");
        System.out.println(joiner);
        joiner.add("a").add("b");
        System.out.println(joiner + " " + joiner.length());

        Deque<Integer> deque = new ArrayDeque<>();
        for (int i = 0; i < 20; i++) {
            if (i % 2 == 0) deque.addFirst(i); else deque.addLast(i);
        }
        System.out.println(deque + " " + deque.peekFirst() + " " + deque.pollLast() + " " + deque.size());
        Queue<String> queue = new ArrayDeque<>(List.of("x", "y"));
        queue.offer("z");
        System.out.println(queue.poll() + queue.peek() + queue);

        TreeMap<String, Integer> scores = new TreeMap<>();
        for (String name : List.of("mia", "al", "zoe", "bo", "kim")) scores.put(name, name.length() * 10);
        System.out.println(scores + " " + scores.firstKey() + " " + scores.lastEntry().getValue());
        System.out.println(scores.headMap("kim") + " " + scores.tailMap("kim", false) + " " + scores.ceilingKey("c") + " " + scores.floorKey("c"));
        System.out.println(scores.descendingMap() + " " + scores.pollFirstEntry().getKey() + " " + scores);

        TreeSet<Integer> numbers = new TreeSet<>(Comparator.reverseOrder());
        numbers.addAll(List.of(5, 1, 9, 3, 7, 3));
        System.out.println(numbers + " " + numbers.first() + " " + numbers.higher(5) + " " + numbers.subSet(9, 3) + " " + numbers.contains(7));

        PriorityQueue<String> tasks = new PriorityQueue<>(Comparator.comparing(String::length).thenComparing(Comparator.naturalOrder()));
        tasks.addAll(List.of("write", "go", "sleep", "eat", "a"));
        StringBuilder order = new StringBuilder();
        while (!tasks.isEmpty()) order.append(tasks.poll()).append(' ');
        System.out.println(order.toString().trim());

        List<String> letters = new ArrayList<>(List.of("a", "b", "c"));
        ListIterator<String> it = letters.listIterator();
        while (it.hasNext()) {
            String letter = it.next();
            if (letter.equals("b")) it.set("B");
        }
        System.out.println(letters);
        letters.sort(null);
        List<Integer> unsorted = new ArrayList<>(List.of(3, 1, 2));
        unsorted.sort(null);
        System.out.println(letters + " " + unsorted);

        Appendable out = new StringBuilder();
        try {
            out.append("x").append('y').append("abcdef", 1, 3);
        } catch (java.io.IOException e) {
            throw new RuntimeException(e);
        }
        System.out.println(out);
    }
}
