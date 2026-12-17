package bad;

import org.junit.jupiter.api.*;

@TestInstance(TestInstance.Lifecycle.PER_CLASS)
class Shared {
    @Test
    void one() {}
}
