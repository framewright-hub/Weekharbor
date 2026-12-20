import Foundation
import SQLite3

struct Notebook: Codable, Equatable, Sendable {
  var plan: PlanInput
  var archived: [Job] = []
  var courses: [String] = []
  var projects: [String: String] = [:]
  var term = ""
  var day: Int
  var notes: [String: String] = [:]
  var asOf: Int?
  var revision = 0
  var data: Extra?
  // Missing in older backups. The plan stores its resolved zone for offline export.
  var customTimeZone: String?

  mutating func resolveZone(system: TimeZone = .current) {
    let zone = customTimeZone ?? system.identifier
    guard zone != plan.zone else { return }
    let anchor = calendar.dateComponents([.year, .month, .day], from: Date(minute: day))
    plan.zone = zone
    if let local = calendar.date(from: anchor) { day = local.minute }
  }

  static func blank(date: Date = Date()) -> Self {
    let c = Calendar.current
    let now = Int(date.timeIntervalSince1970 / 60)
    let day = Int(c.startOfDay(for: date).timeIntervalSince1970 / 60)
    var windows = [Window]()
    for i in 0..<7 {
      let d = c.date(byAdding: .day, value: i, to: c.startOfDay(for: date))!
      let start = max(
        now, Int(c.date(bySettingHour: 16, minute: 0, second: 0, of: d)!.timeIntervalSince1970 / 60)
      )
      let end = Int(
        c.date(bySettingHour: 18, minute: 0, second: 0, of: d)!.timeIntervalSince1970 / 60)
      if start < end { windows.append(Window(span: Span(start: start, end: end))) }
    }
    let course = "Study"
    return Notebook(
      plan: PlanInput(windows: windows, busy: [], jobs: [], zone: c.timeZone.identifier),
      courses: [course], term: "My semester", day: day, data: Extra())
  }
  static func sampleWeek() -> Self {
    var b = demo(zone: .current)
    let day = b.day
    b.courses += ["Design", "Economics"]
    b.projects = [
      "a": "Survey · Analysis", "b": "Optics · Measurements", "c": "Modernism · Seminar",
    ]
    b.plan.windows[0].span.end += 90
    b.plan.jobs[2].release = day + 1440
    for (i, d, h, length) in [
      (4, 0, 15, 150), (5, 3, 14, 180), (6, 4, 9, 180), (7, 4, 15, 120), (8, 5, 10, 180),
      (9, 6, 16, 120),
    ] {
      let start = day + d * 1440 + h * 60
      b.plan.windows.append(Window(id: "w\(i)", span: Span(start: start, end: start + length)))
    }
    for (d, h, length, label) in [
      (0, 16, 30, "Walk to campus"), (1, 9, 180, "Library shift"),
      (3, 12, 60, "Lunch with study group"), (4, 10, 30, "Advisor check-in"),
      (5, 14, 240, "Bookstore shift"),
    ] {
      let start = day + d * 1440 + h * 60
      b.plan.busy.append(Span(start: start, end: start + length))
      b.notes["\(start)-\(start + length)"] = label
    }
    func add(
      _ id: String, _ course: Int, _ title: String, _ project: String,
      _ start: Int, _ end: Int, _ minutes: Int, after: [String] = []
    ) {
      b.projects[id] = project
      b.plan.jobs.append(
        Job(
          id: id, title: title, course: b.courses[course],
          release: day + start * 1440, due: day + end * 1440 - 1,
          minutes: minutes, minimum: 30, maximum: 90, deep: id == "f",
          priority: id == "e" ? 2 : 1, requires: after))
    }
    add("d", 3, "Sketch three poster layouts", "Exhibition · Concepts", 0, 3, 60)
    add("e", 1, "Plot diffraction measurements", "Optics · Lab report", 3, 5, 60, after: ["b"])
    add("f", 2, "Draft the close reading", "Modernism · Essay", 4, 6, 90, after: ["c"])
    add("g", 4, "Compare two inflation indices", "Prices · Data brief", 3, 6, 60)
    add("h", 3, "Prepare the critique deck", "Exhibition · Review", 4, 6, 60, after: ["d"])
    add("i", 0, "Review residuals and revise charts", "Survey · Results", 5, 7, 60, after: ["a"])
    add("j", 4, "Write the policy memo", "Prices · Conclusions", 6, 8, 90, after: ["g"])
    return b
  }
  static func demo(zone: TimeZone = TimeZone(identifier: "America/New_York")!) -> Self {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    let day = Int(
      cal.date(from: DateComponents(year: 2026, month: 9, day: 14))!.timeIntervalSince1970 / 60)
    let starts = [540, 1440 + 870, 2880 + 840, 4320 + 540]
    let windows = zip(starts, [120, 90, 120, 90]).enumerated().map { i, p in
      Window(id: "w\(i)", span: Span(start: day + p.0, end: day + p.0 + p.1))
    }
    let courses =
      ["Statistics", "Physics", "Literature"]
    let titles =
      ["Statistics exercises", "Lab practical", "Read chapter 7"]
    let jobs = (0..<3).map { i in
      Job(
        id: "abc".map(String.init)[i], title: titles[i], course: courses[i],
        release: day + (i == 1 ? 1440 : 0), due: day + (i + 2) * 1440 - 1,
        minutes: [90, 120, 150][i], minimum: [30, 120, 30][i], maximum: [90, 120, 150][i],
        deep: i == 1)
    }
    return Notebook(
      plan: PlanInput(windows: windows, busy: [], jobs: jobs, zone: zone.identifier),
      courses: courses,
      term: "Fall 2026", day: day)
  }
  var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: plan.zone) ?? .current
    return c
  }
  func label(_ t: Int, _ format: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US")
    f.timeZone = calendar.timeZone
    f.dateFormat = format
    return f.string(from: Date(minute: t))
  }
  func cycle(from id: String) -> [String]? {
    let graph = Dictionary(uniqueKeysWithValues: plan.jobs.map { ($0.id, $0.requires) })
    var done = Set<String>()
    func visit(_ current: String, _ path: [String]) -> [String]? {
      if path.contains(current) { return path + [current] }
      guard !done.contains(current) else { return nil }
      for child in graph[current] ?? [] {
        if let route = visit(child, path + [current]) { return route }
      }
      done.insert(current)
      return nil
    }
    return visit(id, [])
  }
}
extension Date {
  init(minute: Int) { self.init(timeIntervalSince1970: Double(minute) * 60) }
  var minute: Int { Int(floor(timeIntervalSince1970 / 60)) }
}

final class Store {
  private var db: OpaquePointer?
  struct Failure: LocalizedError {
    var text: String
    var errorDescription: String? { text }
  }
  private var error: Failure { Failure(text: String(cString: sqlite3_errmsg(db))) }
  static func local() throws -> Store {
    let dir = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    ).appendingPathComponent("Weekharbor")
    return try local(in: dir)
  }
  static func local(in dir: URL) throws -> Store {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let db = try Store(dir.appendingPathComponent("plans.sqlite").path)
    // Keep both profiles at the old format if any copy or database write fails.
    // Copies survive rollback and can be reused after a crash.
    try db.exec("BEGIN IMMEDIATE")
    do {
      for demo in [false, true] {
        guard var old = try db.read(demo), old.data == nil else { continue }
        let name = demo ? "Sample-before-0.5" : "Plan-before-0.5"
        var copy = dir.appendingPathComponent(name + ".json")
        if (try? Backup.load(copy)) != old {
          if FileManager.default.fileExists(atPath: copy.path) {
            copy = dir.appendingPathComponent(name + "-" + UUID().uuidString + ".json")
          }
          try Backup(plan: old).writeVerified(to: copy)
        }
        old.data = Extra()
        if demo { old.confirmed = Snapshot(old).report.sessions }
        try db.save(old, demo: demo)
      }
      try db.exec("COMMIT")
    } catch {
      try? db.exec("ROLLBACK")
      throw error
    }
    return db
  }
  init(_ path: String) throws {
    guard
      sqlite3_open_v2(
        path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        == SQLITE_OK
    else { throw error }
    sqlite3_busy_timeout(db, 2000)
    let version = try statement("PRAGMA user_version")
    defer { sqlite3_finalize(version) }
    guard sqlite3_step(version) == SQLITE_ROW else { throw error }
    let n = sqlite3_column_int(version, 0)
    sqlite3_reset(version)
    guard n == 0 || n == 1 else {
      throw Failure(text: "Unsupported database version. Update Weekharbor.")
    }
    if n == 0 {
      try exec(
        "BEGIN IMMEDIATE; CREATE TABLE plans(profile TEXT PRIMARY KEY, payload BLOB NOT NULL); PRAGMA user_version=1; COMMIT;"
      )
    }
    let check = try statement("PRAGMA quick_check(1)")
    defer { sqlite3_finalize(check) }
    guard sqlite3_step(check) == SQLITE_ROW, let result = sqlite3_column_text(check, 0),
      String(cString: result) == "ok"
    else {
      throw Failure(
        text: "The database failed its integrity check. Keep a copy and restore a backup.")
    }
  }
  deinit { sqlite3_close_v2(db) }
  private func exec(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error }
  }
  private func statement(_ sql: String) throws -> OpaquePointer {
    var s: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { throw error }
    return s
  }
  func read(_ demo: Bool) throws -> Notebook? {
    let s = try statement("SELECT payload FROM plans WHERE profile=?")
    defer { sqlite3_finalize(s) }
    sqlite3_bind_int(s, 1, demo ? 1 : 0)
    let status = sqlite3_step(s)
    if status == SQLITE_DONE { return nil }
    guard status == SQLITE_ROW, let b = sqlite3_column_blob(s, 0) else { throw error }
    return try JSONDecoder().decode(
      Notebook.self, from: Data(bytes: b, count: Int(sqlite3_column_bytes(s, 0))))
  }
  func save(_ book: Notebook, demo: Bool) throws {
    let data = try JSONEncoder().encode(book)
    guard let length = Int32(exactly: data.count) else {
      throw Failure(text: "Plan is too large to save.")
    }
    let s = try statement("INSERT OR REPLACE INTO plans(profile,payload) VALUES(?,?)")
    defer { sqlite3_finalize(s) }
    sqlite3_bind_int(s, 1, demo ? 1 : 0)
    try data.withUnsafeBytes { p in
      guard
        sqlite3_bind_blob(
          s, 2, p.baseAddress, length, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
          == SQLITE_OK,
        sqlite3_step(s) == SQLITE_DONE
      else { throw error }
    }
  }
}
