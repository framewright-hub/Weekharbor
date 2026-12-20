import SwiftUI

struct PlanEditor: View {
  @ObservedObject var model: Harbor
  let edit: Editor
  @FocusState private var titleFocus: Bool
  @State var job: Job
  @State var from: Date
  @State var to: Date
  @State var focused = true
  @State private var scheduling = false
  @State var kind = 0
  @State var target = ""
  @State var estimate = true
  @State var name = ""
  @State var issue = ""
  @State var project = ""
  @State var reason = ""
  init(_ m: Harbor, _ edit: Editor) {
    model = m
    self.edit = edit
    var item = m.newTask()
    var a = m.day(1) + 540
    var b = m.day(1) + 600
    switch edit {
    case .task(let j): item = j
    case .window(let w):
      a = w.span.start
      b = w.span.end
      _focused = State(initialValue: w.focused)
    case .busy(let s):
      if let s {
        a = s.start
        b = s.end
      }
    case .scenario:
      if m.demo {
        a = m.sampleInterruption.start
        b = a + 60
      }
    default: break
    }
    _job = State(initialValue: item)
    _estimate = State(initialValue: item.minutes != nil)
    _project = State(initialValue: m.book.projects[item.id] ?? "")
    _target = State(initialValue: m.book.plan.jobs.first?.id ?? "")
    _from = State(initialValue: Date(minute: a))
    _to = State(initialValue: Date(minute: b))
  }
  var isSimulation: Bool {
    if case .scenario = edit { return true }
    return false
  }
  var title: String {
    switch edit {
    case .task: return "Assignment"
    case .window: return "Study window"
    case .busy: return "Protected time"
    case .scenario: return "Try a change"
    case .course: return "New course"
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        HarborIcon().frame(width: 34, height: 34)
        Text(title).font(.title2.bold())
      }
      if case .course = edit {
        HStack {
          Circle().fill(H.courseColor(model.book.courses.count)).frame(width: 12, height: 12)
          TextField("Course name", text: $name, prompt: Text("Course name")).focused($titleFocus)
            .textFieldStyle(.roundedBorder).controlSize(.large).onAppear { titleFocus = true }
        }.padding(14).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
      } else {
        if showJob {
          Picker("Assignment details", selection: $scheduling) {
            Text("Details").tag(false)
            Text("Scheduling").tag(true)
          }.labelsHidden().pickerStyle(.segmented)
        }
        Form {
          if isSimulation {
            Picker("Scenario", selection: $kind) {
              Text("Lose time").tag(0)
              Text("Later start").tag(1)
              Text("Extra task").tag(2)
            }.labelsHidden().pickerStyle(.segmented).onChange(of: kind) { _, _ in
              issue = ""
              scheduling = false
            }
          }
          switch edit {
          case .task: taskFields
          case .course: EmptyView()
          case .window:
            times
            Toggle("Suitable for deep work", isOn: $focused)
          case .busy:
            times
            TextField(
              "Reason", text: $reason, prompt: Text("Travel, work or a break"))
          case .scenario:
            if kind == 0 {
              times
            } else if kind == 1 {
              if model.book.plan.jobs.isEmpty {
                Text("Add an assignment before delaying its start.")
              } else {
                Picker("Task", selection: $target) {
                  ForEach(model.book.plan.jobs) { j in Text(j.title).tag(j.id) }
                }
                DatePicker("Available from", selection: $from)
              }
            } else {
              taskFields
            }
          }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
          .frame(height: showJob ? (isSimulation ? 402 : 350) : 215)
      }
      if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
      HStack {
        if case .course = edit {
          Text(model.book.term).foregroundStyle(H.muted)
        } else {
          Label(model.book.plan.zone, systemImage: "globe").foregroundStyle(H.muted)
        }
        Spacer()
        Button("Cancel") { model.editor = nil }.keyboardShortcut(.cancelAction)
        Button(isSimulation ? "Preview" : "Save") { commit() }
          .keyboardShortcut(.defaultAction).disabled(
            isSimulation
              && (model.current == nil || model.computing || (kind == 1 && target.isEmpty)))
      }
    }.padding(20).frame(width: showJob ? 580 : 460)
      .background(HarborBackdrop()).tint(H.teal).foregroundStyle(H.ink)
      .environment(\.timeZone, model.book.calendar.timeZone)
  }
  var showJob: Bool {
    if case .task = edit { return true }
    return isSimulation && kind == 2
  }
  var times: some View {
    Section {
      DatePicker("From", selection: $from)
      DatePicker("Until", selection: $to)
    }
  }
  func minutes(_ key: WritableKeyPath<Job, Int>) -> Binding<Date> {
    Binding(get: { Date(minute: job[keyPath: key]) }, set: { job[keyPath: key] = $0.minute })
  }
  @ViewBuilder var taskFields: some View {
    if !scheduling {
      Section {
        TextField("Title", text: $job.title, prompt: Text("Assignment title")).focused($titleFocus)
          .onAppear { titleFocus = true }
        Picker("Course", selection: $job.course) {
          ForEach(model.book.courses, id: \.self) { c in Text(c).tag(c) }
        }
        if !isSimulation { TextField("Project or stage", text: $project, prompt: Text("Optional")) }
        DatePicker("Available from", selection: minutes(\.release))
        DatePicker("Due", selection: minutes(\.due))
      }
      Section {
        Toggle("Estimate available", isOn: $estimate)
        if estimate {
          TextField(
            "Work left (min)",
            value: Binding(get: { job.minutes ?? 60 }, set: { job.minutes = $0 }), format: .number)
        }
      }
    } else {
      Section {
        TextField(
          "Shortest session (min)", value: $job.minimum, format: .number)
        TextField(
          "Longest session (min)", value: $job.maximum, format: .number)
        Toggle("Deep focus required", isOn: $job.deep)
        Picker(
          "Preferred start",
          selection: Binding(
            get: { job.preferredHour ?? -1 }, set: { job.preferredHour = $0 < 0 ? nil : $0 })
        ) {
          Text("Any time").tag(-1)
          ForEach(0..<24, id: \.self) { h in Text(String(format: "%02d:00", h)).tag(h) }
        }
        Picker("Priority", selection: $job.priority) {
          Text("Normal").tag(1)
          Text("High").tag(2)
        }
      }
      if model.book.plan.jobs.contains(where: { $0.id != job.id }) {
        DisclosureGroup("Must finish first") {
          ForEach(model.book.plan.jobs.filter { $0.id != job.id }) { j in
            Toggle(
              j.title,
              isOn: Binding(
                get: { job.requires.contains(j.id) },
                set: { on in
                  job.requires.removeAll { $0 == j.id }
                  if on { job.requires.append(j.id) }
                }))
          }
        }
      }
    }
  }
  func commit() {
    var b = model.book
    let span = Span(start: from.minute, end: to.minute)
    let bad = "Check the dates and durations."
    if showJob {
      job.title = job.title.trimmingCharacters(in: .whitespacesAndNewlines)
      job.minutes = estimate ? (job.minutes ?? 60) : nil
      guard !job.title.isEmpty else {
        scheduling = false
        issue = "Enter an assignment title."
        return
      }
      guard job.release < job.due else {
        scheduling = false
        issue = "Due must be after Available from."
        return
      }
      guard job.minimum > 0, job.maximum >= job.minimum,
        job.maximum <= 1440,
        (job.minutes ?? job.minimum) >= job.minimum, (job.minutes ?? 0) < 1_000_000
      else {
        issue =
          "Check Scheduling. The shortest session must fit the estimate and the longest session cannot exceed 1,440 minutes."
        return
      }
      b.plan.jobs.removeAll { $0.id == job.id }
      b.plan.jobs.append(job)
      b.projects[job.id] = project
      if let cycle = b.cycle(from: job.id) {
        issue =
          "Circular dependency · "
          + cycle.map { id in b.plan.jobs.first { $0.id == id }?.title ?? id }.joined(
            separator: " → ")
        return
      }
    }
    if isSimulation {
      if kind == 0 && span.length == 0 {
        issue = bad
        return
      }
      if kind == 1 {
        guard let j = b.plan.jobs.first(where: { $0.id == target }), from.minute > j.release,
          from.minute < j.due
        else {
          issue = "Choose a later start before the deadline."
          return
        }
      }
      model.editor = nil
      model.simulate(
        kind == 0 ? .lost(span) : kind == 1 ? .delay(target, from.minute) : .extra(job))
      return
    }
    switch edit {
    case .course:
      let c = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !c.isEmpty, !b.courses.contains(where: { $0.caseInsensitiveCompare(c) == .orderedSame })
      else {
        issue = c.isEmpty ? "Enter a course name." : "This course already exists."
        return
      }
      b.courses.append(c)
    case .busy:
      guard !b.plan.busy.contains(span) else {
        issue = "This time is already protected."
        return
      }
      guard span.length > 0 else {
        issue = bad
        return
      }
      b.plan.busy.append(span)
      b.notes["\(span.start)-\(span.end)"] = reason
    case .window(var w):
      guard span.length > 0, span.length <= 1440 else {
        issue = bad
        return
      }
      w.span = span
      w.focused = focused
      b.plan.windows.removeAll { $0.id == w.id }
      b.plan.windows.append(w)
    default: break
    }
    if model.save(b) { model.editor = nil }
  }
}
