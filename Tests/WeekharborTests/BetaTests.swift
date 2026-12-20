import PDFKit
import XCTest

@testable import Weekharbor

final class BetaTests: XCTestCase {
  func testT07T08ExplicitRemainingAndReplay() throws {
    var b = Notebook.demo()
    b.plan.jobs[0].minutes = 60
    var e = WorkEntry(id: "entry", title: "A", actual: 45, remaining: 90, units: "12 pages")
    b.record(e, job: "a")
    XCTAssertEqual(b.plan.jobs[0].minutes, 90)
    e.id = "out"
    e.remaining = 0
    b.record(e, job: "a")
    b.record(e, job: "a")
    XCTAssertEqual(b.extra.log.count, 2)
    XCTAssertTrue(b.completed.contains("a"))
    XCTAssertFalse(b.plan.jobs.contains { $0.id == "a" })
  }
  @MainActor func testT09HistoryAndStalePreview() async throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let prefs = UserDefaults(suiteName: path.lastPathComponent)!
    defer { prefs.removePersistentDomain(forName: path.lastPathComponent) }
    let m = Harbor(db: try Store(path.path), prefs: prefs)
    m.open(true)
    await m.pending?.value
    let first = try XCTUnwrap(m.sessions.first)
    m.proposePins([first], "Pin")
    await m.pending?.value
    XCTAssertEqual(m.preview?.report.status, .fits)
    m.accept()
    await m.pending?.value
    XCTAssertEqual(m.book.plan.pinned, [first])
    m.proposePins([], "Remove")
    await m.pending?.value
    let old = try XCTUnwrap(m.preview)
    let due = m.book.plan.jobs[0].due + 15
    m.change { $0.plan.jobs[0].due = due }
    await m.pending?.value
    m.commit(old)
    XCTAssertEqual(m.book.plan.pinned, [first])
    m.finish(["c": WorkEntry(id: "1", title: "Read", actual: 15, remaining: 150, units: "3 pp")])
    await m.pending?.value
    let reopened = Harbor(db: try Store(path.path), prefs: prefs)
    await reopened.pending?.value
    reopened.restore(try XCTUnwrap(reopened.book.extra.back.last))
    await reopened.pending?.value
    reopened.accept()
    await reopened.pending?.value
    XCTAssertEqual(reopened.book.plan.pinned, [])
    XCTAssertEqual(reopened.book.plan.jobs[0].due, due)
    XCTAssertEqual(reopened.book.extra.log.count, 1)
    reopened.restore(try XCTUnwrap(reopened.book.extra.forward.last))
    await reopened.pending?.value
    reopened.accept()
    await reopened.pending?.value
    XCTAssertEqual(reopened.book.plan.pinned, [first])
  }
  func testT11T12PortableOfflineRestore() throws {
    var b = Notebook.demo()
    let x = try XCTUnwrap(Snapshot(b).report.sessions.first)
    b.queue = ["pending": x]
    b.imported = ["ek:test": x.span]
    b.confirmed = [x]
    b.extra.named = [Revision(b, "My version")]
    let data = try JSONEncoder().encode(Backup(plan: b))
    let store = try Store(":memory:")
    XCTAssertNil(try store.read(false))
    try store.save(Backup.decode(data), demo: false)
    XCTAssertEqual(try store.read(false), b)
    XCTAssertThrowsError(try Backup.decode(data.dropLast()))
    XCTAssertEqual(try store.read(false)?.queue.count, 1)
    XCTAssertFalse(Snapshot(b).report.sessions.contains(x))
  }
  func testE2SpecificCorrection() throws {
    let b = Notebook.demo()
    let c = Comparison.run(
      base: Snapshot(b), action: .lost(Span(start: b.day + 3720, end: b.day + 3780)))
    XCTAssertEqual(c.options.first?.snapshot.balance, 0)
    XCTAssertEqual(c.options.first?.snapshot.report.status, .conflict)
    XCTAssertEqual(c.options[1].extra, Span(start: b.day + 2280, end: b.day + 2310))
    XCTAssertEqual(c.options[1].snapshot.report.status, .fits)
    XCTAssertEqual(c.options[2].extra, Span(start: b.day + 3840, end: b.day + 3870))
    XCTAssertEqual(c.options[2].snapshot.report.status, .conflict)
  }
}
extension BetaTests {
  @MainActor func testImportExportT08T10() throws {
    let b = Notebook.demo()
    let rows = Files.csv("Title,Date\r\n\"Read, analyze\",2026-10-25\r\n")
    var map = Files.Mapping()
    map.header = true
    let items = Files.items(rows, map, zone: b.calendar.timeZone)
    XCTAssertEqual(items.items.first?.title, "Read, analyze")
    let a = Files.merge(items, into: b)
    XCTAssertEqual(a.new.count, 1)
    XCTAssertEqual(Files.merge(items, into: a.book).book, a.book)
    var done = a.book
    done.record(
      WorkEntry(id: "outside", title: "Read", actual: 50, remaining: 0, units: ""),
      job: try XCTUnwrap(items.items.first?.id))
    XCTAssertEqual(Files.merge(items, into: done).book, done)
    for zone in ["America/New_York", "Europe/Warsaw", "America/Phoenix"] {
      let tz = TimeZone(identifier: zone)!
      let ics = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:class
        DTSTART;TZID=\(zone):20260301T093000
        DTEND;TZID=\(zone):20260301T104500
        RRULE:FREQ=WEEKLY;COUNT=6
        EXDATE;TZID=\(zone):20260315T093000
        SUMMARY:Seminar
        END:VEVENT
        END:VCALENDAR
        """
      let parsed = Files.ics(ics, zone: tz)
      XCTAssertEqual(parsed.items.count, 5)
      let first = Files.merge(parsed, into: b)
      XCTAssertEqual(first.book.imported.count, 5)
      XCTAssertEqual(Files.merge(parsed, into: first.book).book, first.book)
      for t in parsed.items {
        XCTAssertEqual(Files.fmt("HH:mm", tz).string(from: Date(minute: t.span.start)), "09:30")
      }
    }
    var plan = b
    plan.plan.jobs[0].title = "Łódź i żółć"
    let blocks = Snapshot(b).report.sessions
    let pdf = try XCTUnwrap(PDFDocument(data: Files.schedulePDF(plan, blocks)))
    XCTAssertTrue(pdf.string?.contains("Łódź i żółć") == true)
    XCTAssertTrue(
      Files.ics(Files.scheduleICS(plan, blocks), zone: b.calendar.timeZone).items.isEmpty)
    XCTAssertTrue(Files.safe("=SUM(1)").contains("'="))
  }
}

extension BetaTests {
  @MainActor func testModesTimerAndCancellation() async throws {
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    defer { prefs.removePersistentDomain(forName: key) }
    let store = try Store(":memory:")
    let m = Harbor(db: store, prefs: prefs)
    m.open(true)
    await m.pending?.value
    let first = try XCTUnwrap(m.sessions.first)
    m.change { $0.extra.mode = .manual }
    await m.pending?.value
    m.proposePins([first], "Lock")
    await m.pending?.value
    m.accept()
    await m.pending?.value
    XCTAssertEqual(m.sessions, [first])
    m.start(first)
    await m.pending?.value
    m.pause()
    await m.pending?.value
    XCTAssertEqual(m.active, first)
    XCTAssertNil(m.tick)
    XCTAssertTrue(m.book.extra.log.isEmpty)
    m.proposePins([], "Unlock")
    XCTAssertNil(m.comparison)
    m.finish([first.job: WorkEntry(id: "test", title: "A", actual: 45, remaining: 90, units: "")])
    await m.pending?.value
    XCTAssertNil(m.active)
    XCTAssertEqual(m.book.plan.jobs.first { $0.id == first.job }?.minutes, 90)
    m.change { $0.extra.mode = .assisted }
    await m.pending?.value
    XCTAssertTrue(m.sessions.isEmpty)
    m.change { $0.extra.mode = .automatic }
    await m.pending?.value
    await m.pending?.value
    XCTAssertFalse(m.sessions.isEmpty)
    XCTAssertTrue(m.book.extra.lastChange.hasPrefix("Automatic"))
    let prior = m.book
    m.whatIf()
    m.cancel()
    await m.pending?.value
    XCTAssertEqual(m.book, prior)
    XCTAssertNil(m.comparison)
  }
  @MainActor func testUndoScenarioRestoresWindows() async throws {
    let key = UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    defer { prefs.removePersistentDomain(forName: key) }
    let m = Harbor(db: try Store(":memory:"), prefs: prefs)
    m.open(true)
    await m.pending?.value
    let original = m.book
    m.whatIf()
    await m.pending?.value
    m.option = 1
    m.accept()
    await m.pending?.value
    XCTAssertNotEqual(m.book.plan.windows, original.plan.windows)
    m.restore(try XCTUnwrap(m.book.extra.back.last))
    await m.pending?.value
    m.accept()
    await m.pending?.value
    XCTAssertEqual(m.book.plan, original.plan)
    XCTAssertEqual(m.sessions, original.confirmed)
  }
}
extension BetaTests {
  func testSoftHourAndProtectedWindow() {
    var b = Notebook.demo()
    b.plan.jobs = [b.plan.jobs[0]]
    b.plan.jobs[0].minutes = 60
    b.plan.jobs[0].preferredHour = 10
    let s = Snapshot(b)
    XCTAssertEqual(s.report.sessions.first?.span.start, b.day + 600)
    b.plan.busy.append(Span(start: b.day + 600, end: b.day + 660))
    let next = Snapshot(b)
    XCTAssertEqual(next.report.status, .fits)
    XCTAssertEqual(next.report.sessions.first?.span.start, b.day + 540)
  }
}
extension BetaTests {
  func testQuietHoursBoundaries() {
    for h in 0..<24 {
      XCTAssertEqual(ReminderRules.quiet(h, enabled: true, start: 22, end: 7), h >= 22 || h < 7)
      XCTAssertEqual(ReminderRules.quiet(h, enabled: true, start: 9, end: 17), (9..<17).contains(h))
      XCTAssertFalse(ReminderRules.quiet(h, enabled: false, start: 22, end: 7))
      XCTAssertFalse(ReminderRules.quiet(h, enabled: true, start: 7, end: 7))
    }
  }
  func testStaleReminderIDs() {
    XCTAssertEqual(
      ReminderRules.stale(["wh.a", "wh.b", "other"], keeping: ["wh.b"], prefix: "wh."), ["wh.a"])
    XCTAssertEqual(
      ReminderRules.stale(["wh.a", "wh.b", "other"], keeping: [], prefix: "wh."), ["wh.a", "wh.b"])
  }
}

extension BetaTests {
  func testSplitSemesterBeyondSearchDepth() {
    let start = 30_000_000
    var p = PlanInput(windows: [], busy: [], jobs: [], zone: "America/Phoenix")
    for day in 0..<100 {
      let t = start + day * 1440
      p.windows.append(Window(span: Span(start: t, end: t + 240)))
      for h in 0..<4 { p.busy.append(Span(start: t + 60 * h + 30, end: t + 60 * h + 60)) }
      p.jobs.append(
        Job(
          title: "Practice", course: "Lab", release: t, due: t + 240, minutes: 120, minimum: 30,
          maximum: 60))
    }
    let report = Scheduler.solve(p)
    XCTAssertEqual(report.status, .fits)
    XCTAssertEqual(report.sessions.count, 400)
  }
}

extension BetaTests {
  @MainActor func testWeekDropAndConflict() async throws {
    let prefs = UserDefaults(suiteName: UUID().uuidString)!
    let store = try Store(":memory:")
    let m = Harbor(db: store, prefs: prefs)
    m.open(true, reset: true)
    await m.pending?.value
    m.page = .week
    XCTAssertEqual(m.book.plan.jobs.count, 10)
    XCTAssertEqual(m.book.courses.count, 5)
    XCTAssertEqual(m.current?.report.status, .fits)
    let before = m.book
    let first = try XCTUnwrap(m.sessions.first)
    let other = try XCTUnwrap(m.sessions.dropFirst().first)
    m.placeSession(first, at: Block(job: first.job, span: other.span))
    XCTAssertNotNil(m.error)
    XCTAssertEqual(m.book, before)
    m.error = nil
    let t = m.day(0) + 900
    let next = Block(job: first.job, span: Span(start: t, end: t + first.span.length))
    m.placeSession(first, at: next)
    await m.pending?.value
    XCTAssertNotNil(m.error)
    XCTAssertEqual(m.book, before)
    m.error = nil
    let moved = Block(
      job: other.job, span: Span(start: other.span.start + 15, end: other.span.end + 15))
    m.placeSession(other, at: moved)
    await m.pending?.value
    XCTAssertNil(m.error)
    XCTAssertTrue(m.sessions.contains(moved))
    XCTAssertEqual(m.sessions.filter { $0 != moved }, before.confirmed.filter { $0 != other })
    XCTAssertEqual(m.book.extra.back.last?.sessions, before.confirmed)
    XCTAssertEqual(m.page, .week)
    XCTAssertNil(m.comparison)
    XCTAssertEqual(try store.read(true), m.book)
    m.courseFilter = "Design"
    m.page = .work
    XCTAssertEqual(m.newTask().course, "Design")
    m.page = .tools
    XCTAssertNil(m.courseFilter)
  }
}

extension BetaTests {
  @MainActor func testWeekCrossDayResizeAndReload() async throws {
    let store = try Store(":memory:")
    let prefs = UserDefaults(suiteName: UUID().uuidString)!
    let m = Harbor(db: store, prefs: prefs)
    m.open(true, reset: true)
    await m.pending?.value
    m.page = .week
    let original = try XCTUnwrap(m.sessions.first { $0.job == "c" })
    let start = m.day(3) + 930
    func block(_ duration: Int) -> Block {
      Block(job: original.job, span: Span(start: start, end: start + duration))
    }
    let rest = m.sessions.filter { $0 != original }
    let moved = block(90)
    XCTAssertEqual(original.span.length, 90)
    // A successful drop validates first, then save starts a second task to refresh the proposal.
    func settle() async {
      await m.pending?.value
      if m.computing { await m.pending?.value }
      XCTAssertFalse(m.computing)
    }
    m.placeSession(original, at: moved)
    await settle()
    XCTAssertNil(m.error)
    XCTAssertTrue(m.sessions.contains(moved))
    let checkpoint = m.book
    for invalid in [15, 75, 105] {
      m.placeSession(moved, at: block(invalid))
      await settle()
      XCTAssertNotNil(m.error)
      XCTAssertEqual(m.book, checkpoint)
      m.error = nil
    }
    var previous = moved
    for duration in [60, 30, 60, 90] {
      let next = block(duration)
      m.placeSession(previous, at: next)
      await settle()
      XCTAssertNil(m.error)
      XCTAssertTrue(m.sessions.contains(next))
      XCTAssertEqual(m.sessions.filter { $0 != next }, rest)
      XCTAssertEqual(m.book.plan.pinned, [next])
      XCTAssertEqual(m.page, .week)
      XCTAssertNil(m.comparison)
      previous = next
    }
    let reopened = Harbor(db: store, prefs: prefs)
    await reopened.pending?.value
    XCTAssertEqual(reopened.sessions, m.sessions)
    XCTAssertEqual(reopened.book.extra.back.count, 5)
    XCTAssertEqual(reopened.book.plan.pinned, [moved])
  }

  @MainActor func testAppearanceOverrides() {
    XCTAssertEqual(AppTheme.light.override?.name, NSAppearance.Name.aqua)
    XCTAssertEqual(AppTheme.dark.override?.name, NSAppearance.Name.darkAqua)
    XCTAssertNil(AppTheme.system.override)
    XCTAssertEqual(
      AppTheme.allCases.map(\.symbol), ["desktopcomputer", "sun.max.fill", "moon.fill"])
  }
}

extension BetaTests {
  @MainActor func testZoneControlsBackupsAndProfiles() async throws {
    let store = try Store(":memory:")
    let prefs = UserDefaults(suiteName: UUID().uuidString)!
    let m = Harbor(db: store, prefs: prefs)
    m.open(true, reset: true)
    await m.pending?.value
    XCTAssertNil(m.book.customTimeZone)
    XCTAssertEqual(m.book.plan.zone, TimeZone.current.identifier)
    let before = m.book
    let custom = m.book.plan.zone == "Asia/Kathmandu" ? "Europe/Warsaw" : "Asia/Kathmandu"
    m.chooseZone(custom)
    await m.pending?.value
    XCTAssertEqual(m.book.plan.zone, custom)
    XCTAssertEqual(m.book.customTimeZone, custom)
    XCTAssertEqual(m.book.confirmed, before.confirmed)
    XCTAssertEqual(m.book.plan.windows, before.plan.windows)
    XCTAssertEqual(m.book.plan.jobs, before.plan.jobs)
    XCTAssertEqual(m.book.plan.busy, before.plan.busy)
    XCTAssertEqual(m.book.calendar.component(.hour, from: Date(minute: m.book.day)), 0)
    XCTAssertEqual(m.dt(m.book.day, "yyyy-MM-dd"), "2026-09-14")
    let data = try JSONEncoder().encode(Backup(plan: m.book))
    XCTAssertEqual(try Backup.decode(data), m.book)
    let restarted = Harbor(db: store, prefs: prefs)
    await restarted.pending?.value
    XCTAssertEqual(restarted.book.customTimeZone, custom)
    restarted.open(false)
    await restarted.pending?.value
    XCTAssertNil(restarted.book.customTimeZone)
    restarted.open(true)
    await restarted.pending?.value
    XCTAssertEqual(restarted.book.plan.zone, custom)
    restarted.chooseZone("Invalid/Zone")
    XCTAssertNotNil(restarted.error)
    XCTAssertEqual(restarted.book.plan.zone, custom)
    restarted.chooseZone(nil)
    await restarted.pending?.value
    XCTAssertNil(restarted.book.customTimeZone)
    XCTAssertEqual(restarted.book.plan.zone, TimeZone.current.identifier)
    XCTAssertEqual(restarted.book.day, before.day)
    XCTAssertEqual(restarted.sessions, m.sessions)
  }

  func testAutomaticZoneAndDST() throws {
    var b = Notebook.demo()
    let saved = b.plan.jobs
    let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
    let ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
    b.resolveZone(system: london)
    XCTAssertEqual(b.plan.zone, london.identifier)
    b.resolveZone(system: ny)
    XCTAssertEqual(b.plan.zone, ny.identifier)
    XCTAssertEqual(b.plan.jobs, saved)
    b.customTimeZone = london.identifier
    b.resolveZone(system: ny)
    XCTAssertEqual(b.plan.zone, london.identifier)
    for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
      let start = try XCTUnwrap(
        b.calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
      let end = try XCTUnwrap(b.calendar.date(byAdding: .day, value: 1, to: start))
      XCTAssertEqual(end.minute - start.minute, hours * 60)
    }
  }
}
