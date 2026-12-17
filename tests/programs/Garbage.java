public class Garbage {
    static class Node {
        final int value;
        Node next;
        String label;

        Node(int value, Node next) {
            this.value = value;
            this.next = next;
        }
    }

    static Node survivors;

    public static void main(String[] args) {
        Node keep = null;
        long checksum = 0;
        for (int round = 0; round < 400; round++) {
            Node temporary = null;
            for (int i = 0; i < 5000; i++) temporary = new Node(i, temporary);
            checksum += temporary.value;
            String text = "";
            for (int i = 0; i < 60; i++) text += i;
            checksum += text.length();
            int[][] grid = new int[40][40];
            grid[39][39] = round;
            checksum += grid[39][39];
            Object[] mixed = {text, grid, temporary, "constant"};
            checksum += mixed.length;
            if (round % 10 == 0) {
                keep = new Node(round, keep);
                keep.label = "round " + round;
            }
            if (round % 50 == 0) survivors = new Node(-round, survivors);
        }
        int count = 0;
        long sum = 0;
        String labels = "";
        for (Node node = keep; node != null; node = node.next) {
            count++;
            sum += node.value;
            if (node.value % 100 == 0) labels += node.label + ";";
        }
        int survivorCount = 0;
        for (Node node = survivors; node != null; node = node.next) survivorCount++;
        System.out.println(count + " " + sum + " " + checksum + " " + survivorCount);
        System.out.println(labels);
    }
}
