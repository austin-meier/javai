package java.nio.file;

import java.io.IOException;
import javai.internal.Native;

final class FileErrors {
    private FileErrors() {}

    static IOException of(int code, Path file) {
        return of(code, file, null);
    }

    static IOException of(int code, Path file, Path other) {
        String name = file.toString();
        String otherName = other == null ? null : other.toString();
        return switch (code) {
            case Native.NO_SUCH_FILE -> new NoSuchFileException(name, otherName, null);
            case Native.ALREADY_EXISTS -> new FileAlreadyExistsException(name, otherName, null);
            case Native.ACCESS_DENIED -> new AccessDeniedException(name, otherName, null);
            case Native.LOOP -> new FileSystemException(name, otherName, Native.reason(code) + " or unable to access attributes of symbolic link");
            default -> new FileSystemException(name, otherName, Native.reason(code));
        };
    }
}
