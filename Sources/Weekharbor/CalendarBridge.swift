import EventKit
import SwiftUI

struct CalendarView: View {
  @ObservedObject var m: Harbor
  @Environment(\.dismiss) private var dismiss
  @AppStorage("ekAllDayBlocks") private var allDayBlocks = false
  @State private var store = EKEventStore()
  @State private var cals: [EKCalendar] = []
  @State private var draft: [String: Span]?
  @State private var rows: [Row] = []
  @State private var warn: [String] = []
  @State private var info: String?
  @State private var ask = false
  @State private var destination: CalendarSync.Destination?
  @State private var previewSources = Set<String>()
  @State private var neutral = true

  struct Row: Identifiable {
    var id: String
    var title: String
    var span: Span
    var allDay: Bool
    var blocks: Bool
  }

  private var granted: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
  private var canAsk: Bool {
    Bundle.main.bundleURL.pathExtension == "app"
      && Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil
  }
  private var old: [String: Span] { m.book.imported.filter { $0.key.hasPrefix("ek:") } }
  private var future: [String: Block] {
    let now = Date().minute
    return Dictionary(
      m.book.confirmed.filter { $0.span.start > now }.map { ("\($0.job)@\($0.span.start)", $0) },
      uniquingKeysWith: { a, _ in a })
  }
  private var exportCal: EKCalendar? {
    guard granted, let id = m.book.exportCalendar else { return nil }
    guard let c = store.calendar(withIdentifier: id),
      CalendarSync.canWrite(
        id: c.calendarIdentifier, expected: id, title: c.title,
        writable: c.allowsContentModifications, inputs: m.book.calendarIDs)
    else { return nil }
    return c
  }
  private var targetSource: EKSource? {
    store.sources.first { $0.sourceType == .local } ?? store.defaultCalendarForNewEvents?.source
  }
  private var target: CalendarSync.Destination? {
    guard granted, !m.demo else { return nil }
    let source: EKSource? = m.book.exportCalendar == nil ? targetSource : exportCal?.source
    guard let source else { return nil }
    return .init(
      calendar: m.book.exportCalendar, source: source.sourceIdentifier,
      cloud: source.sourceType != .local)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Apple Calendar", systemImage: "calendar").font(.title2.bold())
        Text(m.book.plan.zone).foregroundStyle(H.muted)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
      ForEach(warn, id: \.self) {
        Label($0, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(H.warning)
      }
      if !granted {
        HStack {
          Button("Allow calendar access…") { connect() }.disabled(!canAsk)
          Text(
            canAsk
              ? "Weekharbor reads events only to find busy times. Nothing is read until you allow it."
              : "Calendar access is available only in the packaged Weekharbor app."
          ).font(.callout).foregroundStyle(H.muted)
        }
      }
      HStack(alignment: .top, spacing: 16) {
        importPane
        Divider()
        exportPane
      }
    }
    .padding(18).frame(width: 760, height: granted ? 570 : 425).background(HarborBackdrop()).tint(
      H.teal
    ).foregroundStyle(H.ink)
    .onAppear {
      loadCals()
      if !granted && !old.isEmpty {
        warn = ["Access unavailable. Cached busy times are retained and may be stale."]
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      loadCals()
      if !granted {
        draft = nil
        rows = []
        warn = ["Calendar access unavailable. Cached busy times were kept."]
      }
    }
    .onChange(of: allDayBlocks) { draft = nil }
    .confirmationDialog(
      "Publish \(future.count) approved future sessions to the Weekharbor calendar?",
      isPresented: $ask
    ) {
      Button("Publish") { publish() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Events are written only to the separate Weekharbor calendar. Outdated Weekharbor sessions there are replaced. Other calendars are never changed."
          + (destination?.cloud == true
            ? " This calendar syncs to a cloud account, so session times and titles will leave this Mac."
            : ""))
    }
  }

  private var importPane: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Import busy times").font(.headline)
      ScrollView {
        VStack(alignment: .leading) {
          if cals.isEmpty {
            Text(granted ? "No calendars available." : "Allow access to select calendars.")
              .foregroundStyle(H.muted)
          }
          ForEach(cals, id: \.calendarIdentifier) { c in
            Toggle(c.title, isOn: pick(c.calendarIdentifier)).toggleStyle(.checkbox)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: granted ? 110 : 52)
      Picker("All-day events", selection: $allDayBlocks) {
        Text("Deadline only").tag(false)
        Text("Block the day").tag(true)
      }.pickerStyle(.segmented)
      HStack {
        Button("Refresh") { refresh() }.disabled(!granted)
        Text("\(old.count) imported · next 16 weeks").font(.callout).foregroundStyle(H.muted)
      }
      if let d = draft {
        let add = d.keys.filter { old[$0] == nil }.count
        let rem = old.keys.filter { d[$0] == nil }.count
        Text(
          "Preview: \(d.count) busy intervals (\(add) new, \(rem) removed). Nothing is saved yet."
        )
        .font(.callout)
        List(rows) { r in
          VStack(alignment: .leading) {
            Text(r.title).lineLimit(1)
            Text(
              m.dt(r.span.start) + (r.allDay ? "" : " " + m.span(r.span))
                + (r.blocks ? " · busy" : " · deadline, not blocked")
            ).font(.caption).foregroundStyle(H.muted)
          }
        }
        HStack {
          Button("Save events") {
            loadCals()
            let live = Set(cals.map(\.calendarIdentifier)).intersection(m.book.calendarIDs)
            guard granted, live == previewSources else {
              warn = ["Calendar access changed. Cached intervals were kept. Refresh to try again."]
              draft = nil
              return
            }
            persist { b in
              let events = rows.filter { $0.allDay && !$0.blocks }.map { row in
                Files.Item(
                  id: "import:" + row.id, title: row.title, course: "Calendar",
                  span: Span(start: row.span.end - 1, end: row.span.end - 1), deadline: true)
              }
              b = Files.merge(Files.Parsed(items: events), into: b).book
              b.extra.checked = live == Set(b.calendarIDs) ? Date() : nil
              b.imported = b.imported.filter { !$0.key.hasPrefix("ek:") }.merging(d) { _, n in n }
            }
            draft = nil
          }
          Button("Discard") { draft = nil }
        }
      } else {
        Spacer()
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private var exportPane: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Publish study sessions").font(.headline)
      Text(
        "Optional. Only approved future sessions go to a separate Weekharbor calendar. Other calendars are never modified."
      ).font(.callout).foregroundStyle(H.muted)
      Toggle("Neutral titles (\"Study session\")", isOn: $neutral).toggleStyle(.checkbox)
      if granted && target == nil {
        Text("The original Weekharbor calendar or account is unavailable. Reconnect it to publish.")
          .font(.callout)
      }
      if target?.cloud == true {
        Label(
          "The Weekharbor calendar syncs to a cloud account. Published sessions leave this Mac.",
          systemImage: "icloud"
        ).font(.callout).foregroundStyle(H.warning)
      }
      if !m.approvedForExport {
        Text("Review and approve a feasible schedule before publishing.").font(.caption)
      }
      Button("Publish \(future.count) sessions…") { confirm() }.disabled(
        target == nil || !m.approvedForExport || (future.isEmpty && m.book.exportCalendar == nil))
      if !m.book.queue.isEmpty {
        Button("Retry \(m.book.queue.count) pending changes…") { confirm() }.disabled(
          target == nil || !m.approvedForExport)
      }
      if let info { Text(info).font(.callout) }
      Spacer()
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func persist(_ f: (inout Notebook) -> Void) {
    var b = m.book
    f(&b)
    if !m.save(b) { warn.append("Could not save changes to the notebook.") }
  }
  private func pick(_ id: String) -> Binding<Bool> {
    Binding(
      get: { m.book.calendarIDs.contains(id) },
      set: { on in
        persist { b in
          b.extra.checked = nil
          b.calendarIDs.removeAll { $0 == id }
          if on { b.calendarIDs.append(id) }
        }
        draft = nil
      })
  }
  private func loadCals() {
    cals =
      granted
      ? store.calendars(for: .event).filter { $0.calendarIdentifier != m.book.exportCalendar }
        .sorted { $0.title < $1.title } : []
  }
  private func connect() {
    Task {
      let ok = (try? await store.requestFullAccessToEvents()) ?? false
      if !ok {
        warn = [
          "Calendar access was not granted. Enable it in System Settings, Privacy & Security, Calendars. Previously imported busy times are kept."
        ]
      } else {
        warn = []
      }
      loadCals()
    }
  }

  private func refresh() {
    warn = []
    draft = nil
    guard granted else {
      warn = [
        "Calendar access is not granted. Keeping \(old.count) previously imported busy intervals."
      ]
      return
    }
    store.refreshSourcesIfNecessary()
    loadCals()
    let ids = m.book.calendarIDs
    let live = cals.filter { ids.contains($0.calendarIdentifier) }
    let gone = ids.filter { id in !cals.contains { $0.calendarIdentifier == id } }
    previewSources = Set(live.map(\.calendarIdentifier))
    var out = CalendarSync.retained(old, missing: Set(gone))
    if !gone.isEmpty {
      warn.append(
        "\(gone.count) selected calendar(s) are unavailable. Keeping their last known busy intervals, which may be stale."
      )
    }
    var list = [Row]()
    if !live.isEmpty {
      let now = Date()
      let p = store.predicateForEvents(
        withStart: now, end: now.addingTimeInterval(16 * 7 * 86400), calendars: live)
      // The predicate expands recurrences, so moved or detached occurrences arrive as their own events.
      for e in store.events(matching: p) {
        guard e.status != .canceled,
          e.isAllDay || e.availability != .free, let s = e.startDate, let en = e.endDate
        else { continue }
        let span = Span(start: s.minute, end: Int(ceil(en.timeIntervalSince1970 / 60)))
        if let url = e.url, CalendarSync.Event(handle: (), url: url, span: span, title: "").owned {
          continue
        }
        let key = "ek:\(e.calendar.calendarIdentifier)|\(e.calendarItemIdentifier)@\(span.start)"
        let blocks = (!e.isAllDay || allDayBlocks) && span.length > 0
        list.append(
          Row(id: key, title: e.title ?? "Busy", span: span, allDay: e.isAllDay, blocks: blocks))
        if blocks { out[key] = span }
      }
    }
    rows = list.sorted { $0.span.start < $1.span.start }
    draft = out
  }

  private struct EventRef {
    let id: String
    let url: URL
    let start: Date
    let end: Date
  }

  private func confirm() {
    destination = target
    ask = destination != nil
  }

  private func publish() {
    info = nil
    warn = []
    guard m.approvedForExport, let destination, destination == target else {
      warn = ["The schedule or calendar changed. Review it before publishing."]
      return
    }
    let want = future
    if destination.calendar == nil {
      guard !want.isEmpty, let src = targetSource, src.sourceIdentifier == destination.source else {
        warn = ["No calendar account is available for the Weekharbor calendar."]
        return
      }
      let calendar = EKCalendar(for: .event, eventStore: store)
      calendar.title = "Weekharbor"
      calendar.source = src
      do { try store.saveCalendar(calendar, commit: true) } catch {
        warn = ["Could not create the Weekharbor calendar."]
        return
      }
      var b = m.book
      b.exportCalendar = calendar.calendarIdentifier
      guard m.save(b) else {
        warn = ["An empty calendar was created but could not be linked. No sessions were written."]
        return
      }
      loadCals()
    }
    guard let cal = exportCal, cal.source?.sourceIdentifier == destination.source else {
      warn = ["The original calendar is unavailable. No sessions were written."]
      return
    }
    let now = Date()
    let last = (want.values.map(\.span.end).max() ?? 0) + 1440
    let end = max(now.minute + 527_040, last)
    let id = cal.calendarIdentifier
    var events = [CalendarSync.Event<EventRef>]()
    for window in CalendarSync.scanWindows(now: now.minute, through: end) {
      let predicate = store.predicateForEvents(
        withStart: Date(minute: window.start),
        end: Date(minute: window.end), calendars: [cal])
      for e in store.events(matching: predicate) {
        guard e.calendar?.calendarIdentifier == id, let url = e.url,
          let start = e.startDate, let finish = e.endDate, finish > start, !e.hasRecurrenceRules,
          start.minute >= window.start, start.minute < window.end
        else { continue }
        guard let identifier = e.eventIdentifier else {
          warn = ["An event could not be identified. No sessions were written."]
          return
        }
        let ref = EventRef(id: identifier, url: url, start: start, end: finish)
        events.append(
          .init(
            handle: ref, url: url,
            span: Span(
              start: start.minute,
              end: Int(ceil(finish.timeIntervalSince1970 / 60))), title: e.title ?? ""))
      }
    }
    // A previous commit can invalidate the objects returned by the query.
    func resolve(_ ref: EventRef) throws -> EKEvent {
      guard let e = store.event(withIdentifier: ref.id), e.calendar?.calendarIdentifier == id,
        e.url == ref.url, e.startDate == ref.start, e.endDate == ref.end, !e.hasRecurrenceRules
      else { throw CalendarSync.Failure.unavailable }
      return e
    }
    defer {
      // A failed save can leave dirty objects in memory. Retry against fresh data.
      store.reset()
      loadCals()
    }
    do {
      let pending = try CalendarSync.reconcile(
        now: now.minute, desired: want, existing: events,
        title: { block in
          if !neutral, let name = m.book.plan.jobs.first(where: { $0.id == block.job })?.title {
            return name
          }
          return "Study session"
        },
        persist: { queue in
          var b = m.book
          b.queue = queue
          return m.save(b)
        },
        available: {
          guard let current = exportCal else { return false }
          return current.calendarIdentifier == id
            && current.source?.sourceIdentifier == destination.source && future == want
        },
        write: { current, url, block, name in
          guard let destinationCalendar = exportCal, destinationCalendar.calendarIdentifier == id
          else { throw CalendarSync.Failure.unavailable }
          let e = try current.map(resolve) ?? EKEvent(eventStore: store)
          e.calendar = destinationCalendar
          e.url = url
          e.title = name
          e.startDate = Date(minute: block.span.start)
          e.endDate = Date(minute: block.span.end)
          try store.save(e, span: .thisEvent, commit: true)
        },
        remove: { try store.remove(resolve($0), span: .thisEvent, commit: true) })
      if pending == 0 {
        info = "Published \(want.count) session(s)."
      } else {
        warn = ["\(pending) pending change(s). Retry after checking calendar access."]
      }
    } catch CalendarSync.Failure.journal {
      warn = ["Could not save publication progress. Publish again to reconcile the calendar."]
    } catch {
      warn = ["Calendar or schedule changed. Review the current plan and retry."]
    }
  }
}
