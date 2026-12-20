import SwiftUI

extension MainView {
  @ViewBuilder func scenario(_ base: Snapshot, _ wide: Bool) -> some View {
    HStack {
      Text(m.actionName).font(.headline)
      Button("New scenario") { m.editor = .scenario }.disabled(m.computing)
      Spacer()
      Button("Discard preview") { m.cancel() }.keyboardShortcut(
        .cancelAction)
    }
    if m.computing {
      ProgressView()
    } else if let s = m.preview, let c = m.comparison {
      let layout =
        wide
        ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
        : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
      layout {
        VStack(alignment: .leading, spacing: 16) {
          chart(s, base)
          Divider()
          Text("Compare options").font(.title3.bold())
          ForEach(Array(c.options.enumerated()), id: \.offset) { i, choice in
            Button {
              m.option = i
            } label: {
              HStack {
                Image(systemName: m.option == i ? "checkmark.circle.fill" : "circle")
                VStack(alignment: .leading, spacing: 4) {
                  if let e = choice.extra {
                    Text(
                      "+ " + duration(e.length) + " · " + m.dt(e.start, "EEEE") + " · "
                        + m.span(e))
                  } else if let lost = choice.snapshot.book.plan.busy.last,
                    choice.snapshot.book.plan.busy.count > base.book.plan.busy.count
                  {
                    Text(
                      "Block " + m.dt(lost.start) + " " + m.hour(lost.start) + " → "
                        + m.dt(lost.end) + " " + m.hour(lost.end))
                  } else {
                    Text("Change only")
                  }
                  Text(m.status(choice.snapshot.report.status)).font(.caption).foregroundStyle(
                    .secondary)
                }
                Spacer()
              }.padding(12).background(
                m.option == i ? H.mist : H.paper, in: RoundedRectangle(cornerRadius: 10)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 10).stroke(
                  m.option == i ? H.teal : H.ink.opacity(0.17))
              )
              .contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }.frame(maxWidth: .infinity)
        VStack(alignment: .leading, spacing: 16) {
          badge(s)
          Text(reason(s)).font(.custom("Georgia", size: 19)).fixedSize(
            horizontal: false, vertical: true)
          Divider()
          LabeledContent(
            "Capacity",
            value: duration(base.report.capacity) + " → " + duration(s.report.capacity))
          LabeledContent(
            "Balance",
            value: duration(base.balance) + " → " + duration(s.balance))
          LabeledContent(
            "Sessions affected", value: String(s.changed(from: base)))
          if s.report.status == .fits {
            if m.book.extra.mode == .manual {
              Text(
                "Manual mode saves only your placements. Other sessions are diagnostic suggestions."
              )
            }
            Button(m.book.extra.mode == .manual ? "Save manual changes" : "Apply this plan") {
              m.accept()
            }.buttonStyle(
              .borderedProminent
            ).controlSize(.large).keyboardShortcut(.return, modifiers: .command)
          } else if c.options.count > 1 {
            Button("Show correction") { m.option = 1 }.buttonStyle(
              .borderedProminent
            ).controlSize(.large).keyboardShortcut("r", modifiers: [.command, .shift])
          } else {
            Text(
              "No verified single extension found. Try another change.")
          }
          Text(
            "Preview only. Your plan stays intact until applied."
          ).font(.caption).foregroundStyle(H.muted)
        }.panel().frame(width: wide ? 330 : nil)
      }
      Text("Proposed sessions").font(.title3.bold())
      sessionRows(s)
    } else {
      Text("Try adding a shift or a new assignment.")
    }
  }
  func sessionRows(_ s: Snapshot) -> some View {
    VStack(spacing: 4) {
      ForEach(
        Array(s.report.sessions.sorted { $0.span.start < $1.span.start }.enumerated()), id: \.offset
      ) { i, a in
        if let j = s.book.plan.jobs.first(where: { $0.id == a.job }) {
          AlmanacRow(
            number: i + 1, title: j.title, detail: m.dt(a.span.start) + " · " + m.span(a.span),
            duration: duration(a.span.length))
        }
      }
    }
  }
  func week(_ s: Snapshot) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      if m.book.extra.mode == .manual { ManualPlacement(m: m) }
      TimelineViewWH(m: m)
      HStack {
        Button("Study window", systemImage: "plus") {
          m.editor = .window(Window(span: Span(start: m.day(1) + 540, end: m.day(1) + 660)))
        }
        Button("Protect time", systemImage: "lock") { m.editor = .busy(nil) }
        Spacer()
        Picker(
          "Daily cap",
          selection: Binding(
            get: { m.book.plan.dailyLimit }, set: { v in m.change { $0.plan.dailyLimit = v } })
        ) {
          ForEach([60, 90, 120, 180, 240, 300, 360, 480, 600, 720, 1440], id: \.self) { n in
            Text(duration(n)).tag(n)
          }
        }.frame(width: 190)
      }
      Text("Study windows").font(.title3.bold())
      Text(
        "Only these times can be scheduled. Keep commuting, meals and rest outside them or add a protected block."
      ).foregroundStyle(H.muted)
      ForEach(s.book.plan.windows.sorted { $0.span.start < $1.span.start }) { w in
        HStack {
          Button {
            m.editor = .window(w)
          } label: {
            Label(m.dt(w.span.start) + " · " + m.span(w.span), systemImage: "pencil")
          }.buttonStyle(.link)
          if w.focused { Text("Focus").foregroundStyle(H.muted) }
          Spacer()
          Button("Remove") { m.change { $0.plan.windows.removeAll { $0.id == w.id } } }
        }
      }
      if !s.book.plan.busy.isEmpty { Text("Protected time").font(.title3.bold()) }
      ForEach(Array(s.book.plan.busy.enumerated()), id: \.offset) { _, b in
        HStack {
          Label(
            (s.book.notes["\(b.start)-\(b.end)"] ?? "") + " " + m.dt(b.start) + " "
              + m.hour(b.start) + " → " + m.dt(b.end) + " " + m.hour(b.end),
            systemImage: "lock.fill")
          Spacer()
          Button("Unblock") { m.change { $0.plan.busy.removeAll { $0 == b } } }
        }
      }
      Divider()
      Text("Proposed sessions").font(.title3.bold())
      sessionRows(s)
    }
  }
  func semester(_ s: Snapshot) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      if s.book.plan.jobs.isEmpty {
        Label(
          "No deadlines yet. Add an assignment in Coursework.", systemImage: "calendar.badge.plus"
        ).panel()
      } else {
        Text("Balance at each deadline").font(.title3.bold())
        Text(
          "Includes earlier work. A positive balance alone cannot guarantee an uninterrupted block."
        ).foregroundStyle(H.muted)
        ForEach(s.book.plan.jobs.sorted { $0.due < $1.due }) { j in
          HStack {
            VStack(alignment: .leading) {
              Text(j.title).font(.headline)
              Text(m.dt(j.due) + " · " + m.hour(j.due))
            }
            Spacer()
            if let n = s.report.missing[j.id], n > 0 {
              Text("Unscheduled " + duration(n))
            }
            Text(
              s.book.plan.jobs.contains { $0.due <= j.due && $0.minutes == nil }
                ? "?" : duration(s.balance(until: j.due))
            ).monospacedDigit().font(.title3)
          }.panel()
        }
      }
      Text("Semester weeks").font(.title3.bold())
      let cal = s.book.calendar
      let groups = Dictionary(grouping: s.book.plan.jobs) {
        cal.dateInterval(of: .weekOfYear, for: Date(minute: $0.due))!.start.minute
      }
      let startWeek = cal.dateInterval(of: .weekOfYear, for: Date(minute: s.book.day))!.start
      let semesterWeeks = (0..<16).compactMap {
        cal.date(byAdding: .weekOfYear, value: $0, to: startWeek)?.minute
      }
      ForEach(Set(semesterWeeks).union(groups.keys).sorted(), id: \.self) { start in
        let tasks = groups[start] ?? []
        let free = (0..<7).map {
          cal.date(byAdding: .day, value: $0, to: Date(minute: start))!.minute
        }.map(s.available).reduce(0, +)
        LabeledContent(
          m.dt(start),
          value: "Due "
            + duration(tasks.compactMap(\.minutes).reduce(0, +))
            + (tasks.contains { $0.minutes == nil } ? " + ?" : "") + " · "
            + "Available " + duration(free))
      }
    }
  }
  var assignments: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Button("New task", systemImage: "plus") {
          m.editor = .task(m.newTask())
        }.buttonStyle(.borderedProminent).tint(H.brandTeal)
        Button("New course") { m.editor = .course }
      }
      if m.courseFilter == nil && m.book.plan.jobs.isEmpty {
        ContentUnavailableView(
          "No active assignments", systemImage: "books.vertical",
          description: Text("Choose New task to add a deadline and estimate your work.")
        ).panel()
      }
      if let course = m.courseFilter {
        HStack {
          Circle().fill(H.course(course, in: m.book)).frame(width: 10, height: 10)
          Text(course).font(.headline)
          Button("Show all courses") { m.courseFilter = nil }.buttonStyle(.link)
        }
        if !m.book.plan.jobs.contains(where: { $0.course == course }) {
          Text("No active assignments in this course.").foregroundStyle(H.muted)
        }
      }
      ForEach(
        m.book.plan.jobs.filter { m.courseFilter == nil || $0.course == m.courseFilter }.sorted {
          $0.due < $1.due
        }
      ) { j in
        HStack {
          VStack(alignment: .leading, spacing: 6) {
            Text(
              [j.course, m.book.projects[j.id] ?? ""].filter { !$0.isEmpty }.joined(
                separator: " · ")
            ).eyebrow()
            Text(j.title).font(.custom("Georgia", size: 20))
            Text(
              "Due " + m.dt(j.due) + " · " + m.hour(j.due) + " · "
                + (j.minutes.map { duration($0) } ?? "?"))
          }
          Spacer()
          Button("Edit") { m.editor = .task(j) }
          Button("Archive") {
            m.change { b in
              b.archived.append(j)
              b.plan.jobs.removeAll { $0.id == j.id }
            }
          }.disabled(
            m.active?.job == j.id || m.book.plan.jobs.contains { $0.requires.contains(j.id) }
          )
          .help(
            m.active?.job == j.id
              ? "Finish this session first."
              : m.book.plan.jobs.contains { $0.requires.contains(j.id) }
                ? "Another assignment depends on this one." : "Move this assignment to the archive."
          )
        }.panel()
      }
      if m.book.archived.contains(where: { m.courseFilter == nil || $0.course == m.courseFilter }) {
        Text("Archive").font(.title3.bold())
      }
      ForEach(m.book.archived.filter { m.courseFilter == nil || $0.course == m.courseFilter }) {
        j in
        HStack {
          Text(j.title)
          Spacer()
          Button("Restore") {
            m.change { b in
              b.archived.removeAll { $0.id == j.id }
              b.completed.remove(j.id)
              b.plan.jobs.append(j)
            }
          }.disabled(!Set(j.requires).isSubset(of: Set(m.book.plan.jobs.map(\.id))))
        }
      }
    }
  }
}
