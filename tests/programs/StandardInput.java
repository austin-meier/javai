import java.util.ArrayList;
import java.util.InputMismatchException;
import java.util.List;
import java.util.Scanner;

public class StandardInput {
    static String name;
    static long sum;
    static final List<String> words = new ArrayList<>();
    static final List<String> lines = new ArrayList<>();

    public static void main(String[] args) throws InterruptedException {
        Thread reader = new Thread(() -> {
            Scanner in = new Scanner(System.in);
            name = in.nextLine();
            int count = in.nextInt();
            for (int i = 0; i < count; i++) sum += in.nextLong();
            try {
                in.nextInt();
            } catch (InputMismatchException e) {
                words.add("mismatch on " + in.next());
            }
            words.add(String.valueOf(in.nextDouble()));
            words.add(String.valueOf(in.nextBoolean()));
            in.nextLine();
            while (in.hasNextLine()) lines.add(in.nextLine());
            words.add(String.valueOf(in.hasNext()));
        });
        reader.start();
        long work = 0;
        for (int i = 0; i < 100_000; i++) work += i % 7;
        System.out.println("main kept working: " + work);
        reader.join();
        System.out.println("hello, " + name);
        System.out.println("sum " + sum);
        System.out.println(words);
        System.out.println(lines.size() + " " + lines);
    }
}
