public class ReadLines {
    public static void main(String[] args) {
        String first = IO.readln("name? ");
        System.out.println("hi " + first);
        int total = 0;
        String line;
        while ((line = IO.readln()) != null) {
            if (line.isBlank()) continue;
            total += Integer.parseInt(line.trim());
        }
        System.out.println("total " + total);
        System.out.println(IO.readln());
    }
}
