import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import javai.json.Json;
import javai.json.JsonException;
import javai.json.JsonValue;

public class JsonRoundTrip {
    enum Status { PENDING, SHIPPED }

    record Address(String street, Optional<String> unit, char region) {}

    record Line(String sku, int quantity, double price, Integer discount) {}

    record Order(long id, Status status, Address ship, List<Line> lines, Map<String, List<Integer>> bins, String[] tags, boolean rush) {}

    sealed interface Shape {}

    sealed interface Round extends Shape {}

    record Circle(double radius) implements Round {}

    record Group(String label, List<Shape> shapes) implements Shape {}

    enum Special implements Shape { EVERYWHERE, NOWHERE }

    record Page<T>(List<T> items, int next) {}

    record Tree(int value, Tree left, Tree right) {}

    record Note(String text, JsonValue extra, Set<Short> codes) {}

    static void fails(String json) {
        try {
            Order order = Json.decode(json);
            System.out.println("read " + order.id());
        } catch (JsonException problem) {
            System.out.println(problem.getMessage());
        }
    }

    public static void main(String[] args) {
        Map<String, List<Integer>> bins = new LinkedHashMap<>();
        bins.put("a", List.of(1, 2));
        bins.put("b", List.of());
        Order order = new Order(9007199254740993L, Status.SHIPPED, new Address("1 \"Main\"", Optional.empty(), 'Q'),
            List.of(new Line("ENV", 250, 0.125, null), new Line("FLD", 4, 1e21, 5)), bins, new String[] { "x", null }, true);
        String text = Json.encode(order);
        System.out.println(text);
        Order back = Json.decode(text);
        System.out.println(Json.encode(back).equals(text) + " " + back.lines().equals(order.lines()) + " " + back.ship() + " " + back.tags().length);

        Shape shape = new Group("all", List.of(new Circle(1.5), Special.NOWHERE, new Group("none", List.of())));
        System.out.println(Json.encode(shape));
        Shape copy = Json.decode(Json.encode(shape));
        System.out.println(copy.equals(shape) + " " + copy);

        Page<Circle> page = Json.decode("{\"items\": [{\"radius\": 2}], \"next\": 7, \"ignored\": [1]}");
        System.out.println(page + " " + Json.<Page<String>>decode("{\"items\": [], \"next\": -1}"));
        Tree tree = Json.decode("{\"value\":1,\"left\":{\"value\":2}}");
        System.out.println(tree);
        Note note = Json.decode("{\"text\":null,\"extra\":{\"deep\":[1,2.50,null]},\"codes\":[3,3,-4]}");
        System.out.println(note + " " + Json.encode(note));
        int number = Json.decode(" 42 ");
        List<Map<String, Boolean>> flags = Json.decode("[{\"a\":true},{}]");
        double[] prices = Json.decode("[1, 2.5e0]");
        System.out.println(number + " " + flags + " " + (prices[0] + prices[1]) + " " + Json.<String>decode("\"caf\\u00e9\\n\"").length());
        System.out.println(Json.parse("{\"b\":[true,{}],\"a\":\"\\t\"}") + " " + new ArrayList<>(Json.<ArrayList<String>>decode("[\"z\"]")));

        fails("{\"id\":1.5}");
        fails("{\"id\":1,\"status\":\"LOST\"}");
        fails("{\"id\":1,\"lines\":[{\"sku\":\"a\",\"quantity\":1,\"price\":2},{\"sku\":\"b\",\"quantity\":99999999999}]}");
        fails("{\"id\":1,\"bins\":{\"a\":[1,\"two\"]}}");
        fails("{\"id\":1,\"ship\":{\"street\":\"s\",\"region\":\"QQ\"}}");
        fails("{\"id\":1}");
        fails("{\"id\":1,\"rush\":false}");
        fails("[]");
        fails("{\"id\":1,}");
        fails("{\"id\":");
        fails("{\"id\":1} 2");
        fails("{\"id\":\"\\x\"}");
        try {
            Shape missing = Json.decode("{\"type\":\"Square\"}");
        } catch (JsonException problem) {
            System.out.println(problem.getMessage());
        }
        try {
            Json.encode(0.0 / 0);
        } catch (JsonException problem) {
            System.out.println(problem.getMessage());
        }
    }
}
