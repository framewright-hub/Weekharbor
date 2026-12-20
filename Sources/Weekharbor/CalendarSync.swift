import CryptoKit
import Foundation

// No EventKit objects or permissions are needed to exercise the journal and replay rules.
enum CalendarSync {
  struct Destination: Equatable {
    let calendar: String?
    let source: String
    let cloud: Bool
  }

  static func canWrite(
    id: String, expected: String?, title: String, writable: Bool,
    inputs: [String]
  ) -> Bool {
    !id.isEmpty && id == expected && title == "Weekharbor" && writable && !inputs.contains(id)
  }

  // EventKit silently truncates ranges longer than four years.
  static func scanWindows(now: Int, through end: Int) -> [Span] {
    let width = 3 * 365 * 1440
    return stride(from: now, to: end, by: width).map { Span(start: $0, end: min(end, $0 + width)) }
  }

  static func retained(_ old: [String: Span], missing: Set<String>) -> [String: Span] {
    old.filter { key, _ in missing.contains { key.hasPrefix("ek:\($0)|") } }
  }

  // Imported IDs can include a course, an event UID or the entire task title.
  static func link(_ key: String) -> URL {
    let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    return URL(string: "weekharbor://session/v2/" + digest)!
  }

  static func legacyLink(_ key: String) -> URL? {
    guard let escaped = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
    else { return nil }
    return URL(string: "weekharbor://session/" + escaped)
  }

  struct Event<Handle> {
    let handle: Handle
    let url: URL
    let span: Span
    let title: String

    var owned: Bool {
      guard url.scheme == "weekharbor", url.host == "session", url.query == nil,
        url.fragment == nil, url.user == nil, url.password == nil, url.port == nil
      else { return false }
      let path = url.path
      let digest = path.dropFirst(4)
      if path.hasPrefix("/v2/"), digest.count == 64, digest.allSatisfy(\.isHexDigit) { return true }
      guard let at = path.lastIndex(of: "@"), at > path.startIndex,
        Int(path[path.index(after: at)...]) == span.start
      else { return false }
      return path[..<at].count > 1
    }
  }

  enum Failure: Error { case unavailable, journal }

  // Save the complete intent before any external writes. Re-scan on every retry, including
  // after a crash between EventKit commit and local acknowledgement.
  static func reconcile<H>(
    now: Int, desired: [String: Block], existing: [Event<H>], title: (Block) -> String,
    persist: ([String: Block]) -> Bool, available: () -> Bool,
    write: (H?, URL, Block, String) throws -> Void, remove: (H) throws -> Void
  ) throws -> Int {
    var keys = [URL: String]()
    for key in desired.keys {
      keys[link(key)] = key
      if let old = legacyLink(key) { keys[old] = key }
    }
    var matches = [String: Event<H>]()
    var cleanup = [Event<H>]()
    for event in existing where event.span.start > now && event.owned {
      if let key = keys[event.url], matches[key] == nil {
        matches[key] = event
      } else {
        cleanup.append(event)
      }
    }
    var pending = desired
    // A deletion-only publication must also survive interruption. These are replay
    // markers, never instructions to delete by identifier without scanning again.
    for (i, event) in cleanup.enumerated() {
      pending["cleanup:\(i)"] = Block(job: "cleanup", span: event.span)
    }
    guard available() else { throw Failure.unavailable }
    guard persist(pending) else { throw Failure.journal }
    for key in desired.keys.sorted() {
      guard available() else { throw Failure.unavailable }
      guard let block = desired[key] else { continue }
      let current = matches[key]
      let url = link(key)
      let name = title(block)
      if current?.url != url || current?.span != block.span || current?.title != name {
        do { try write(current?.handle, url, block, name) } catch { continue }
      }
      pending[key] = nil
    }
    // Keep the previous schedule intact until all replacements are present.
    if pending.count == cleanup.count {
      for (i, event) in cleanup.enumerated() {
        guard available() else { throw Failure.unavailable }
        do { try remove(event.handle) } catch { continue }
        pending["cleanup:\(i)"] = nil
      }
    }
    guard persist(pending) else { throw Failure.journal }
    return pending.count
  }
}
