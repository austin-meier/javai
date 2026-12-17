public class ObjectBasics {
    interface Shape {
        double area();

        default String describe() {
            return name() + " with area " + area();
        }

        String name();
    }

    interface Scalable {
        Shape scale(double factor);
    }

    static abstract class Base implements Shape {
        private static int created = 0;
        protected final int id;

        Base() {
            created++;
            id = created;
        }

        public String name() {
            return getClass().getSimpleName() + "#" + id;
        }

        static int created() {
            return created;
        }
    }

    static class Circle extends Base implements Scalable {
        private final double radius;

        Circle(double radius) {
            super();
            this.radius = radius;
        }

        public double area() {
            return 3.0 * radius * radius;
        }

        public Shape scale(double factor) {
            return new Circle(radius * factor);
        }
    }

    static class Square extends Base {
        final double side;

        Square(double side) {
            this.side = side;
        }

        Square() {
            this(1);
        }

        public double area() {
            return side * side;
        }

        @Override
        public String describe() {
            return "square! " + super.name();
        }

        @Override
        public String toString() {
            return "Square(" + side + ")";
        }

        @Override
        public boolean equals(Object other) {
            return other instanceof Square s && s.side == side;
        }

        @Override
        public int hashCode() {
            return (int) side;
        }
    }

    static class Counter {
        private int count;
        private final String label;
        private long total = 100;

        {
            count = 10;
        }

        Counter(String label) {
            this.label = label;
        }

        Counter increment() {
            count++;
            total += count;
            return this;
        }

        @Override
        public String toString() {
            return label + "=" + count + "/" + total;
        }
    }

    static class Node {
        int value;
        Node next;

        Node(int value, Node next) {
            this.value = value;
            this.next = next;
        }
    }

    static int sum(Node node) {
        int total = 0;
        for (Node current = node; current != null; current = current.next) total += current.value;
        return total;
    }

    static String kind(Object value) {
        if (value instanceof Circle c) return "circle of area " + c.area();
        if (value instanceof Square) return "a square";
        if (value instanceof String s && !s.isEmpty()) return "string " + s;
        if (value == null) return "null";
        return "something else";
    }

    public static void main(String[] args) {
        Shape[] shapes = {new Circle(1), new Square(2), new Square()};
        for (Shape shape : shapes) System.out.println(shape.describe());
        System.out.println("created " + Base.created());
        Shape bigger = ((Scalable) shapes[0]).scale(2);
        System.out.println(bigger.name() + " " + bigger.area());

        Counter counter = new Counter("clicks");
        counter.increment().increment();
        System.out.println(counter);
        System.out.println("counter: " + counter);

        Node list = new Node(1, new Node(2, new Node(3, null)));
        System.out.println("sum " + sum(list));
        list.next.value = 20;
        list.next.next.value += 5;
        System.out.println("sum " + sum(list));

        Square a = new Square(3);
        Square b = new Square(3);
        System.out.println(a.equals(b) + " " + (a == b) + " " + a.hashCode() + " " + a);
        Object o = a;
        System.out.println(o.equals(b) + " " + o.toString() + " " + o.getClass().getName());
        System.out.println(kind(shapes[0]) + " | " + kind(b) + " | " + kind("hi") + " | " + kind(null) + " | " + kind(42 == 42 ? new Counter("x") : null));

        Object plain = new Object();
        System.out.println(plain.equals(plain) + " " + plain.equals(new Object()));
        System.out.println(new Circle(1) instanceof Shape);
        System.out.println(o instanceof Scalable);
    }
}
