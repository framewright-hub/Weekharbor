// WH-101 Weekharbor scheduling engine (macOS 14, Swift 5.10). Same module as the contract.
//
// Guarantees
// * Deterministic: jobs, pins, cut points and moves are totally ordered; no randomness, no clocks.
// * One-minute precision. Chunk starts come from an exact normal form: any valid schedule can be
//   shifted left minute by minute until every chunk starts at the cursor (end of the previous
//   chunk), at its effective release, at the head of a compatible free run, or at the point where
//   the previous local day has no allowance left. Because of this, right-aligned placements are
//   never needed for completeness. Only chunk lengths need a heuristic: pass 1 tries natural
//   lengths (longest, shortest, ending on a boundary); pass 2 tries every legal length.
// * .fits is returned only for a complete schedule that passed an independent verifier.
// * .conflict means invalid input, a certificate (chunk arithmetic, longest run below minimum,
//   interval overload with daily limits and focus) or a fully exhausted exact search.
// * .limited means budget <= 0, cancellation, or the node budget ran out before a proof.
// * .unknown means some job has no estimate and nothing was proven impossible.
// * Non-fits results carry the best partial schedule seen (greedy seed included) plus `missing`.
//
// Limitations and conventions
// * `sessions` holds new placements and valid pinned blocks. Pins reduce the work and the daily
//   allowance. Adjacent chunks of one job stay separate sessions.
// * A pin is valid when its job exists, it lies inside release/due, and it overlaps no other pin.
//   Invalid pins, bad spans, unknown or cyclic prerequisites and a bad zone give .conflict.
// * For structurally valid input budget <= 0 always yields .limited, even if a certificate fires.
// * Instants must lie within about 255 years of 1970; job release/due are clamped to that range.
// * `longest` ignores the daily limit. `free` is not split at midnight; the solver splits it.
// * Budget counts search nodes. Worst case time per node is O(jobs * atoms * chunk range).

import Foundation

enum Scheduler {
  static func solve(_ input: PlanInput, budget: Int = 25000) -> Report {
    Engine(input).run(budget)
  }
}

private let horizon = 1 << 27

private struct Atom { let s: Int, e: Int, focus: Bool, day: Int }
private struct Move { let s: Int, j: Int, i: Int, len: Int }

private final class Engine {
  let limit: Int
  var jobs: [Job]
  var cal = Calendar(identifier: .gregorian)
  var atoms: [Atom] = [], free: [Window] = [], marks = Set<Int>()
  var dayOf: [Int: Int] = [:], base: [Int] = [], used: [Int] = []
  var rem: [Int] = [], rel: [Int] = [], due: [Int] = [], pre: [[Int]] = [], byDue: [Int] = []
  var pinStart: [Int] = [], pinEnd: [Int] = []
  var acceptedPins: [Block] = []
  var invalid = false, unknown = false, cancelled = false
  var left = 0, nodes = 0, quota = 0, stop = false, greedy = false, wide = false, truncated = false
  var dead = Set<[Int]>(), cur: [Block] = [], best: [Block] = [], bestLeft = 0

  init(_ input: PlanInput) {
    limit = min(max(0, input.dailyLimit), 1 << 20)
    jobs = input.jobs.sorted {
      ($0.due, $1.priority, $0.release, $0.id) < ($1.due, $0.priority, $1.release, $1.id)
    }
    if input.dailyLimit < 0 { invalid = true }
    if let zone = TimeZone(identifier: input.zone) {
      cal.timeZone = zone
    } else {
      invalid = true
      cal.timeZone = TimeZone(secondsFromGMT: 0)!
    }
    func good(_ s: Span) -> Bool { s.start <= s.end && s.start > -horizon && s.end < horizon }
    let n = jobs.count
    var index: [String: Int] = [:]
    for (i, j) in jobs.enumerated() {
      if index.updateValue(i, forKey: j.id) != nil || j.minimum < 1 || j.maximum < j.minimum
        || j.release >= j.due || (j.minutes ?? 0) < 0
      {
        invalid = true
      }
      if j.requires.contains(where: { dep in !jobs.contains { $0.id == dep } || dep == j.id }) {
        invalid = true
      }
      if j.minutes == nil { unknown = true }
    }
    // Valid pins count toward work, block time and consume the daily allowance.
    var pins: [Span] = []
    var done = [Int](repeating: 0, count: n)
    pinStart = [Int](repeating: horizon, count: n)
    pinEnd = [Int](repeating: -horizon, count: n)
    let ordered = input.pinned.sorted {
      ($0.span.start, $0.span.end, $0.job) < ($1.span.start, $1.span.end, $1.job)
    }
    for p in ordered {
      guard let j = index[p.job], good(p.span), p.span.length > 0, p.span.start >= jobs[j].release,
        p.span.end <= jobs[j].due, p.span.start >= (pins.last?.end ?? -horizon)
      else {
        invalid = true
        continue
      }
      let job = jobs[j]
      guard (job.minimum...max(job.maximum, job.minimum)).contains(p.span.length),
        !input.busy.contains(where: { $0.start < p.span.end && p.span.start < $0.end }),
        input.windows.contains(where: {
          $0.span.start <= p.span.start && p.span.end <= $0.span.end && (!job.deep || $0.focused)
        }),
        done[j] + p.span.length <= (job.minutes ?? horizon)
      else {
        invalid = true
        continue
      }
      acceptedPins.append(p)
      pins.append(p.span)
      done[j] += p.span.length
      pinStart[j] = min(pinStart[j], p.span.start)
      pinEnd[j] = max(pinEnd[j], p.span.end)
      for (piece, d) in pieces(p.span) {
        base[d] += piece.length
        if base[d] > limit { invalid = true }
      }
    }
    // Sweep over all cut points: merges overlapping windows (focused if any cover is focused)
    // and removes busy time and pins in one pass.
    var blocks = pins
    var wins: [Window] = []
    for b in input.busy { if good(b) { blocks.append(b) } else { invalid = true } }
    for w in input.windows { if good(w.span) { wins.append(w) } else { invalid = true } }
    let cuts = Set((wins.map(\.span) + blocks).flatMap { [$0.start, $0.end] }).sorted()
    var raw: [(Span, Bool)] = []
    for (a, b) in zip(cuts, cuts.dropFirst()) {
      let cover = wins.filter { $0.span.start <= a && b <= $0.span.end }
      if cover.isEmpty || blocks.contains(where: { $0.start <= a && b <= $0.end }) { continue }
      let focus = cover.contains { $0.focused }
      if let last = raw.last, last.0.end == a, last.1 == focus {
        raw[raw.count - 1].0.end = b
      } else {
        raw.append((Span(start: a, end: b), focus))
      }
    }
    for (span, focus) in raw {
      free.append(Window(id: "free-\(span.start)", span: span, focused: focus))
      for (piece, d) in pieces(span) {
        atoms.append(Atom(s: piece.start, e: piece.end, focus: focus, day: d))
      }
    }
    // Remaining work and effective windows tightened through the prerequisite graph.
    pre = jobs.map { j in j.requires.compactMap { index[$0] } }
    rem = jobs.enumerated().map { min(horizon, max(0, ($1.minutes ?? 0) - done[$0])) }
    rel = jobs.map { max($0.release, -horizon) }
    due = jobs.map { min($0.due, horizon) }
    var depth = [Int](repeating: 0, count: n)
    for _ in 0...n {
      for j in 0..<n {
        for p in pre[j] where p != j {
          depth[j] = max(depth[j], depth[p] + 1)
          rel[j] = max(rel[j], min(horizon, rel[p] + rem[p]), pinEnd[p])
          due[p] = min(due[p], max(-horizon, due[j] - rem[j]), pinStart[j])
        }
      }
    }
    if depth.contains(where: { $0 > n }) { invalid = true }
    for j in 0..<n where pre[j].contains(where: { pinStart[j] < pinEnd[$0] }) { invalid = true }
    byDue = (0..<n).sorted { (due[$0], $0) < (due[$1], $1) }
    marks = Set(atoms.flatMap { [$0.s, $0.e] } + rel + due)
  }

  // Splits a span at local midnights and returns each piece with its day index.
  func pieces(_ span: Span) -> [(Span, Int)] {
    var out: [(Span, Int)] = []
    var s = span.start
    while s < span.end {
      let start = cal.startOfDay(for: Date(timeIntervalSince1970: Double(s) * 60))
      let next = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
      let e = min(span.end, max(s + 1, Int(floor(next.timeIntervalSince1970 / 60))))
      let key = Int(floor(start.timeIntervalSince1970 / 60))
      if dayOf[key] == nil {
        dayOf[key] = base.count
        base.append(0)
      }
      out.append((Span(start: s, end: e), dayOf[key]!))
      s = e
    }
    return out
  }

  // True when `r` remaining minutes can be cut into chunks of minimum...maximum.
  func ok(_ j: Int, _ r: Int) -> Bool {
    r == 0 || ((r - 1) / jobs[j].maximum + 1) * jobs[j].minimum <= r
  }

  // Longest contiguous stretch from minute s inside atom i, honoring focus, allowance and cap.
  func reach(_ i: Int, _ s: Int, _ deep: Bool, _ cap: Int, _ lim: Int) -> Int {
    var k = i
    var at = s
    var got = 0
    var day = -1
    var spare = 0
    while k < atoms.count, got < cap, atoms[k].s <= at, atoms[k].focus || !deep {
      let a = atoms[k]
      if a.day != day {
        day = a.day
        spare = max(0, lim - used[day])
      }
      let take = min(a.e - at, spare, cap - got)
      got += take
      spare -= take
      at += take
      if at < a.e { break }
      k += 1
    }
    return got
  }

  // Adds or removes a placed chunk in the daily counters; returns the day of its last minute.
  @discardableResult func charge(_ i: Int, _ s: Int, _ len: Int, _ sign: Int) -> Int {
    var k = i
    var at = s
    var todo = len
    while true {
      let take = min(atoms[k].e - at, todo)
      used[atoms[k].day] += sign * take
      todo -= take
      at += take
      if todo == 0 { return atoms[k].day }
      k += 1
    }
  }

  // Upper bound on minutes placeable in [t, d) under the current daily allowances.
  func room(_ t: Int, _ d: Int, _ deep: Bool) -> Int {
    var sum = 0
    var day = -1
    var spare = 0
    for a in atoms where a.e > t && a.s < d && (a.focus || !deep) {
      if a.day != day {
        day = a.day
        spare = max(0, limit - used[day])
      }
      let take = max(0, min(min(a.e, d) - max(a.s, t), spare))
      sum += take
      spare -= take
    }
    return sum
  }

  // Longest compatible free run for a job inside [from, to), ignoring the daily limit.
  func stretch(_ j: Int, _ from: Int, _ to: Int) -> Int {
    var longest = 0
    for (i, a) in atoms.enumerated() where a.e > from && a.s < to && (a.focus || !jobs[j].deep) {
      let s = max(a.s, from)
      longest = max(longest, reach(i, s, jobs[j].deep, to - s, .max))
    }
    return longest
  }

  // Hall style overload test: work due by each deadline must fit the room before it.
  // With all == true every open job counts from cursor t; otherwise only jobs released at or after t.
  func overfull(_ t: Int, all: Bool) -> Bool {
    var sum = 0
    var deep = 0
    for j in byDue where rem[j] > 0 && (all || rel[j] >= t) {
      sum += rem[j]
      if jobs[j].deep { deep += rem[j] }
      if sum > room(t, due[j], false) || deep > room(t, due[j], true)
        || rem[j] > room(max(t, rel[j]), due[j], jobs[j].deep)
      {
        return true
      }
    }
    return false
  }

  func choices(_ t: Int) -> [Move] {
    var moves: [Move] = []
    for j in jobs.indices where rem[j] > 0 && pre[j].allSatisfy({ rem[$0] == 0 }) {
      if Task.isCancelled {
        cancelled = true
        stop = true
        return []
      }
      if greedy && moves.first?.s == t { break }
      let job = jobs[j]
      let from = max(t, rel[j])
      if greedy, let first = moves.first, from >= first.s { continue }
      var starts: [(Int, Int)] = []
      for (i, a) in atoms.enumerated() where a.e > from && a.s < due[j] && (a.focus || !job.deep) {
        let joined = i > 0 && atoms[i - 1].e == a.s && (atoms[i - 1].focus || !job.deep)
        if a.s <= from || !joined {
          starts.append((max(a.s, from), i))
        } else if atoms[i - 1].day != a.day {
          // Midnight inside a run: a chunk may be stuck where the earlier day runs out.
          let s = a.s - max(0, limit - used[atoms[i - 1].day])
          var b = i
          while b > 0, atoms[b].s > s, atoms[b - 1].e == atoms[b].s, atoms[b - 1].focus || !job.deep
          { b -= 1 }
          if atoms[b].s <= s, s > from, b == i || atoms[b].day == atoms[i - 1].day {
            starts.append((s, b))
          }
        }
      }
      for (s, i) in starts {
        if greedy, let first = moves.first, first.s <= s { continue }
        let most = reach(i, s, job.deep, min(job.maximum, rem[j], due[j] - s), limit)
        guard most >= job.minimum else { continue }
        if greedy {
          if let length = (job.minimum...most).reversed().first(where: { ok(j, rem[j] - $0) }) {
            moves = [Move(s: s, j: j, i: i, len: length)]
          }
          continue
        }
        let all = (job.minimum...most).reversed().filter { ok(j, rem[j] - $0) }
        let pick =
          wide ? all : all.filter { $0 == all.first || $0 == all.last || marks.contains(s + $0) }
        if pick.count < all.count { truncated = true }
        moves += pick.map { Move(s: s, j: j, i: i, len: $0) }
      }
    }
    moves.sort { ($0.s, $0.j, -$0.len) < ($1.s, $1.j, -$1.len) }
    return moves
  }

  // The initial pass does not backtrack. Keep it off the recursive search stack
  // so a fragmented semester can contain more than 384 sessions.
  func seed() {
    let original = rem
    let total = left
    greedy = true
    defer {
      rem = original
      left = total
      used = base
      greedy = false
    }
    var cursor = -horizon
    while left > 0 && !Task.isCancelled && best.count < 10000 {
      guard let m = choices(cursor).first else { break }
      rem[m.j] -= m.len
      left -= m.len
      _ = charge(m.i, m.s, m.len, 1)
      cursor = m.s + m.len
      best.append(Block(job: jobs[m.j].id, span: Span(start: m.s, end: cursor)))
    }
    bestLeft = left
    if Task.isCancelled || (left > 0 && best.count >= 10000) { cancelled = true }
  }

  // Chronological search: each node picks the next chunk at or after cursor t.
  // `day` is the local day of the previous chunk's last minute (memo key component).
  func dfs(_ t: Int, _ day: Int) -> Bool {
    if left == 0 { return true }
    if Task.isCancelled || cur.count >= 384 {
      cancelled = true
      stop = true
      return false
    }
    var key: [Int] = []
    if !greedy {
      nodes += 1
      if !stop && nodes & 63 == 0 && Task.isCancelled {
        cancelled = true
        stop = true
      }
      if stop || nodes > quota {
        stop = true
        return false
      }
      key = [t, day < 0 ? 0 : used[day]] + rem
      if dead.contains(key) || overfull(t, all: true) { return false }
    }
    let moves = choices(t)
    for m in moves {
      rem[m.j] -= m.len
      left -= m.len
      let last = charge(m.i, m.s, m.len, 1)
      cur.append(Block(job: jobs[m.j].id, span: Span(start: m.s, end: m.s + m.len)))
      if left < bestLeft {
        bestLeft = left
        best = cur
      }
      let hit = dfs(m.s + m.len, last)
      cur.removeLast()
      charge(m.i, m.s, m.len, -1)
      rem[m.j] += m.len
      left += m.len
      if hit { return true }
      if greedy || stop { return false }
    }
    if !greedy { dead.insert(key) }
    return false
  }

  // Independent re-check of a complete schedule; .fits is never reported without it.
  func verified(_ out: [Block]) -> Bool {
    var got = [Int](repeating: 0, count: jobs.count)
    var first = pinStart
    var last = pinEnd
    var end = Int.min
    used = base
    for b in out.sorted(by: { $0.span.start < $1.span.start }) {
      let s = b.span.start
      let len = b.span.length
      guard let j = jobs.firstIndex(where: { $0.id == b.job }), s >= end,
        let i = atoms.firstIndex(where: { $0.s <= s && s < $0.e })
      else { return false }
      let job = jobs[j]
      guard len >= job.minimum, len <= job.maximum, s >= job.release, b.span.end <= job.due,
        reach(i, s, job.deep, len, limit) == len
      else { return false }
      charge(i, s, len, 1)
      end = b.span.end
      got[j] += len
      first[j] = min(first[j], s)
      last[j] = max(last[j], b.span.end)
    }
    return jobs.indices.allSatisfy { j in
      got[j] == rem[j] && pre[j].allSatisfy { last[$0] <= first[j] }
    }
  }

  func run(_ budget: Int) -> Report {
    used = base
    let capacity = room(-horizon, horizon, false) + base.reduce(0, +)
    var longest: [String: Int] = [:]
    for (i, j) in jobs.enumerated() {
      longest[j.id] = stretch(i, max(j.release, -horizon), min(j.due, horizon))
    }
    var status: Verdict = (budget <= 0 || Task.isCancelled) ? .limited : .conflict
    if !invalid && budget > 0 && !Task.isCancelled {
      left = rem.reduce(0, +)
      bestLeft = left
      seed()
      // Certificates are needed only if the initial assignment is incomplete.
      var proven = false
      for j in jobs.indices
      where rem[j] > 0
        && (!ok(j, rem[j]) || stretch(j, rel[j], due[j]) < jobs[j].minimum)
      { proven = true }
      for r in Set(rel).sorted() where !proven && bestLeft > 0 && !cancelled {
        if Task.isCancelled { break }
        if overfull(r, all: false) { proven = true }
      }
      cancelled = cancelled || Task.isCancelled
      truncated = false
      if !proven && budget > 0 && bestLeft > 0 && !cancelled {
        quota = max(1, budget / 2)
        _ = dfs(-horizon, -1)
        if bestLeft > 0 && truncated && !cancelled {
          wide = true
          stop = false
          dead.removeAll()
          quota = budget
          _ = dfs(-horizon, -1)
        }
        proven = bestLeft > 0 && !stop
      }
      if budget <= 0 || cancelled {
        status = .limited
      } else if proven {
        status = .conflict
      } else if unknown {
        status = .unknown
      } else {
        status = bestLeft == 0 && verified(best) ? .fits : .limited
      }
    }
    var missing: [String: Int] = [:]
    for (i, j) in jobs.enumerated() where rem[i] > 0 { missing[j.id] = rem[i] }
    for b in best { missing[b.job, default: 0] -= b.span.length }
    let sessions = (best + acceptedPins).sorted {
      ($0.span.start, $0.job) < ($1.span.start, $1.job)
    }
    return Report(
      status: status, sessions: sessions, free: free, capacity: capacity,
      missing: missing.filter { $0.value > 0 }, longest: longest)
  }
}
