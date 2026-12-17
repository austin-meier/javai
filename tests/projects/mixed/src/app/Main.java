package app;

import app.model.User;
import app.util.Columns;
import javai.json.Json;

public class Main {
    public static void main(String[] args) {
        User user = Json.decode("{\"name\":\"Ada\",\"age\":36}");
        System.out.println(Columns.header(user) + " -> " + Columns.row(user));
        System.out.println(Columns.SQL.length() + " " + Columns.WIDTHS.get(1));
        System.out.println(user.nick() == null ? "no nickname" : user.nick());
    }
}
