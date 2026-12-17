package shapes;

public record Circle(double radius) {
    public double area() {
        return radius * radius * 3;
    }

    int secret() {
        return Helper.twice("no");
    }
}
