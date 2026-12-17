package bad;
import org.junit.jupiter.params.*;
import org.junit.jupiter.params.provider.*;
class Missing {
    @ParameterizedTest
    @MethodSource("nope")
    void broken(int number) {}
}
