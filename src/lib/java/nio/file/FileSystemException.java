package java.nio.file;

import java.io.IOException;

public class FileSystemException extends IOException {
    private final String file;
    private final String other;

    public FileSystemException(String file) {
        super((String) null);
        this.file = file;
        this.other = null;
    }

    public FileSystemException(String file, String other, String reason) {
        super(reason);
        this.file = file;
        this.other = other;
    }

    public String getFile() {
        return file;
    }

    public String getOtherFile() {
        return other;
    }

    public String getReason() {
        return super.getMessage();
    }

    public String getMessage() {
        if (file == null && other == null) return getReason();
        StringBuilder message = new StringBuilder();
        if (file != null) message.append(file);
        if (other != null) message.append(" -> ").append(other);
        if (getReason() != null) message.append(": ").append(getReason());
        return message.toString();
    }
}
