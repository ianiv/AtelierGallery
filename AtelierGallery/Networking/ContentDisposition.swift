import Foundation

nonisolated enum ContentDisposition {
  /// The file name from a Content-Disposition header, preferring RFC 5987 `filename*` over `filename`,
  /// reduced to a single safe path component.
  static func filename(from header: String?) -> String? {
    guard let header else { return nil }
    let parameters = parameters(in: header)
    if let extended = parameters["filename*"], let decoded = decodeExtended(extended), let safe = sanitized(decoded) {
      return safe
    }
    if let plain = parameters["filename"], let safe = sanitized(plain) {
      return safe
    }
    return nil
  }

  private static func parameters(in header: String) -> [String: String] {
    var result: [String: String] = [:]
    var index = header.startIndex
    skip(while: { $0 != ";" }, in: header, from: &index)
    while index < header.endIndex {
      index = header.index(after: index)
      skip(while: \.isWhitespace, in: header, from: &index)
      let nameStart = index
      skip(while: { $0 != "=" && $0 != ";" }, in: header, from: &index)
      let name = header[nameStart..<index].trimmingCharacters(in: .whitespaces).lowercased()
      guard index < header.endIndex, header[index] == "=" else { continue }
      index = header.index(after: index)
      skip(while: \.isWhitespace, in: header, from: &index)
      let value: String
      if index < header.endIndex, header[index] == "\"" {
        value = quotedString(in: header, from: &index)
        skip(while: { $0 != ";" }, in: header, from: &index)
      } else {
        let valueStart = index
        skip(while: { $0 != ";" }, in: header, from: &index)
        value = header[valueStart..<index].trimmingCharacters(in: .whitespaces)
      }
      if !name.isEmpty, result[name] == nil { result[name] = value }
    }
    return result
  }

  private static func skip(while predicate: (Character) -> Bool, in string: String, from index: inout String.Index) {
    while index < string.endIndex, predicate(string[index]) { index = string.index(after: index) }
  }

  private static func quotedString(in string: String, from index: inout String.Index) -> String {
    var value = ""
    index = string.index(after: index)
    while index < string.endIndex {
      let character = string[index]
      index = string.index(after: index)
      if character == "\"" { break }
      if character == "\\", index < string.endIndex {
        value.append(string[index])
        index = string.index(after: index)
      } else {
        value.append(character)
      }
    }
    return value
  }

  /// Decodes `charset'language'pct-encoded`; only UTF-8 is accepted.
  private static func decodeExtended(_ value: String) -> String? {
    let parts = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].lowercased() == "utf-8" else { return nil }
    return String(parts[2]).removingPercentEncoding
  }

  private static func sanitized(_ name: String) -> String? {
    let lastComponent = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
    var cleaned = String(
      lastComponent.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init)
    )
    cleaned = cleaned.replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
    while cleaned.hasPrefix(".") { cleaned.removeFirst() }
    guard !cleaned.isEmpty else { return nil }
    return String(cleaned.prefix(200))
  }
}
