import XCTest

@testable import Weekharbor

final class BoundaryTests: XCTestCase {
  func testCalendarDaysAndClocks() throws {
    for (zone, hours) in [("America/New_York", 23), ("America/Phoenix", 24), ("Europe/Warsaw", 24)]
    {
      var book = Notebook.demo()
      book.plan.zone = zone
      let calendar = book.calendar
      let d = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
      let e = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: d))
      XCTAssertEqual(e.minute - d.minute, 60 * hours)
      book.plan.windows = [Window(span: Span(start: d.minute, end: e.minute))]
      book.plan.jobs = []
      XCTAssertEqual(Snapshot(book).report.capacity, 60 * hours)
    }
  }
  func testSplitAtFocusChange() {
    var b = Notebook.demo()
    let t = b.day
    b.plan.windows = [
      Window(span: Span(start: t, end: t + 30), focused: false),
      Window(span: Span(start: t + 30, end: t + 60)),
    ]
    b.plan.jobs = [
      Job(
        title: "Lab", course: "Physics", release: t, due: t + 60, minutes: 60, minimum: 60,
        maximum: 60)
    ]
    XCTAssertEqual(Snapshot(b).report.status, .fits)
    b.plan.jobs[0].deep = true
    XCTAssertEqual(Snapshot(b).report.status, .conflict)
  }
  func testSmallGapsAndDeadlines() {
    var b = Notebook.demo()
    let t = b.day
    b.plan.windows = [Window(span: Span(start: t, end: t + 35))]
    b.plan.jobs = [
      Job(
        title: "Cards", course: "A", release: t, due: t + 10, minutes: 10, minimum: 10, maximum: 10)
    ]
    XCTAssertEqual(Snapshot(b).balance(until: t + 10), 0)
    XCTAssertEqual(Snapshot(b).report.status, .fits)
    b.plan.busy = [Span(start: t + 10, end: t + 20)]
    XCTAssertEqual(Snapshot(b).report.status, .fits)
    b.plan.jobs[0].release = t + 1
    XCTAssertEqual(Snapshot(b).report.status, .conflict)
  }
  func testTwoScenarioKinds() {
    let b = Notebook.demo()
    let before = Snapshot(b)
    let delayed = Comparison.run(base: before, action: .delay("b", b.day + 2880 + 841))
    XCTAssertEqual(delayed.options.first?.snapshot.report.status, .conflict)
    let task = Job(
      title: "Extra", course: "Math", release: b.day, due: b.day + 1440 * 4, minutes: 15,
      minimum: 15, maximum: 15)
    let extra = Comparison.run(base: before, action: .extra(task))
    XCTAssertEqual(extra.options[0].snapshot.report.status, .fits)
    XCTAssertEqual(extra.options[0].snapshot.balance, 45)
    XCTAssertEqual(before.book.plan.jobs.count, 3)
  }
}
