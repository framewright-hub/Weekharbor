import SwiftUI

private struct DayFrames: PreferenceKey {
  static var defaultValue: [Int: CGRect] { [:] }
  static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
    value.merge(nextValue()) { _, new in new }
  }
}

@MainActor
struct TimelineViewWH: View {
  @ObservedObject var m: Harbor
  @State private var week = true
  @State private var rows: [Int: CGRect] = [:]
  @State private var dy: CGFloat = 0
  @State private var offset = 0
  @State private var sel: Block?
  @State private var drag: (b: Block, dx: Int, resize: Bool)?
  @State private var when = Date()
  @State private var len = 60
  @FocusState private var focused: Bool
  private let snap = 15
  private var early: Bool {
    m.sessions.contains {
      cal.component(.hour, from: Date(minute: $0.span.start)) < 6
        || !cal.isDate(Date(minute: $0.span.start), inSameDayAs: Date(minute: $0.span.end - 1))
    }
  }
  private func axis(_ d: Int) -> Span {
    let date = Date(minute: d)
    let end = cal.date(byAdding: .day, value: 1, to: date)!.minute
    let start = early ? d : cal.date(bySettingHour: 6, minute: 0, second: 0, of: date)!.minute
    return Span(start: start, end: end)
  }

  private var cal: Calendar { m.book.calendar }
  private var days: [Int] {
    let base = cal.date(byAdding: .day, value: offset, to: Date(minute: m.book.day))!
    let first =
      week
      ? (cal.dateInterval(of: .weekOfYear, for: base)?.start ?? base) : cal.startOfDay(for: base)
    return (0..<(week ? 7 : 1)).map { cal.date(byAdding: .day, value: $0, to: first)!.minute }
  }
  private var heading: String {
    let d = days
    return d.count == 1
      ? m.dt(d[0], "EEEE d MMMM") : m.dt(d[0], "d MMM") + " – " + m.dt(d.last!, "d MMM")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Picker("View", selection: $week) {
          Text("Day").tag(false)
          Text("Week").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 160)
        Spacer()
        Text(heading).font(.headline)
        Spacer()
        Button {
          offset -= week ? 7 : 1
        } label: {
          Image(systemName: "chevron.left")
        }
        .keyboardShortcut("[", modifiers: .command).help("Previous")
        Button("Today") { offset = 0 }
        Button {
          offset += week ? 7 : 1
        } label: {
          Image(systemName: "chevron.right")
        }
        .keyboardShortcut("]", modifiers: .command).help("Next")
      }
      Label(
        "Highlighted hours are study windows. Drag to move or pull the right edge to resize in 15-minute steps.",
        systemImage: "clock"
      )
      .font(.callout).foregroundStyle(H.muted)
      ForEach(days, id: \.self) { dayRow($0) }

      Text(
        "←→ move · Shift+←→ resize · ↑↓ change day · L lock · S split · M merge · E earlier · Return start"
      )
      .font(.caption).foregroundStyle(H.muted)
    }
    .frame(maxWidth: 840).frame(maxWidth: .infinity)
    .coordinateSpace(name: "weekGrid")
    .onPreferenceChange(DayFrames.self) { rows = $0 }
    .focusable().focused($focused).focusEffectDisabled()
    .onChange(of: m.sessions) { _, value in
      if let sel, !value.contains(sel) { self.sel = nil }
    }
    .onKeyPress(phases: .down, action: press)
  }

  private func dayRow(_ d: Int) -> some View {
    let band = axis(d)
    let end = band.end
    let lo = band.start - d
    let range = band.length
    let items = m.sessions.filter { $0.span.start < end && $0.span.end > d }
    let dragging = drag.map { items.contains($0.b) } ?? false
    return VStack(alignment: .leading, spacing: 4) {
      Text(m.dt(d, "EEE d MMM")).font(.subheadline.weight(.semibold))
        .foregroundStyle(cal.isDateInToday(Date(minute: d)) ? HarborTheme.teal : Color.primary)
      GeometryReader { g in
        ZStack(alignment: .topLeading) {
          RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5))
          ForEach(m.book.plan.windows.filter { $0.span.end > d + lo && $0.span.start < end }) {
            window in
            let left = max(d + lo, window.span.start)
            let right = min(end, window.span.end)
            let scale = g.size.width / CGFloat(range)
            RoundedRectangle(cornerRadius: 5).fill(H.teal.opacity(0.19))
              .frame(width: CGFloat(right - left) * scale, height: 44)
              .offset(x: CGFloat(left - d - lo) * scale, y: 18)
              .help("Study window · " + m.span(window.span))
          }
          ForEach(
            Array(
              (m.book.plan.busy + Array(m.book.imported.values)).filter {
                $0.end > d + lo && $0.start < end
              }.enumerated()), id: \.offset
          ) { _, busy in
            let left = max(d + lo, busy.start)
            let scale = g.size.width / CGFloat(range)
            RoundedRectangle(cornerRadius: 5).fill(H.amber.opacity(0.28))
              .overlay { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(H.warning) }
              .frame(width: CGFloat(min(end, busy.end) - left) * scale, height: 44)
              .clipped().offset(x: CGFloat(left - d - lo) * scale, y: 18)
              .help("Busy · " + m.span(busy))
          }
          ForEach(Array(stride(from: band.start, to: end - 65, by: 180)), id: \.self) { tick in
            let x = CGFloat(tick - band.start) / CGFloat(range) * g.size.width
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(width: 1).offset(x: x)
            Text(m.hour(tick)).font(.caption2).foregroundStyle(H.muted).offset(
              x: x + 4, y: 2)
          }
          if items.isEmpty {
            Text("No sessions").font(.caption).foregroundStyle(H.muted).offset(x: 8, y: 32)
          }
          ForEach(items, id: \.span.start) { card($0, d, g.size.width, band) }
        }
        .preference(key: DayFrames.self, value: [d: g.frame(in: .named("weekGrid"))])
      }
      .frame(height: 64)
      ForEach(items, id: \.span.start) { item in
        Button {
          if sel == item { sel = nil } else { select(item) }
        } label: {
          HStack(spacing: 10) {
            Image(systemName: pinned(item) ? "lock.fill" : "circle.fill").font(.caption2)
              .foregroundStyle(color(item))
            Text(m.span(item.span)).monospacedDigit().foregroundStyle(H.muted)
            Text(title(item)).fontWeight(.medium)
            Spacer()
            Image(systemName: "slider.horizontal.3")
          }.padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Select this session to edit, pin or start it.")
        if sel == item { inspector(item) }
      }
    }.zIndex(dragging ? 1 : 0)
  }

  private func card(_ b: Block, _ d: Int, _ w: CGFloat, _ band: Span) -> some View {
    let range = band.length
    let lo = band.start - d
    let dr = drag.flatMap { $0.b == b ? $0 : nil }
    let s = dr.map { moved(b, by: $0.dx, resize: $0.resize) } ?? b
    let x0 = CGFloat(max(0, s.span.start - d - lo)) / CGFloat(range) * w
    let x1 = CGFloat(min(range, s.span.end - d - lo)) / CGFloat(range) * w
    let run = m.active == b
    let pin = pinned(b)
    return HStack(spacing: 4) {
      if x1 - x0 > 26 {
        Image(systemName: run ? "play.fill" : pin ? "lock.fill" : "line.3.horizontal")
      }

      if x1 - x0 > 115 {
        VStack(alignment: .leading, spacing: 0) {
          Text(title(b)).lineLimit(1)
          Text(m.span(s.span)).font(.caption2).opacity(0.8).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
      if x1 - x0 >= 18 {
        Capsule().fill(.primary.opacity(0.5)).frame(width: 3, height: 16).padding(.trailing, 4)
      }
    }
    .font(.caption.weight(.medium)).padding(.leading, 6).padding(.vertical, 4)
    .frame(width: max(x1 - x0, 14), height: 40, alignment: .leading)
    .clipped()
    .foregroundStyle(H.onCourse)
    .background(RoundedRectangle(cornerRadius: 7).fill(color(b)))
    .overlay(
      RoundedRectangle(cornerRadius: 7).strokeBorder(
        HarborTheme.teal, lineWidth: sel == b ? 2 : pin ? 1 : 0)
    )
    .contentShape(Rectangle())
    .onTapGesture { if sel == b { sel = nil } else { select(b) } }
    .gesture(
      DragGesture(minimumDistance: 3, coordinateSpace: .named("weekGrid")).onChanged { v in
        let width = max(14, CGFloat(b.span.length) / CGFloat(range) * w)
        let right =
          (rows[d]?.minX ?? 0) + CGFloat(b.span.start - d - lo) / CGFloat(range) * w + width
        let resize = b.span.end <= band.end && v.startLocation.x >= right - min(10, width * 0.4)
        let sizing = drag?.resize ?? resize
        dy = sizing ? 0 : v.translation.height
        drag = (b, step(v.translation.width, w, range), sizing)
      }.onEnded { v in
        defer {
          drag = nil
          dy = 0
        }
        guard let state = drag else { return }
        var target = moved(b, by: step(v.translation.width, w, range), resize: state.resize)
        if !state.resize {
          guard let day = rows.first(where: { $0.value.contains(v.location) })?.key else { return }
          let destination = axis(day)
          let delta = destination.start - band.start
          target.span.start += delta
          target.span.end += delta
          guard target.span.start >= destination.start,
            target.span.end <= destination.end
          else {
            m.error = "Keep the whole session inside the selected day."
            return
          }
        }
        m.placeSession(b, at: target) { if sel == b { select(target) } }
      }, including: run ? .none : .all
    )
    .overlay(alignment: .top) {
      if dr != nil {
        Text(m.span(s.span)).fixedSize().font(.caption.bold()).padding(4)
          .background(.regularMaterial, in: Capsule()).offset(y: -24).allowsHitTesting(false)
      }
    }
    .offset(x: x0, y: 20 + (dr == nil ? 0 : dy))
    .zIndex(dr == nil ? 0 : 2)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title(b) + " · " + m.span(b.span) + (pin ? " · Pinned" : " · Flexible"))
    .accessibilityIdentifier("session." + b.job + "." + String(b.span.start))
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { select(b) }
    .help(title(b) + " · " + m.span(b.span) + (pin ? " · Pinned" : " · Flexible"))
  }

  private func color(_ block: Block) -> Color {
    H.course(m.book.plan.jobs.first { $0.id == block.job }?.course ?? "", in: m.book)
  }

  private func inspector(_ b: Block) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(title(b)).font(.headline)
        Spacer()
        Text(m.active == b ? "Running" : pinned(b) ? "Pinned" : "Flexible").font(.caption)
          .foregroundStyle(HarborTheme.teal)
      }
      HStack {
        DatePicker("Start", selection: $when).environment(\.timeZone, cal.timeZone)
      }
      HStack {
        Stepper("Length \(duration(len))", value: $len, in: 1...1440, step: snap)
        Button("Apply") {
          commit(
            [b], [Block(job: b.job, span: Span(start: when.minute, end: when.minute + len))],
            "Edit session")
        }
      }
      HStack {
        Button(pinned(b) ? "Unlock" : "Lock") { toggle(b) }
        Button("Split") { split(b) }.disabled(!canSplit(b))
        Button("Merge next") { merge(b) }.disabled(
          !m.sessions.contains { $0.job == b.job && $0.span.start >= b.span.end })
        Button("Earlier") { m.moveEarlier(b) }.disabled(m.sessions.first == b)
        Spacer()
        Button("Start") { m.start(b) }.buttonStyle(.borderedProminent).tint(H.brandTeal)
          .disabled(m.active != nil)
      }
    }
    .disabled(m.active == b)
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 12).fill(H.mist.opacity(0.7)))
  }

  private func title(_ b: Block) -> String {
    m.book.plan.jobs.first { $0.id == b.job }?.title ?? b.job
  }
  private func pinned(_ b: Block) -> Bool { m.book.plan.pinned.contains(b) }
  private func step(_ v: CGFloat, _ w: CGFloat, _ range: Int) -> Int {
    Int((v / max(w, 1) * CGFloat(range) / CGFloat(snap)).rounded()) * snap
  }
  private func moved(_ b: Block, by d: Int, resize: Bool = false) -> Block {
    var n = b
    if abs(d) == 1440 && !resize,
      let date = cal.date(byAdding: .day, value: d / 1440, to: Date(minute: b.span.start))
    {
      n.span = Span(start: date.minute, end: date.minute + b.span.length)
    } else if resize {
      n.span.end = max(b.span.start + snap, b.span.end + d)
    } else {
      n.span.start += d
      n.span.end += d
    }
    return n
  }
  private func select(_ b: Block) {
    sel = b
    when = Date(minute: b.span.start)
    len = b.span.length
    focused = true
  }
  private func commit(_ old: [Block], _ new: [Block], _ label: String) {
    guard !old.contains(where: { $0 == m.active }) else { return }
    if old.count == 1, new.count == 1 {
      m.placeSession(old[0], at: new[0]) { if sel == old[0] { select(new[0]) } }
      return
    }
    m.proposePins(m.book.plan.pinned.filter { !old.contains($0) } + new, label)
    if let f = new.first { select(f) }
  }
  private func toggle(_ b: Block) {
    guard m.active != b else { return }
    if pinned(b) {
      m.proposePins(m.book.plan.pinned.filter { $0 != b }, "Unlock session")
    } else {
      commit([], [b], "Lock session")
    }
  }
  private func canSplit(_ b: Block) -> Bool {
    guard let job = m.book.plan.jobs.first(where: { $0.id == b.job }) else { return false }
    let left = b.span.length / 2 / snap * snap
    return min(left, b.span.length - left) >= job.minimum
  }
  private func split(_ b: Block) {
    guard canSplit(b) else {
      m.error = "Both parts must fit the minimum session length."
      return
    }
    let mid = b.span.start + b.span.length / 2 / snap * snap
    guard mid > b.span.start, mid < b.span.end else { return }
    commit(
      [b],
      [
        Block(job: b.job, span: Span(start: b.span.start, end: mid)),
        Block(job: b.job, span: Span(start: mid, end: b.span.end)),
      ], "Split session")
  }
  private func merge(_ b: Block) {
    guard let n = m.sessions.first(where: { $0.job == b.job && $0.span.start >= b.span.end }) else {
      return
    }
    commit(
      [b, n], [Block(job: b.job, span: Span(start: b.span.start, end: b.span.end + n.span.length))],
      "Merge sessions")
  }
  private func press(_ p: KeyPress) -> KeyPress.Result {
    guard p.modifiers.intersection([.command, .control, .option]).isEmpty, let b = sel,
      m.sessions.contains(b)
    else { return .ignored }
    let shift = p.modifiers.contains(.shift)
    switch p.key {
    case .leftArrow:
      commit([b], [moved(b, by: -snap, resize: shift)], shift ? "Shorten session" : "Move session")
    case .rightArrow:
      commit([b], [moved(b, by: snap, resize: shift)], shift ? "Extend session" : "Move session")
    case .upArrow: commit([b], [moved(b, by: -1440)], "Move to previous day")
    case .downArrow: commit([b], [moved(b, by: 1440)], "Move to next day")
    case .return: m.start(b)
    default:
      switch p.characters.lowercased() {
      case "l": toggle(b)
      case "s": split(b)
      case "m": merge(b)
      case "e": m.moveEarlier(b)
      default: return .ignored
      }
    }
    return .handled
  }
}
