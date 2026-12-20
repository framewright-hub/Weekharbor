import SwiftUI

struct Recovery: View {
  @ObservedObject var m: Harbor
  @State private var draft: [String: EntryForm] = [:]
  struct EntryForm {
    var outcome = "Review later"
    var actual = 0
    var left = 0
    var units = ""
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let a = m.active {
        HStack {
          VStack(alignment: .leading) {
            Text("In progress").eyebrow()
            Text(m.book.plan.jobs.first { $0.id == a.job }?.title ?? "Focus").font(.title2.bold())
            TimelineView(.periodic(from: .now, by: 1)) { _ in
              Text(
                String(
                  format: "%02d:%02d:%02d", Int(m.elapsed) / 3600, Int(m.elapsed) / 60 % 60,
                  Int(m.elapsed) % 60)
              ).font(.largeTitle.monospacedDigit())
            }
          }
          Spacer()
          Button(m.tick == nil ? "Resume" : "Pause") {
            if m.tick == nil { m.tick = ProcessInfo.processInfo.systemUptime } else { m.pause() }
          }
          Button("End & review") {
            m.pause()
            draft[a.job] = EntryForm(
              outcome: "Partial", actual: Int(m.elapsed / 60),
              left: m.book.plan.jobs.first { $0.id == a.job }?.minutes ?? 0)
          }
          .buttonStyle(.borderedProminent).tint(H.brandTeal)
        }.panel()
      }
      if let s = m.current {
        let missing = s.report.missing.values.reduce(0, +)
        let planned = s.report.sessions.reduce(0) { $0 + $1.span.length }
        Text("Work to review").font(.title2.bold())
        Text(
          "Scheduled " + duration(planned) + "  ·  Unscheduled " + duration(missing)
            + "  ·  Missed sessions " + String(m.book.extra.missed.count))
        if missing > 0 && m.active == nil { Button("Look for extra time") { m.simulate(.review) } }
      }
      Text(
        "Report work done here or elsewhere. Time spent never marks a task complete. Enter the total still needed."
      ).foregroundStyle(H.muted)
      if m.book.plan.jobs.isEmpty {
        Label(
          "No work to review. Add an assignment to get started.", systemImage: "checkmark.circle"
        ).panel()
      } else {
        ForEach(
          m.book.plan.jobs.sorted {
            ($0.id == m.active?.job ? 0 : 1, $0.due) < ($1.id == m.active?.job ? 0 : 1, $1.due)
          }
        ) { j in
          row(j)
        }
        Button("Save progress") {
          var batch = [String: WorkEntry]()
          for j in m.book.plan.jobs {
            guard let f = draft[j.id], f.outcome != "Review later" else { continue }
            let left: Int? =
              f.outcome == "Complete"
              ? 0 : f.outcome == "Unsure" ? nil : f.outcome == "Not started" ? j.minutes : f.left
            batch[j.id] = WorkEntry(
              id: UUID().uuidString, title: j.title,
              actual: f.outcome == "Not started" ? 0 : f.actual, remaining: left, units: f.units)
          }
          if m.finish(batch) { draft = [:] }
        }.buttonStyle(.borderedProminent).tint(H.brandTeal).disabled(
          !draft.values.contains { $0.outcome != "Review later" }
            || draft.values.contains {
              $0.actual < 0 || $0.actual > 100000
                || ($0.outcome == "Partial" && !(1...999999).contains($0.left))
            })
      }
      if !m.book.extra.log.isEmpty {
        Text("Work log").font(.title2.bold())
      }
      ForEach(m.book.extra.log.reversed()) { e in
        Text(
          e.title + " · " + m.dt(e.time.minute) + " · " + duration(e.actual) + " worked · "
            + (e.remaining.map(duration) ?? "Unknown") + " remaining  " + e.units)
      }
    }
  }
  func row(_ j: Job) -> some View {
    let f = Binding<EntryForm>(
      get: { draft[j.id] ?? EntryForm(left: j.minutes ?? 0) }, set: { draft[j.id] = $0 })
    return VStack(alignment: .leading) {
      HStack {
        Text(j.title).font(.headline)
        if m.book.extra.missed.contains(where: { $0.job == j.id }) {
          Text("Missed").foregroundStyle(H.warning)
        }
        Spacer()
        Text("Outcome").foregroundStyle(H.muted)
        Menu {
          Picker("Outcome", selection: f.outcome) {
            ForEach(["Review later", "Not started", "Partial", "Complete", "Unsure"], id: \.self) {
              Text($0).tag($0)
            }
          }.pickerStyle(.inline)
        } label: {
          HStack {
            Text(f.wrappedValue.outcome).foregroundStyle(H.ink)
            Spacer()
            Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(H.teal)
          }.padding(.horizontal, 10).padding(.vertical, 6)
            .background(H.paper, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 145)
          .accessibilityLabel("Outcome for " + j.title).accessibilityValue(f.wrappedValue.outcome)
      }
      if f.wrappedValue.outcome != "Review later" && f.wrappedValue.outcome != "Not started" {
        HStack {
          Text("Worked (min)")
          TextField("Minutes", value: f.actual, format: .number).frame(width: 65)
          if f.wrappedValue.outcome == "Partial" {
            Text("Left (min)")
            TextField("Remaining", value: f.left, format: .number).frame(width: 65)
          }
        }
        TextField("Pages, words or exercises", text: f.units)
      }
    }.panel()
  }
}
struct HistoryView: View {
  @ObservedObject var m: Harbor
  @State var name = ""
  var revisions: [Revision] {
    Array(m.book.extra.named.reversed()) + Array(m.book.extra.back.reversed())
  }
  func description(_ r: Revision) -> String {
    let diff = r.sessions.filter { !m.sessions.contains($0) }.count
    return [
      m.dt(r.date.minute, "MMM d, yyyy · h:mm a"), String(r.sessions.count) + " sessions",
      String(diff) + " different",
    ].joined(separator: " · ")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        TextField("Name this schedule", text: $name)
        Button("Save version") {
          var candidate = m.book
          candidate.extra.named.append(
            Revision(m.book, name.trimmingCharacters(in: .whitespacesAndNewlines)))
          if m.save(candidate) { name = "" }
        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      Text(
        "Restoring previews earlier sessions against current deadlines, protected time and progress."
      ).foregroundStyle(H.muted)
      if let r = m.book.extra.forward.last { Button("Redo " + r.title) { m.restore(r) } }
      if revisions.isEmpty {
        ContentUnavailableView(
          "No saved versions", systemImage: "clock.arrow.circlepath",
          description: Text(
            "Name your schedule above to save a version. Changes to sessions also appear here.")
        ).panel()
      }
      ForEach(revisions) { r in
        HStack {
          VStack(alignment: .leading) {
            Text(r.title).font(.headline)
            Text(description(r))
          }
          Spacer()
          Button("Preview restore") { m.restore(r) }
        }.panel()
      }
    }
  }
}
