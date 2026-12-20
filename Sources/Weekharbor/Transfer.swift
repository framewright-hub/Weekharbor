import SwiftUI
import UniformTypeIdentifiers

enum ToolSheet: String, Identifiable {
  case files, calendar
  var id: String { rawValue }
}

enum ExportFile {
  static func write(_ data: Data, to url: URL) throws {
    guard !data.isEmpty else {
      throw Store.Failure(text: "The export was empty. Nothing was saved.")
    }
    try data.write(to: url, options: .atomic)
  }
}

struct Backup: Codable {
  private static let limit = 32_000_000
  static func load(_ file: URL) throws -> Notebook {
    let source = try FileHandle(forReadingFrom: file)
    defer { try? source.close() }
    return try decode(source.read(upToCount: limit + 1) ?? Data())
  }
  func writeVerified(to file: URL) throws {
    let data = try JSONEncoder().encode(self)
    guard try Self.decode(data) == plan else {
      throw Store.Failure(text: "The plan could not be backed up safely.")
    }
    try ExportFile.write(data, to: file)
    guard try Self.load(file) == plan else {
      throw Store.Failure(text: "The recovery copy could not be verified.")
    }
  }
  var schema = 1
  var plan: Notebook
  static func decode(_ data: Data) throws -> Notebook {
    let fail = Store.Failure(text: "Invalid or unsupported Weekharbor backup.")
    guard data.count <= limit else { throw fail }
    let copy = try JSONDecoder().decode(Self.self, from: data)
    let b = copy.plan
    let jobs = b.plan.jobs + b.archived
    func valid(_ t: Int) -> Bool { (-100_000_000...100_000_000).contains(t) }
    func span(_ s: Span) -> Bool { valid(s.start) && valid(s.end) && s.start < s.end }
    func date(_ d: Date) -> Bool { abs(d.timeIntervalSince1970) <= 6_000_000_000 }
    func windows(_ values: [Window]) -> Bool {
      Set(values.map(\.id)).count == values.count && values.allSatisfy { span($0.span) }
    }
    let versions = b.extra.back + b.extra.forward + b.extra.named
    let blocks =
      b.confirmed + b.plan.pinned + Array(b.queue.values) + b.extra.missed
      + versions.flatMap { $0.pins + $0.sessions }
    guard copy.schema == 1, valid(b.day), valid(b.asOf ?? 0), b.revision >= 0,
      b.revision < Int.max - 1, TimeZone(identifier: b.plan.zone) != nil,
      b.customTimeZone.map({ $0 == b.plan.zone && TimeZone(identifier: $0) != nil }) ?? true,
      jobs.count <= 5000, Set(jobs.map(\.id)).count == jobs.count,
      windows(b.plan.windows),
      versions.allSatisfy({
        date($0.date) && windows($0.windows ?? []) && windows($0.afterWindows ?? [])
          && ($0.busy ?? []).allSatisfy(span) && ($0.afterBusy ?? []).allSatisfy(span)
      }),
      b.extra.checked.map(date) ?? true,
      Set(b.extra.log.map(\.id)).count == b.extra.log.count,
      b.extra.log.allSatisfy({
        date($0.time) && (0...100_000).contains($0.actual)
          && (0...1_000_000).contains($0.remaining ?? 0)
      }),
      jobs.allSatisfy({
        !$0.id.isEmpty && valid($0.due) && valid($0.release) && $0.release < $0.due
          && (0...1_000_000).contains($0.minutes ?? 0)
          && $0.minimum > 0 && $0.minimum <= $0.maximum && $0.maximum <= 1440
      }),
      (1...1440).contains(b.plan.dailyLimit),
      b.plan.busy.allSatisfy(span), b.imported.values.allSatisfy(span),
      blocks.allSatisfy({ span($0.span) }), b.extra.elapsed >= 0, b.extra.elapsed < 1e10,
      b.extra.active.map({ active in
        span(active.span) && b.plan.jobs.contains { $0.id == active.job }
      }) ?? true
    else { throw fail }
    return b
  }
}
struct ToolsPage: View {
  @ObservedObject var m: Harbor
  @State private var restore: Notebook?
  @State private var message = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Label("Appearance", systemImage: "circle.lefthalf.filled").font(.headline)
        Spacer()
        AppearancePicker()
      }.panel()
      PlanZoneSettings(m: m)
      UpdatePanel()
      VStack(alignment: .leading, spacing: 12) {
        Label("Plan & data", systemImage: "externaldrive").font(.title3.bold())
        HStack {
          Button("Import or export…") { m.toolsSheet = .files }
          Button("Apple Calendar…") { m.toolsSheet = .calendar }.disabled(
            m.demo || Bundle.main.bundleIdentifier == nil)
        }
        Text(
          "Calendar access is optional and available in My plan in the macOS app. Refresh manually to update busy times."
        ).foregroundStyle(H.muted)
        HStack {
          Button("Save JSON backup…") { backup() }
          Button("Restore JSON…") { load() }.disabled(m.demo || m.active != nil)
        }
        Text(
          "Backups include both work history and calendar references for the open plan. Store them privately. Restoring replaces My plan after saving a local recovery copy."
        ).foregroundStyle(H.muted)
        if let b = restore {
          Text(
            "Replace My plan with " + String(b.plan.jobs.count) + " tasks and "
              + String(b.extra.log.count) + " work entries?")
          HStack {
            Button("Cancel") { restore = nil }
            Button("Back up & restore") {
              guard !m.demo, m.active == nil else {
                message = "Return to My plan and finish any active session before restoring."
                return
              }
              do {
                let url = try FileManager.default.url(
                  for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
                  create: true
                ).appendingPathComponent("Weekharbor")
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                let file = url.appendingPathComponent(
                  "Before-restore-" + UUID().uuidString + ".json")
                try Backup(plan: m.book).writeVerified(to: file)
                if m.save(b) {
                  restore = nil
                  message = "Recovery copy saved at " + file.path
                } else {
                  message = "Restore failed. Recovery copy saved at " + file.path
                }
              } catch { message = error.localizedDescription }
            }
          }
        }
        if !message.isEmpty { Text(message).textSelection(.enabled) }
      }.panel()
      Text("Menu bar & reminders").font(.title2.bold())
      Text("Quiet hours use the plan time zone. Reminders are sent for My plan only.").font(
        .callout
      ).foregroundStyle(H.muted)
      MenuSettingsView().disabled(CommandLine.arguments.contains("--temporary-demo"))
    }
  }
  func backup() {
    let p = NSSavePanel()
    p.nameFieldStringValue = "Weekharbor.json"
    p.allowedContentTypes = [.json]
    guard p.runModal() == .OK, let url = p.url else { return }
    do {
      try Backup(plan: m.book).writeVerified(to: url)
      message = "Backup saved."
    } catch { message = error.localizedDescription }
  }
  func load() {
    restore = nil
    let p = NSOpenPanel()
    p.allowedContentTypes = [.json]
    guard p.runModal() == .OK, let url = p.url else { return }
    do {
      restore = try Backup.load(url)
      message = ""
    } catch { message = error.localizedDescription }
  }
}

struct PlanZoneSettings: View {
  @ObservedObject var m: Harbor
  @State private var choosing = false
  @State private var query = ""
  private static let zones = Array(Set(TimeZone.knownTimeZoneIdentifiers + ["UTC"])).sorted()
  private var matches: [String] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(
      of: " ", with: "_")
    return needle.isEmpty
      ? Self.zones : Self.zones.filter { $0.localizedCaseInsensitiveContains(needle) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("Time zone", systemImage: "globe").font(.headline)
        Spacer()
        Picker(
          "Time zone mode",
          selection: Binding(
            get: { m.book.customTimeZone != nil },
            set: { custom in
              m.chooseZone(custom ? m.book.plan.zone : nil)
              if custom {
                query = ""
                choosing = true
              }
            })
        ) {
          Text("Same as system").tag(false)
          Text("Custom").tag(true)
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
      }
      HStack {
        Text(m.book.plan.zone.replacingOccurrences(of: "_", with: " ")).fontWeight(.medium)
        Text(m.book.label(Date().minute, "ZZZZ")).foregroundStyle(H.muted)
        Spacer()
        if m.book.customTimeZone != nil {
          Button("Choose time zone…") {
            query = ""
            choosing = true
          }
        }
      }
      .popover(isPresented: $choosing) {
        VStack(alignment: .leading, spacing: 10) {
          Text("Choose time zone").font(.headline)
          TextField("Search cities or regions", text: $query).textFieldStyle(.roundedBorder)
          let results = matches
          if results.isEmpty {
            ContentUnavailableView("No time zones found", systemImage: "magnifyingglass")
          } else {
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(results, id: \.self) { id in
                  Button {
                    choosing = false
                    m.chooseZone(id)
                  } label: {
                    HStack {
                      Text(id.replacingOccurrences(of: "_", with: " "))
                      Spacer()
                      if id == m.book.plan.zone {
                        Image(systemName: "checkmark").foregroundStyle(H.teal)
                      }
                    }.padding(7).contentShape(Rectangle())
                  }.buttonStyle(.plain).disabled(m.computing)
                }
              }
            }.id(query)
          }
          HStack {
            Spacer()
            Button("Done") { choosing = false }.keyboardShortcut(.cancelAction)
          }
        }.padding(16).frame(width: 370, height: 360).background(HarborBackdrop())
      }
      Text(
        m.active == nil
          ? "Applies to this plan, including quiet hours. Sessions and deadlines stay at the same moment, but their displayed hours may change."
          : "Finish your active session to change the time zone."
      )
      .font(.callout).foregroundStyle(H.muted)
    }.panel().disabled(m.active != nil || m.computing)
  }
}
