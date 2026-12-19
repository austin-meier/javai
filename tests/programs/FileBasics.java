import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

public class FileBasics {
    static void deleteTree(Path root) throws IOException {
        if (!Files.exists(root, LinkOption.NOFOLLOW_LINKS)) return;
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) throws IOException {
                Files.delete(file);
                return FileVisitResult.CONTINUE;
            }

            public FileVisitResult postVisitDirectory(Path dir, IOException exc) throws IOException {
                Files.delete(dir);
                return FileVisitResult.CONTINUE;
            }
        });
    }

    static List<String> sortedListing(Path dir) throws IOException {
        List<String> names = new ArrayList<>();
        try (DirectoryStream<Path> entries = Files.newDirectoryStream(dir)) {
            for (Path entry : entries) names.add(entry.getFileName().toString());
        }
        Collections.sort(names);
        return names;
    }

    static void paths() {
        Path path = Path.of("a//b/./c/../d/");
        System.out.println(path + " " + path.getNameCount() + " " + path.getFileName() + " " + path.getParent());
        System.out.println(path.normalize() + " " + path.isAbsolute() + " " + path.getRoot());
        Path absolute = Paths.get("/usr", "local", "", "bin");
        System.out.println(absolute + " " + absolute.getRoot() + " " + absolute.getName(1) + " " + absolute.subpath(1, 3));
        System.out.println(absolute.getParent().getParent().getParent() + " " + Path.of("/").getParent() + " " + Path.of("/").getFileName());
        System.out.println(absolute.startsWith("/usr") + " " + absolute.startsWith("/us") + " " + absolute.endsWith("local/bin") + " " + absolute.endsWith("bin/"));
        System.out.println(Path.of("x").resolve("y/z") + " " + Path.of("x").resolve("/abs") + " " + Path.of("").resolve("q") + " " + Path.of("/").resolve("r"));
        System.out.println(Path.of("x/y").resolveSibling("w") + " " + Path.of("x").resolveSibling("w"));
        System.out.println(Path.of("/a/b/c").relativize(Path.of("/a/d")) + " [" + Path.of("p").relativize(Path.of("p")) + "] " + Path.of("a/b").relativize(Path.of("a/b/c/d")));
        System.out.println(Path.of("../../x/./y/..").normalize() + " [" + Path.of(".").normalize() + "] " + Path.of("/../a").normalize());
        System.out.println("[" + Path.of("") + "] " + Path.of("").getNameCount() + " [" + Path.of("").getFileName() + "]");
        List<String> parts = new ArrayList<>();
        for (Path part : Path.of("/one/two/three")) parts.add(part.toString());
        System.out.println(parts + " " + Path.of("b").compareTo(Path.of("a")) + " " + Path.of("a/b").equals(Paths.get("a", "b")));
        System.out.println(Path.of("rel").toAbsolutePath().isAbsolute() + " " + Path.of("rel").toAbsolutePath().endsWith("rel"));
        try {
            Path.of("/a").relativize(Path.of("b"));
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        try {
            Path.of("bad\u0000name");
        } catch (InvalidPathException e) {
            System.out.println(e.getMessage().replace("\u0000", "\\0") + " / " + e.getReason() + " / " + e.getIndex());
        }
    }

    public static void main(String[] args) throws IOException {
        paths();
        Path root = Path.of("javai-test-file-basics");
        deleteTree(root);
        Files.createDirectories(root.resolve("nested/deeper"));
        System.out.println(Files.isDirectory(root.resolve("nested")) + " " + Files.exists(root.resolve("nested/deeper")));

        Path notes = root.resolve("notes.txt");
        System.out.println(Files.writeString(notes, "first\nsecond\r\nthird"));
        System.out.println(Files.readString(notes).length() + " " + Files.size(notes));
        System.out.println(Files.readAllLines(notes));
        Files.writeString(notes, "\nfourth\n", StandardOpenOption.APPEND);
        System.out.println(Files.readAllLines(notes));
        Files.write(notes, List.of("one", "two", "ünï"));
        System.out.println(Files.readAllLines(notes) + " " + Files.size(notes));
        byte[] bytes = Files.readAllBytes(notes);
        System.out.println(bytes.length + " " + bytes[bytes.length - 2]);
        Files.write(notes, new byte[] { 72, 105 });
        System.out.println(Files.readString(notes));
        System.out.println(Files.readString(notes, StandardCharsets.US_ASCII));

        Path data = root.resolve("data.bin");
        Files.createFile(data);
        System.out.println(Files.isRegularFile(data) + " " + Files.size(data) + " " + Files.notExists(root.resolve("ghost")));
        try {
            Files.createFile(data);
        } catch (FileAlreadyExistsException e) {
            System.out.println(e + " | " + e.getFile());
        }
        try {
            Files.createDirectory(root.resolve("nested"));
        } catch (FileAlreadyExistsException e) {
            System.out.println(e);
        }
        try {
            Files.readString(root.resolve("ghost.txt"));
        } catch (NoSuchFileException e) {
            System.out.println(e + " | " + e.getMessage());
        }
        try {
            Files.size(root.resolve("ghost.txt"));
        } catch (IOException e) {
            System.out.println(e);
        }
        try {
            Files.readAllBytes(root);
        } catch (IOException e) {
            System.out.println(e);
        }
        try {
            Files.writeString(root.resolve("missing/dir/file.txt"), "x");
        } catch (NoSuchFileException e) {
            System.out.println(e);
        }
        try {
            Files.delete(root);
        } catch (DirectoryNotEmptyException e) {
            System.out.println(e);
        }
        try {
            Files.newDirectoryStream(notes);
        } catch (NotDirectoryException e) {
            System.out.println(e);
        }
        try {
            Files.delete(root.resolve("ghost"));
        } catch (NoSuchFileException e) {
            System.out.println(e);
        }
        System.out.println(Files.deleteIfExists(root.resolve("ghost")) + " " + Files.deleteIfExists(data));
        try {
            Files.writeString(notes, "x", StandardOpenOption.CREATE_NEW);
        } catch (FileAlreadyExistsException e) {
            System.out.println(e);
        }
        try {
            Files.writeString(notes, "x", StandardOpenOption.APPEND, StandardOpenOption.TRUNCATE_EXISTING);
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }

        Path copy = root.resolve("nested/copy.txt");
        Files.copy(notes, copy);
        System.out.println(Files.readString(copy));
        try {
            Files.copy(notes, copy);
        } catch (FileAlreadyExistsException e) {
            System.out.println(e);
        }
        Files.writeString(notes, "replaced");
        Files.copy(notes, copy, StandardCopyOption.REPLACE_EXISTING);
        System.out.println(Files.readString(copy) + " " + Files.mismatch(notes, copy));
        Path moved = Files.move(copy, root.resolve("moved.txt"));
        System.out.println(moved + " " + Files.exists(copy) + " " + Files.readString(moved));
        try {
            Files.move(root.resolve("ghost"), root.resolve("elsewhere"));
        } catch (NoSuchFileException e) {
            System.out.println(e);
        }

        System.out.println(sortedListing(root));
        List<String> texts = new ArrayList<>();
        try (DirectoryStream<Path> entries = Files.newDirectoryStream(root, "*.{txt,md}")) {
            for (Path entry : entries) texts.add(entry.getFileName().toString());
        }
        Collections.sort(texts);
        System.out.println(texts);

        List<String> visited = new ArrayList<>();
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            public FileVisitResult preVisitDirectory(Path dir, BasicFileAttributes attrs) {
                visited.add("dir " + root.relativize(dir));
                return FileVisitResult.CONTINUE;
            }

            public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) {
                visited.add("file " + root.relativize(file) + " " + attrs.size() + " " + attrs.isRegularFile());
                return FileVisitResult.CONTINUE;
            }
        });
        Collections.sort(visited);
        System.out.println(visited);

        BasicFileAttributes attrs = Files.readAttributes(moved, BasicFileAttributes.class);
        System.out.println(attrs.isDirectory() + " " + attrs.size() + " " + (attrs.lastModifiedTime().toMillis() > 0));
        System.out.println(Files.isSameFile(moved, root.resolve("./moved.txt")) + " " + Files.isHidden(root.resolve(".hidden")));

        deleteTree(root);
        System.out.println(Files.exists(root));
    }
}
