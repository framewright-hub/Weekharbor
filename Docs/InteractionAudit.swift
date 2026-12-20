import AppKit
import ApplicationServices

// Use an isolated QA bundle. Native drag tests require an unobstructed foreground window and use the desktop pointer.
struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ s: String) { description = s }
}
func read(_ el: AXUIElement, _ key: String) -> AnyObject? {
  var val: CFTypeRef?
  guard AXUIElementCopyAttributeValue(el, key as CFString, &val) == .success else { return nil }
  return val
}
struct Node {
  let el: AXUIElement
  let role: String
  let label: String
  let value: String
  let id: String
  let children: [AXUIElement]
  let enabled: Bool
  init(_ e: AXUIElement) {
    el = e
    var result: CFArray?
    let keys =
      [
        "AXRole", "AXTitle", "AXDescription", "AXValue", "AXIdentifier", "AXEnabled",
        "AXPlaceholderValue", "AXChildren",
      ] as CFArray
    AXUIElementCopyMultipleAttributeValues(e, keys, [], &result)
    let a = result as? [Any] ?? []
    func get(_ i: Int) -> String {
      guard i < a.count else { return "" }
      return a[i] as? String ?? (a[i] as? NSNumber)?.stringValue ?? ""
    }
    children = a.count > 7 ? a[7] as? [AXUIElement] ?? [] : []
    role = get(0)
    label = get(1).isEmpty ? (get(2).isEmpty ? get(6) : get(2)) : get(1)
    value = get(3)
    id = get(4)
    enabled = get(5) != "0"
  }
  var text: String { [label, value].filter { !$0.isEmpty }.joined(separator: " ") }
}
class Run {
  let p = Process()
  var app: AXUIElement!
  let theme: String
  var count = 0
  var tree: [Node] = []
  let group: String
  init(_ mode: String, _ name: String) {
    theme = mode
    group = name
  }
  func snapshot() {
    tree = []
    func scan(_ e: AXUIElement, _ depth: Int) {
      if depth > 32 { return }
      let node = Node(e)
      tree.append(node)
      for c in node.children { scan(c, depth + 1) }
    }
    for w in read(app, "AXWindows") as? [AXUIElement] ?? [] { scan(w, 0) }
  }
  func log(_ text: String) {
    print(theme, group, text)
    fflush(stdout)
  }
  func wait(_ message: String, _ predicate: ([Node]) -> Bool) throws {
    let end = ProcessInfo.processInfo.systemUptime + 4
    repeat {
      guard p.isRunning else { throw Failure("app exited") }
      snapshot()
      if predicate(tree) { return }
      Thread.sleep(forTimeInterval: 0.07)
    } while ProcessInfo.processInfo.systemUptime < end
    throw Failure(message)
  }
  func expect(_ label: String) throws {
    try wait("Missing " + label) { $0.contains { $0.text.contains(label) } }
    pass(label)
  }
  func pass(_ s: String) {
    count += 1
    log("PASS " + String(count) + " " + s)
  }
  func click(_ label: String, _ role: String = "AXButton", prefix: Bool = false) throws {
    func match(_ n: Node) -> Bool {
      n.role == role && n.enabled
        && (prefix ? n.label.hasPrefix(label) : (n.label == label || n.id == label))
    }
    if !tree.contains(where: match) {
      try wait("No enabled " + role + " " + label) { $0.contains(where: match) }
    }
    let node = tree.first(where: match)!
    let result = AXUIElementPerformAction(node.el, "AXPress" as CFString)
    guard result == .success else {
      throw Failure("Press " + label + " " + String(result.rawValue))
    }
    tree = []
    Thread.sleep(forTimeInterval: 0.12)
  }
  func select(_ name: String) throws {
    try click(name, "AXRadioButton")
    try wait("Not selected " + name) {
      $0.contains { $0.role == "AXRadioButton" && $0.label == name && $0.value == "1" }
    }
    pass(name)
  }
  func key(_ n: CGKeyCode, _ flags: CGEventFlags = []) {
    tree = []
    guard p.isRunning else { return }
    for down in [true, false] {
      let event = CGEvent(keyboardEventSource: nil, virtualKey: n, keyDown: down)!
      event.flags = flags
      event.postToPid(p.processIdentifier)
    }
    Thread.sleep(forTimeInterval: 0.16)
  }
  func rect(_ name: String) throws -> CGRect {
    func match(_ n: Node) -> Bool { n.id.hasPrefix("session.") && n.label.hasPrefix(name) }
    try wait("Missing session " + name) { $0.contains(where: match) }
    let node = tree.first(where: match)!
    guard let a = read(node.el, "AXPosition"), let b = read(node.el, "AXSize") else {
      throw Failure("No bounds")
    }
    var origin = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(a as! AXValue, .cgPoint, &origin),
      AXValueGetValue(b as! AXValue, .cgSize, &size), size.width > 0
    else { throw Failure("Invalid bounds") }
    return CGRect(origin: origin, size: size)
  }
  func drag(_ name: String, _ fraction: CGFloat, resize: Bool = false, dy: CGFloat = 0) throws {
    let qa = NSRunningApplication(processIdentifier: p.processIdentifier)
    _ = qa?.activate(options: [.activateAllWindows])
    if let window = (read(app, "AXWindows") as? [AXUIElement])?.first {
      AXUIElementPerformAction(window, "AXRaise" as CFString)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
    let r = try rect(name)
    let x = resize ? r.maxX - 3 : r.midX
    let start = CGPoint(x: x, y: r.midY)
    let end = CGPoint(x: x + r.width * fraction, y: r.midY + dy)
    func insideQA(_ point: CGPoint) -> Bool {
      var hit: AXUIElement?
      var pid: pid_t = 0
      guard p.isRunning, (read(app, "AXFrontmost") as? Bool) == true,
        AXUIElementCopyElementAtPosition(
          AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success, let hit
      else { return false }
      return AXUIElementGetPid(hit, &pid) == .success && pid == p.processIdentifier
    }
    guard insideQA(start), insideQA(end),
      !CGEventSource.buttonState(.combinedSessionState, button: .left)
    else {
      throw Failure(
        "Gesture outside QA window " + String(describing: read(app, "AXFrontmost")) + " "
          + String(describing: r))
    }
    let saved = CGEvent(source: nil)?.location
    defer { if let saved { CGWarpMouseCursorPosition(saved) } }
    for i in -1...13 {
      let k = CGFloat(max(0, min(i, 12))) / 12
      let pt = CGPoint(x: x + k * r.width * fraction, y: r.midY + k * dy)
      let type: CGEventType =
        i < 0 ? .mouseMoved : i == 0 ? .leftMouseDown : i == 13 ? .leftMouseUp : .leftMouseDragged
      let event = CGEvent(
        mouseEventSource: nil, mouseType: type, mouseCursorPosition: pt, mouseButton: .left)!
      event.setIntegerValueField(.mouseEventClickState, value: 1)
      guard insideQA(pt) else {
        if i > 0 {
          CGEvent(
            mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: start,
            mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        throw Failure("Lost QA focus")
      }
      event.post(tap: .cghidEventTap)
      Thread.sleep(forTimeInterval: 0.035)
    }
    tree = []
  }
  func run(_ url: URL) throws {
    p.executableURL = url
    p.arguments =
      ["--temporary-demo"]
      + (group == "welcome" ? ["--temporary-welcome", "-appearance", theme] : [])
    p.standardOutput = FileHandle.nullDevice
    try p.run()
    defer {
      if p.isRunning {
        p.terminate()
        p.waitUntilExit()
      }
    }
    app = AXUIElementCreateApplication(p.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 1)
    do { try check() } catch {
      log("FAIL " + String(describing: error))
      for n in tree where group != "panels" && !n.text.isEmpty {
        print(n.role, n.enabled ? "+" : "-", n.text.prefix(95), n.id.prefix(40))
      }
      throw error
    }
    log("COMPLETE " + String(count))
  }
  func fill(_ value: String, _ role: String = "AXTextField") throws {
    try wait("Missing " + role) { $0.contains { $0.role == role && $0.enabled } }
    let el = tree.first { $0.role == role && $0.enabled }!.el
    AXUIElementSetAttributeValue(el, "AXFocused" as CFString, kCFBooleanTrue)
    guard AXUIElementSetAttributeValue(el, "AXValue" as CFString, value as CFString) == .success
    else { throw Failure("Cannot fill " + role) }
    try expect(value)
  }
  func sheet(_ name: String) throws {
    try click(name)
    try expect("Cancel")
  }
  func check() throws {
    if group == "welcome" {
      try expect("Explore sample week")
      try click("Explore sample week")
    }
    try expect("Temporary demo")
    try select(theme)
    try expect("Start session")
    switch group {
    case "welcome": try expect("Statistics exercises")
    case "menu", "menuTask", "menuTimer":
      func openMenu() throws {
        guard let extra = read(app, "AXExtrasMenuBar"),
          let item = Node(extra as! AXUIElement).children.first
        else { throw Failure("No status item") }
        guard AXUIElementPerformAction(item, "AXPress" as CFString) == .success else {
          throw Failure("Status item")
        }
        try expect("Open Weekharbor")
      }
      try openMenu()
      if group == "menu" {
        try click("Postpone")
        try expect("Discard preview")
        try click("Discard preview")
        try expect("Start session")
      } else if group == "menuTask" {
        try click("New task")
        try expect("Assignment")
        try click("Cancel")
        try expect("Start session")
      } else {
        try click("Start")
        try expect("Pause")
        if !tree.contains(where: { $0.label == "Open Weekharbor" }) { try openMenu() }
        try expect("In progress")
        try click("Open Weekharbor")
        try expect("Pause")
      }
    case "forms":
      try click("Coursework")
      try click("New task")
      try fill("Draft abstract")
      try expect("Work left")
      try click("", "AXCheckBox")
      try wait("Estimate field still shown") { !$0.contains { $0.text.contains("Work left") } }
      pass("Hide estimate")
      try click("", "AXCheckBox")
      try expect("Work left")
      try select("Scheduling")
      try expect("Deep focus required")
      try click("", "AXCheckBox")
      try click("Save")
      try expect("Draft abstract")
      try click("Week")
      try click("Study window")
      try expect("Suitable for deep work")
      try click("", "AXCheckBox")
      try click("Save")
      try expect("Remove")
      try click("Remove")
      try expect("Daily cap")
      try click("Tools")
      try select("System")
      try select(theme)
    case "panels":
      func cancelPanel(_ name: String) throws {
        try wait("Missing " + name) {
          $0.contains { $0.role == "AXButton" && $0.enabled && $0.label == name }
        }
        let element = tree.first { $0.role == "AXButton" && $0.enabled && $0.label == name }!.el
        let result = AXUIElementPerformAction(element, "AXPress" as CFString)
        guard result == .success || result == .cannotComplete else {
          throw Failure("Panel " + name)
        }
        try wait("No Cancel in " + name) {
          $0.contains { $0.role == "AXButton" && $0.label == "Cancel" }
        }
        try click("Cancel")
        try wait("Panel did not close") { nodes in
          nodes.contains { $0.label == name } && !nodes.contains { $0.label == "Cancel" }
        }
        pass("Open and cancel " + name)
      }
      try click("Tools")
      try cancelPanel("Save JSON backup…")
      try click("Import or export…")
      for label in ["CSV…", "Calendar (ICS)…", "PDF…", "Open CSV or ICS…"] {
        try cancelPanel(label)
      }
      try click("Done")
      try click("Switch to my plan")
      try expect("No scheduled sessions")
      try click("Tools")
      try cancelPanel("Restore JSON…")
      try expect("Time zone")
    case "updates":
      try click("Tools")
      try expect("Updates")
      try expect("Version ")
      try expect("Check for updates")
      try expect("GitHub Releases")
      if let expected = ProcessInfo.processInfo.environment["WH_LIVE_UPDATE_EXPECT"] {
        try click("Check for updates")
        try expect(expected)
      }
    case "transfer":
      try click("Tools")
      try wait("Restore must be disabled in sample") {
        $0.contains { $0.label == "Restore JSON…" && !$0.enabled }
      }
      pass("Sample restore disabled")
      try click("Import or export…")
      try expect("Export schedule")
      for label in ["CSV…", "Calendar (ICS)…", "PDF…", "Open CSV or ICS…"] {
        try wait("No export control " + label) { $0.contains { $0.label == label && $0.enabled } }
        pass(label)
      }
      try click("Done")
      try click("Switch to my plan")
      try expect("No scheduled sessions")
      try click("Tools")
      try click("Import or export…")
      try expect("No scheduled sessions to export")
      try wait("Unexpected active PDF export") { $0.contains { $0.label == "PDF…" && !$0.enabled } }
      pass("Export disabled when empty")
      try click("Done")
      try expect("Time zone")
    case "nav":
      for (tab, item) in [
        ("Week", "Daily cap"), ("Semester", "Semester weeks"), ("Coursework", "New course"),
        ("What if…", "Show correction"), ("Rescue & focus", "Work to review"),
        ("History", "Save version"), ("Tools", "Time zone"), ("Today", "Start session"),
      ] {
        try click(tab)
        try expect(item)
      }
      try click("hideTimes", "AXCheckBox")
      try wait("Time still shown") {
        $0.contains { $0.text.contains("UP NEXT") } && !$0.contains { $0.text.contains("9:00 AM") }
      }
      pass("Hide times")
      try click("hideTimes", "AXCheckBox")
      try expect("9:00 AM")
      try click("See schedule")
      try expect("Daily cap")
      try select("Day")
      try expect("Monday 14 September")
      key(30, .maskCommand)
      try expect("Tuesday 15 September")
      key(33, .maskCommand)
      try expect("Monday 14 September")
      try click("Today")
      try expect("Start session")
      try click("Pin session")
      try expect("Change session lock")
      try click("Discard preview")
      try expect("Start session")
      try click("Move earlier", "AXLink")
      try expect("Move session earlier")
    case "scenario":
      try click("What if…")
      try expect("Schedule conflict")
      try click("Show correction")
      try expect("Apply this plan")
      try click("Apply this plan")
      try expect("Undo")
      try click("Undo")
      try expect("Restore Apply scenario")
      try click("Apply this plan")
      try expect("Daily cap")
      try click("History")
      try expect("Redo")
      try click("Redo", prefix: true)
      try expect("Apply this plan")
      try click("Discard preview")
      try expect("Save version")
      try click("Today")
      try expect("Start session")
      key(40, .maskCommand)
      try expect("Try a change")
      try select("Later start")
      try expect("Available from")
      try select("Extra task")
      try expect("Scheduling")
      try select("Scheduling")
      try expect("Longest session")
      try select("Details")
      try expect("Work left")
      try select("Lose time")
      try click("Preview")
      try expect("Compare options")
      try sheet("New scenario")
      try click("Cancel")
      try expect("Compare options")
    case "course":
      try click("Coursework")
      try sheet("New course")
      try click("Save")
      try expect("Enter a course name")
      try fill("physics")
      try click("Save")
      try expect("already exists")
      try fill("Geology")
      try click("Save")
      try expect("Geology, 0")
      try click("Geology,", prefix: true)
      try expect("No active assignments")
      try sheet("New task")
      try click("Save")
      try expect("Enter an assignment title")
      try fill("Field notes")
      try select("Scheduling")
      try expect("Must finish first")
      try select("Details")
      try click("Save")
      try expect("Geology, 1")
      try click("Edit")
      try expect("Assignment")
      try click("Cancel")
      try click("Archive")
      try expect("Restore")
      try click("Restore")
      try expect("Geology, 1")
      try click("Show all courses", "AXLink")
      try expect("Lab practical")
      try sheet("+ Add course")
      key(53)
      try expect("New course")
      key(45, .maskCommand)
      try expect("Assignment")
      key(53)
      try expect("New course")
    case "week":
      try click("Week")
      try select("Manual")
      try expect("Place a session")
      try select("Automatic")
      try expect("Daily cap")
      try select("Assisted")
      try sheet("Study window")
      try click("Save")
      try expect("Daily cap")
      try sheet("Protect time")
      try click("Save")
      try expect("Unblock")
      try click("Unblock")
      try expect("Daily cap")
      try click("9:00 AM – 10:30 AM", prefix: true)
      try expect("Split")
      try click("Lock")
      try expect("Lock session")
      try click("Apply this plan")
      try expect("Daily cap")
      try click("9:00 AM – 10:30 AM", prefix: true)
      try expect("Unlock")
      try click("Split")
      try expect("Split session")
      try click("Apply this plan")
      try expect("Daily cap")
      try click("9:00 AM – 9:45 AM", prefix: true)
      try click("Merge next")
      try expect("Merge sessions")
      try click("Apply this plan")
      try expect("9:00 AM – 10:30 AM")
    case "timer":
      try click("Start session")
      try expect("Pause")
      try click("Pause")
      try expect("Resume")
      try click("Resume")
      try expect("Pause")
      try click("End & review")
      try expect("Left (min)")
      try click("Save progress")
      try expect("Work log")
      try click("History")
      try fill("Version A")
      try click("Save version")
      try expect("Preview restore")
      try click("Preview restore")
      try expect("Restore Version A")
      try click("Discard preview")
      try expect("Save version")
    case "tools":
      try click("Tools")
      try expect("Same as system")
      try select("Custom")
      try expect("Search cities")
      try fill("zzzzxy")
      try expect("No time zones found")
      try click("Done")
      try wait("Time zone popover did not close") {
        !$0.contains { $0.role == "AXTextField" || $0.text.contains("Search cities") }
      }
      try click("Choose time zone…")
      try expect("Search cities")
      try fill("New York")
      try click("America/New York")
      try expect("America/New York")
      try expect("GMT")
      try select("Same as system")
      try expect(TimeZone.current.identifier.replacingOccurrences(of: "_", with: " "))
      try click("Import or export…")
      try expect("Export schedule")
      try click("Done")
      try click("Switch to my plan")
      try expect("No scheduled sessions")
      try click("Tools")
      try click("Apple Calendar…")
      try expect("Import busy times")
      try click("Done")
      try click("Open sample week")
      try expect("Start session")
      try click("Reset sample", "AXLink")
      try expect("Sample edits")
      try click("Cancel")
      try expect("Start session")
    case "drag":
      try click("Week")
      try expect("10:30 AM – 11:30 AM, Sketch three")
      try drag("Sketch three", 0.5)
      try expect("11:00 AM – 12:00 PM, Sketch three")
      try drag("Sketch three", -0.5, resize: true)
      try expect("11:00 AM – 11:30 AM, Sketch three")
      try drag("Sketch three", 1, resize: true)
      try expect("11:00 AM – 12:00 PM, Sketch three")
      if let win = tree.first(where: { $0.role == "AXWindow" }) {
        var size = CGSize(width: 1240, height: 1280)
        AXUIElementSetAttributeValue(win.el, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!)
      }
      Thread.sleep(forTimeInterval: 0.4)
      let delta = try rect("Compare two inflation").midY - rect("Read chapter 7 · 2:30").midY
      guard let oldID = tree.first(where: { $0.label.hasPrefix("Read chapter 7 · 2:30") })?.id,
        let start = Int(oldID.split(separator: ".").last ?? "")
      else { throw Failure("Missing source date") }
      try drag("Read chapter 7 · 2:30", 2.0 / 3.0, dy: delta)
      try expect("3:30 PM – 5:00 PM, Read chapter 7")
      try wait("Wrong destination day") {
        $0.contains { $0.id == "session.c." + String(start + 2 * 1440 + 60) }
      }
      pass("Tuesday to Thursday, +49 hours")
      try expect("Daily cap")
    case "shortcuts":
      key(40, [.maskShift, .maskCommand])
      try expect("Schedule conflict")
      key(15, [.maskShift, .maskCommand])
      try expect("Apply this plan")
      key(36, .maskCommand)
      try expect("Undo")
      key(6, .maskCommand)
      try expect("Restore Apply scenario")
      key(53)
      try expect("Daily cap")
      try click("9:00 AM – 10:30 AM", prefix: true)
      try expect("Split")
      key(36)
      try expect("Pause")
      try click("Today")
      try expect("Active session")
      try click("Active session")
      try expect("End & review")
    case "keys":
      try click("Week")
      try click("10:30 AM – 11:30 AM", prefix: true)
      try expect("Split")
      key(124)
      try expect("10:45 AM – 11:45 AM, Sketch three")
      key(124)
      try expect("11:00 AM – 12:00 PM, Sketch three")
      key(123)
      try expect("10:45 AM – 11:45 AM, Sketch three")
      key(123, .maskShift)
      try expect("This leaves")
      key(36)
      try expect("Split")
      key(37)
      try expect("Unlock session")
    case "edit":
      try click("Week")
      try click("10:30 AM – 11:30 AM", prefix: true)
      try expect("Split")
      try click("Earlier")
      try expect("Move session earlier")
      try click("Discard preview")
      try expect("Daily cap")
      try click("Study window")
      try click("Cancel")
      try expect("Daily cap")
      try click("Protect time")
      try click("Cancel")
      try expect("Daily cap")
    case "empty":
      try click("Switch to my plan")
      try expect("No scheduled sessions")
      try click("Coursework")
      try expect("No active assignments")
      try click("Semester")
      try expect("No deadlines yet")
      try click("Rescue & focus")
      try expect("No work to review")
      try click("History")
      try expect("No saved versions")
      try click("What if…")
      try select("Later start")
      try expect("Add an assignment before")
      try click("Cancel")
      try click("Today")
      try click("Add a task")
      try fill("New assignment")
      try click("Save")
      try expect("Review suggested sessions")
      try click("Review")
      try expect("Apply this plan")
      try click("Apply this plan")
      try expect("Daily cap")
      try click("Today")
      try expect("Start session")
    case "validation":
      try click("Coursework")
      try click("Edit")
      try expect("Assignment")
      try fill("Revised assignment")
      try click("Save")
      try expect("Revised assignment")
      try click("Week")
      try click("Protect time")
      try click("Save")
      try expect("Unblock")
      try click("Protect time")
      try click("Save")
      try expect("This time is already protected")
      try click("Cancel")
      try click("Reset sample", "AXLink")
      try expect("Sample edits")
      try click("Reset sample")
      try expect("Start session")
      try click("Coursework")
      try expect("Statistics exercises")
    default: throw Failure("unknown group")
    }
  }
}
do {
  guard AXIsProcessTrusted(), CommandLine.arguments.count >= 2 else {
    throw Failure("Pass an isolated QA bundle and enable Accessibility for the test host.")
  }
  let bundle = Bundle(url: URL(fileURLWithPath: CommandLine.arguments[1]))
  guard bundle?.bundleIdentifier == "cloud.framewright.weekharbor.uitest",
    let url = bundle?.executableURL
  else { throw Failure("Unexpected bundle") }
  var errors = 0
  var runs = 0
  let env = ProcessInfo.processInfo.environment
  for theme in ["Light", "Dark"] where env["WH_THEME"] == nil || env["WH_THEME"] == theme {
    for group in [
      "welcome", "nav", "scenario", "course", "week", "timer", "tools", "drag", "shortcuts", "keys",
      "edit", "empty", "validation", "forms", "menu", "menuTask", "menuTimer", "transfer", "panels", "updates",
    ] where env["WH_CASE"]?.components(separatedBy: ",").contains(group) ?? true {
      runs += 1
      do { try Run(theme, group).run(url) } catch { errors += 1 }
    }
  }
  guard runs > 0 else { throw Failure("No matching tests") }
  if errors > 0 { exit(1) }
} catch {
  print(error)
  exit(1)
}
