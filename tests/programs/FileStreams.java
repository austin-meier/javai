import java.io.*;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

public class FileStreams {
    static void strings() throws IOException {
        String text = "héllo, wörld 🌍";
        byte[] utf8 = text.getBytes();
        System.out.println(utf8.length + " " + text.getBytes(StandardCharsets.ISO_8859_1).length + " " + new String(utf8, StandardCharsets.UTF_8).equals(text));
        System.out.println(new String(text.getBytes(StandardCharsets.US_ASCII), StandardCharsets.US_ASCII));
        System.out.println(new String(text.getBytes("ISO-8859-1"), "latin1"));
        System.out.println(new String(new byte[] { 104, -61, 40, -16, -97, -104, 65 }, StandardCharsets.UTF_8).length());
        System.out.println(new String(new byte[] { 97, 98, 99, 100 }, 1, 2));
        System.out.println(Charset.forName("utf8") + " " + Charset.isSupported("EBCDIC-nope") + " " + Charset.defaultCharset());
        try {
            "x".getBytes("nope");
        } catch (UnsupportedEncodingException e) {
            System.out.println(e);
        }
    }

    static void memory() throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (PrintStream out = new PrintStream(bytes, true, StandardCharsets.UTF_8)) {
            out.print("pi=");
            out.printf("%.2f%n", Math.PI);
            out.println(42);
        }
        System.out.print(bytes.toString(StandardCharsets.UTF_8));
        System.out.println(bytes.size());

        StringWriter sink = new StringWriter();
        try (BufferedWriter writer = new BufferedWriter(sink)) {
            writer.write("line one");
            writer.newLine();
            writer.write("line two", 5, 3);
        }
        System.out.println(sink);

        BufferedReader reader = new BufferedReader(new StringReader("a\nb\r\nc\rd"));
        String line;
        StringBuilder seen = new StringBuilder();
        while ((line = reader.readLine()) != null) seen.append('[').append(line).append(']');
        System.out.println(seen);

        InputStream in = new ByteArrayInputStream("ünïcödé".getBytes(StandardCharsets.UTF_8));
        Reader decoded = new InputStreamReader(in, StandardCharsets.UTF_8);
        char[] one = new char[1];
        StringBuilder slow = new StringBuilder();
        while (decoded.read(one) != -1) slow.append(one[0]);
        System.out.println(slow);

        BufferedInputStream buffered = new BufferedInputStream(new ByteArrayInputStream(new byte[] { 1, 2, 3, 4, 5 }), 2);
        buffered.mark(10);
        System.out.println(buffered.read() + " " + buffered.read() + " " + buffered.read());
        buffered.reset();
        System.out.println(Arrays.toString(buffered.readAllBytes()));
    }

    public static void main(String[] args) throws IOException {
        strings();
        memory();

        File root = new File("javai-test-file-streams");
        File[] leftovers = root.listFiles();
        if (leftovers != null) for (File file : leftovers) file.delete();
        root.delete();

        System.out.println(root.exists() + " " + root.mkdir() + " " + root.mkdir() + " " + root.isDirectory());
        File nested = new File(root, "a/b/c");
        System.out.println(nested + " " + nested.mkdirs() + " " + nested.getParent() + " " + nested.getName());
        File file = new File("javai-test-file-streams/", "data.txt");
        System.out.println(file.getPath() + " " + file.exists() + " " + file.createNewFile() + " " + file.createNewFile() + " " + file.length());

        try (FileWriter writer = new FileWriter(file)) {
            writer.write("alpha\n");
            writer.write("beta\n");
        }
        try (FileWriter writer = new FileWriter(file, true)) {
            writer.append("gamma").append('\n');
        }
        System.out.println(file.length() + " " + file.isFile() + " " + file.isDirectory());

        try (BufferedReader reader = new BufferedReader(new FileReader(file))) {
            String line;
            while ((line = reader.readLine()) != null) System.out.println("read " + line);
        }

        try (FileOutputStream out = new FileOutputStream(file)) {
            for (int i = 0; i < 300; i++) out.write(i);
        }
        try (FileInputStream in = new FileInputStream(file)) {
            System.out.println(in.available() + " " + in.read() + " " + in.read() + " " + in.skip(250) + " " + in.read());
            byte[] rest = new byte[100];
            System.out.println(in.read(rest) + " " + in.read(rest) + " " + in.read(rest, 0, 0));
        }

        try (PrintWriter writer = new PrintWriter(file)) {
            writer.printf("%d %s%n", 7, "seven");
            writer.println(true);
        }
        try (FileInputStream in = new FileInputStream(file)) {
            System.out.print(new String(in.readAllBytes(), StandardCharsets.UTF_8));
        }
        try (PrintStream out = new PrintStream(new FileOutputStream(file, true))) {
            out.println("appended");
        }
        try (InputStreamReader in = new InputStreamReader(new FileInputStream(file))) {
            char[] chars = new char[64];
            int count = in.read(chars);
            System.out.print(new String(chars, 0, count));
        }

        try {
            new FileInputStream("javai-test-file-streams/missing.txt");
        } catch (FileNotFoundException e) {
            System.out.println(e);
        }
        try {
            new FileReader(root);
        } catch (FileNotFoundException e) {
            System.out.println(e.getMessage());
        }
        try {
            new FileOutputStream("javai-test-file-streams/no/such/dir.txt");
        } catch (FileNotFoundException e) {
            System.out.println(e.getMessage());
        }
        FileInputStream closed = new FileInputStream(file);
        closed.close();
        try {
            closed.read();
        } catch (IOException e) {
            System.out.println(e);
        }

        File renamed = new File(root, "renamed.txt");
        System.out.println(file.renameTo(renamed) + " " + file.exists() + " " + renamed.exists());
        String[] names = root.list();
        Arrays.sort(names);
        System.out.println(Arrays.toString(names));
        File[] texts = root.listFiles((dir, name) -> name.endsWith(".txt"));
        System.out.println(texts.length + " " + texts[0]);
        System.out.println(new File("x/y/../z").getName() + " " + new File("/").getParent() + " " + new File("/top").getParent() + " " + new File("solo").getParent());
        System.out.println(new File("a//b/").getPath() + " " + new File("", "c") + " " + new File((String) null, "d") + " " + new File("rel").isAbsolute());
        System.out.println(new File("rel").getAbsolutePath().endsWith("/rel") + " " + root.getCanonicalPath().endsWith("/javai-test-file-streams"));
        System.out.println(new File("same").equals(new File("same")) + " " + new File("a").compareTo(new File("b")) + " " + new File("missing-thing").length());

        System.out.println(renamed.delete() + " " + new File(root, "a/b/c").delete() + " " + new File(root, "a").delete());
        new File(root, "a/b").delete();
        new File(root, "a").delete();
        System.out.println(root.delete() + " " + root.exists() + " " + root.list());
    }
}
