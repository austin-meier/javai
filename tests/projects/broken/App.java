import nulls.Strict;
import shapes.Circle;

public class App {
    public static void main(String[] args) {
        System.out.println(new Circle(2).area() + new Circle(1).secret() + new Missing());
        System.out.println(Strict.length(null));
    }
}
