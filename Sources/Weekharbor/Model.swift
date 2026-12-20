import SwiftUI

enum Page: Int, CaseIterable {
  case today, week, semester, work, scenario, rescue, history, tools
  var symbol: String {
    [
      "sun.max", "calendar", "chart.bar", "books.vertical", "arrow.triangle.branch", "timer",
      "clock.arrow.circlepath", "gearshape",
    ][rawValue]
  }
  func name() -> String {
    (["Today", "Week", "Semester", "Coursework", "What if…", "Rescue & focus", "History", "Tools"])[
      rawValue]
  }
}
enum Editor: Identifiable {
  case task(Job)
  case window(Window)
  case busy(Span?)
  case scenario, course
  var id: String { String(describing: self) }
}
func duration(_ n: Int) -> String {
  let a = abs(n)
  let sign = n < 0 ? "−" : ""
  if a < 60 { return "\(sign)\(a) min" }
  return sign + "\(a/60)" + ("h") + (a % 60 == 0 ? "" : " \(a%60) min")
}
@MainActor final class Harbor: ObservableObject {
  @Published var book = Notebook.demo()
  @Published var current: Snapshot?
  @Published var comparison: Comparison?
  @Published var option = 0
  @Published var demo = true
  @Published var courseFilter: String?
  @Published var page = Page.today { didSet { if page != .work { courseFilter = nil } } }
  @Published var editor: Editor?
  @Published var error: String?
  @Published var computing = false
  @Published var welcome = true
  @Published var selectedDay = 0
  @Published var simple = false
  @Published var tick: Double?
  @Published var actionName = "Apply scenario"
  @Published var restoring: Revision?
  @Published var toolsSheet: ToolSheet?
  let db: Store?
  var pending: Task<Void, Never>?
  private var generation = 0
  let prefs: UserDefaults
  var preview: Snapshot? {
    guard let a = comparison?.options, a.indices.contains(option) else { return nil }
    return a[option].snapshot
  }
  func dt(_ m: Int, _ f: String = "EEE d MMM") -> String { book.label(m, f) }
  func hour(_ m: Int) -> String { dt(m, "h:mm a") }
  func span(_ s: Span) -> String {
    let sameDay = book.calendar.isDate(Date(minute: s.start), inSameDayAs: Date(minute: s.end))
    return hour(s.start) + " – " + (sameDay ? "" : dt(s.end, "EEE") + " ") + hour(s.end)
  }
  func day(_ offset: Int) -> Int {
    book.calendar.date(byAdding: .day, value: offset, to: Date(minute: book.day))!.minute
  }
  init(db: Store?, prefs: UserDefaults = .standard) {
    self.db = db
    self.prefs = prefs
    if db == nil {
      error = "Database unavailable. Changes are disabled."
      return
    }
    if prefs.object(forKey: "sample") != nil { open(prefs.bool(forKey: "sample")) }
  }
  func open(_ sample: Bool, reset: Bool = false) {
    guard let db else { return }
    do {
      let loaded = try db.read(sample)
      let fresh = sample ? Notebook.sampleWeek() : Notebook.blank()
      // Upgrade only an untouched sample. Keep edited weeks until an explicit reset.
      let original = Notebook.demo()
      let pristine =
        sample && loaded?.revision == 0 && loaded?.plan == original.plan
        && loaded?.courses == original.courses
        && loaded?.confirmed == Snapshot(original).report.sessions
      var b = reset || pristine ? fresh : (loaded ?? fresh)
      if active != nil && !welcome {
        error = "Finish your active session before switching plans."
        return
      }
      b.resolveZone()
      if !sample { b.expire(Date().minute) }
      if sample && (reset || pristine || loaded == nil || loaded?.data == nil) {
        b.confirmed = Snapshot(b).report.sessions
      }
      tick = nil
      try db.save(b, demo: sample)
      current = nil
      demo = sample
      welcome = false
      page = .today
      previewOrigin = .today
      selectedDay = 0
      prefs.set(sample, forKey: "sample")
      reload(b)
    } catch { self.error = error.localizedDescription }
  }
  func reload(_ b: Notebook) {
    generation += 1
    let token = generation
    pending?.cancel()
    restoring = nil
    actionName = "Apply scenario"
    book = b
    comparison = nil
    computing = true
    option = 0
    let job = Task.detached(priority: .userInitiated) { Snapshot(b) }
    pending = Task {
      let snap = await withTaskCancellationHandler(
        operation: { await job.value }, onCancel: { job.cancel() })
      if token == generation {
        if b.extra.forward.isEmpty && b.extra.mode == .automatic && b.extra.active == nil
          && snap.report.status == .fits && snap.report.sessions != b.confirmed
        {
          var a = b
          a.checkpoint(
            b,
            "Automatic · " + String(snap.report.sessions.filter { !b.confirmed.contains($0) }.count)
              + " new or moved sessions")
          a.confirmed = snap.report.sessions
          if save(a) { return }
        }
        current = snap
        computing = false
      }
    }
  }
  @discardableResult func save(_ b: Notebook) -> Bool {
    guard let db else { return false }
    var next = b
    next.resolveZone()
    if !demo { next.expire(Date().minute) }
    let ids = Set(next.plan.jobs.map(\.id))
    next.confirmed.removeAll { !ids.contains($0.job) }
    next.plan.pinned.removeAll { !ids.contains($0.job) }
    if let a = active, next.extra.active != nil && !ids.contains(a.job) {
      error = "Finish this session first."
      return false
    }
    if next.plan != book.plan && next.extra.forward == book.extra.forward
      && next.extra.back == book.extra.back
    {
      next.extra.forward = []
    }
    next.revision = book.revision + 1
    do {
      try db.save(next, demo: demo)
      reload(next)
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
  func change(_ update: (inout Notebook) -> Void) {
    var b = book
    update(&b)
    save(b)
  }
  func newTask() -> Job {
    let start = demo ? book.day : max(book.day, Date().minute)
    return Job(
      title: "", course: courseFilter ?? book.courses.first ?? "Study", release: start,
      due: day(4) - 1,
      minutes: 60, minimum: 30, maximum: 60)
  }
  private var previewOrigin: Page = .today
  func showPreview() {
    if page != .scenario { previewOrigin = page }
    page = .scenario
  }
  func simulate(_ action: Simulation) {
    guard let base = current, !computing, base.book.revision == book.revision else { return }
    generation += 1
    let token = generation
    pending?.cancel()
    computing = true
    comparison = nil
    option = 0
    showPreview()
    restoring = nil
    actionName = "Apply scenario"
    let job = Task.detached(priority: .userInitiated) { Comparison.run(base: base, action: action) }
    pending = Task {
      let c = await withTaskCancellationHandler(
        operation: { await job.value }, onCancel: { job.cancel() })
      if token == generation {
        comparison = c
        computing = false
      }
    }
  }
  var sampleInterruption: Span {
    let start = book.plan.windows.first(where: { $0.id == "w2" })?.span.start ?? day(2) + 840
    return Span(start: start, end: start + 60)
  }
  func whatIf() {
    if demo {
      simulate(.lost(sampleInterruption))
    } else {
      editor = .scenario
    }
  }
  func cancel() {
    if page == .scenario {
      generation += 1
      pending?.cancel()
      computing = false
    }
    comparison = nil
    option = 0
    restoring = nil
    actionName = "Apply scenario"
    page = previewOrigin
  }
  func accept() {
    guard !computing, let s = preview, s.report.status == .fits,
      comparison?.revision == book.revision
    else {
      return
    }
    commit(s)
  }
  func status(_ v: Verdict) -> String {
    switch v {
    case .fits: return "All deadlines fit"
    case .conflict: return "Schedule conflict"
    case .unknown: return "Estimate needed"
    case .limited: return "Search incomplete"
    }
  }
}

@MainActor extension Harbor {
  func chooseZone(_ identifier: String?) {
    guard !welcome, !computing, active == nil else { return }
    if let identifier, TimeZone(identifier: identifier) == nil {
      error = "Choose a valid time zone."
      return
    }
    guard
      book.customTimeZone != identifier
        || book.plan.zone != (identifier ?? TimeZone.current.identifier)
    else { return }
    change { $0.customTimeZone = identifier }
  }

  func syncSystemZone() {
    guard book.customTimeZone == nil, editor == nil, toolsSheet == nil,
      !welcome, active == nil, !computing, book.plan.zone != TimeZone.current.identifier
    else { return }
    chooseZone(nil)
  }
}
