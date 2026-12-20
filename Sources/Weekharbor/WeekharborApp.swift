import SwiftUI

@main
struct WeekharborApp: App {
  @AppStorage("appearance") private var appearance = AppTheme.system
  @StateObject private var model: Harbor
  private static var temporary: Bool {
    #if DEBUG
      if ProcessInfo.processInfo.environment["WH_KEYBOARD"] == "1" { return true }
    #endif
    return CommandLine.arguments.contains("--temporary-demo")
  }
  init() {
    if Self.temporary {
      let prefs = UserDefaults(suiteName: "Weekharbor.Keyboard." + UUID().uuidString)!
      let demo = Harbor(db: try? Store(":memory:"), prefs: prefs)
      if !CommandLine.arguments.contains("--temporary-welcome") { demo.open(true, reset: true) }
      _model = StateObject(wrappedValue: demo)
      return
    }
    #if DEBUG
      if let folder = ProcessInfo.processInfo.environment["WH_RENDER"] {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
          await DemoReview.run(folder)
          exit(0)
        }
        app.run()
        exit(1)
      }
    #endif
    _model = StateObject(wrappedValue: Harbor(db: try? Store.local()))
  }
  var body: some Scene {
    SwiftUI.Window("Weekharbor", id: "weekharbor") {
      MainView(m: model)
        .onChange(of: appearance, initial: true) { _, theme in
          // Clear the AppKit override so System follows subsequent macOS changes.
          NSApp.appearance = theme.override
        }
        .onAppear {
          if Self.temporary {
            NSApp.activate()
            return
          }
          MenuTools.shared.connect(model)
        }
        .onChange(of: model.computing) { _, running in
          if !running && !Self.temporary { MenuTools.shared.refresh() }
        }
        .onReceive(
          NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
        ) { _ in model.pause() }
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in model.pause() }
        .onReceive(
          NotificationCenter.default.publisher(for: NSNotification.Name.NSSystemClockDidChange)
        ) { _ in model.pause() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
          model.syncSystemZone()
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
          model.syncSystemZone()
          model.refreshTime()
        }
    }.defaultSize(width: 1240, height: 800)
      .commands {
        CommandGroup(replacing: .newItem) {}
        CommandMenu("Plan") {
          Button("Test schedule change") { model.whatIf() }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(
              model.welcome || model.current == nil || model.editor != nil
                || model.toolsSheet != nil || model.computing)
          Button("Preview a change") { model.editor = .scenario }
            .keyboardShortcut("k").disabled(
              model.welcome || model.current == nil || model.editor != nil
                || model.toolsSheet != nil || model.computing)
          Button("Switch plan") { model.open(!model.demo) }.disabled(
            model.welcome || model.active != nil || model.editor != nil || model.toolsSheet != nil)
        }
      }
    MenuBarExtra("Weekharbor", systemImage: "light.beacon.max") { HarborMenu(m: model) }
      .menuBarExtraStyle(.window)
  }
}

#if DEBUG
  @MainActor enum DemoReview {
    static func run(_ folder: String) async {
      let app = NSApplication.shared
      app.setActivationPolicy(.accessory)
      app.appearance = NSAppearance(named: .aqua)
      let dir = URL(fileURLWithPath: folder)
      for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
          let r = ImageRenderer(
            content: HarborIcon().frame(width: CGFloat(size), height: CGFloat(size)))
          r.scale = CGFloat(scale)
          if let cg = r.cgImage {
            let path = "Beacon.iconset/icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
            try! NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(
              to: dir.appendingPathComponent(path))
          }
        }
      }
      let m = Harbor(
        db: try! Store(":memory:"), prefs: UserDefaults(suiteName: "Weekharbor.screenshots")!)
      m.open(true, reset: true)
      let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1250, height: 810),
        styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered,
        defer: false)
      win.title = "Weekharbor"
      let host = NSHostingView(rootView: MainView(m: m))
      win.contentView = host
      win.orderBack(nil)
      func draw(_ name: String) async {
        let until = Date().addingTimeInterval(0.65)
        while Date() < until || m.computing {
          try? await Task.sleep(nanoseconds: 40_000_000)
        }
        host.layoutSubtreeIfNeeded()
        win.display()
        let v = host.superview ?? host
        let bitmap = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(
          to: dir.appendingPathComponent(name + ".png"))
      }
      await draw("Today")
      m.page = .week
      await draw("Timeline")
      m.page = .rescue
      await draw("Rescue")
      m.page = .tools
      await draw("Tools")
      m.page = .today
      m.whatIf()
      await draw("Conflict")
      if m.comparison?.options.count ?? 0 > 1 { m.option = 1 }
      await draw("Correction")
      m.accept()
      await draw("After")
      if let version = m.book.extra.back.last {
        m.restore(version)
        await draw("Restore")
      }
      app.appearance = NSAppearance(named: .darkAqua)
      m.open(true, reset: true)
      await draw("Dark")
      win.orderOut(nil)
    }
  }
#endif
