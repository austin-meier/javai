package bad;
import java.util.*;
import org.junit.jupiter.params.*;
import org.junit.jupiter.params.provider.*;
class Factory {
    static List<String> words() { return List.of("a"); }

    @ParameterizedTest
    @MethodSource("words")
    void wantsInt(int number) {}
}
