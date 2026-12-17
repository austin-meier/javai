public class FormatFuzz {
    public static void main(String[] args) {
        long seed = 7;
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < 600; i++) {
            seed = seed * 6364136223846793005L + 1442695040888963407L;
            double magnitude = Math.pow(10, (int) ((seed >>> 40) % 24) - 12);
            seed = seed * 6364136223846793005L + 1442695040888963407L;
            double value = ((seed >>> 11) * 0x1.0p-53) * magnitude * ((seed & 1) == 0 ? 1 : -1);
            if (i % 7 == 0) value = Math.round(value * 1000) / 1000.0;
            out.append(String.format("%.0f %.1f %.2f %.3f %.6f %e %.2e %,.2f %+010.3f%n", value, value, value, value, value, value, value, value, value));
        }
        System.out.print(out);
    }
}
