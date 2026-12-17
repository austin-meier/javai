public class ArrayBasics {
    static int[] squares(int n) {
        int[] result = new int[n];
        for (int i = 0; i < n; i++) result[i] = i * i;
        return result;
    }

    static String join(int[] values) {
        String out = "[";
        for (int i = 0; i < values.length; i++) {
            if (i > 0) out += ", ";
            out += values[i];
        }
        return out + "]";
    }

    static void bubbleSort(int[] values) {
        for (int i = 0; i < values.length; i++) {
            for (int j = 0; j + 1 < values.length - i; j++) {
                if (values[j] > values[j + 1]) {
                    int swap = values[j];
                    values[j] = values[j + 1];
                    values[j + 1] = swap;
                }
            }
        }
    }

    public static void main(String[] args) {
        System.out.println("args " + args.length);
        System.out.println(join(squares(6)));
        int[] data = {5, 3, 9, 1, 7, 2};
        bubbleSort(data);
        System.out.println(join(data));

        int total = 0;
        for (int value : data) total += value;
        System.out.println("total " + total);

        String[] words = {"alpha", "beta", null, "delta"};
        for (String word : words) System.out.print(word + " ");
        System.out.println();

        int[][] grid = new int[3][4];
        for (int row = 0; row < grid.length; row++) {
            for (int col = 0; col < grid[row].length; col++) grid[row][col] = row * 10 + col;
        }
        System.out.println(grid[2][3] + " " + grid.length + " " + grid[0].length);

        int[][] jagged = {{1}, {2, 3}, {4, 5, 6}};
        int jaggedSum = 0;
        for (int[] row : jagged) for (int value : row) jaggedSum += value;
        System.out.println("jagged " + jaggedSum + " last row " + jagged[2].length);

        char[] letters = new char[3];
        letters[0] = 'x';
        letters[1]++;
        System.out.println((int) letters[1] + " " + letters[0] + " " + (int) letters[2]);

        boolean[] flags = new boolean[2];
        double[] reals = {1.5, 2.5};
        long[] longs = new long[2];
        longs[1] = 1L << 40;
        byte[] bytes = {(byte) 200, 100};
        bytes[1] += 100;
        System.out.println(flags[0] + " " + reals[1] + " " + longs[1] + " " + bytes[0] + " " + bytes[1]);

        Object[] objects = new String[2];
        objects[0] = "fits";
        System.out.println(objects[0] + " " + objects.length);

        int[] counts = new int[5];
        String text = "hello world";
        for (int i = 0; i < text.length(); i++) counts[text.charAt(i) % 5]++;
        System.out.println(join(counts));

        int[] copy = data;
        copy[0] = 100;
        System.out.println(data[0] + " " + (copy == data));

        String[][] table = new String[2][];
        table[1] = new String[] {"a", "b"};
        System.out.println(table[0] + " " + table[1][1]);
        int i = 0;
        int[] order = new int[3];
        order[i++] = i;
        order[i] = i++ * 10;
        System.out.println(join(order) + " " + i);
    }
}
