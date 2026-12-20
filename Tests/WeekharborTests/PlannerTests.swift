import XCTest

@testable import Weekharbor

final class PlannerTests: XCTestCase {
  let base = Notebook.demo()
  func testT01to05() {
    for (i, pair) in [
      ([120, 90, 120, 90], true), ([120, 90, 60, 90], true), ([120, 90, 60, 90], false),
      ([120, 90, 90, 90], false), ([120, 120, 60, 90], true),
    ].enumerated() {
      var b = base.plan
      if i < 2 { b.jobs[1].release = base.day }
      for (j, n) in pair.0.enumerated() { b.windows[j].span.end = b.windows[j].span.start + n }
      let r = Scheduler.solve(b)
      XCTAssertEqual(r.status, pair.1 ? .fits : .conflict, "T0\(i+1)")
      if pair.1 { validate(b, r) }
    }
  }
  func testT06UnionAndBudget() {
    var b = base.plan
    let t = base.day
    b.windows = [Window(span: Span(start: t + 480, end: t + 780))]
    b.busy = [Span(start: t + 540, end: t + 660), Span(start: t + 600, end: t + 720)]
    b.jobs = []
    XCTAssertEqual(Scheduler.solve(b).capacity, 120)
    b.dailyLimit = 75
    XCTAssertEqual(Scheduler.solve(b).capacity, 75)
  }
  func testT13() {
    var b = base.plan
    XCTAssertEqual(Scheduler.solve(b, budget: 0).status, .limited)
    b.jobs[0].minutes = nil
    XCTAssertEqual(Scheduler.solve(b).status, .unknown)
    b = base.plan
    b.pinned = [Block(job: "a", span: Span(start: base.day + 540, end: base.day + 630))]
    let r = Scheduler.solve(b)
    XCTAssertEqual(r.status, .fits)
    XCTAssertTrue(r.sessions.contains(b.pinned[0]))
    b.busy = [b.pinned[0].span]
    XCTAssertNotEqual(Scheduler.solve(b).status, .fits)
  }
  func testScenarioIsolation() {
    let s = Snapshot(base)
    let loss = Span(start: base.day + 3720, end: base.day + 3780)
    let c = Comparison.run(base: s, action: .lost(loss))
    XCTAssertEqual(c.options.count, 3)
    XCTAssertEqual(c.options.map { $0.snapshot.report.status }, [.conflict, .fits, .conflict])
    XCTAssertEqual(c.options.map { $0.snapshot.balance }, [0, 30, 30])
    XCTAssertEqual(
      c.options.first(where: { $0.snapshot.report.status == .fits })?.extra?.start,
      base.day + 1440 + 840)
    XCTAssertEqual(s.book, base)
  }
  func testPersistence() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    var p = base
    p.revision = 7
    p.plan.jobs[0].title = "Źródło"
    try Store(path.path).save(base, demo: true)
    try Store(path.path).save(p, demo: false)
    let reopen = try Store(path.path)
    XCTAssertEqual(try reopen.read(true), base)
    XCTAssertEqual(try reopen.read(false), p)
  }
  func testConstraints() {
    var b = base
    b.plan.jobs[0].requires = ["b"]
    b.plan.jobs[1].requires = ["a"]
    XCTAssertEqual(b.cycle(from: "a"), ["a", "b", "a"])
    b = base
    b.plan.windows[2].focused = false
    XCTAssertEqual(Scheduler.solve(b.plan).status, .conflict)
    b = base
    b.plan.jobs[2].requires = ["b"]
    XCTAssertNotEqual(Scheduler.solve(b.plan).status, .fits)
  }
  func validate(_ b: PlanInput, _ r: Report, file: StaticString = #filePath, line: UInt = #line) {
    for j in b.jobs {
      let allocation = r.sessions.filter { $0.job == j.id }
      XCTAssertEqual(
        allocation.reduce(0) { $0 + $1.span.length }, j.minutes, file: file, line: line)
      for a in allocation {
        XCTAssertTrue(
          a.span.start >= j.release && a.span.end <= j.due
            && (j.minimum...j.maximum).contains(a.span.length), file: file, line: line)
        XCTAssertTrue(
          b.windows.contains { $0.span.start <= a.span.start && $0.span.end >= a.span.end },
          file: file, line: line)
        XCTAssertFalse(
          b.busy.contains { $0.start < a.span.end && $0.end > a.span.start }, file: file, line: line
        )
      }
    }
    let sorted = r.sessions.sorted { $0.span.start < $1.span.start }
    for (a, c) in zip(sorted, sorted.dropFirst()) {
      XCTAssertLessThanOrEqual(a.span.end, c.span.start, file: file, line: line)
    }
  }
  // Independent exact enumerator for short, integer-minute, indivisible jobs.
  func testSmallRandomCases() {
    var seed: UInt64 = 12347
    func rand(_ n: Int) -> Int {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1
      return Int((seed >> 32) % UInt64(n))
    }
    for i in 0..<120 {
      let t = base.day
      let jobs = (0..<3).map { n -> Job in
        let l = rand(4) + 1
        let a = rand(6)
        return Job(
          id: "\(n)", title: "x", course: "", release: t + a, due: t + a + l + rand(13 - a - l),
          minutes: l, minimum: l, maximum: l)
      }
      let stop = rand(12)
      let plan = PlanInput(
        windows: [Window(span: Span(start: t, end: t + 12))],
        busy: [Span(start: t + stop, end: t + stop + 1)], jobs: jobs)
      func can(_ n: Int, _ taken: Set<Int>) -> Bool {
        if n == jobs.count { return true }
        let j = jobs[n]
        for a in j.release...j.due - j.minimum {
          let s = Set(a..<(a + j.minimum))
          if taken.isDisjoint(with: s) && can(n + 1, taken.union(s)) { return true }
        }
        return false
      }
      let answer = can(0, [t + stop])
      let r = Scheduler.solve(plan)
      XCTAssertEqual(r.status, answer ? .fits : .conflict, "random case \(i)")
      if r.status == .fits { validate(plan, r) }
    }
  }
}

extension PlannerTests {
  @MainActor func testDiscardReturnsToOriginAcrossPreviews() async throws {
    let domain = "Weekharbor.test." + UUID().uuidString
    let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { prefs.removePersistentDomain(forName: domain) }
    let m = Harbor(db: try Store(":memory:"), prefs: prefs)
    m.open(true)
    await m.pending?.value
    let initial = m.book
    for origin in [Page.week, .history, .work, .today] {
      m.page = origin
      m.previewSchedule(m.book, "Review", restore: Revision(m.book, "Saved"))
      await m.pending?.value
      XCTAssertEqual(m.page, .scenario)
      m.showPreview()
      m.cancel()
      XCTAssertEqual(m.page, origin)
      XCTAssertNil(m.comparison)
      XCTAssertNil(m.restoring)
      XCTAssertEqual(m.book, initial)
    }
  }

  @MainActor func testColdStartCancelAndCommit() async throws {
    let store = try Store(":memory:")
    let domain = "Weekharbor.test." + UUID().uuidString
    let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { prefs.removePersistentDomain(forName: domain) }
    let m = Harbor(db: store, prefs: prefs)
    XCTAssertTrue(m.welcome)
    m.open(true)
    await m.pending?.value
    let initial = m.book
    XCTAssertEqual(initial.plan.jobs.first?.title, "Statistics exercises")
    m.whatIf()
    await m.pending?.value
    XCTAssertEqual(m.preview?.report.status, .conflict)
    m.cancel()
    XCTAssertEqual(m.book, initial)
    XCTAssertEqual(try store.read(true), initial)
    m.whatIf()
    await m.pending?.value
    m.option = 1
    m.accept()
    await m.pending?.value
    XCTAssertEqual(m.book.revision, 1)
    XCTAssertEqual(m.current?.report.status, .fits)
    let restarted = Harbor(db: store, prefs: prefs)
    await restarted.pending?.value
    XCTAssertEqual(restarted.book, m.book)
    XCTAssertEqual(restarted.current?.report.sessions, m.current?.report.sessions)
    restarted.open(false)
    await restarted.pending?.value
    XCTAssertTrue(restarted.book.plan.jobs.isEmpty)
    let expired = Window(span: Span(start: restarted.book.day - 90, end: restarted.book.day - 30))
    restarted.change { $0.plan.windows.append(expired) }
    restarted.open(false)
    await restarted.pending?.value
    XCTAssertTrue(restarted.book.plan.windows.contains(expired))
    XCTAssertTrue(restarted.current!.report.free.allSatisfy { $0.span.start >= restarted.book.asOf! })
    XCTAssertEqual(try store.read(true), m.book)
  }
}
