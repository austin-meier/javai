public class NumberText {
    public static void main(String[] args) {
        String[] inputs = { "1.5", "-0.0", "3e10", "1E-5", ".5", "5.", "2.2250738585072014E-308", "4.9e-324", "1.7976931348623157e308", "1e400", "0.1", "123456789012345678901234567890", " 42 ", "NaN", "-Infinity", "7d", "1.0f", "abc", "", "1e", "+.e1", "0x10" };
        for (String input : inputs) {
            try {
                System.out.println(Double.parseDouble(input));
            } catch (NumberFormatException e) {
                System.out.println("NFE " + e.getMessage());
            }
        }
        System.out.println(Float.parseFloat("0.1") + " " + Integer.parseInt("-123") + " " + Long.parseLong("ff", 16) + " " + Integer.parseInt("7fffffff", 16));
        System.out.println(String.format("%.2f %.0f %.3f %10.4f %-8.1f| %e", 0.125, 2.5, -1.0005, Math.PI, 1e7, 12345.678));
    }
}
