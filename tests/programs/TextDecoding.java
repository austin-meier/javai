import java.io.*;
import java.nio.charset.StandardCharsets;

public class TextDecoding {
    static class Trickle extends InputStream {
        private final byte[] data;
        private final int step;
        private int at;
        Trickle(byte[] data, int step) { this.data = data; this.step = step; }
        public int read() { return at < data.length ? data[at++] & 0xFF : -1; }
        public int read(byte[] b, int off, int len) {
            if (at >= data.length) return -1;
            int n = Math.min(Math.min(len, step), data.length - at);
            System.arraycopy(data, at, b, off, n);
            at += n;
            return n;
        }
    }

    static String codes(String s) {
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < s.length(); i++) out.append(Integer.toHexString(s.charAt(i))).append(' ');
        return out.toString();
    }

    public static void main(String[] args) throws IOException {
        byte[] data = {'a', (byte) 0xC3, (byte) 0xA9, (byte) 0xE2, (byte) 0x82, (byte) 0xAC, (byte) 0xF0, (byte) 0x9F, (byte) 0x98, (byte) 0x80,
            (byte) 0xFF, (byte) 0xE0, (byte) 0x80, 'b', (byte) 0xED, (byte) 0xA0, (byte) 0x80, (byte) 0xF0, (byte) 0x9F, '\r', '\n', 'c', '\r', 'd', (byte) 0xE2, (byte) 0x82};
        for (int step : new int[] {1, 2, 3, 100}) {
            for (int chunk : new int[] {1, 2, 64}) {
                Reader reader = new InputStreamReader(new Trickle(data, step), StandardCharsets.UTF_8);
                StringBuilder all = new StringBuilder();
                char[] buffer = new char[chunk];
                int n;
                while ((n = reader.read(buffer, 0, chunk)) > 0) all.append(buffer, 0, n);
                System.out.println(step + " " + chunk + ": " + codes(all.toString()));
            }
            BufferedReader lines = new BufferedReader(new InputStreamReader(new Trickle(data, step), StandardCharsets.ISO_8859_1), 2);
            String line;
            while ((line = lines.readLine()) != null) System.out.println("  latin1 line: " + codes(line));
            lines = new BufferedReader(new InputStreamReader(new Trickle(data, step), StandardCharsets.US_ASCII));
            while ((line = lines.readLine()) != null) System.out.println("  ascii line: " + codes(line));
        }
        byte[] odd = {'b', (byte) 0xED, (byte) 0xA0, (byte) 0x80, 'x', (byte) 0xE0, (byte) 0x80, 'y', (byte) 0xF0, (byte) 0x80, (byte) 0x80, 'z', (byte) 0xF4, (byte) 0x90, 'w', (byte) 0xF0, (byte) 0x9F, 'v'};
        String decoded = new String(odd, StandardCharsets.UTF_8);
        StringBuilder fromString = new StringBuilder();
        for (char each : decoded.toCharArray()) fromString.append(Integer.toHexString(each)).append(' ');
        System.out.println("string: " + fromString);
        Reader oddReader = new InputStreamReader(new ByteArrayInputStream(odd), StandardCharsets.UTF_8);
        StringBuilder fromReader = new StringBuilder();
        int unit;
        while ((unit = oddReader.read()) >= 0) fromReader.append(Integer.toHexString(unit)).append(' ');
        System.out.println("reader: " + fromReader);
        ByteArrayOutputStream sink = new ByteArrayOutputStream();
        sink.write(data, 3, 7);
        byte[] back = new byte[20];
        System.out.println(new ByteArrayInputStream(sink.toByteArray()).read(back, 2, 18) + " " + new ByteArrayInputStream(data).read(back, 0, 0) + " " + new ByteArrayInputStream(new byte[0]).read(back, 0, 0) + " " + new String(back, 2, 7, StandardCharsets.UTF_8).length());
    }
}
