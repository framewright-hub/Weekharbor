import SwiftUI

enum PlanningMode: String, Codable, CaseIterable {
  case manual = "Manual"
  case assisted = "Assisted"
  case automatic = "Automatic"
}

struct Revision: Codable, Equatable, Identifiable {
  var id = UUID()
  var title: String
  var date = Date()
  var pins: [Block]
  var windows: [Window]?
  var busy: [Span]?
  var afterBusy: [Span]?
  var afterWindows: [Window]?
  var sessions: [Block]
  init(_ b: Notebook, _ name: String) {
    title = name
    pins = b.plan.pinned
    sessions = b.confirmed
    windows = b.plan.windows
    busy = b.plan.busy
  }
}
struct WorkEntry: Codable, Equatable, Identifiable {
  var id: String
  var title: String
  var time = Date()
  var actual: Int
  var remaining: Int?
  var units: String
}
struct Extra: Codable, Equatable {
  var mode = PlanningMode.assisted
  var approved: [Block] = []
  var back: [Revision] = [], forward: [Revision] = [], named: [Revision] = []
  var log: [WorkEntry] = []
  var active: Block?
  var elapsed = 0.0
  var imported: [String: Span] = [:]
  var calendarIDs: [String] = []
  var exportCalendar: String?
  var queue: [String: Block] = [:]
  var completed: Set<String> = []
  var missed: [Block] = []
  var lastChange = ""
  var checked: Date?
}
extension Notebook {
  var extra: Extra {
    get { data ?? Extra() }
    set { data = newValue }
  }
  var imported: [String: Span] {
    get { extra.imported }
    set { extra.imported = newValue }
  }
  var completed: Set<String> {
    get { extra.completed }
    set { extra.completed = newValue }
  }
  var confirmed: [Block] {
    get { extra.approved }
    set { extra.approved = newValue }
  }
  var calendarIDs: [String] {
    get { extra.calendarIDs }
    set { extra.calendarIDs = newValue }
  }
  var exportCalendar: String? {
    get { extra.exportCalendar }
    set { extra.exportCalendar = newValue }
  }
  var queue: [String: Block] {
    get { extra.queue }
    set { extra.queue = newValue }
  }
  mutating func expire(_ now: Int) {
    asOf = now
    day = calendar.startOfDay(for: Date(minute: now)).minute
    for block in confirmed
    where block.span.end <= now && block != extra.active && !extra.missed.contains(block) {
      extra.missed.append(block)
    }
    let active = extra.active
    confirmed.removeAll { $0.span.end <= now && $0 != active }
    plan.pinned.removeAll { $0.span.end <= now && $0 != active }
  }
  mutating func record(_ entry: WorkEntry, job: String) {
    guard !extra.log.contains(where: { $0.id == entry.id }),
      let i = plan.jobs.firstIndex(where: { $0.id == job })
    else { return }
    extra.log.append(entry)
    if extra.active?.job == job {
      extra.active = nil
      extra.elapsed = 0
    }
    extra.missed.removeAll { $0.job == job }
    if let left = entry.remaining {
      plan.jobs[i].minutes = left
      if left == 0 {
        completed.insert(job)
        archived.append(plan.jobs.remove(at: i))
        for k in plan.jobs.indices { plan.jobs[k].requires.removeAll { $0 == job } }
      } else {
        plan.jobs[i].minimum = min(left, plan.jobs[i].minimum)
      }
    } else {
      plan.jobs[i].minutes = nil
    }
    plan.pinned.removeAll { $0.job == job }
    confirmed.removeAll { $0.job == job }
  }
  mutating func checkpoint(_ old: Notebook, _ title: String) {
    var version = Revision(old, title)
    version.afterBusy = plan.busy
    version.afterWindows = plan.windows
    extra.back = Array((old.extra.back + [version]).suffix(50))
    extra.forward = []
    extra.lastChange = title
  }
}

@MainActor extension Harbor {
  var active: Block? { book.extra.active }
  var sessions: [Block] { book.confirmed.sorted { $0.span.start < $1.span.start } }
  var elapsed: Double {
    book.extra.elapsed + (tick.map { max(0, ProcessInfo.processInfo.systemUptime - $0) } ?? 0)
  }
  func start(_ block: Block) {
    guard active == nil, !computing, sessions.contains(block),
      book.plan.jobs.contains(where: { $0.id == block.job })
    else { return }
    var b = book
    b.extra.active = block
    b.extra.elapsed = 0
    if save(b) {
      tick = ProcessInfo.processInfo.systemUptime
      page = .rescue
    }
  }
  func pause() {
    guard tick != nil else { return }
    var b = book
    b.extra.elapsed = elapsed
    if save(b) { tick = nil }
  }
  @discardableResult func finish(_ entries: [String: WorkEntry]) -> Bool {
    var b = book
    for id in entries.keys.sorted() { b.record(entries[id]!, job: id) }
    guard save(b) else { return false }
    if b.extra.active == nil { tick = nil }
    return true
  }
  func proposePins(_ pins: [Block], _ name: String) {
    var b = book
    b.plan.pinned = pins
    previewSchedule(b, name)
  }
  func previewSchedule(_ b: Notebook, _ name: String, restore: Revision? = nil) {
    guard let base = current, !computing, active == nil else {
      error = "Finish your active session before changing the schedule."
      return
    }
    let token = book.revision
    computing = true
    comparison = nil
    option = 0
    showPreview()
    actionName = name
    let job = Task.detached(priority: .userInitiated) { Snapshot(b) }
    pending = Task {
      let snap = await withTaskCancellationHandler(
        operation: { await job.value }, onCancel: { job.cancel() })
      guard !Task.isCancelled, token == book.revision else { return }
      comparison = Comparison(options: [Option(snapshot: snap)], revision: base.book.revision)
      restoring = restore
      computing = false
    }
  }
  func moveEarlier(_ block: Block) {
    guard let i = sessions.firstIndex(of: block), i > 0 else { return }
    let prev = sessions[i - 1]
    var pins = book.plan.pinned.filter { $0 != prev && $0 != block }
    let start = prev.span.start
    let next = max(start + block.span.length, block.span.start)
    pins += [
      Block(job: block.job, span: Span(start: start, end: start + block.span.length)),
      Block(job: prev.job, span: Span(start: next, end: next + prev.span.length)),
    ]
    proposePins(pins, "Move session earlier")
  }
  func postpone(_ block: Block) {
    guard active == nil, sessions.contains(block), !book.plan.pinned.contains(block) else {
      error = "Unpin the session or finish active work first."
      return
    }
    simulate(.lost(block.span))
  }
  func approve() {
    guard let s = current, s.report.status == .fits, active == nil else { return }
    var b = book
    b.confirmed = s.report.sessions
    b.checkpoint(book, "Approved proposal")
    save(b)
  }
  func restore(_ item: Revision) {
    var b = book
    let ids = Set(b.plan.jobs.map(\.id))
    let valid = item.sessions.filter {
      ids.contains($0.job) && $0.span.start >= (b.asOf ?? Int.min)
    }
    if let previous = item.windows, let expected = item.afterWindows, expected == book.plan.windows
    {
      b.plan.windows = previous
    }
    if let previous = item.busy, let expected = item.afterBusy, expected == book.plan.busy {
      b.plan.busy = previous
    }
    b.plan.pinned = valid
    previewSchedule(b, "Restore " + item.title, restore: item)
  }
  func commit(_ s: Snapshot) {
    guard s.book.revision == book.revision, active == nil else {
      error = "The schedule changed or a session is active. Review again."
      return
    }
    if !demo && s.book.asOf != Date().minute {
      var refreshed = s.book
      refreshed.expire(Date().minute)
      previewSchedule(refreshed, actionName, restore: restoring)
      return
    }
    var b = s.book
    b.confirmed =
      b.extra.mode == .manual
      ? b.plan.pinned.sorted { $0.span.start < $1.span.start } : s.report.sessions
    if let item = restoring {
      var inverse = Revision(book, item.title)
      inverse.afterBusy = b.plan.busy
      inverse.afterWindows = b.plan.windows
      b.plan.pinned = item.pins.filter { b.confirmed.contains($0) }
      if item.id == book.extra.back.last?.id {
        b.extra.back.removeLast()
        b.extra.forward.append(inverse)
      } else if item.id == book.extra.forward.last?.id {
        b.extra.forward.removeLast()
        b.extra.back.append(inverse)
      } else {
        b.checkpoint(book, actionName)
      }
      b.extra.lastChange = actionName
    } else {
      b.checkpoint(book, actionName)
    }
    if save(b) { page = .week }
  }
}
extension Harbor {
  func refreshTime() {
    guard !demo, !welcome, !computing, editor == nil, toolsSheet == nil, comparison == nil,
      active == nil, Date().minute != book.asOf
    else { return }
    var next = book
    next.expire(Date().minute)
    if next.extra.missed != book.extra.missed || next.day != book.day {
      save(next)
    } else {
      reload(next)
    }
  }
}
struct ManualPlacement: View {
  @ObservedObject var m: Harbor
  @State private var job = ""
  @State private var start = Date()
  @State private var length = 30
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Place a session").font(.headline)
      Picker("Task", selection: $job) {
        Text("Select a task").tag("")
        ForEach(m.book.plan.jobs) { j in Text(j.title).tag(j.id) }
      }.onChange(of: job) { _, id in
        if let j = m.book.plan.jobs.first(where: { $0.id == id }) { length = j.minimum }
      }
      HStack {
        DatePicker("Start", selection: $start)
        Stepper(String(length) + " min", value: $length, in: 1...1440, step: 5)
        Button("Preview placement") {
          let block = Block(job: job, span: Span(start: start.minute, end: start.minute + length))
          m.proposePins(m.book.plan.pinned + [block], "Place session")
        }.disabled(job.isEmpty || m.active != nil)
      }
    }.environment(\.timeZone, m.book.calendar.timeZone)
      .onAppear {
        start = Date(
          minute: m.book.plan.windows.first(where: { $0.span.start >= (m.book.asOf ?? m.book.day) }
          )?.span.start ?? m.book.day)
      }
      .panel()
  }
}
extension Harbor {
  var approvedForExport: Bool {
    guard !computing, let s = current, s.report.status == .fits, active == nil else { return false }
    return book.extra.mode == .manual
      ? sessions == book.plan.pinned.sorted { $0.span.start < $1.span.start }
      : s.report.sessions == sessions
  }
}

@MainActor extension Harbor {
  // Validate the exact drop against the rest of the accepted week. Only the
  // moved block becomes a real pin. The other locks last for one solver run.
  func placeSession(_ old: Block, at next: Block, onSaved: (() -> Void)? = nil) {
    guard old != next else { return }
    guard !computing, active == nil, sessions.contains(old), next.job == old.job,
      let job = book.plan.jobs.first(where: { $0.id == old.job })
    else {
      error = "Wait for planning or your active session to finish."
      return
    }
    let t = next.span
    guard t.length >= job.minimum, t.length <= job.maximum else {
      error =
        "Choose a session between " + duration(job.minimum) + " and " + duration(job.maximum)
        + ". Adjust these limits in Coursework → Scheduling."
      return
    }
    let others = sessions.filter { $0 != old }
    if let estimate = job.minutes {
      let remaining =
        estimate - others.filter { $0.job == job.id }.reduce(0) { $0 + $1.span.length } - t.length
      if remaining < 0 {
        error =
          "This would exceed the assignment’s estimated work. Shorten another session or increase Work left in Coursework."
        return
      }
      if remaining > 0 && remaining < job.minimum {
        error =
          "This leaves " + duration(remaining) + " to schedule. Leave at least "
          + duration(job.minimum) + " or fit all remaining work into this session."
        return
      }
    }
    func overlaps(_ s: Span) -> Bool { s.start < t.end && t.start < s.end }
    guard t.start >= job.release, t.end <= job.due, demo || t.start >= Date().minute else {
      error = "Choose a future time between the assignment’s release and deadline."
      return
    }
    guard !others.contains(where: { overlaps($0.span) }) else {
      error = "Another session is already there. Choose an empty part of a study window."
      return
    }
    guard !book.plan.busy.contains(where: overlaps), !book.imported.values.contains(where: overlaps)
    else {
      error = "This time is protected or busy in your calendar."
      return
    }
    guard
      book.plan.windows.contains(where: {
        $0.span.start <= t.start && $0.span.end >= t.end && (!job.deep || $0.focused)
      })
    else {
      error = "Choose a highlighted study window that fits the entire session or add a new window."
      return
    }
    var candidate = book
    if !demo { candidate.expire(Date().minute) }
    guard candidate.confirmed.contains(old) else {
      error = "This session has expired."
      return
    }
    candidate.plan.pinned.removeAll { $0 == old }
    candidate.plan.pinned.append(next)
    candidate.confirmed = (candidate.confirmed.filter { $0 != old } + [next]).sorted {
      $0.span.start < $1.span.start
    }
    var trial = candidate
    for block in candidate.confirmed where !trial.plan.pinned.contains(block) {
      trial.plan.pinned.append(block)
    }
    let rev = book.revision
    computing = true
    let check = Task.detached(priority: .userInitiated) { [trial] in Snapshot(trial).report.status }
    pending = Task {
      let status = await withTaskCancellationHandler(
        operation: { await check.value }, onCancel: { check.cancel() })
      guard !Task.isCancelled, book.revision == rev else { return }
      computing = false
      guard status == .fits else {
        error =
          "Session unchanged. Check the duration, prerequisites and daily limit. "
          + self.status(status) + "."
        return
      }
      candidate.checkpoint(book, old.span.length == t.length ? "Move session" : "Resize session")
      if save(candidate) { onSaved?() }
    }
  }
}
