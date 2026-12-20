import Foundation
import XCTest

@testable import Weekharbor

final class CalendarTests: XCTestCase {
  private typealias Event = CalendarSync.Event<Int>
  private let a = Block(job: "a", span: Span(start: 30, end: 40))
  private let b = Block(job: "b", span: Span(start: 50, end: 60))

  private final class Fake {
    enum Failure: Error { case offline }
    var events = [Int: Event]()
    var saved = [String: Block]()
    var writes = 0
    var failures = Set<String>()
    var disconnectedAfter: Int?
    var rejectJournalAt: Int?
    var journalCount = 0
    var removeFails = false

    @discardableResult
    func publish(_ blocks: [Block]) throws -> Int {
      let desired = Dictionary(
        uniqueKeysWithValues: blocks.map { ("\($0.job)@\($0.span.start)", $0) })
      return try CalendarSync.reconcile(
        now: 20, desired: desired, existing: events.values.sorted { $0.handle < $1.handle },
        title: { _ in "Study session" },
        persist: { queue in
          self.journalCount += 1
          guard self.journalCount != self.rejectJournalAt else { return false }
          self.saved = queue
          return true
        },
        available: { self.writes != self.disconnectedAfter },
        write: { handle, url, block, title in
          guard !self.failures.contains(block.job) else { throw Failure.offline }
          self.writes += 1
          let id = handle ?? ((self.events.keys.max() ?? 0) + 1)
          self.events[id] = Event(handle: id, url: url, span: block.span, title: title)
        },
        remove: { id in
          guard !self.removeFails else { throw Failure.offline }
          self.events[id] = nil
        })
    }
  }

  func testLongCalendarQueryNeverTruncatesLateSessions() {
    let end = 12 * 366 * 1440
    let windows = CalendarSync.scanWindows(now: 42, through: end)
    XCTAssertEqual(windows.first?.start, 42)
    XCTAssertEqual(windows.last?.end, end)
    XCTAssertTrue(windows.allSatisfy { $0.length < 4 * 365 * 1440 })
    for (a, b) in zip(windows, windows.dropFirst()) { XCTAssertEqual(a.end, b.start) }
  }

  func testDisconnectKeepsOnlyUnavailableSourcesUntilRefresh() {
    let old = ["ek:school|meeting@30": a.span, "ek:school2|lecture@50": b.span]
    XCTAssertEqual(
      CalendarSync.retained(old, missing: ["school"]), ["ek:school|meeting@30": a.span])
    XCTAssertEqual(CalendarSync.retained(old, missing: ["school", "school2"]), old)
    XCTAssertTrue(CalendarSync.retained(old, missing: []).isEmpty)
  }

  func testRejectsReplacementAndInputCalendars() {
    XCTAssertTrue(
      CalendarSync.canWrite(
        id: "out", expected: "out", title: "Weekharbor", writable: true, inputs: ["in"]))
    XCTAssertFalse(
      CalendarSync.canWrite(
        id: "out", expected: "lost", title: "Weekharbor", writable: true, inputs: []))
    XCTAssertFalse(
      CalendarSync.canWrite(id: "out", expected: "out", title: "School", writable: true, inputs: [])
    )
    XCTAssertFalse(
      CalendarSync.canWrite(
        id: "out", expected: "out", title: "Weekharbor", writable: true, inputs: ["out"]))
    XCTAssertFalse(
      CalendarSync.canWrite(
        id: "out", expected: "out", title: "Weekharbor", writable: false, inputs: []))
  }

  func testPartialWriteThenRetryPreservesExistingUntilReplacement() throws {
    let f = Fake()
    try f.publish([Block(job: "old", span: a.span)])
    f.failures.insert("b")
    XCTAssertEqual(try f.publish([a, b]), 2)
    XCTAssertEqual(f.events.count, 2)
    XCTAssertEqual(f.saved["b@50"], b)
    XCTAssertNil(f.saved["a@30"])
    f.failures = []
    XCTAssertEqual(try f.publish([a, b]), 0)
    XCTAssertTrue(f.saved.isEmpty)
    XCTAssertEqual(f.events.count, 2)
    XCTAssertEqual(f.writes, 3)
    XCTAssertEqual(try f.publish([a, b]), 0)
    XCTAssertEqual(f.writes, 3)
  }

  func testLostAccessAndRestartUseLatestApprovedPlan() throws {
    let f = Fake()
    f.disconnectedAfter = 1
    XCTAssertThrowsError(try f.publish([a, b]))
    XCTAssertEqual(f.saved.count, 2)
    XCTAssertEqual(f.events.count, 1)
    var notebook = Notebook.blank()
    notebook.queue = f.saved
    let restored = try Backup.decode(JSONEncoder().encode(Backup(plan: notebook)))
    let reopened = Fake()
    reopened.saved = restored.queue
    reopened.events = f.events
    XCTAssertEqual(try reopened.publish([a]), 0)
    XCTAssertEqual(reopened.writes, 0)
    XCTAssertEqual(reopened.events.count, 1)
    XCTAssertTrue(reopened.saved.isEmpty)
  }

  func testJournalMustCommitBeforeWritingAndFailedAcknowledgementCanReplay() throws {
    let f = Fake()
    f.rejectJournalAt = 1
    XCTAssertThrowsError(try f.publish([a]))
    XCTAssertTrue(f.events.isEmpty)
    f.rejectJournalAt = 3
    XCTAssertThrowsError(try f.publish([a]))
    XCTAssertEqual(f.events.count, 1)
    XCTAssertEqual(f.saved["a@30"], a)
    XCTAssertEqual(try f.publish([a]), 0)
    XCTAssertEqual(f.writes, 1)
  }

  func testDuplicateCleanupAndFailedDeletionOnlyReplay() throws {
    let f = Fake()
    try f.publish([a])
    f.events[2] = Event(
      handle: 2, url: CalendarSync.link("a@30"), span: a.span, title: "Study session")
    f.events[3] = Event(
      handle: 3, url: URL(string: "weekharbor://session/unrelated")!, span: b.span, title: "Other")
    f.events[4] = Event(
      handle: 4, url: CalendarSync.link("past@10"), span: Span(start: 10, end: 25), title: "Past")
    try f.publish([a])
    XCTAssertEqual(Set(f.events.keys), [1, 3, 4])
    f.removeFails = true
    XCTAssertEqual(try f.publish([]), 1)
    XCTAssertEqual(f.saved.count, 1)
    f.removeFails = false
    XCTAssertEqual(try f.publish([]), 0)
    XCTAssertEqual(Set(f.events.keys), [3, 4])
  }

  func testLegacyURLMigratesInPlaceWithNoTitleInLink() throws {
    let f = Fake()
    let x = Block(job: "import:csv:math|Private title", span: a.span)
    let key = x.job + "@30"
    let old = try XCTUnwrap(CalendarSync.legacyLink(key))
    f.events[7] = Event(handle: 7, url: old, span: x.span, title: "Private title")
    XCTAssertEqual(try f.publish([x]), 0)
    XCTAssertEqual(Set(f.events.keys), [7])
    let migrated = try XCTUnwrap(f.events[7])
    XCTAssertEqual(migrated.title, "Study session")
    XCTAssertFalse(migrated.url.absoluteString.contains("Private"))
    XCTAssertEqual(migrated.url, CalendarSync.link(key))
  }
}
