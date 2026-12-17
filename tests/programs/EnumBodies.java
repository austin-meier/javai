import java.util.*;

public class EnumBodies {
    enum Op {
        ADD("+") {
            int apply(int a, int b) { return a + b; }
        },
        TIMES("*") {
            int apply(int a, int b) { return a * b; }

            @Override
            public String toString() { return "times"; }
        };

        final String symbol;

        Op(String symbol) { this.symbol = symbol; }

        abstract int apply(int a, int b);
    }

    enum Planet {
        SMALL, BIG { @Override boolean huge() { return true; } };

        boolean huge() { return false; }
    }

    interface Shout { String shout(); }

    enum Word implements Shout {
        HI { public String shout() { return "HI!"; } },
        BYE { public String shout() { return name().toLowerCase() + "!"; } }
    }

    public static void main(String[] args) {
        for (Op op : Op.values()) System.out.println(op + " " + op.symbol + " " + op.apply(3, 4) + " " + op.ordinal() + " " + op.name() + " " + (Op.valueOf(op.name()) == op));
        for (Planet planet : Planet.values()) System.out.println(planet + " " + planet.huge() + " " + (planet.getDeclaringClass() == Planet.class));
        for (Word word : Word.values()) System.out.println(word.shout());
        Op op = Op.TIMES;
        System.out.println(switch (op) { case ADD -> "plus"; case TIMES -> "multiply"; });
        Map<Op, Integer> uses = new HashMap<>();
        System.out.println(Op.ADD.compareTo(Op.TIMES) + " " + Op.ADD.equals(Op.ADD) + " " + new ArrayList<>(List.of(Op.values())));
    }
}
