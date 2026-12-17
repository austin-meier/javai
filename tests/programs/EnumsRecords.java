public class EnumsRecords {
    enum Color {
        RED, GREEN, BLUE
    }

    enum Planet {
        MERCURY(3.303e+23, 2.4397e6),
        EARTH(5.976e+24, 6.37814e6);

        private final double mass;
        private final double radius;

        Planet(double mass, double radius) {
            this.mass = mass;
            this.radius = radius;
        }

        double surfaceGravity() {
            return 6.67300E-11 * mass / (radius * radius);
        }
    }

    enum Op implements Applier {
        ADD("+"), MULTIPLY("*");

        private final String symbol;

        Op(String symbol) {
            this.symbol = symbol;
        }

        public int apply(int a, int b) {
            return switch (this) {
                case ADD -> a + b;
                case MULTIPLY -> a * b;
            };
        }

        @Override
        public String toString() {
            return symbol;
        }
    }

    interface Applier {
        int apply(int a, int b);
    }

    record Point(int x, int y) {
        Point {
            if (x < 0) throw new IllegalArgumentException("negative x");
        }

        Point scale(int factor) {
            return new Point(x * factor, y * factor);
        }

        static Point origin() {
            return new Point(0, 0);
        }
    }

    record Person(String name, int age, boolean admin) {
        Person(String name) {
            this(name, 0, false);
        }

        String greeting() {
            return "Hi " + name + " (" + age + ")";
        }
    }

    record Pair(Point first, Point second) {}

    static String describe(Color color) {
        switch (color) {
            case RED:
                return "warm";
            case BLUE:
                return "cool";
            default:
                return "neutral";
        }
    }

    public static void main(String[] args) {
        for (Color color : Color.values()) {
            System.out.println(color + " " + color.ordinal() + " " + color.name() + " " + describe(color));
        }
        System.out.println(Color.valueOf("GREEN") == Color.GREEN);
        System.out.println(Color.RED.compareTo(Color.BLUE));
        System.out.println(Color.values().length + " " + (Color.values() != Color.values()));
        try {
            Color.valueOf("PURPLE");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        for (Planet planet : Planet.values()) {
            System.out.println(planet + " gravity " + planet.surfaceGravity());
        }
        for (Op op : Op.values()) System.out.println("6 " + op + " 7 = " + op.apply(6, 7) + " (" + op.name() + ")");
        Applier applier = Op.ADD;
        System.out.println(applier.apply(1, 2));

        Point p = new Point(3, 4);
        Point q = new Point(3, 4);
        System.out.println(p + " " + p.x() + " " + p.y());
        System.out.println(p.equals(q) + " " + (p == q) + " " + (p.hashCode() == q.hashCode()) + " " + p.hashCode());
        System.out.println(p.scale(2) + " " + Point.origin() + " " + p.equals(Point.origin()) + " " + p.equals(null));
        try {
            new Point(-1, 0);
        } catch (IllegalArgumentException e) {
            System.out.println("rejected: " + e.getMessage());
        }
        Person ada = new Person("Ada", 36, true);
        System.out.println(ada + " " + ada.greeting() + " " + new Person("Bob"));
        System.out.println(ada.equals(new Person("Ada", 36, true)) + " " + ada.equals(new Person("Ada", 37, true)));
        Pair pair = new Pair(p, null);
        System.out.println(pair + " " + pair.equals(new Pair(q, null)) + " " + pair.second());
        Object something = ada;
        if (something instanceof Person person && person.admin()) System.out.println("admin " + person.name());
    }
}
