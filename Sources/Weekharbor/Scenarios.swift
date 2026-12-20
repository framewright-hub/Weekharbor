import Foundation

enum Simulation {
  case review
  case lost(Span)
  case delay(String, Int)
  case extra(Job)
  func apply(_ original: Notebook) -> Notebook {
    var b = original
    switch self {
    case .review: break
    case .lost(let span): b.plan.busy.append(span)
    case .delay(let id, let start):
      if let i = b.plan.jobs.firstIndex(where: { $0.id == id }) { b.plan.jobs[i].release = start }
    case .extra(let job): b.plan.jobs.append(job)
    }
    return b
  }
}
struct Snapshot {
  let book: Notebook
  let report: Report
  init(_ book: Notebook) {
    self.book = book
    var input = book.plan
    input.busy += book.imported.values
    if let a = book.extra.active, !input.pinned.contains(a) { input.pinned.append(a) }
    if let ref = book.asOf {
      let now = min(ref, book.extra.active?.span.start ?? ref)
      input.windows.removeAll { $0.span.end <= now }
      for i in input.windows.indices {
        input.windows[i].span.start = max(now, input.windows[i].span.start)
      }
    }
    var result = Scheduler.solve(input)
    // Try an exact preferred start on the assigned day, retaining the validated
    // schedule whenever a preference would make a hard constraint fail.
    if result.status == .fits {
      for j in input.jobs where j.preferredHour != nil {
        guard !Task.isCancelled, let hour = j.preferredHour, (0..<24).contains(hour),
          let index = result.sessions.firstIndex(where: {
            $0.job == j.id && !input.pinned.contains($0)
          })
        else { continue }
        let old = result.sessions[index]
        let day = Date(minute: old.span.start)
        guard let start = book.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
          book.calendar.isDate(start, inSameDayAs: day), start.minute != old.span.start
        else { continue }
        var trial = input
        trial.pinned = result.sessions
        trial.pinned[index].span = Span(start: start.minute, end: start.minute + old.span.length)
        if Scheduler.solve(trial, budget: 1).status == .fits {
          result.sessions = trial.pinned.sorted { $0.span.start < $1.span.start }
        }
      }
    }
    self.report = result
  }
  var balance: Int { report.capacity - book.plan.jobs.compactMap(\.minutes).reduce(0, +) }
  func changed(from original: Snapshot) -> Int {
    var after = report.sessions
    var removed = 0
    for b in original.report.sessions {
      if let i = after.firstIndex(of: b) { after.remove(at: i) } else { removed += 1 }
    }
    return removed
  }
  func available(on day: Int) -> Int {
    let start = book.calendar.startOfDay(for: Date(minute: day))
    let end = book.calendar.date(byAdding: .day, value: 1, to: start)!.minute
    let reserved = book.plan.pinned.reduce(0) {
      $0 + max(0, min(end, $1.span.end) - max(start.minute, $1.span.start))
    }
    return max(
      0,
      min(
        book.plan.dailyLimit - reserved,
        report.free.reduce(0) {
          $0 + max(0, min(end, $1.span.end) - max(start.minute, $1.span.start))
        }))
  }
  func balance(until deadline: Int) -> Int {
    var byDay = [Int: Int]()
    let cal = book.calendar
    for w in report.free where w.span.start < deadline {
      var t = w.span.start
      while t < min(deadline, w.span.end) {
        let d = cal.startOfDay(for: Date(minute: t))
        let e = min(deadline, w.span.end, cal.date(byAdding: .day, value: 1, to: d)!.minute)
        byDay[d.minute, default: 0] += e - t
        t = e
      }
    }
    var reserved = [Int: Int]()
    for b in book.plan.pinned {
      let d = cal.startOfDay(for: Date(minute: b.span.start)).minute
      reserved[d, default: 0] += b.span.length
    }
    let total = byDay.reduce(0) {
      $0 + min($1.value, max(0, book.plan.dailyLimit - reserved[$1.key, default: 0]))
    }
    let due = book.plan.jobs.filter { $0.due <= deadline }
    var ids = Set(due.map(\.id))
    var queue = due.flatMap(\.requires)
    while let id = queue.popLast() {
      if ids.insert(id).inserted {
        queue += book.plan.jobs.first(where: { $0.id == id })?.requires ?? []
      }
    }
    let needed = book.plan.jobs.filter { ids.contains($0.id) }.compactMap(\.minutes).reduce(0, +)
    let covered = book.plan.pinned.filter { ids.contains($0.job) && $0.span.end <= deadline }
      .reduce(0) { $0 + $1.span.length }
    return total + covered - needed
  }
}
struct Option {
  var snapshot: Snapshot
  var extra: Span?
}
struct Comparison {
  var options: [Option]
  var revision: Int
  static func run(base: Snapshot, action: Simulation) -> Comparison {
    let draft = action.apply(base.book)
    let raw = Snapshot(draft)
    var options = [Option(snapshot: raw)]
    let result = Comparison(options: options, revision: base.book.revision)
    guard raw.report.status == .conflict else { return result }
    let job = draft.plan.jobs.sorted { $0.minimum > $1.minimum }.first {
      raw.report.missing[$0.id] != nil || (raw.report.longest[$0.id] ?? 0) < $0.minimum
    }
    var attempts = 0
    // Search the shortest permitted single adjacent extension. Include an
    // equally long counterexample for comparison, never edit protected time.
    for n in stride(from: 5, through: 120, by: 5) {
      var best: Option?
      var failed: Option?
      for i in draft.plan.windows.indices.sorted(by: {
        draft.plan.windows[$0].span.start < draft.plan.windows[$1].span.start
      }) {
        let w = draft.plan.windows[i]
        if let job,
          w.span.end + 120 <= job.release || w.span.start - 120 >= job.due
            || (job.deep && !w.focused)
        {
          continue
        }
        for before in [true, false] {
          guard !Task.isCancelled, attempts < 250 else {
            return Comparison(
              options: options + (best.map { [$0] } ?? []), revision: result.revision)
          }
          let ext =
            before
            ? Span(start: w.span.start - n, end: w.span.start)
            : Span(start: w.span.end, end: w.span.end + n)
          if let now = draft.asOf, ext.start < now { continue }
          let edge = before ? w.span.start : w.span.end - 1
          if draft.plan.busy.contains(where: { $0.start <= edge && edge < $0.end }) { continue }
          let barriers =
            draft.plan.busy + Array(draft.imported.values) + draft.plan.windows.map(\.span)
          if barriers.contains(where: { $0.start < ext.end && ext.start < $0.end }) { continue }
          if !draft.calendar.isDate(
            Date(minute: ext.start), inSameDayAs: Date(minute: w.span.start))
            || !draft.calendar.isDate(
              Date(minute: ext.end - 1), inSameDayAs: Date(minute: w.span.start))
          {
            continue
          }
          var test = draft
          test.plan.windows[i].span = Span(
            start: min(w.span.start, ext.start), end: max(w.span.end, ext.end))
          attempts += 1
          let candidate = Option(snapshot: Snapshot(test), extra: ext)
          if candidate.snapshot.report.status == .fits {
            if best == nil
              || candidate.snapshot.changed(from: base) < best!.snapshot.changed(from: base)
            {
              best = candidate
            }
          } else if failed == nil {
            failed = candidate
          }
        }
      }
      if let best {
        options.append(best)
        if let failed { options.append(failed) }
        break
      }
    }
    return Comparison(options: options, revision: base.book.revision)
  }
}
