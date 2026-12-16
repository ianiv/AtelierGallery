/// Makes a value on first use and keeps it. `@State` evaluates its initial value every time its view is
/// re-created, even though it keeps only the first, so a model built in a view initialiser goes in one of these.
final class LazyBox<Value> {
  private var value: Value?

  func callAsFunction(_ make: () -> Value) -> Value {
    if let value { return value }
    let made = make()
    value = made
    return made
  }
}
