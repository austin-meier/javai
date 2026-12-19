# javai design

javai runs Java source code without a JVM. It's written in Zig. You point it at a pile of `.java`
files and it parses, checks, and runs them directly. No `javac`, no `.class` files, no ClassLoader,
no HotSpot.

The pitch: **Java with minimal changes, plus superpowers Java doesn't have.** Take an existing
plain Java app (not Spring, not Hibernate), let an AI do the mechanical porting, and get:

- Cold starts in milliseconds, a small static binary, and low memory, so serverless is boring.
- Reified generics, including `List<int>`.
- Zig-style comptime instead of runtime reflection frameworks.
- Virtual threads as the only kind of thread.
- Real structural hot reload.
- A build system that's a Java file, not an XML religion.

The approach is bombastic on purpose. Find the parts of Java and the JVM that are expensive to
build or just bad ideas, and don't build them. Legacy code that depends on those parts gets
rewritten, not accommodated. Every break goes in the [porting notes](#porting-notes) so the rewrite
is mechanical.

New here? [Where we are](#where-we-are) says what's next, and the [code map](#code-map) says where
everything lives.

## Why not native-image / SnapStart / Leyden

They exist and they work. They're also complexity stacked on complexity:

- [GraalVM native-image](https://www.graalvm.org/latest/reference-manual/native-image/) does a
  closed-world AOT compile of the whole JVM world, then needs reflection config files to claw back
  the dynamism it removed. Builds are slow and heavy.
- [SnapStart](https://docs.aws.amazon.com/lambda/latest/dg/snapstart.html) boots a full JVM, then
  snapshots the microVM so you don't pay for it twice. That's a workaround for a slow boot, not a
  fast boot.
- [Project Leyden](https://openjdk.org/projects/leyden/) is shaving the JVM's startup down from
  inside. Good work, but it still starts a JVM.

All three keep the full JVM model and then pay extra to hide its cost. javai asks the opposite
question: what happens if the dynamic machinery was never there?

## Prior art

Steal from all of these shamelessly.

| Project | What we take |
| --- | --- |
| [GWT JRE emulation](https://www.gwtproject.org/doc/latest/RefJreEmulation.html), [J2CL](https://github.com/google/j2cl) | Proof that a useful slice of `java.base` works with no reflection and no classloading. |
| [TeaVM](https://github.com/konsoletyper/teavm) | An Apache-2.0 class library built for "Java without a JVM." |
| [.NET generics](https://learn.microsoft.com/en-us/dotnet/csharp/programming-guide/generics/generics-in-the-runtime) | Reified generics: shared code for references, specialized code for value types. |
| [Kotlin](https://kotlinlang.org/spec/type-inference.html) | Local, bidirectional type inference that's predictable. |
| [Zig](https://ziglang.org/documentation/master/#comptime) | Comptime. Types as values. Generic code checked per instantiation. `@embedFile`. |
| [Erlang/BEAM](https://www.erlang.org/doc/system/code_loading.html) | Two-version hot code loading, reduction-counted preemptive green threads. |
| [Cargo](https://doc.rust-lang.org/cargo/) | Lockfiles, one obvious command per job, no plugin lifecycle. |
| [tools.build](https://clojure.org/guides/tools_build) | Builds are plain functions in the language itself. |
| [JSpecify](https://jspecify.dev/) | Standard nullness annotations, including `@NullMarked` per package. |

## Ground rules

1. **`.java` files are plain Java.** They should compile with javac and look normal in any IDE.
2. **Superset syntax lives in `.javai` files.** Comptime, `List<int>`, `new T[n]` and friends
   break javac, so they're only allowed in `.javai` files, and `javai lsp` is the editor story. See
   [file types](#file-types).
3. **Legacy compatibility is never a reason to make the runtime worse.** If supporting an old
   pattern costs complexity or speed, it goes in the porting notes instead.
4. **When we diverge from Java, fail loudly.** A checker error beats a silent behavior difference,
   so ports break at check time, not in production.
5. **Superpowers should feel elegant.** If a feature needs a mini-language you have to memorize,
   it's designed wrong.

## File types

Same deal as TypeScript's `.js` and `.ts`:

| Extension | Contains | javac |
| --- | --- | --- |
| `.java` | Plain Java 25. Superset syntax is a checker error ("rename to `.javai`"). | Compiles, file by file. |
| `.javai` | Java plus javai superset syntax. | Ignores it. |

- **Renaming `.java` to `.javai` is always safe**, since it's a strict superset. Ports start as all
  `.java` and promote files one at a time as they pick up superpowers.
- Package layout, public-class-matches-file-name, and imports work identically for both.
- A class can't be defined in both a `.java` and a `.javai` file.
- `.java` files may depend on `.javai` files. That means javac compatibility is **per file, not per
  project**: a plain `.java` file calling `Json.encode` from a `.javai` file is valid Java syntax that
  javac can't build. If you need a JVM build to keep working mid-port,
  `javai check --javac-compatible` flags `.java` files that reach into `.javai` code.
- `build.java` is plain Java. `build.javai` is allowed too, if you want comptime in a build.

## What we shed

| JVM / Java thing | Fate | Why |
| --- | --- | --- |
| Bytecode, `.class` files, verification | **Gone** | We run source. Nothing to verify. |
| ClassLoaders, dynamic class loading | **Gone** | The whole program is known up front. `Class.forName` works for classes in the program. |
| Runtime code generation (cglib, ByteBuddy, `Proxy`) | **Gone** | This is what Spring, Hibernate, and Mockito need. Comptime replaces it. |
| JIT | **Gone** | Interpreter only. See the performance section. |
| OS threads for Java code, Java Memory Model | **Gone** | Every thread is a green thread. See concurrency. |
| JNI and user-facing C FFI | **Gone** | Not needed. Native stuff lives inside the runtime. |
| JPMS modules, SecurityManager, finalizers | **Gone** | Nobody will miss them. |
| Java serialization (`Serializable`, `ObjectOutputStream`) | **Gone** | Marker interface only. Use comptime JSON. |
| Weak/soft/phantom references | **Faked** | Strong refs for now. Short-lived processes don't care. |
| Type erasure, raw types, unchecked casts | **Gone** | Reified generics. Raw types and unchecked casts are checker errors. |
| Checked exception enforcement | **Gone** | `throws` clauses parse and are ignored, like Kotlin. |
| JDK `HashMap` iteration order | **Gone** | `HashMap` is insertion-ordered. |
| `Integer` cache identity (`==` on boxes) | **Gone** | `==` on boxed types is a checker error. |
| `invokedynamic`, method handles | **Gone** | Lambdas are just function objects. |
| Maven, Gradle | **Gone** | `build.java`. AI ports the old build file. |

## What we keep

The core semantics stay real Java, because that's what makes porting mechanical:

- Classes, abstract classes, interfaces with default and static methods, single inheritance,
  virtual dispatch, `super`, constructors and constructor chaining.
- Inner, nested static, local, and anonymous classes.
- Enums with bodies, records, sealed types, pattern matching, switch expressions.
- `null` (with optional checking, see below), `NullPointerException`, `ClassCastException`,
  `ArrayIndexOutOfBoundsException`, `ArithmeticException` on integer divide by zero.
- Exceptions, `try/catch/finally`, try-with-resources.
- Exact primitive semantics: 32-bit `int` wrapping, `long`, unsigned 16-bit `char`, IEEE floats,
  numeric promotion, compound assignment narrowing. Zig's wrapping operators (`+%`, `*%`) map onto
  this nicely.
- `String` with UTF-16 semantics (`charAt`, `length`, surrogates). Storage can be Latin-1 when
  possible, like the JDK's compact strings.
- Lazy class initialization in Java order.
- Lambdas, method references, varargs, enhanced for, labeled break/continue.
- `synchronized`, `wait`/`notify`, `java.util.concurrent` (on green threads).

Syntax target is **Java 25**, including
[compact source files](https://openjdk.org/jeps/512) (top-level methods, `void main()`), which
`build.java` relies on.

## The type checker

Java's type system is genuinely hard, and not in a good way. Generic method inference (JLS
[chapter 18](https://docs.oracle.com/javase/specs/jls/se25/html/jls-18.html)) is a constraint solver
tangled up with overload resolution and lambda typing. Wildcards make subtyping
[Turing complete](https://arxiv.org/abs/1605.05274), and the whole thing is
[unsound](https://dl.acm.org/doi/10.1145/2983990.2984004) anyway. TypeScript's complexity without
TypeScript's expressiveness, and Hindley-Milner is off the table because subtyping plus overloading
kills principal types. Worst of both worlds.

So javai's checker is **stricter and simpler than javac**:

- **Local, bidirectional inference.** Generic method calls infer type arguments from their argument
  types and the expected type. Lambdas get their types from the expected functional interface. No
  global constraint solving.
- **When inference gives up, it's an error, not a guess.** The fix is explicit type arguments
  (`Collections.<String>emptyList()`), which is still valid Java. Exactly the kind of mechanical
  edit an AI port is good at.
- **No raw types, no unchecked casts.** That plus reification gets us much closer to sound.
- **Wildcards stay**, common use-site forms only (`? extends T`, `? super T`). Exotic capture cases
  are errors with a suggested rewrite. Exact scope gets decided once real code shows up.
- **Overload resolution follows Java's phases** (no boxing, then boxing, then varargs).
- **Comptime-dependent code is checked per instantiation**, like Zig. See comptime.

### One checker for the runtime and the tools

The checker is a library, not a pass buried in the interpreter:

| Consumer | Needs |
| --- | --- |
| `javai run` / `javai build` | Resolved types, slots, and method targets for lowering. |
| `javai check` | Errors with spans and suggested fixes, for CI and AI porting loops. |
| `javai lsp` | Error recovery, incremental re-checking, hover types, go-to-definition. |
| `javai dev` (hot reload) | A dependency graph to know what to re-check when a file changes. |

Designing for the LSP from day one (error recovery, spans on everything, incremental by file) is
much cheaper than retrofitting it. It also makes porting a loop: `javai check`, hand the errors to
an AI, repeat until clean.

### Null

We keep Java's `null` and check [JSpecify](https://jspecify.dev/) annotations, with two levels:

- **Ported code (default).** JSpecify semantics: `@Nullable` is checked, unannotated types are
  "unspecified" and the checker stays quiet about them. Ported code compiles without a wall of
  errors.
- **`@NullMarked` packages (opt-in).** Non-null by default, `@Nullable` where you mean it,
  Kotlin-strict. New code and finished ports should live here.

Using JSpecify's own annotations means plain `.java` files stay valid Java and other tools
(NullAway, IntelliJ) agree with us.

How it's built: the checker records a nullness (nullable, non-null, unspecified) for every field,
parameter and return, then a separate flow pass (`src/check/nullness.zig`) walks each method's
typed IR. It narrows locals and `this.field` on `x != null`, early returns, `&&`/`||`, `instanceof`
and assignments, and it reports dereferencing, passing, returning or storing a possibly-null value
where non-null is required. Outside `@NullMarked` code a `null` literal counts as unspecified, so
ported code only hears about values somebody explicitly marked `@Nullable`. `@NullMarked` and
`@NullUnmarked` work on classes and methods, and nested and local classes inherit them.

## Reified generics

Generic type arguments are real at runtime:

- `new T[n]`, `T.class`, and `x instanceof List<String>` all work.
- `new T()` works when `T` has the marker bound: `<T extends Constructible>`. The checker enforces
  that every instantiation has an accessible no-arg constructor.
- `List<int>`, `Map<String, double>` with no boxing.
- Comptime sees full generic types, so a JSON encoder knows a field is `List<Order>`, not `List`.

How it works, borrowed from .NET:

- Every object already has a class pointer. `ArrayList<String>` and `ArrayList<Order>` are distinct,
  interned runtime classes pointing at the same method bodies. **Zero per-object overhead.**
- **Reference type arguments share code.** One lowered copy of `ArrayList` serves every reference
  instantiation.
- **Primitive type arguments get specialized code.** `ArrayList<int>` gets its own lowered methods
  with an `int[]` backing store.
- **Comptime-dependent code is specialized per type argument**, references included, since
  unrolling over `T.fields()` produces different code for every `T`.

Lowering is lazy, so you only pay for specializations you actually use.

What's built so far, and the decisions that came out of building it:

- **Where `T` comes from at runtime.** A class's type variables are read off `this`'s runtime
  class. Each instantiation carries a binding for every type variable in its ancestry, computed
  from per-class templates when it's interned. A generic method's type variables are hidden
  trailing parameters, so lambdas and local classes capture them like any other local.
- **`.java` files only get what javac accepts.** In a `.java` file the visible change is that
  `(T) x` and `(List<String>) x` are real checked casts instead of unchecked ones. `new T[n]`,
  `T.class`, `instanceof T` and `instanceof List<String>` need a `.javai` file.
- **`(T[]) objectArray` is an error.** With reification it would always throw once `T` is known, and
  it's the classic `ArrayList` trick, so the checker says so up front.
- **`getClass()` returns the erased class.** `box.getClass() == Box.class` stays true, because plenty
  of `equals` methods depend on it. The instantiation is internal for now and will be exposed
  through a `javai.*` API.
- **`List<int>` is checked again with `E = int`.** `ArrayList<int>` is its own class, made by running
  the checker over the same source with `E` fixed to `int`, the first time somebody asks for it. So
  `E[]` really is an `int[]` and a field of type `E` really is an `int` in the object. `Map<String, int>`
  only fixes `V` and keeps sharing code over `K`. Generic methods work the same way, overrides
  included. Errors in there say which type argument caused them: `... (with T = int)`.
- **`List<int>` and `List<Integer>` are unrelated types.** Same for `List<?>`, which means "any
  reference instantiation". Their objects have different layouts, so letting one pass as the other
  would need a boxing bridge on every method. A `List<int>` never equals a `List<Integer>`, and
  `getClass()` on one says `java.util.ArrayList<int>`. Inside a specialized class, its own `Box<?>`
  means "the same primitives as me", so a normal `equals` keeps working.
- **`@Nullable T` is the box when `T` is a primitive.** `Map<String, int>.get` returns an `Integer`
  so a missing key can still be null. `getOrDefault` returns a plain `int`. The library has to
  annotate every place null flows, and a missed one is a checker error, not a crash.
- **Generic code keeps compiling for primitives.** `value == null` is just false and the dead branch
  is never checked, `value.hashCode()` and friends go straight to the static version on the box, and
  comparing a `T` with an `Object` compares values.
- **Primitives are never inferred out of thin air.** `List.of(1, 2)` is still a `List<Integer>`, like
  javac. You get `int` by writing it (`List.<int>of(1, 2)`) or from a target type that says it.
- **Lambdas and anonymous classes know their type arguments.** One created in a generic method
  carries that method's `T`, so a `Comparator<String>` from `Comparator.comparing` survives the
  checked cast when it comes back out of a list.

## Comptime

Comptime is the superpower everything else leans on, so it gets the full Zig treatment, not an
annotation-processor imitation. The whole idea fits in three sentences:

1. **`comptime` means "run this while checking, not while running."** It goes in front of an
   expression, a variable, a block, `if`, `for`, or `switch`.
2. **Types are values at comptime.** A generic parameter `T` is a value you can switch on, loop
   over, and ask questions of.
3. **The reflection API and the comptime API are the same API.** `T.fields()`, `f.name()`,
   `f.get(value)`. At runtime that's reflection. Inside comptime it vanishes into direct field
   reads.

No quoting, no syntax trees, no template language. It's Java that runs earlier. That's the
elegance test: if you know Java and reflection, you already know comptime.

### What it looks like

A JSON encoder with zero runtime reflection:

```java
public final class Json {
    public static <T> String encode(T value) {
        var out = new StringBuilder();
        write(out, value);
        return out.toString();
    }

    static <T> void write(StringBuilder out, T value) {
        comptime switch (T) {
            case String -> writeString(out, value);
            case int, long, double, boolean -> out.append(value);
            case List<var E> -> {
                out.append('[');
                for (int i = 0; i < value.size(); i++) {
                    if (i > 0) out.append(',');
                    write(out, value.get(i));
                }
                out.append(']');
            }
            case Record -> {
                out.append('{');
                comptime for (var f : T.fields()) {
                    comptime if (f.index() > 0) out.append(',');
                    writeString(out, f.name());
                    out.append(':');
                    write(out, f.get(value));
                }
                out.append('}');
            }
            default -> Comptime.error("can't encode " + T.name());
        }
    }
}
```

For `Json.encode(order)`, the `Record` branch unrolls into one direct field read per record
component. The `String` branch doesn't even exist in that instantiation. `List<var E>` binds the
element type so the recursive `write` call specializes on it.

That's also why comptime-dependent code is **checked per instantiation**: inside `case String`,
`value` is known to be a `String`, and the checker only ever looks at that branch when `T` really
is `String`. The trade-off, same as Zig's, is that some errors show up where a generic is used
instead of where it's defined. Worth it.

The full version of that encoder is `tests/programs/JsonEncode.javai`, and its output matches a
reflection version running on the JDK.

### What works today

| You write | What it does |
| --- | --- |
| `comptime switch (T) { case int, String -> ... }` | Keeps only the first case that fits. Works as a statement or an expression |
| `case List<var E>`, `case Map<String, var V>`, `case var E[]` | Matches and names the part you need, as a type you can use inside that case |
| `comptime for (var f : T.fields())` | Repeats the body once per field. `break` and `continue` work |
| `comptime if (f.name().equals("id"))` | Keeps one branch. The other one is never checked |
| `T.name()`, `T.simpleName()`, `T.fields()` | The type's name with and without type arguments, and its fields |
| `comptime for (var S : T.permits())` | Every concrete type a sealed type can be. `S` works as a type inside the loop |
| `T.create(field -> read(field.name()))` | Makes a record, working out the value of each field with its real type |
| `T.valueOf(text)`, `T.values()` | Any static method of `T` |
| `f.name()`, `f.index()`, `f.type()`, `f.acceptsNull()`, `f.get(object)` | One field. `get` has the field's real type, so an `int` stays an `int` |
| `comptime var fields = T.fields();` | A name for something known at comptime |
| `static final comptime int[] CRC = crcTable();` | Runs `crcTable()` while checking and keeps the result |
| `comptime fib(20)` | The same thing in the middle of an expression |
| `static int power(int base, comptime int exponent)` | A version of the method per `exponent`, which is a constant inside it |
| `comptime for (int i = 0; i < size; i++)`, `comptime for (String name : NAMES)` | Unrolls over a count, an array or a collection |
| `Comptime.embed("query.sql")` | The text of a file next to the source, or below it |
| `Comptime.error("...")` | Your own checker error, like Zig's `@compileError` |

How it behaves, so nothing here is a surprise:

- **You never mark a method as special.** If a generic method uses comptime on its own type
  parameters, or passes them to a method that does, javai makes a version of it per type. That's why
  `encode` in the example is a plain generic method.
- **A case matches when a `T` would fit there**, the same as a pattern. `case Record` takes every
  record, and `ArrayList<int>` fits `case List<var E>` with `E = int`. There's no cast and no extra
  variable, because in that version `value` already has the real type.
- **No match is an error**, so leaving out `default` is a fine way to say "only these types".
- **Arguments and targets keep their real type.** `encode(5)` runs with `T = int`, not `Integer`, and
  so does `int n = decode(text)`. Regular generic methods still box, like javac.
- **`fields()` is for records and classes.** Interfaces, enums and `Object` are errors, so you don't
  ship `{}` by accident. Records read through an accessor if you wrote one. Private fields of
  someone else's class stay private.
- **These methods can't be overridden.** The caller has to know exactly which version it's getting.
- **Errors say where they came from**:
  `can't encode Thread (with T = Thread, called from Main.javai:57:9)`.
- **`comptime` is still a normal name.** It only means something in front of `if`, `for`, `switch`,
  a declaration or a value, and only in `.javai` files.

### Running code while checking

When something isn't a simple constant, the checker wraps it in a little method, finds every method
it can reach, and runs it in the same VM your program uses. The result goes into the program as data.
That's the whole trick, and it has some nice consequences:

- **It's just your code.** No separate comptime language. Delete the word `comptime` and you get the
  same output, only computed later. `ComptimeValues` in `tests/programs` is checked against the JDK
  that way.
- **Real objects come through**: arrays, strings, records, lists, maps, enum constants. A `HashMap`
  keeps its buckets, so it iterates in the same order.
- **A comptime value is one object**, like any `static final`. If you change the list, everybody sees
  it.
- **Reading a local is an error.** `n is only known when the program runs, so it can't be used at
  comptime`.
- **Static fields get initialized one at a time, when something needs them.** Static blocks don't run.
- **Exceptions and endless loops are checker errors**, pointing at the line that asked.
- **Code after a comptime return doesn't exist.** `comptime if (exponent == 0) return 1;` ends that
  version, which is how a comptime recursion stops.

Each value that needs running costs about a millisecond of checking.

### JSON

`javai.json.Json` is the first library built on all this, and it's under 600 lines of plain-looking
Java. It works from `.java` files too, since calling it is ordinary Java.

```java
record Order(long id, Status status, List<Line> lines) {}

String text = Json.encode(order);
Order order = Json.decode(text);
```

- **The type comes from where the value goes**, so there's no `Order.class` to pass. Use
  `Json.<Order>decode(text)` when there's no variable to look at.
- **Types it can't handle are errors before the program runs**, at your call, with the way there:
  `can't write Thread as JSON (found in Job, in List<Job>)`.
- **Bad JSON says where**: `lines[1].quantity should be a whole number, not "two"`.
- **Sealed types get a `"type"` field** with the record's name. Enums that stand for a sealed type are
  just their name.
- **A missing field reads as null**, unless the record is `@NullMarked`. Then it has to be there,
  apart from `@Nullable` and `Optional` ones. Unknown fields are ignored.
- **Numbers keep their digits** until they know what they're becoming, so a 64-bit id survives.
- `Json.parse` gives you a `JsonValue`, a sealed type of records you can take apart with patterns.

**TODO, later:**

- Regular classes. Only records work today, since `T.create` needs a constructor that takes every
  field.
- Renaming a key, probably `@Json.Name("order_id")`. That needs a way to read a field's annotations
  at comptime.
- Map keys that aren't strings: numbers and enums first.
- Pretty printing.

### Rules

- **Full language, no I/O.** Comptime code can call anything in the program and the class library.
  Calls into effectful natives (clock, env, random, network, filesystem) are checker errors.
- **Files come in through `Comptime.embed`**, and only from the source file's own folder or below.
  A path can also start at the project folder if `build.java` declares it with
  `comptimeInputs("schemas/")`.
- **Comptime doesn't add members to existing classes.** The Zig way is generic functions specialized
  per type (`Json.encode(order)`), not injecting `order.toJson()`. That sidesteps the "generated
  members are invisible to every other tool" problem completely.
- **Plain syntactic macros are parked.** Only add them if comptime can't do something real.

### Lombok

Lombok is everywhere in legacy code, and it *does* inject members (`@Data`, `@Getter`,
`@Builder`, `@Value`). So the checker supports Lombok's annotations as a **built-in compatibility
shim**, not as a user-facing macro feature. Lombok code ports unmodified. New code should use
records.

## Concurrency: green threads all the way down

Every Java thread is a green thread. `new Thread(...)`, `Thread.ofVirtual()`, `Executors`, all of
it. They all run on **one OS thread** with an event loop underneath. No global lock, because
there's nothing to lock against.

| Piece | Design |
| --- | --- |
| Scheduling | Preemptive, Erlang-style. The interpreter counts reductions and yields at calls and backward branches. A tight loop can't starve anyone. |
| Blocking I/O | Natives submit to the event loop (epoll/kqueue/io_uring, WASI poll later) and park the green thread. |
| Syscalls with no async form | Handed to a small pool of OS worker threads that never touch the Java heap. |
| `synchronized`, `wait`/`notify` | Green monitors. Still needed, since preemption can land mid-critical-section. Cheap, no atomics. |
| `volatile`, atomics | Trivial. One OS thread means no memory model to speak of. The scheduler only switches threads at calls and backward jumps, so a method body with neither runs start to finish. `AtomicInteger` and friends are plain field updates that lean on this, so keep it true. |
| GC | Every parked thread is stopped at a known point with its frames on the heap, so roots are precise and there's no safepoint protocol. |
| Hot reload | Swaps happen between scheduler slices. |

What we give up is CPU parallelism. A classic Lambda invocation doesn't get much of that anyway, and
this model is the one that works unchanged on WASM.

### Foundations that have to be right from milestone 1

These are cheap now and miserable to retrofit, so they're non-negotiable from the start:

1. **Java frames never live on the Zig native stack.** The interpreter loop doesn't recurse per Java
   call. Frames live in heap-allocated, growable per-thread stacks, so any thread can be suspended
   at any yield point.
2. **Natives are leaf functions.** A Zig native can't call back into Java. Anything that needs a
   callback (sorting with a `Comparator`, `forEach`) is written in Java, or as a native that returns
   to the interpreter with a "call this, then resume me" request.
3. **Yield checks exist in the bytecode from day one**, even while there's only one thread.

Where those stand today: each `Vm.Thread` owns its frames and registers as heap `ArrayList`s
(1 holds). Natives don't call Java, apart from `callJava` printing an uncaught exception at the
very top (2 holds). `Vm.tick` counts reductions on every call and backward jump, and when the
budget runs out with another thread ready it raises `error.Preempted` (3 holds).

### What works today

The scheduler lives in `src/vm/vm.zig` (`schedule`, `park`, `wake`). A native that has to block
(`sleep0`, `join0`, `wait0`, `monitorEnter`) sets the thread's wait state and returns
`error.Parked`. Whoever wakes it writes the native's result into the register the call was going
to fill, so the Java side just checks a number: 0 for normal, 1 for interrupted, and
`Thread.java` throws `InterruptedException` itself.

- `Thread`: platform and virtual builders, `start`, `join` with and without a timeout, `sleep`,
  `yield`, `interrupt`, daemons, `getState`, uncaught exception handlers, `holdsLock`.
- `synchronized` blocks and methods are desugared in the checker into `monitorEnter`, a
  `try`, and `monitorExit` in the `finally`. Static methods lock their `Class` object.
- `wait`, `notify` and `notifyAll`, with `IllegalMonitorStateException`, timeouts, and the lock
  taken back in full (reentrant depth included) before `wait` returns.
- Locks and notifies are handed out first come, first served.
- A thread that reaches a class another thread is still initializing waits for it.
- When every thread is waiting on another one, javai prints who waits on what and exits with 1
  instead of hanging.
- An uncaught exception in main is held until the other non-daemon threads finish, like the JDK.
- Comptime can't start threads, and anything that would block at comptime is a checker error.

`java.util.concurrent` is hand-written in Java on top of those monitors, not ported. TeaVM's
version assumes a single thread that never gets preempted, so its "concurrent" classes are plain
collections that would corrupt themselves here.

| Area | What's there |
| --- | --- |
| Executors | `ExecutorService`, `ThreadPoolExecutor` (the JDK's algorithm: core threads, then the queue, then extra threads up to the max, then reject, plus the rejection policies), `Executors` fixed, cached, single and virtual-thread-per-task pools, `FutureTask`, `invokeAll`/`invokeAny`, `ExecutorCompletionService`, `close()` for try-with-resources |
| Scheduling | `ScheduledThreadPoolExecutor` with `schedule`, `scheduleAtFixedRate`, `scheduleWithFixedDelay` and the three shutdown policies, `newScheduledThreadPool`, `newSingleThreadScheduledExecutor`, `DelayQueue` |
| Coordination | `CountDownLatch`, `Semaphore`, `CyclicBarrier`, `TimeUnit` |
| Locks | `ReentrantLock` and `ReentrantReadWriteLock` with `Condition`s |
| Atomics | `AtomicInteger`, `AtomicLong`, `AtomicBoolean`, `AtomicReference`, `LongAdder` |
| Collections | `ConcurrentHashMap` (with `newKeySet`), `CopyOnWriteArrayList` and `CopyOnWriteArraySet`, `LinkedBlockingQueue`, `ArrayBlockingQueue`, `SynchronousQueue`, `ConcurrentLinkedQueue` |
| Futures | `CompletableFuture` and `CompletionStage`, all of it: async variants, `allOf`/`anyOf`, `orTimeout`, `completeOnTimeout`, `delayedExecutor` |
| `java.lang` | `ThreadLocal`, with `withInitial` |

Every lock and queue is a monitor with `wait`/`notifyAll` inside. `ConcurrentHashMap` wraps a
`HashMap`, so it iterates in the JDK's order, and its iterators walk a snapshot, so changing the
map mid-loop is fine.

`CompletableFuture` copies the JDK where it shows:
- Exceptions get wrapped in `CompletionException` at the same points, so `exceptionally` and
  `handle` see the same thing they would on Java.
- Dependents run newest first.
- Async work runs on daemon threads named `ForkJoinPool.commonPool-worker-N`, even though there's
  no `ForkJoinPool` behind them.

Completing a future doesn't recurse into its dependents. They go onto a per-thread list (a
`ThreadLocal`) that one loop drains, which is how a chain of 100,000 `thenApply`s still completes.

`ScheduledThreadPoolExecutor` is the JDK's design on top of our `ThreadPoolExecutor`. Its work
queue only hands out a task once its delay is up, and a periodic task puts itself back on the
queue after each run.

`tests/programs/Threads.java`, `Monitors.java`, `Concurrent.java`, `Futures.java`,
`ThreadLocals.java` and `Scheduled.java` are the golden tests, all checked against the JDK. The race in `Monitors.java` loses about a quarter of its updates with the
locks taken out, so it actually proves something.

### File I/O and the event loop

Files came before sockets. They're what the TeaVM import script needs to become a javai task, and
far more programs read a file than open a socket. The plumbing is the same for both: park the
green thread, do the work somewhere else, wake it with the result.

**How the VM side works** (`src/vm/files.zig`, plus `collectFinished` and `nextReady` in
`src/vm/vm.zig`):

1. **A handle table.** `open` puts a `std.Io.File` in `vm.handles` and gives Java its index.
   0, 1 and 2 are stdin, stdout and stderr, and writes to 1 and 2 go through the same writers
   `System.out` uses, so the output stays in order.
2. **Regular files run inline.** A read from a disk file can't be waited on with kqueue or epoll
   anyway, and it's fast, so it just happens on the main thread with a positional read.
3. **Streams go to a worker.** Stdin, pipes and other non-regular files can block forever. Those
   reads become a `Job` that runs on a `std.Io.Group`, and the thread parks in the `.io` wait
   state (it still reports `RUNNABLE`, like the JDK). The worker reads into its own buffer and
   never touches the Java heap. It sets the job's `done` flag and signals a `std.Io.Event`.
4. **Waking.** `collectFinished` copies the bytes into the Java array on the main thread and
   wakes the thread through `resume_into`, the same as `sleep0` and `join0`. `tick` calls it too,
   so a finished read doesn't wait for everyone else to go idle.
5. **Idle waiting.** When nothing's ready and a read is in flight, `nextReady` waits on the event
   with the earliest sleep deadline as its timeout, so input and timers both wake it. It's only a
   deadlock when nothing is ready, nothing has a deadline and no read is in flight.
6. **Exiting.** When the last non-daemon thread finishes, `deinit` cancels the group, which
   interrupts a daemon thread's blocked read instead of hanging the exit.

Before a stdin read parks, stdout and stderr get flushed, so a prompt printed with `print` shows
up before the program waits.

**Natives stay small.** `javai.internal.Native` has `open`, `read`, `write`, `close`,
`remaining`, `stat`, `list`, `mkdir`, `delete`, `rename`, `cwd`, `realPath` and `tempDir`.
Failures come back as negative codes, and the Java side turns them into the JDK's exceptions with
the JDK's messages. `String` got two natives of its own, for decoding and encoding bytes.

**The library side:**

| Area | What's there |
| --- | --- |
| `java.nio.file` | `Path` (a pure-Java Unix path), `Paths`, and `Files`: `readString`, `readAllBytes`, `readAllLines`, `write`, `writeString`, `newBufferedReader`/`Writer`, `newInputStream`/`OutputStream`, `exists`, `notExists`, `isDirectory`, `isRegularFile`, `isSymbolicLink`, `size`, `getLastModifiedTime`, `readAttributes` (basic only), `createDirectory`/`ies`, `createFile`, `createTempFile`/`Directory`, `delete`, `deleteIfExists`, `copy`, `move`, `mismatch`, `isSameFile`, `newDirectoryStream` (with globs and filters), `walkFileTree`. Plus the option enums, `FileVisitor`, `SimpleFileVisitor`, `FileTime`, and the exceptions |
| `java.io` | `File`, `FileInputStream`, `FileOutputStream`, `FileReader`, `FileWriter`, `Reader`, `BufferedReader`, `StringReader`, `InputStreamReader`, `OutputStreamWriter` with charsets, `PrintStream` and `PrintWriter` over any stream or file, plus the buffered, filter, byte-array and char-array classes ported from TeaVM |
| `java.nio.charset` | `Charset`, `StandardCharsets` with UTF-8, ISO-8859-1 and US-ASCII. `String` has its byte constructors and `getBytes` |
| Standard input | `System.in`, `IO.readln`, and `java.util.Scanner` (whitespace tokens, lines, the number and boolean readers, with the JDK's exceptions) |

Comptime can't touch files or stdin, the same as the clock: it's a checker error. Files a build
needs at comptime come in through `Comptime.embed`, which tracks them.

`tests/programs/FileBasics.java`, `FileStreams.java`, `StandardInput.java` and `ReadLines.java`
are the golden tests, checked against the JDK. The last two read their `.in` file, which the test
runner feeds through a real pipe. One more test in `tests/run_test.zig` holds the pipe's input back
for 300 ms and checks that another thread keeps printing while main is blocked reading it.

### Next: sockets and processes

Sockets come next, with kqueue/epoll readiness instead of a worker per read: `Socket`,
`ServerSocket`, then probably `HttpClient`. Then `ProcessBuilder`, which the `git` API for the import
task needs. WASI's poll comes last.

## Hot reload

The JVM can only hot-swap method bodies. We own the class model, so we can do structural reloads.
This is a dev-loop feature (`javai dev`), not something production Lambdas need.

1. A file changes. Re-parse it and re-check it plus everything that depends on it.
2. **If checking fails, the reload is rejected.** Errors show up, old code keeps running. Reloads
   are all-or-nothing.
3. If it passes, lower the changed methods and swap the class dispatch tables between scheduler
   slices.
4. **Frames already running old code finish on the old code** (Erlang's two-version rule). New calls
   go to the new code.
5. **Class layout changes migrate objects lazily.** Classes carry a version. When code touches an
   object with a stale version, fields matched by name keep their values, new fields get their
   initializer or default, removed fields drop, and fields whose type changed reset to default with
   a warning.
6. Static fields keep their values. Static initializers don't re-run unless you ask (`@ReloadInit`
   or a restart).

**Lambdas and method references:**

- **Lambdas keep the code they were created with.** A lambda body has no stable identity across
  edits, and guessing which new lambda is "the same one" is fragile.
- **Method references** (`Order::total`) bind to the class's dispatch slot, not to a specific
  bytecode body, so they pick up new code for free.

So long-lived callbacks that should track reloads can be written as method references.

## Runtime

### Values

Everything is statically typed, so values don't need tags. A slot is an untagged 64 bits, like JVM
locals. The GC finds pointers through per-function slot maps (which registers hold references).

### References are 32-bit offsets

**Decided, and not up for casual revisiting.** A reference is never a raw pointer. It's a `u32`
offset from the heap base, in 8-byte units, the same trick as the JVM's
[compressed oops](https://wiki.openjdk.org/display/HotSpot/CompressedOops):

| Property | Value |
| --- | --- |
| Representation | `u32`, object address = heap base + (ref << 3) |
| `null` | `0`. The first 8 bytes of the heap are reserved so no object lives there. |
| Max heap | 32 GB. Serverless apps live in the low hundreds of MB. |
| Field size | 4 bytes per reference field, half of a raw pointer |
| Object header | 8 bytes: a 32-bit class reference plus 32 bits of hash, lock, and GC bits |

Why it's locked in from the start:

- **Images load without patching.** A heap snapshot full of absolute pointers needs every pointer
  relocated on load, so startup time scales with heap size. Offsets mean the image is mapped as-is
  (`MAP_PRIVATE`, copy-on-write) and only the pages actually touched get faulted in.
- **Half the memory for reference-heavy data.** Java object graphs are mostly references.
- **WASM is 32-bit anyway.** The same representation works on wasm32 linear memory unchanged.
- **Retrofitting it is miserable.** Every load, store, GC trace, and native touches references.

The rule applies to everything that goes in an image, not just Java objects: class metadata,
method tables, bytecode, interned strings. **Nothing in an image holds an absolute address.** The
heap is one contiguous reserved virtual range (a reservation, committed as it grows), or wasm linear
memory on WASM.

### Execution

1. Parse into an AST (arena allocated per file, so reloading a file frees its arena).
2. Check: names, types, overloads, generic instantiations, comptime evaluation.
3. Lower to a compact **register bytecode**, lazily, one method at a time on first call.
4. Run it on the green thread scheduler.

[Crafting Interpreters](https://craftinginterpreters.com/) part III is the reference for this style
of VM, minus the parts that put frames on the native stack.

### Memory

A non-moving **mark-sweep** collector with segregated free lists for small sizes and first-fit for
big ones. No reference counting, since Java object graphs are full of cycles. One OS thread runs
Java, so GC is stop-the-world with no coordination. Serverless processes are short-lived and small,
the easiest GC workload there is.

How it works today:

- **Collections only happen between instructions.** Allocation never collects, it just bumps a
  counter. The interpreter loop checks the counter before each instruction, when every live
  reference is guaranteed to be in a register, a static, or a VM root. That means no rooting of Zig
  temporaries mid-instruction, ever.
- **Heap tracing is precise.** Every class knows the byte offsets of its reference fields, and
  reference arrays are traced element by element.
- **Root scanning is conservative, for now.** Registers and statics are untagged, so a value counts
  as a reference only if it lands exactly on an object start (tracked in a start bitmap). Since
  nothing moves, a false positive only keeps an object alive a little longer. Per-function slot maps
  can make this precise later without changing anything else.

## The class library

The language is maybe a third of the work. The rest is `java.base`: `String`, `StringBuilder`,
collections, streams, `regex`, `java.time`, `BigDecimal`, `java.text`, file and network I/O, JDBC,
logging.

**Java source is the default.** The library is Java code that javai compiles and runs like any
other program. That gets the semantics right for free (virtual `toString` on an uncaught exception
just works), the GC traces library objects like any others, every library line exercises the
compiler, and permissively licensed Java (TeaVM classlib, GWT's JRE emulation, both Apache-2.0) can
be ported. **Not OpenJDK's sources**: GPLv2 with Classpath Exception is a licensing conversation we
don't need.

**Zig only where it has to be.** A method is native only if it:

- touches the OS (I/O, clocks, environment, sockets),
- needs the raw memory layout (`String` internals, array allocation, `System.arraycopy`), or
- is a hot primitive loop an interpreter makes painfully slow (`indexOf`, `equals`, `hashCode`,
  number formatting and parsing).

Natives are leaf functions, tagged pure or effectful. `effectOf` in `src/vm/natives.zig` is a
switch over every native with no `else`, so a new native doesn't compile until you say whether it
reads the clock, prints, or does nothing outside the heap. Anything with an effect is a checker
error at comptime, checked in one place before the native runs.

**One source of truth, OpenJDK-style.** Every library class is declared in Java. Methods that need
Zig are marked `native`, and the runtime binds them by `Class.method(signature)`. There's no
separate builtin table: a class's whole API is readable in one place, and moving a method between
Java and Zig is a one-line change. When a method gets hot, write the Java version first and add a
Zig intrinsic later (HotSpot's `@IntrinsicCandidate` idea), so the Java version doubles as a
differential test for the native one.

**Decisions:**

| Question | Decision |
| --- | --- |
| API surface | `java.*` is strictly the JDK's API, so ported code just works. Superpowers live in `javai.*`. |
| Write or port | Hand-write a small, clean core (`String`, `StringBuilder`, `ArrayList`, `HashMap`, boxing classes, `Objects`), since it needs JDK iteration order and `List<int>` specialization. Port the long tail from TeaVM, with JDK golden tests as the oracle. See [Porting from TeaVM](#porting-from-teavm). |
| Boxing | `Integer` and friends are plain Java classes, `Integer.valueOf` cache and all. Reified primitive generics are what remove boxing, not tricks inside `Integer`. |

### Porting from TeaVM

[TeaVM's class library](https://github.com/konsoletyper/teavm/tree/master/classlib) is Apache-2.0,
written for "Java without a JVM", and still maintained, so it's where the long tail comes from.
`tools/teavm.mjs` does the importing:

```sh
node tools/teavm.mjs java.util.TreeMap java.util.TreeSet
```

1. It fetches the TeaVM commit pinned in `tools/teavm.json` into `~/.cache/javai/teavm`.
2. It translates each class you name: `TTreeMap` becomes `java.util.TreeMap`, `@Rename` methods get
   their real names, and every comment goes except the license header.
3. It applies the edits recorded for that class in `tools/teavm.json`.
4. It writes the files into `src/lib`, adds them to `src/library.zig`, and copies TeaVM's `LICENSE`
   and `NOTICE` into `licenses/teavm`.
5. It lists the TeaVM classes those files mention that javai doesn't have yet. You decide which of
   those come next.

Running it with no arguments imports everything in `tools/teavm.json` again, which is how to move to
a newer TeaVM commit. Then run `zig build test`. One of the tests checks every library method, even
the ones no program calls, so a ported class that doesn't check fails right away.

**The rules:**

- **Only what's asked for.** Following every reference pulls in 223 classes for a few collections
  (`LinkedList` alone drags in all of streams), so the script never follows references on its own.
- **Hand-written classes win.** The script refuses to overwrite a class that isn't in
  `tools/teavm.json`. To swap one of ours for TeaVM's, delete ours first.
- **Fix javai, not the port.** When ported code doesn't check, the problem is usually ours: so far
  that's been enum bodies, try-with-resources, diamond on anonymous classes, inherited member types,
  inferring generic calls from their target, and unchecked casts in library code. Those got fixed in
  the checker.
- **Edits are for TeaVM's own quirks.** Platform hooks, TeaVM-only API like `Comparator.NaturalOrder`,
  and the odd spot where javai's checker is still weaker than javac. Each edit is a `[from, to]` pair,
  and the script refuses an edit whose `from` no longer appears, so a TeaVM upgrade can't drop one
  silently.
- **Platform code is refused.** A class that uses `PlatformDetector`, `@JSBody` or the like isn't
  imported at all. Write ours, or record edits that cut the platform parts out.
- **License headers stay.** Apache-2.0 requires them, so ported files are the one place with
  comments.

**Later: a javai task instead of a Node script.** Once javai can do what the script does, it should
be a task in a `build.java` for this repo, so importing is `javai do teavm java.util.TreeMap`. It's
waiting on a Java API for running `git` (file I/O and walking directories are done), and either
`java.util.regex` or, better, translating with javai's own parser: rename names in the syntax tree
and drop comment tokens, which is sturdier than regexes and shows off the toolchain.

### Logging

`java.util.logging` acts like the JDK's default setup, so a program that logs prints the same thing
on javai as on Java:

```
Dec 17, 2026 4:05:45 PM com.example.Worker run
WARNING: slow: 1,234 ms for job
```

- The root logger is at `INFO` with a `ConsoleHandler` on stderr. Loggers get their level and
  handlers from their parents, the same name tree the JDK builds.
- `SimpleFormatter` uses the JDK's default format in local time, from `/etc/localtime`. The source
  class and method come from the stack, so a call inside a lambda says `lambda$main$1` like Java does.
- `{0}` parameters work, numbers get grouped like `1,234`, and a logged exception prints its full
  stack trace with `Caused by:` sections.
- Handlers, formatters, filters, `StreamHandler` and `LogManager.reset()` work for code that sets
  up its own logging.

It's written for javai, not ported: TeaVM's version is a stub that writes to the browser console.

### Startup cost

Compiling the library every run costs startup time, and it grows with the library. Here's how it
gets paid, in order:

1. **Lazy loading and lazy checking.** Each top-level library class lives in its own file
   (`src/lib/java/util/HashMap.java`, JDK layout), and `src/library.zig` indexes them by binary
   name at build time. A class is parsed and declared the first time a name resolves to it, and a
   method body is checked only once something can call it. It's the JVM's own model: Hello
   touches a small slice of the 321 library classes, and adding a class costs almost nothing
   until a program uses it (the 47 concurrency classes added about 0.15 ms to Hello).
2. **A precompiled library baked into the binary.** `build.zig` runs javai over the library and
   embeds the result. This is the deploy image design, applied to the library first. It lands in
   two parts:
   - **Parsed at build time (done).** `src/precompile.zig` parses every library class and writes
     the syntax trees with `src/syntax/codec.zig`, a format driven by `@typeInfo` over the AST
     types, so it can't drift from them. Strings point back into the embedded source, so decoding
     allocates nothing for text. A class still decodes only when a name resolves to it, and a
     library file that doesn't parse now fails the build instead of the first program that uses
     it.
   - **Checked and lowered at build time (done).** javac checks your code against the JDK's
     signatures in `ct.sym` and never sees a JDK method body, the JVM maps class metadata from a
     CDS archive, V8 starts from a heap snapshot, and CPython 3.11 compiles its core modules into
     the binary as static code objects. Nobody re-checks their standard library at startup, so
     we don't either. `src/precompile.zig` runs the real checker over the whole library at build
     time and writes three more things next to the syntax trees:
     1. **A signature table for the checker.** Classes, members, type parameters and
        supertypes, with fixed ids, written by `src/check/signatures.zig` from what the checker
        declared, so it can't drift from the checker. At runtime the library's ids are reserved
        up front, and a file is filled in from its entry (plus the files its signatures mention)
        the first time a name resolves to it. Nothing gets resolved or settled. A file's syntax
        trees are decoded the first time something reads them (a body to check, a constant, a
        sealed `permits` list), through `declOf`, `membersOf`, `methodDecl` and `fieldInit`.
        Files that use `comptime` or live in `javai.*` get theirs right away, since comptime
        analysis reads parameters and bodies all over the place.
     2. **The lowered library, an image** (`src/vm/image.zig`). Every library body is checked
        and lowered once. The image holds the bytecode classes (including array classes and
        reified generic instances), functions, strings, field offsets, vtable slots, and the
        interning tables lowering needs to carry on. At runtime the checker skips library bodies
        the image covers, lowering resumes from the image and only lowers your code, and a
        function's bytecode is decoded the first time it's called. The signature table reserves
        every id the image uses, so your classes and methods start right after it.
     3. **What each library body reaches.** Dependencies are checked by reachability, and
        library code reaches them through virtual calls (`AbstractCollection.toString` calling
        your `iterator()`). With library bodies no longer checked, the checker needs that call
        graph from somewhere else. So the build records what checking each library body reached,
        plus every library override of each method (class hierarchy analysis, which can only
        over-approximate). When a program has dependencies, the checker replays those records.
        Programs without dependencies skip it entirely.

     The syntax trees stay embedded for what still checks a library body at runtime:
     `List<int>` specializations, comptime versions, and comptime evaluation, which runs on its
     own lowering. A library file with a checker error now fails the build.

     **What's left:** for Hello, about 0.8 ms of every run still grows with the library:
     reserving its ids (placeholder entries for 2,270 methods), decoding the image's head,
     copying its tables into lowering and the VM, and VM setup. The fix is an image that's used
     in place instead of decoded and copied, which is milestone 8's job anyway.
3. **Intrinsics** for the hot paths where interpretation is too slow.

**Runtime-internal C libraries** (TLS, a Postgres client) via `@cImport` where they pay off. An
implementation detail, not an FFI users can call, and optional so a WASM build can leave them out.

## The build system

Builds are Java. Heavily inspired by Cargo (one obvious command per job, lockfiles, no lifecycle
phases) and Clojure's [tools.build](https://clojure.org/guides/tools_build) (a build is just
functions in your language).

A project is a directory with a `build.java`, which is a
[compact source file](https://openjdk.org/jeps/512) (valid Java 25):

```java
import javai.build.*;

Project project() {
    return Project.named("json-play")
        .version("0.1.0")
        .deps(deps())
        .comptimeInputs("schemas/");
}

List<Dependency> deps() {
    return List.of(
        Git.at("https://github.com/example/fastjson-ish", "a1b2c3d"),
        Maven.of("org.apache.commons:commons-lang3:3.17.0"),
        Maven.of("org.assertj:assertj-core:3.26.0").forTests());
}

void test(Build build, String... names) {
    build.exec("docker", "compose", "up", "-d");
    build.test(names);
}

void release(Build build) {
    build.check();
    build.test();
    build.image("dist/app.img", "com.acme.Handler");
}
```

- **`project()` returns data.** An immutable description of the project, built in plain Java. No
  XML, no Groovy DSL, no Kotlin DSL that's secretly a different language.
- **Every other top-level function is a task.** `javai do release` calls `release`. That's the
  entire plugin system. Parameters come from the command line, so `void release(Build b, String
  version)` runs as `javai do release 1.2.0`. `String`, `int`, `boolean` and a trailing `String...`
  work, and `javai do` on its own lists everything. Private functions are helpers, not tasks.
- **A function named `run`, `check` or `test` takes the place of that command.** `javai test` runs
  yours, and `build.test()` inside it is the built-in one. Same idea as overriding a method and
  calling `super`, without the class.
- **`Build` is what a task can do**: `check()`, `run(...)` and `exec("git", "tag", "v1")`. When a step
  fails, the task stops.
- **Built-in commands cover the normal jobs**, so most projects never write a task:

| Command | Does |
| --- | --- |
| `javai new <name>` | Scaffold a project. |
| `javai run` | Check and run `main`. |
| `javai check` | Type check everything, errors with suggested fixes. |
| `javai test` | Run tests. |
| `javai dev` | Run with hot reload. |
| `javai build` | Produce a deploy image. |
| `javai lsp` | Language server. |
| `javai deps` | Show the resolved dependency tree and why each version won. |
| `javai do <task>` | Run a function from `build.java`. |
| `javai port pom.xml` | Translate a Maven or Gradle build into `build.java` (AI assisted or best effort). |

**Programs with more than one file** work today, with or without a `build.java`:

- `javai run src/com/acme/App.java one two` runs `main` and passes the arguments along. The package
  at the top of the file says where the source folder starts.
- **Only the files it needs are read.** When the checker meets a class it doesn't know, it looks for
  `com/acme/Order.java` or `Order.javai`, the same lazy loading the class library uses. A broken file
  nobody touches doesn't stop you.
- **`javai check` looks at everything**: the folder you give it, or `src` if there is one.
- A class can share a file with another one, like javac allows. If a name isn't found, javai looks for
  the file in its package that declares it.
- `@NullMarked` in a `package-info.java` covers that package.

**Why a value and functions, and not `class Shop extends Project`?** The file already is a class, Java
25 just lets you skip the wrapper. What's left is whether settings are methods you override or one
value you return. With overriding, `dep()` instead of `deps()` is a silent no-op and your
dependencies vanish, questions and actions look the same, and sharing a setup means inheritance. With
a value, a typo is an error, and sharing is a function: `Project library(String name)`.

**Where `build.java` stands:** `new`, `run`, `check` and `do` work, from any folder inside the project.
`Project` knows its name, version, sources, tests, comptime inputs, and `main` for when more than one
class has one.

**TODO, build API the example uses that doesn't exist yet.** Calling any of these is a checker error
today:

| API | Needs first | Lands with |
| --- | --- | --- |
| `build.image(path, handler)` and `javai build` | Writing bytecode and a heap snapshot to a file, deciding which static initializers are safe to run ahead of time, and a runtime that starts from that file. See [Deploying](#deploying-the-image) | Milestone 8 |

**Dependencies** come from git or Maven Central:

```java
List<Dependency> deps() {
    return List.of(
        Maven.of("org.apache.commons:commons-lang3:3.17.0"),
        Maven.of("com.acme:billing:2.1").from("https://maven.acme.com/releases").without("commons-logging:commons-logging"),
        Git.at("https://github.com/acme/money", "a1b2c3d"),
        Git.at("git@github.com:acme/fakes.git", "a1b2c3d").folder("modules/core").forTests());
}
```

- **Maven libraries run from their `-sources.jar`.** Parents, properties, managed versions, BOMs,
  scopes, optional dependencies and exclusions all count. If a library you asked for has no sources,
  that's an error. If it's one further down, `javai deps` says `(no sources)` and you only find out if
  your code gets there.
- **Git takes only commits.** Ask for `main` and the error tells you which commit it's at right now, ready to
  paste.
- **`javai.lock` is what gets used.** It has exact versions, full commits and a SHA-256 for each
  library, so a run with a good lock never starts git or touches the network. If the content doesn't match, javai refuses.
  Commit it.
- **Libraries bring their own dependencies** if they have a `build.java`. Otherwise javai looks for
  `src/main/java`, then `src`.
- **One version of each.** The newest one asked for wins, not the one closest to you like in Maven.
  Your own `build.java` always wins, and if two git commits are unrelated you have to pick. `javai deps` shows who
  asked for what.
- **A library only has to work where you use it.** Its methods get checked when something reaches
  them, so one that needs a class we don't have doesn't stop you from using the rest. Chunks of
  Apache's `StringUtils` run unmodified today.
- Files live in `~/.javai`, or `JAVAI_HOME` if you set it.
- JUnit is built in, so declaring it does nothing. Ours gets used.

Checked against real Maven with seven libraries, from Guava to Spring Boot's web starter and the AWS S3
client (43 libraries). They agree everywhere except one version in Hibernate, where newest wins picks
2.1.1 and Maven picks 2.1.0.

`build.java` is checked and run by javai itself, and javai starts in milliseconds, so evaluating the
build file costs about 4 ms. The project comes back to Zig as `Json.encode(project())`, so
`javai.json` is dogfooded on every project command, and about 0.6 ms of that is specializing the
encoder for `Project`. Caching the description by content hash would get rid of most of it.

## Testing

A JUnit 5 subset, so ported tests run unmodified, leaning into the data-oriented parts.

```
$ javai test
FAIL shop.OrderTest  12 tests, 1 failed

shop.OrderTest addsALine
    lines[1].quantity: expected 2, but was 3
    tags["color"]: expected "red", but was "blue"
    at test/shop/OrderTest.java:25

12 tests, 1 failed, 3 ms
```

`javai test` runs everything in the test folder, `javai test receipt` runs whatever has that in its
name, and `javai test test/shop/CartTest.java` runs one file, with or without a project around it.

**Supported:**

- `@Test`, `@RepeatedTest`, `@BeforeEach`, `@AfterEach`, `@BeforeAll`, `@AfterAll`, `@Nested`,
  `@DisplayName`, `@Disabled`. Hooks and tests from an abstract base class work too.
- `@ParameterizedTest` with `@ValueSource`, `@CsvSource`, `@MethodSource` (with `Arguments` or one
  value at a time) and `@EnumSource`.
- `Assertions`: `assertEquals`, `assertNotEquals`, `assertTrue`/`False`, `assertNull`/`NotNull`,
  `assertSame`/`NotSame`, `assertArrayEquals`, `assertIterableEquals`, `assertInstanceOf`,
  `assertThrows`, `assertThrowsExactly`, `assertDoesNotThrow`, `assertAll` and `fail`.

**How it works:** javai reads the test files, then writes a small Java program that calls each test
directly, in the same package so nothing has to be public. No reflection, no scanning at runtime.
`assertEquals` uses comptime to know the real types on both sides, which is where the diffs come from.

**The data-oriented parts:**

- **Table tests with records.** A `@MethodSource` can return a `List` of records, and each record
  is handed to the test as one argument:

  ```java
  record Case(String input, Object expected) {}

  static List<Case> numbers() {
      return List.of(
          new Case("0", 0),
          new Case("-12", -12),
          new Case("1.5e3", 1500.0));
  }

  @ParameterizedTest
  @MethodSource("numbers")
  void parsesNumbers(Case c) {
      assertEquals(c.expected(), Json.parse(c.input()));
  }
  ```

- **Structural diffs.** `assertEquals` on records, lists, sets, maps, arrays and sealed types only
  prints what's different and where, not two giant `toString()` dumps. Long text gets compared line by
  line.
**Not supported:** the extension model (`@ExtendWith`), dynamic proxies, and therefore Mockito.
Mocks become hand-written fakes. Comptime-generated fakes from an interface are a good later
superpower.

## Deploying: the image

Parsing and checking a big app plus the class library on every cold start would eat the startup
budget, so `javai build` produces an image:

```sh
javai build -o dist/app.img
javai run dist/app.img
```

`build` checks, lowers, evaluates comptime, runs static initializers, and writes the bytecode plus a
**heap snapshot** to one file. `run` loads it (an `mmap` on Linux, a plain read on WASM) and starts.
We own the heap format, so the snapshot is our own memory layout written to disk.

### Which static initializers get snapshotted

GraalVM shipped build-time initialization as the default, got burned by it (shared random seeds,
stale timestamps, baked-in env vars), and switched to runtime-init by default. We can do better
because we own every native function:

- Every native in the Zig core is tagged **pure** or **effectful** (clock, env, random, filesystem,
  network, thread start).
- While `build` runs a class's static initializer, the interpreter **tracks taint**. If the
  initializer reaches an effectful native, directly or through other classes it initializes, the
  class is tainted.
- Reading a static field of a tainted class taints the reader too.
- Clean classes go in the snapshot. Tainted classes re-run their initializers at startup, in normal
  lazy order.
- Overrides: `@BuildInit` forces snapshotting (you're vouching for it), `@RuntimeInit` forces
  startup init.

It's the same `effectOf` tag comptime uses to forbid I/O, so it comes nearly free.

### Targets

- **AWS Lambda first.** `javai` is the `bootstrap` executable for a
  [custom runtime](https://docs.aws.amazon.com/lambda/latest/dg/runtimes-custom.html). It loads the
  image, polls the Runtime API, decodes the event with comptime JSON, and calls the handler. We ship
  `com.amazonaws.services.lambda.runtime.RequestHandler` and friends as tiny source files.
- **WASM later, and we don't paint ourselves out of it.** One OS thread for Java, leaf natives, an
  event-loop abstraction, optional C libraries, and an image that can be read instead of mapped all
  keep a WASI build possible.

## Performance, honestly

- **Startup:** the main win. Target under 20ms from process start to handler, with an image.
- **Memory:** no JIT, no code cache, no duplicated class metadata. A few MB plus live data.
- **Throughput:** an interpreter loses. Expect hot CPU loops to be 20 to 50 times slower than
  warmed-up HotSpot. Most serverless handlers wait on a database or HTTP call, so it usually won't
  matter. Primitive-specialized generics and comptime-unrolled code claw some back.

Rough expectations for startup (estimates, not measurements yet):

| Runtime | Hello world | Mid-size plain app, first response |
| --- | --- | --- |
| JVM (JDK 25, default CDS) | ~40ms | ~300ms to 1s+ |
| JVM + Leyden AOT cache | ~25ms | roughly half of the above |
| GraalVM native-image | ~5ms | ~10 to 50ms |
| javai, everything working | ~1 to 3ms | ~5 to 30ms |

The JVM's real cost isn't booting, it's loading, verifying, linking, and initializing thousands of
classes the first time they're touched, all while still interpreting. javai maps an image and
jumps to `main`. Honest take: that ties native-image (its image heap is the same trick as our
snapshot) rather than beating it. Our edge over native-image is everything around startup: builds
in seconds, no reflection config, hot reload, one runtime in dev and prod. On Lambda the platform's
own environment setup adds a fixed cost no runtime escapes, so the realistic target is Rust/Go
custom runtime territory.

### Benchmark plan

At milestone 8, three programs:

1. Hello world.
2. A JSON echo Lambda handler.
3. Something that touches a few hundred classes (a real ported library).

Each one runs on plain JDK 25, JDK 25 with an AOT cache, native-image, and javai. Measure process
start to first output locally (`hyperfine`), and `Init Duration` from CloudWatch on Lambda.

## Porting notes

Every deliberate break from Java. The checker catches the ones marked **error**. The rest are
silent behavior changes, so they're the ones to grep for.

| Java behavior | javai | Caught by |
| --- | --- | --- |
| Raw types (`List list`) | Not allowed | **error** |
| Unchecked casts (`(T) obj`, `(T[]) new Object[n]`) | Not allowed. Use `new T[n]`. | **error** |
| Generic call javac can infer but we can't | Add explicit type arguments | **error** |
| `==` on `Integer`/`Long`/etc. | Not allowed. Use `equals`. | **error** |
| Exotic wildcard capture | Rewrite with a named type parameter | **error** |
| Dynamic proxies, bytecode generation, Mockito | Not supported. Write fakes. | **error** (missing classes) |
| Java serialization | Not supported | **error** (missing classes) |
| Maven / Gradle build | `build.java` | `javai port` |
| `HashMap` / `HashSet` iteration order | Insertion order | silent |
| Checked exceptions | Not enforced | silent (only makes more code compile) |
| Weak/soft references | Behave as strong | silent |
| Threads | Green threads on one OS thread, no CPU parallelism | silent (slower, not wrong) |

Once this table gets big it wants to be its own doc.

## Code map

Where things live, in the order a program flows through them. You need Zig 0.17.1 or newer.
`zig build` makes `zig-out/bin/javai`, and `zig build test` runs everything (about a minute and a
half from cold, most of it precompiling the library).

| Path | What's in it |
| --- | --- |
| `src/main.zig` | The CLI. Picks the command and hands off to `run.zig` (a file) or `project.zig` (a `build.java`). |
| `src/syntax/` | `lexer.zig`, `parser.zig` (with error recovery) and `ast.zig`. `sexpr.zig` prints trees for `javai parse`, `codec.zig` is the binary tree format the precompiled library uses. |
| `src/check/checker.zig` | `Checker`: declares classes, resolves names and types across the program, decides what's reachable, and holds the helpers the other checker files share. |
| `src/check/method.zig` | `MethodChecker`: checks one body (statements, expressions, overloads, lambdas, patterns) and produces typed IR. The biggest file in the repo. |
| `src/check/inference.zig` | Local type inference for generic calls: bounds per type variable, solved without a global constraint solver. |
| `src/check/tir.zig`, `types.zig`, `generics.zig` | The typed IR, the type representation, and substitution. |
| `src/check/comptime.zig`, `evaluate.zig` | `comptime switch`/`if`/`for` and `T.fields()`, and running code while checking (lower, run in a VM, bake the result). |
| `src/check/nullness.zig` | The JSpecify flow pass over typed IR. `walk.zig` is the IR visitor it uses. |
| `src/check/signatures.zig` | The library's signature table and reach records, written at build time. |
| `src/vm/lower.zig`, `bytecode.zig` | Typed IR to register bytecode, lazily per method. |
| `src/vm/vm.zig`, `heap.zig` | The interpreter loop, class init, exceptions, the green-thread scheduler and monitors, and the 32-bit-ref mark-sweep heap. |
| `src/vm/natives.zig` | Every `native` method, as an enum keyed by `Class.method(signature)`. |
| `src/vm/image.zig` | The lowered library image format. |
| `src/lib/` | The Java class library. Every file has to be listed in `src/library.zig`. |
| `src/precompile.zig`, `precompiled.zig` | The build-time tool that parses, checks and lowers `src/lib`, and the runtime side that reads what it embedded. |
| `src/run.zig`, `sources.zig` | Running, checking and testing a file, and finding source files lazily by package. |
| `src/project.zig`, `tests.zig` | `build.java` projects and tasks, and the generated JUnit runner. |
| `src/dependencies.zig`, `git.zig`, `maven.zig`, `xml.zig`, `zip.zig` | Resolving and fetching dependencies, plus the POM and jar readers they need. |
| `src/unpack.zig` | What git and Maven share on disk: unpacking into a `.partial` folder, moving it into place, and the `.sha256` file next to it. |
| `tests/run_test.zig` | The program tests. A new `tests/programs/Foo.java` only runs once its name is in the `programs` (or `superset_programs`) list there. |
| `tests/projects/` | Project fixtures used by `tests/run_test.zig`. |
| `tools/teavm.*` | The TeaVM import script and its tests (`node --test tools/teavm.test.mjs`). |

## Milestones

Each one ends with something that runs. The early ones are aimed at a playground: writing small
programs (a JSON parser first) directly in javai.

1. **Hello, statics.** `build.zig`, lexer, and parser for full Java 25 syntax with error recovery.
   Static methods, primitives, control flow, `String` concat, `System.out.println`. Checker for the
   non-generic subset. Register bytecode with heap-allocated frames and yield checks. Arena
   everything, no GC yet.
2. **Objects.** Classes, fields, constructors, inheritance, interfaces, virtual dispatch,
   exceptions, arrays, `switch` (including patterns), enums, records, the mark-sweep GC. The
   exception hierarchy is the first class library code written in Java and run by javai itself.
3. **Generics.** Reified generics, local inference, lambdas, method references, inner, local, and
   anonymous classes (they share closure capture with lambdas), collections from a class library,
   `List<int>` specialization, JSpecify null checking. **Deliverable: a hand-written JSON parser in
   javai.**
4. **Comptime.** `comptime` expressions, `for`, `if`, `switch` on types, per-instantiation checking,
   `Comptime.embed`. **Deliverable: `Json.encode` / `Json.decode` with no reflection.**
5. **Build and test.** `build.java`, dependency resolution from Maven Central sources, `javai.lock`,
   the JUnit subset, structural diffs.
6. **Green threads and I/O.** Scheduler, reduction counting, event loop, monitors,
   `java.util.concurrent` basics, files and sockets.
7. **Hot reload.** `javai dev`, transactional reload, lazy object migration.
8. **Image and Lambda.** `javai build`, taint-tracked static init, heap snapshots, the Lambda
   bootstrap, a real handler deployed end to end. Measure cold start.
9. **Tooling and a real target.** `javai lsp`, `javai port`, Lombok shim. Pick a real project, port
   it, and track the percentage of its tests that pass. That number is the scoreboard.

## Where we are

Milestones 1 to 5 are done. Right now we're filling in the class library from TeaVM so real
libraries like Guava run (7 of 9 sample Guava calls work, up from 1). The library is now checked
and lowered at build time, so a run only checks your own code (Hello is 1.85 ms, `TreeMap` 3.2 ms).
Milestone 6 has started: green threads, monitors, `CompletableFuture`, scheduled executors, the core of `java.util.concurrent`, file I/O and stdin work. Sockets are next. Update this section whenever a step lands, so
whoever picks the work up next (or me, on another machine) knows where to start.

| Step | What | Status |
| --- | --- | --- |
| 1 | Builtins replaced with Java classes plus `native` bindings | Done |
| 2 | Lazy, per-method checking of the class library | Done |
| 3 | Generics, closures, reification, JSpecify null checking | Done |
| 4 | Lazy library loading and the hand-written core library (`String`, `StringBuilder`, collections, `Objects`, `Arrays`, `Formatter`), varargs, access control, static imports | Done |
| 5 | `List<int>` primitive specialization, see [Reified generics](#reified-generics) | Done |
| 6 | JSON parser written in javai, the milestone deliverable, plus the record patterns and sealed exhaustiveness it needed | Done |
| 7 | `comptime switch`, `if` and `for`, `T.fields()`, a version of the method per type, see [Comptime](#what-works-today) | Done |
| 8 | Running code while checking: comptime constants, parameters and loops, `Comptime.embed` | Done |
| 9 | `T.create`, `T.permits`, and `javai.json.Json` with `encode` and `decode`, which closes milestone 4 | Done |
| 10 | Programs with more than one file, program arguments, `javai check` | Done |
| 11 | `build.java`: `javai.build.Project`, tasks with arguments, `javai new`, `run`, `check` and `do` inside a project | Done |
| 12 | `javai test`: the JUnit subset, table tests, structural diffs, plus line numbers in stack traces | Done |
| 13 | Git dependencies: `Git.at`, `javai.lock`, `javai deps` | Done |
| 14 | Maven dependencies: `Maven.of`, POMs, version rules, source jars. Closes milestone 5 | Done |
| 15 | Library detour: porting from TeaVM, the language features ported code needed, stack traces, logging | In progress |
| 16 | Precompiled library: parsed, declared, checked and lowered at build time, see [Startup cost](#startup-cost) | Done |
| 17 | **Milestone 6: green threads and I/O.** Threads, monitors, `wait`/`notify`, `CompletableFuture`, scheduled executors and the core of `java.util.concurrent` done, see [What works today](#what-works-today-1). File I/O and stdin done too, see [File I/O and the event loop](#file-io-and-the-event-loop). Sockets are next, see [Next: sockets and processes](#next-sockets-and-processes) | **In progress** |

**The JSON parser** is `tests/programs/JsonParser.java`. A sealed `JsonValue` made of records, with
rendering, lookups and transforms each written as one pattern switch. The library
`javai.json.Json` agreed with it on 400 generated documents, half of them broken on purpose.

**How we verify a step**, the same every time:

1. `zig build test`, which runs the unit tests and every program in `tests/programs`.
2. Golden outputs come from JDK 25. Generate them from an isolated copy of the file, since
   `java Foo.java` also compiles sibling files in the same folder. Projects in `tests/projects` get
   built with `javac` first, because the JDK's source launcher can't find a class that lives in
   another class's file.
3. `zig fmt --check src tests build.zig`.
4. For `.javai` programs that use primitive type arguments, swap them for their boxes and run that on
   the JDK. The output should match, except where the two types are compared with each other.
5. Update the Known gaps table and this section.

## Known gaps

Things javai gets wrong or refuses today. When a gap gets fixed, delete its row.

| Gap | What happens today | Planned fix |
| --- | --- | --- |
| Library classes that don't exist yet: `LinkedList`, `Random`, streams, `java.util.regex` | `cannot find class` | Ported from TeaVM as real code asks for them |
| `String.split` takes literal patterns and `\\s+` only | Any other regex throws `UnsupportedOperationException` | With `java.util.regex` |
| `String.format` covers `%s %d %f %e %x %o %c %b %h %n %%` with width, precision and the `-0+ ,(` flags | `%g`, `%a`, dates and `Locale` throw `UnknownFormatConversionException` | When real code asks |
| A few library signatures are tighter than the JDK's: `Arrays.sort(T[])` and `Collections.max` need `T extends Comparable<? super T>`, `Collections.reverse` and `swap` take `List<T>` | Rare calls the JDK accepts get rejected | When the checker handles intersection bounds and wildcard capture |
| `HashMap` bins never become trees | Order inside a bin with 8 or more colliding keys can differ from the JDK, whose own order there depends on identity hashes | Not scheduled |
| `Set.of` and `Map.of` iterate in insertion order | The JDK randomizes this order per run, so no program can depend on it | Deliberate |
| `Collections.unmodifiableList` copies | Later changes to the source list don't show through | When something needs the live view |
| `Math.sin`, `log` and friends use Zig's math, not fdlibm | The last bit can differ from `StrictMath` | Port fdlibm if a golden test trips on it |
| Library code isn't access checked | Only user code gets `private`/package/`protected` errors, so the library can share helpers across packages the way the JDK does with internal APIs | Deliberate |
| Explicit type arguments aren't checked against bounds | `Box<Foo>` passes even if `Foo` breaks `T`'s bound | Before `javai check` ships |
| Inference picks one common type, never an intersection | Two records that share two interfaces infer the first shared one, where javac keeps both | When real code trips on it |
| Wildcard capture is approximated | A few javac-legal calls through wildcards get rejected. Two ported TeaVM files carry an edit with a cast to get around it | See the wildcard open question |
| Generic constructors (`<T> Foo(T value)`) | Checker error | Not scheduled |
| A `case` hidden behind an earlier one | Accepted and never runs, where javac says it's dominated | Before `javai check` ships |
| Primitive patterns (`case int i`, a Java preview) | Checker error outside of specialized code | When Java finalizes them |
| An exception thrown inside an inlined `finally` can be caught by the same `try` | Wrong control flow in a rare case | Not scheduled |
| `\uXXXX` escapes outside string and char literals | Lexer doesn't translate them | Not scheduled |
| `Character` only knows ASCII letters, digits and case | `Character.isLetter('é')` is false | Needs Unicode tables |
| Maven version ranges | `[1.0,2.0)` uses 1.0, since we don't ask the server what exists | When a library needs it |
| Private Maven repositories with a login, classifiers, snapshots | Not supported | When somebody needs one |
| A dependency's `comptimeInputs`, git submodules and LFS | Not read, so a library can only embed files next to its source | When a library needs it |
| JDK classes that real libraries ask for first: `Spliterator`, `AbstractSequentialList`, `BitSet`, `java.lang.reflect.Array`, streams | The library methods that use them are checker errors | The next round of porting |
| `Locale` only has languages, countries and the usual constants | No display names or locale-specific formatting, and the default is always `en_US` | When real code asks |
| Part of every run grows with the size of the library | Hello starts in 1.85 ms, programs that log or use `TreeMap` in 3.2 to 3.6 ms. About 0.8 ms of that is reserving library ids, decoding the image's head and copying tables, and it grows as the library does | An image used in place instead of decoded, with milestone 8 |
| Dependency reachability through library code over-approximates | When a program has dependencies, reaching a library method reaches every library override of it, so a dependency method can get checked (and report errors) even if nothing calls it. Same results as before on the Guava samples | If it ever reports errors in code that can't run |
| A field whose type doesn't exist disappears | Every use of it says `cannot find symbol: table`, where javac points at the missing class once. Shows up in dependencies that need JDK classes we don't have | Before `javai check` ships |
| Stack traces of library code don't match the JDK's | The JDK writes `java.base/java.util.TreeMap.put(TreeMap.java:568)`. We print `java.util.TreeMap.put(TreeMap.java:205)`, with our own line numbers | Deliberate. Our library is different source |
| `StackTraceElement.hashCode` | Different numbers than the JDK's | Deliberate, nothing should depend on it |
| Grouped numbers in log messages round with `Math.rint` | A value exactly halfway at the third decimal can round differently than `DecimalFormat` | With `java.text` |
| `node --test tools/teavm.test.mjs` isn't part of `zig build test` | The import script's tests only run by hand | When the script becomes a javai task |
| Logging configuration: `logging.properties`, the `java.util.logging.SimpleFormatter.format` property, resource bundles, `System.Logger` | Always the JDK's default setup | When real code asks. There's no `System.getProperty` yet either |
| `MessageFormat`-style parameters in log messages | `{0}`, `{0,number}` and `{0,number,integer}` work. Dates, choices and number patterns print the plain value | With `java.text` |
| The local time zone comes from `/etc/localtime` only, and stops at the file's last transition | `TZ` is ignored, and DST changes after 2037 come out an hour off | With `java.time` |
| Missing from `java.util.concurrent` | `ForkJoinPool` and parallel streams, `LockSupport`, `StampedLock`, `Phaser`, `Exchanger`, `ConcurrentSkipListMap`, `PriorityBlockingQueue`, the atomic arrays and field updaters, `InheritableThreadLocal` | When real code asks |
| `newSingleThreadScheduledExecutor()` returns a plain `ScheduledThreadPoolExecutor` | Same as `newSingleThreadExecutor()`: the JDK wraps it so it can't be cast and reconfigured | Not scheduled |
| `CompletableFuture.minimalCompletionStage()` returns a full `CompletableFuture` | The JDK's version throws on the `Future` methods. Ours doesn't | Not scheduled |
| `NullPointerException` has no message | The JDK explains which value was null (`Cannot invoke "Foo.bar()" because ... is null`). Ours is blank | Not scheduled |
| `Executors.newSingleThreadExecutor()` is a plain `ThreadPoolExecutor` | The JDK wraps it so it can't be cast and reconfigured. Ours can | Not scheduled |
| Generic calls inside generic calls don't infer from the outer target | `invokeAny(List.of(() -> ..., () -> ...))` can't work out the lambdas' type, where javac can. Writing `List.<Callable<String>>of(...)` works | Not scheduled |
| Thread ids other than main's don't match the JDK | The JDK hands its own internal threads ids first, so a program's first thread there is 30-something. Ours starts at 4 | Deliberate, nothing should depend on it |
| `Files.lines`, `list`, `walk` and `find`, `BufferedReader.lines()` | They return streams, which we don't have. `newDirectoryStream` and `walkFileTree` work | With streams |
| Bad bytes decode to U+FFFD everywhere | The JDK's `Files.readString` and `readAllLines` throw `MalformedInputException` instead | When real code asks |
| Only UTF-8, ISO-8859-1 and US-ASCII | Any other charset name is `UnsupportedCharsetException` | When real code asks |
| File permissions and the rest of `java.io` | `canRead`, `canWrite`, `isReadable` and `isWritable` just check the file exists. No `setReadable` and friends, `deleteOnExit`, `RandomAccessFile`, `FileChannel`, `DataInputStream`, or POSIX attributes | When real code asks |
| Interrupting a thread blocked on stdin doesn't wake it | The JDK closes the channel and throws `ClosedByInterruptException`. Ours keeps waiting for input | Not scheduled |
| Reading text is slow | 7 MB of lines through `BufferedReader.readLine` takes about 3 s, against 0.5 s on the JDK. It's all interpretation (decoding and line splitting in Java), not I/O | A native fast path for decoding, or a faster interpreter |
| `LinkedHashMap` and `LinkedHashSet` aren't `SequencedMap` and `SequencedSet` | No `reversed()`, `firstEntry()` and friends on them | With the next round of porting |
| JUnit features that aren't there: `@Tag`, `@Timeout`, `@TestInstance`, `@NullSource`, `@CsvFileSource`, `Assumptions`, `assertTimeout`, the value-returning `assertDoesNotThrow` | `@Tag` and `@Timeout` are ignored, the rest are checker errors | When real tests ask |
| Test output isn't captured | What a test prints shows up above its class's result | Not scheduled |
| GC scans registers and statics conservatively | A dead object can survive if a stale value looks like a pointer to it | Not scheduled, harmless so far |
| `super::method` references and qualified `Outer.super.method()` calls | Checker error | Not scheduled |
| Member classes declared inside a local class | Checker error | Not scheduled |
| Type arguments in a qualified `outer.new Inner<X>()` | Checker error | Not scheduled |
| A lambda whose parameter types only come from later arguments | Error asking for explicit parameter types, where javac sometimes manages | Deliberate, per local inference |
| Lambdas in an instance context always hold the enclosing `this` | Keeps the outer object alive even when the lambda never uses it | When it shows up in a heap profile |
| Casts and `instanceof` against bounded wildcards (`List<? extends Number>`) | Checker error in user code. Library code gets javac's unchecked cast, which only checks the class | Not scheduled |
| Generic calls inferred from their target only when they take no arguments | `new TreeSet<>(Comparator.reverseOrder())` works, but a generic call whose arguments don't pin its type and that sits inside another call can still fail | When real code trips on it |
| Primitive class literals (`int.class`, and `T.class` when `T = int`), multi-dimensional `new T[a][b]`, array initializers of `T` | Checker error | Not scheduled |
| Methods that take `Object` box a primitive argument | `map.get(5)` on a `Map<int, V>` allocates an `Integer` for the call. Storage and `T`-typed parameters never box | Not scheduled |
| Diamond without a target type in specialized code | `var copy = new Box<>(value)` infers `Box<Integer>` when `T = int`, so write `new Box<T>(value)` | When real code trips on it |
| Comptime results that hold identity hashes | A `HashMap` or `HashSet` keyed by enums can't be kept, since the hash would be different at runtime. Checker error | When real code asks, probably with stable enum hashes |
| Every comptime evaluation lowers the whole program again | About a millisecond each, so hundreds of them would be slow | Lower only what's reachable |
| Comptime parameters on constructors and in local classes | Checker error | Not scheduled |
| Comptime on a class's own type parameter (`class Codec<T>` calling `T.fields()`) | Checker error, since only generic methods get a version per type | When real code asks |
| JSON for regular classes, renamed keys, map keys that aren't strings, pretty printing | Checker error, or just missing | See the TODO in [JSON](#json) |
| `T.create` takes a single-expression lambda | A block is a checker error, so put the block in a method | Not scheduled |
| A comptime method nobody calls | Only its syntax is checked, like Zig | Deliberate |
| Primitive type arguments on a local class | Checker error | Not scheduled |
| Nullness inside type arguments and arrays (`List<@Nullable String>`, `String @Nullable []`) | Ignored, so elements are unspecified | Not scheduled |
| Nullness of type variables (`<T extends @Nullable Object>`) | Type variable positions are unspecified even in `@NullMarked` code | Not scheduled |
| Non-null fields aren't checked for initialization in constructors | A `@NullMarked` field can still be read as null before it's assigned | Not scheduled |
| `@NullMarked` on a module | Not recognized, so mark packages or classes instead | Not scheduled |
| Imports of classes that don't exist | Only an error when something uses the name | With dependencies, which decide what annotations exist |
| Field narrowing survives method calls | `if (this.f != null) { reset(); f.use(); }` isn't flagged, same tradeoff NullAway makes | Deliberate for now |

## Open questions

- **Can comptime build new types?** Zig's big trick is functions that return types. Reified generics
  cover most of that already. Leave it out until something needs it?
- **Lombok shim scope.** `@Data`, `@Value`, `@Getter`, `@Setter`, `@Builder`, `@RequiredArgsConstructor`,
  `@Slf4j` probably covers most real code. Anything else?
- **Publishing.** Do javai libraries publish to Maven Central as `-sources.jar` files, or does javai
  get its own registry eventually? Maven Central to start seems obvious.
- **Wildcard scope.** Decided once real code shows up.
