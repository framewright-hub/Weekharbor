import SwiftUI

typealias H = HarborTheme

extension View {
  func panel(_ color: Color = H.mist.opacity(0.5)) -> some View {
    padding(18).frame(maxWidth: .infinity, alignment: .leading).background(
      color, in: RoundedRectangle(cornerRadius: 16))
  }
  func eyebrow() -> some View {
    font(.system(size: 11, weight: .semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(
      H.teal)
  }
}
struct MainView: View {
  @State private var confirmReset = false
  @State private var showZone = false
  @State private var cutoff = 0
  @ObservedObject var m: Harbor
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    Group {
      if m.welcome {
        VStack(spacing: 18) {
          HarborIcon().frame(width: 110, height: 110)
          Text("Weekharbor").font(.system(size: 40, weight: .bold))
          Text(
            "Find time for study, work and rest."
          ).font(.title3)
          Text(
            "Try the sample week or start with editable 4–6 PM windows for seven days."
          ).foregroundStyle(H.muted)
          HStack {
            Button("My plan") { m.open(false) }
            Button("Explore sample week") { m.open(true) }
              .buttonStyle(.borderedProminent).tint(H.brandTeal).keyboardShortcut(.defaultAction)
          }.controlSize(.large)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(HarborBackdrop())
      } else {
        NavigationSplitView {
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
              HarborIcon().frame(width: 36, height: 36)
              Text("Weekharbor").font(.title3.bold())
            }.padding(.bottom, 10)
            ForEach(Page.allCases, id: \.rawValue) { p in
              Button {
                m.courseFilter = nil
                if p == .scenario && m.comparison == nil && !m.computing {
                  m.whatIf()
                } else if p == .scenario {
                  m.showPreview()
                } else {
                  m.page = p
                }
              } label: {
                Label(p.name(), systemImage: p.symbol)
                  .font(.system(size: 14, weight: m.page == p ? .semibold : .regular))
                  .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                  .background(
                    m.page == p ? H.teal.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9)
                  )
                  .foregroundStyle(m.page == p ? H.teal : H.ink)
                  .contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
            Text(m.book.term).eyebrow().padding(.top, 6).padding(.leading, 10)
            ScrollView {
              ForEach(m.book.courses, id: \.self) { c in
                let count = m.book.plan.jobs.filter { $0.course == c }.count
                Button {
                  m.courseFilter = c
                  m.page = .work
                } label: {
                  HStack {
                    Circle().fill(H.course(c, in: m.book)).frame(width: 10, height: 10)
                    Text(c).lineLimit(1)
                    Spacer()
                    Text(String(count)).font(.caption.monospacedDigit()).foregroundStyle(H.muted)
                  }.padding(9).contentShape(Rectangle())
                    .background(
                      H.course(c, in: m.book).opacity(m.courseFilter == c ? 0.16 : 0),
                      in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).help(
                  "Show " + c + " coursework · " + String(count)
                    + " active tasks. This color marks sessions in Week.")
              }
            }
            Button("+ Add course") { m.editor = .course }.buttonStyle(
              .plain
            ).foregroundStyle(H.teal).padding(.leading, 7)
            Divider().padding(.vertical, 8)
            Button(
              m.demo
                ? "Switch to my plan"
                : "Open sample week"
            ) { m.open(!m.demo) }.frame(maxWidth: .infinity)
            if m.demo {
              Button("Reset sample") { confirmReset = true }
                .confirmationDialog("Replace your edited sample week?", isPresented: $confirmReset)
              {
                Button("Reset sample", role: .destructive) { m.open(true, reset: true) }
                Button("Cancel", role: .cancel) {}
              } message: {
                Text("Sample edits and history will be lost. My plan will stay unchanged.")
              }
                .buttonStyle(.link).frame(maxWidth: .infinity).padding(.top, 5)
            }
          }.padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding(6).background(HarborBackdrop()).navigationSplitViewColumnWidth(
              min: 195, ideal: 212, max: 240)
        } detail: {
          GeometryReader { geo in
            ScrollView {
              VStack(alignment: .leading, spacing: 20) {
                if CommandLine.arguments.contains("--temporary-demo") {
                  Label(
                    "Temporary demo · Plans disappear when you quit.", systemImage: "info.circle"
                  )
                  .font(.callout).foregroundStyle(H.teal)
                }
                HStack {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(
                      (m.demo ? "Sample · " : "")
                        + m.dt(m.book.day, "EEEE, d MMM yyyy")
                    ).eyebrow()
                    Text(m.page.name()).font(.system(size: 32, weight: .bold))
                  }
                  Spacer()
                  if let s = m.current, !s.book.plan.jobs.isEmpty,
                    ![.scenario, .tools, .history].contains(m.page)
                  {
                    if m.book.extra.mode == .manual && s.report.status == .fits
                      && m.sessions != s.report.sessions
                    {
                      Text("Feasible · placement needed").font(.callout)
                    } else {
                      badge(s)
                    }
                  }
                }
                if let s = m.current {
                  if [.today, .week].contains(m.page) { ScheduleBar(m: m, s: s) }
                  switch m.page {
                  case .tools:
                    ToolsPage(m: m)
                  case .history: HistoryView(m: m)
                  case .rescue: Recovery(m: m)
                  case .today: today(s, geo.size.width > 970)
                  case .scenario: scenario(s, geo.size.width > 850)
                  case .work: assignments
                  case .week: week(s)
                  case .semester: semester(s)
                  }
                } else {
                  ProgressView()
                }
              }.frame(maxWidth: 1120, alignment: .leading).padding(26).frame(maxWidth: .infinity)
            }.id(m.page.rawValue).background(HarborBackdrop())
          }.toolbar {
            ToolbarItem(placement: .automatic) {
              Button {
                showZone.toggle()
              } label: {
                Label(
                  m.book.plan.zone.split(separator: "/").last.map(String.init)?
                    .replacingOccurrences(of: "_", with: " ") ?? m.book.plan.zone,
                  systemImage: "globe.americas"
                ).labelStyle(.titleAndIcon).fixedSize()
              }.help("Plan time zone · " + m.book.plan.zone)
                .popover(isPresented: $showZone) {
                  VStack(alignment: .leading, spacing: 8) {
                    Label("Plan time zone", systemImage: "clock").font(.headline)
                    Text(m.book.plan.zone).bold()
                    Text(m.book.customTimeZone == nil ? "Same as system" : "Custom")
                    Button("Time zone settings…") {
                      showZone = false
                      m.page = .tools
                    }
                    Text("Mac time zone · " + TimeZone.current.identifier).foregroundStyle(
                      .secondary)
                  }.padding(18).fixedSize()
                }
            }
            ToolbarItem(placement: .primaryAction) { AppearancePicker() }
            ToolbarItem {
              Button {
                m.editor = .task(m.newTask())
              } label: {
                Label("New task", systemImage: "plus")
              }.keyboardShortcut("n")
            }
          }
        }
      }
    }.frame(minWidth: 812, minHeight: 605).foregroundStyle(H.ink).tint(H.teal)
      .onAppear { MenuTools.shared.opener = openWindow }
      .environment(\.timeZone, m.book.calendar.timeZone)
      .environment(\.locale, Locale(identifier: "en_US"))
      .sheet(item: $m.editor) { e in PlanEditor(m, e) }
      .sheet(item: $m.toolsSheet) { item in
        switch item {
        case .files: FilesView(m: m)
        case .calendar: CalendarView(m: m)
        }
      }
      .alert(
        "Weekharbor",
        isPresented: Binding(get: { m.error != nil }, set: { _ in m.error = nil })
      ) {
        Button("OK") { m.error = nil }
      } message: {
        Text(m.error ?? "")
      }
  }
  func badge(_ s: Snapshot) -> some View {
    Label(
      m.status(s.report.status),
      systemImage: s.report.status == .fits ? "checkmark.circle" : "exclamationmark.triangle"
    )
    .font(.callout.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 7)
    .background((s.report.status == .fits ? H.teal : H.amber).opacity(0.16), in: Capsule())
  }
  func chart(_ s: Snapshot, _ base: Snapshot) -> some View {
    let days = (0..<7).map(m.day)
    let count = max(
      4, 1 + (days.lastIndex { s.available(on: $0) + base.available(on: $0) > 0 } ?? 0))
    return SoundingsChart(
      labels: days.prefix(count).map { m.dt($0, "EEE") },
      minutes: days.prefix(count).map(s.available),
      baseline: days.prefix(count).map(base.available))
  }
  func today(_ s: Snapshot, _ wide: Bool) -> some View {
    let blocks = m.sessions
    let first = blocks.first
    let job = s.book.plan.jobs.first { $0.id == first?.job }
    let layout =
      wide
      ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
    return layout {
      VStack(alignment: .leading, spacing: 17) {
        if let job, let first {
          BeaconHero(
            title: job.title,
            detail: m.dt(first.span.start, "EEE")
              + (m.simple ? "" : " · " + m.hour(first.span.start)) + " · "
              + duration(first.span.length)
          ) { m.page = .week }
          HStack {
            Button("Start session") { m.start(first) }.buttonStyle(.borderedProminent).tint(
              H.brandTeal
            ).disabled(
              m.active != nil)
            Button(m.book.plan.pinned.contains(first) ? "Unpin" : "Pin session") {
              let pins = m.book.plan.pinned
              m.proposePins(
                pins.contains(first) ? pins.filter { $0 != first } : pins + [first],
                "Change session lock")
            }.disabled(m.active != nil)
            Text("Next in your approved schedule").font(.caption).foregroundStyle(H.muted)
          }
        } else {
          ContentUnavailableView(
            "No scheduled sessions", systemImage: "calendar",
            description: Text(
              "Add a task or adjust your study windows."
            ))
          if let next = (s.book.plan.busy + Array(s.book.imported.values)).filter({
            $0.start >= (s.book.asOf ?? s.book.day)
          }).map(\.start).min() {
            Text("Next commitment in " + duration(next - (s.book.asOf ?? s.book.day)))
          }
          Button("Add a task") { m.editor = .task(m.newTask()) }.buttonStyle(
            .borderedProminent)
        }
        if !blocks.isEmpty {
          HStack {
            Text("Next three").font(.title3.bold())
            Spacer()
            Toggle("Hide times", isOn: $m.simple).accessibilityIdentifier("hideTimes").toggleStyle(
              .switch
            )
            .controlSize(.small)
          }.padding(.top, 8)
          ForEach(Array(blocks.prefix(3).enumerated()), id: \.offset) { index, b in
            if let j = s.book.plan.jobs.first(where: { $0.id == b.job }) {
              Button {
                m.editor = .task(j)
              } label: {
                AlmanacRow(
                  number: index + 1, title: j.title,
                  detail: j.course + " · " + m.dt(b.span.start, "EEE d MMM")
                    + (m.simple ? "" : " · " + m.hour(b.span.start)),
                  duration: duration(b.span.length))
              }.buttonStyle(.plain)
              if index > 0 { Button("Move earlier") { m.moveEarlier(b) }.buttonStyle(.link) }
            }
          }
        }
        if s.report.status != .fits {
          Text(reason(s)).fixedSize(horizontal: false, vertical: true).panel(H.amber.opacity(0.17))
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      VStack(alignment: .leading, spacing: 16) {
        VStack(alignment: .leading, spacing: 8) {
          Text("Time balance").eyebrow().onChange(of: m.demo) { _, _ in cutoff = 0 }
          Picker("Through", selection: $cutoff) {
            Text("Entire plan").tag(0)
            Text("Today").tag(-1)
            Text("Next seven days").tag(-7)
            ForEach(Set(s.book.plan.jobs.map(\.due)).sorted(), id: \.self) { due in
              Text(m.dt(due) + " · " + m.hour(due)).tag(due)
            }
          }
          .onChange(of: s.book.plan.jobs) { _, jobs in
            if cutoff > 0 && !jobs.contains(where: { $0.due == cutoff }) { cutoff = 0 }
          }
          let end = cutoff < 0 ? m.day(-cutoff) : cutoff
          let total = end == 0 ? s.balance : s.balance(until: end)
          let work = s.book.plan.jobs.filter { end == 0 || $0.due <= end }
          Text(duration(total)).font(.system(size: 36, weight: .semibold)).monospacedDigit()
          Text(
            "Due work · " + duration(work.compactMap(\.minutes).reduce(0, +))
              + (work.contains { $0.minutes == nil } ? " + unknown" : "")
          ).foregroundStyle(H.muted)
          if s.report.status != .fits {
            Text(
              "Balance alone does not guarantee a fit."
            ).font(.caption)
          }
          Divider().padding(.vertical, 7)
          chart(s, s)
        }.panel()
        VStack(alignment: .leading, spacing: 10) {
          Text(
            m.demo
              ? "Extra shift on " + m.dt(m.sampleInterruption.start, "EEEE") + "?"
              : "Change of plans?"
          ).font(.headline)
          Text(
            "Check the impact before you commit."
          ).foregroundStyle(H.muted).fixedSize(horizontal: false, vertical: true)
          Button("What if…") { m.whatIf() }.buttonStyle(.borderedProminent).tint(H.brandTeal)
            .controlSize(.large).disabled(m.computing)
        }.panel(H.mist.opacity(0.27))
      }.frame(width: wide ? 386 : nil)
    }
  }
  func reason(_ s: Snapshot) -> String {
    switch s.report.status {
    case .fits:
      return "All known work has a slot before its deadline."
    case .unknown:
      return "Estimate missing for "
        + s.book.plan.jobs.filter { $0.minutes == nil }.map(\.title).joined(separator: ", ")
    case .limited:
      return "Search limit reached. Feasibility is uncertain."
    case .conflict:
      if let j = s.book.plan.jobs.first(where: { (s.report.longest[$0.id] ?? 0) < $0.minimum }) {
        if j.id == "b" && m.demo {
          return
            "Lab practical needs two uninterrupted hours after it opens. The longest eligible window is "
            + duration(s.report.longest[j.id] ?? 0)
            + ". Extra time before the lab opens cannot count."
        }
        return j.title + " · " + "Needs one block of at least "
          + duration(j.minimum)
          + ". Longest eligible window is "
          + duration(s.report.longest[j.id] ?? 0) + "."
      }
      return "Check time limits, task lengths and prerequisites. Unscheduled work: "
        + duration(s.report.missing.values.reduce(0, +))
    }
  }
}

struct ScheduleBar: View {
  @ObservedObject var m: Harbor
  let s: Snapshot
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Picker(
          "Planning",
          selection: Binding(
            get: { m.book.extra.mode }, set: { mode in m.change { $0.extra.mode = mode } })
        ) {
          ForEach(PlanningMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
        }.pickerStyle(.segmented).frame(maxWidth: 380).disabled(m.active != nil)
        Spacer()
        if m.active != nil { Button("Active session") { m.page = .rescue } }
        if let r = m.book.extra.back.last {
          Button("Undo") { m.restore(r) }.keyboardShortcut("z").disabled(m.active != nil)
        }
      }
      if m.book.extra.mode == .manual {
        Text("Manual · Only your placements count. Open Week to place work.").font(.callout)
      } else if s.report.sessions != m.sessions {
        HStack {
          Text("Schedule changed. Review suggested sessions before starting.").foregroundStyle(
            .secondary)
          Button("Review") { m.previewSchedule(m.book, "Approve schedule") }.disabled(
            m.active != nil)
        }
      } else if !m.book.extra.lastChange.isEmpty {
        Text(m.book.extra.lastChange).font(.caption).foregroundStyle(H.muted)
      }
      if !m.book.extra.missed.isEmpty { Button("Review missed sessions") { m.page = .rescue } }
      if m.computing { ProgressView().controlSize(.small) }
      if !m.book.calendarIDs.isEmpty {
        Text("Calendar snapshot · " + (m.book.extra.checked?.formatted() ?? "refresh required"))
          .font(.caption)
      }
    }
  }
}
