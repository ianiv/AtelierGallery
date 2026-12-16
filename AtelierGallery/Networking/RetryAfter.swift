import Foundation

nonisolated enum RetryAfter {
  /// Parses a Retry-After header: either delta-seconds or an HTTP-date. Dates in the past give zero.
  static func parse(_ value: String?, now: Date = .now) -> Duration? {
    guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
    if let seconds = Int(value) {
      return seconds >= 0 ? .seconds(seconds) : nil
    }
    guard let date = httpDate(value) else { return nil }
    let interval = date.timeIntervalSince(now)
    return .milliseconds(Int((max(interval, 0) * 1000).rounded()))
  }

  private static func httpDate(_ value: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "GMT")
    for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
      formatter.dateFormat = format
      if let date = formatter.date(from: value) { return date }
    }
    return nil
  }
}
