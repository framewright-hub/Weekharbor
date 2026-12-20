import AppKit
import Carbon
import SwiftUI
import UserNotifications

enum ReminderRules {
  static func quiet(_ hour: Int, enabled: Bool, start: Int, end: Int) -> Bool {
    guard enabled, start != end else { return false }
    return start < end ? (start..<end).contains(hour) : hour >= start || hour < end
  }
  static func stale(_ ids: [String], keeping: Set<String>, prefix: String) -> [String] {
    ids.filter { $0.hasPrefix(prefix) && !keeping.contains($0) }
  }
}
private enum K {
  static let hot = "menu.hotkey", key = "menu.hotkey.key", mods = "menu.hotkey.mods"
  static let notify = "menu.notify", lead = "menu.notify.lead"
  static let quiet = "menu.quiet", from = "menu.quiet.from", to = "menu.quiet.to"
}

private func hotKeyPressed(_: EventHandlerCallRef?, _: EventRef?, _: UnsafeMutableRawPointer?)
  -> OSStatus
{
  Task { @MainActor in MenuTools.shared.showWindow() }
  return noErr
}

@MainActor final class MenuTools: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
  static let shared = MenuTools()
  static let prefix = "wh.", category = "wh.session"
  static let keys: [(String, Int)] = [
    ("H", kVK_ANSI_H), ("W", kVK_ANSI_W), ("J", kVK_ANSI_J), ("K", kVK_ANSI_K),
    ("Space", kVK_Space),
  ]
  static var isApp: Bool {
    Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
  }

  @Published var hotError = ""
  @Published var note = ""
  weak var m: Harbor?
  var opener: OpenWindowAction?
  private let d = UserDefaults.standard
  private var hotRef: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var generation = 0
  private var center: UNUserNotificationCenter? { Self.isApp ? .current() : nil }

  private override init() {
    super.init()
    d.register(defaults: [
      K.hot: false, K.key: kVK_ANSI_H, K.mods: cmdKey | optionKey, K.notify: false,
      K.lead: 10, K.quiet: true, K.from: 22, K.to: 7,
    ])
  }

  func connect(_ m: Harbor) {
    self.m = m
    if let center {
      center.delegate = self
      let start = UNNotificationAction(identifier: "start", title: "Start", options: [])
      let later = UNNotificationAction(identifier: "postpone", title: "Postpone", options: [])
      center.setNotificationCategories([
        UNNotificationCategory(
          identifier: Self.category, actions: [start, later], intentIdentifiers: [])
      ])
    }
    applyHotKey()
    refresh()
  }

  func showWindow() {
    NSApp.activate()
    if let w = NSApp.windows.first(where: {
      $0.identifier?.rawValue.hasPrefix("weekharbor") == true
    }) {
      w.makeKeyAndOrderFront(nil)
    } else {
      opener?(id: "weekharbor")
    }
  }

  // MARK: Shortcut

  func applyHotKey() {
    if let hotRef { UnregisterEventHotKey(hotRef) }
    hotRef = nil
    hotError = ""
    guard d.bool(forKey: K.hot) else { return }
    let mods = d.integer(forKey: K.mods) & (cmdKey | optionKey | controlKey | shiftKey)
    guard mods & (cmdKey | optionKey | controlKey) != 0 else {
      hotError = "Choose Command, Option or Control."
      return
    }
    if handler == nil {
      var spec = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &spec, nil, &handler)
    }
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(d.integer(forKey: K.key)), UInt32(mods), EventHotKeyID(signature: 0x576B_4862, id: 1),
      GetApplicationEventTarget(), 0, &ref)
    if status == noErr { hotRef = ref } else { hotError = "This shortcut is already in use." }
  }

  static func shortcut(_ key: Int, _ mods: Int) -> String {
    let parts: [(Int, String)] = [
      (controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘"),
    ]
    return parts.filter { mods & $0.0 != 0 }.map(\.1).joined()
      + (keys.first { $0.1 == key }?.0 ?? "?")
  }

  // MARK: Notifications

  func notificationsChanged() {
    guard let center, d.bool(forKey: K.notify) else { return refresh() }
    Task {
      let ok = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
      note = ok ? "" : "Notifications are turned off in System Settings."
      refresh()
    }
  }

  private func key(_ b: Block) -> String { "\(Self.prefix)\(b.job).\(b.span.start)" }

  private func quiet(_ h: Int) -> Bool {
    let a = d.integer(forKey: K.from)
    let b = d.integer(forKey: K.to)
    return ReminderRules.quiet(h, enabled: d.bool(forKey: K.quiet), start: a, end: b)
  }

  func refresh() {
    guard let center else { return }
    var want: [UNNotificationRequest] = []
    var alive = Set<String>()
    if let m, d.bool(forKey: K.notify), !m.demo, !m.welcome, m.approvedForExport {
      let now = Date().minute
      let lead = max(0, d.integer(forKey: K.lead))
      let cal = m.book.calendar
      for b in m.sessions where b.span.end > now {
        alive.insert(key(b))
        let fire = Date(minute: b.span.start - lead)
        guard b != m.active, fire.timeIntervalSinceNow > 1, want.count < 48,
          !quiet(cal.component(.hour, from: fire))
        else { continue }
        let job = m.book.plan.jobs.first { $0.id == b.job }
        let c = UNMutableNotificationContent()
        c.title = job?.title ?? "Study session"
        c.body = m.span(b.span) + (job.map { " · \($0.course)" } ?? "")
        c.categoryIdentifier = Self.category
        c.sound = .default
        let t = UNTimeIntervalNotificationTrigger(
          timeInterval: fire.timeIntervalSinceNow, repeats: false)
        want.append(UNNotificationRequest(identifier: key(b), content: c, trigger: t))
      }
    }
    generation += 1
    let gen = generation
    let ids = Set(want.map(\.identifier))
    Task {
      let pending = await center.pendingNotificationRequests().map(\.identifier)
      let shown = await center.deliveredNotifications().map(\.request.identifier)
      guard gen == generation else { return }
      center.removePendingNotificationRequests(
        withIdentifiers: ReminderRules.stale(pending, keeping: ids, prefix: Self.prefix))
      center.removeDeliveredNotifications(
        withIdentifiers: ReminderRules.stale(shown, keeping: alive, prefix: Self.prefix))
      for r in want {
        guard gen == generation else { return }
        do { try await center.add(r) } catch {
          if gen == generation {
            note =
              "Could not schedule reminders. Check notification access and open Weekharbor outside temporary folders."
          }
          return
        }
      }
    }
  }

  func handle(_ id: String, _ action: String) {
    guard id.hasPrefix(Self.prefix), let m, !m.demo, !m.welcome,
      let b = m.sessions.first(where: { key($0) == id && $0.span.end > Date().minute })
    else { return showWindow() }
    switch action {
    case "start": if m.active == nil { m.start(b) }
    case "postpone":
      if m.active != b {
        m.postpone(b)
        showWindow()
      }
    default: showWindow()
    }
    refresh()
  }

  nonisolated func userNotificationCenter(
    _ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
    withCompletionHandler done: @escaping () -> Void
  ) {
    let id = r.notification.request.identifier
    let action = r.actionIdentifier
    Task { @MainActor in MenuTools.shared.handle(id, action) }
    done()
  }

  nonisolated func userNotificationCenter(
    _ c: UNUserNotificationCenter, willPresent n: UNNotification,
    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) { done([.banner, .sound]) }
}

struct MenuSettingsView: View {
  @ObservedObject var tools = MenuTools.shared
  @Environment(\.openWindow) private var openWindow
  @AppStorage(K.hot) private var hot = false
  @AppStorage(K.key) private var key = kVK_ANSI_H
  @AppStorage(K.mods) private var mods = cmdKey | optionKey
  @AppStorage(K.notify) private var notify = false
  @AppStorage(K.lead) private var lead = 10
  @AppStorage(K.quiet) private var quiet = true
  @AppStorage(K.from) private var from = 22
  @AppStorage(K.to) private var to = 7

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 12) {
        Label("Global shortcut", systemImage: "keyboard").font(.headline)
        Toggle("Open Weekharbor with a shortcut", isOn: $hot)
        Picker("Key", selection: $key) {
          ForEach(MenuTools.keys, id: \.1) { Text($0.0).tag($0.1) }
        }.disabled(!hot)
        HStack {
          ForEach(
            [
              ("Control", controlKey), ("Option", optionKey), ("Shift", shiftKey),
              ("Command", cmdKey),
            ], id: \.1
          ) { p in
            Toggle(
              p.0,
              isOn: Binding(get: { mods & p.1 != 0 }, set: { mods = $0 ? mods | p.1 : mods & ~p.1 })
            )
            .disabled(!hot)
          }
        }.toggleStyle(.checkbox)
        LabeledContent("Shortcut", value: MenuTools.shortcut(key, mods))
        if !tools.hotError.isEmpty { Text(tools.hotError).foregroundStyle(H.warning) }
      }.panel()
      VStack(alignment: .leading, spacing: 12) {
        Label("Notifications", systemImage: "bell").font(.headline)
        if !MenuTools.isApp {
          Text("Available in the installed app only.").foregroundStyle(H.muted)
        }
        Toggle("Remind me before study sessions", isOn: $notify).disabled(!MenuTools.isApp)
        Picker("Remind", selection: $lead) {
          ForEach([0, 5, 10, 15, 30], id: \.self) {
            Text($0 == 0 ? "At start" : "\($0) min before").tag($0)
          }
        }.disabled(!notify)
        Toggle("Quiet hours", isOn: $quiet).disabled(!notify)
        Picker("From", selection: $from) {
          ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
        .disabled(!notify || !quiet)
        Picker("Until", selection: $to) {
          ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
        .disabled(!notify || !quiet)
        if !tools.note.isEmpty { Text(tools.note).foregroundStyle(H.warning) }
      }.panel()
    }.toggleStyle(.switch).pickerStyle(.menu)
      .onAppear { tools.opener = openWindow }
      .onChange(of: hot) { tools.applyHotKey() }
      .onChange(of: key) { tools.applyHotKey() }
      .onChange(of: mods) { tools.applyHotKey() }
      .onChange(of: notify) { tools.notificationsChanged() }
      .onChange(of: lead) { tools.refresh() }
      .onChange(of: quiet) { tools.refresh() }
      .onChange(of: from) { tools.refresh() }
      .onChange(of: to) { tools.refresh() }
  }
}

struct HarborMenu: View {
  @ObservedObject var m: Harbor
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    let now = m.demo ? m.book.day : Date().minute
    let next = m.active ?? m.sessions.first { $0.span.end > now }
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Weekharbor").font(.headline)
        if m.demo { Text("Sample week").font(.caption).foregroundStyle(H.muted) }
      }
      if let b = next {
        let job = m.book.plan.jobs.first { $0.id == b.job }
        VStack(alignment: .leading, spacing: 2) {
          Text(m.active == b ? "In progress" : "Next").font(.caption).foregroundStyle(H.muted)
          Text(job?.title ?? "Study session").font(.body.weight(.semibold))
          Text(m.dt(b.span.start) + ", " + m.span(b.span)).font(.caption)
        }
        if m.active == nil && !m.welcome {
          HStack {
            Button("Start") { m.start(b) }.buttonStyle(.borderedProminent).tint(H.brandTeal)
            Button("Postpone") {
              m.postpone(b)
              show()
            }.disabled(m.book.plan.pinned.contains(b) || m.computing).help(
              "Unpin a locked session in Week before postponing.")
          }
        }
      } else {
        Text("No sessions planned").foregroundStyle(H.muted)
      }
      Divider()
      if let balance = m.current?.balance {
        LabeledContent("Time balance", value: duration(balance))
      }
      if let report = m.current?.report {
        let fits = report.status == .fits
        Label(
          m.status(report.status),
          systemImage: fits ? "checkmark.circle" : "exclamationmark.triangle"
        )
        .foregroundStyle(fits ? HarborTheme.teal : .orange)
        if !report.missing.isEmpty {
          Text(
            "\(report.missing.count) task(s) short by \(duration(report.missing.values.reduce(0, +)))"
          )
          .font(.caption).foregroundStyle(H.muted)
        }
      }
      Divider()
      Button("Open Weekharbor") { show() }
      Button("New task") {
        m.editor = .task(m.newTask())
        show()
      }.disabled(m.welcome)
      Button("Quit Weekharbor") { NSApp.terminate(nil) }
    }
    .padding(14)
    .frame(width: 280).background(HarborBackdrop()).foregroundStyle(H.ink).tint(H.teal)
    .onAppear { MenuTools.shared.opener = openWindow }
  }

  private func show() {
    openWindow(id: "weekharbor")
    NSApp.activate()
  }
}
