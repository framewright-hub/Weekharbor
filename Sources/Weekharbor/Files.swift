import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Offline import/export. Pure static API so tests can drive parsers directly.
enum Files {
  struct Item: Equatable {
    var id, title, course: String
    var span: Span
    var deadline: Bool
  }
  struct Parsed {
    var items = [Item]()
    var skipped = [String]()
  }
  struct Mapping: Equatable {
    var title: Int? = 0, course: Int?, date: Int? = 1, end: Int?
    var format = known[0], header = false
  }
  struct Preview {
    var new = [Item](), changed = [Item](), duplicate = [Item](), skipped: [String]
    var book: Notebook
  }
  struct Prop {
    var params = [String: String]()
    var value = ""
  }
  typealias Stamp = (minute: Int, day: Bool, zone: TimeZone)

  static let known = [
    "yyyy-MM-dd", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "M/d/yyyy", "d/M/yyyy", "d.M.yyyy",
    "M/d/yyyy h:mm a", "M/d/yyyy HH:mm", "d/M/yyyy HH:mm", "d.M.yyyy HH:mm", "MMM d, yyyy",
  ]
  static let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

  static func fmt(_ p: String, _ z: TimeZone) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = z
    f.dateFormat = p
    f.isLenient = false
    return f
  }

  // MARK: CSV

  static func csv(_ text: String) -> [[String]] {
    let c = Array(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
    let head = c.prefix { !$0.isNewline }
    let seps: [Character] = [",", ";", "\t"]
    let sep = seps.max { a, b in head.filter { $0 == a }.count < head.filter { $0 == b }.count }!
    var rows = [[String]]()
    var row = [String]()
    var cell = ""
    var quoted = false
    var i = 0
    func flush() {
      row.append(cell)
      cell = ""
    }
    func close() {
      flush()
      if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
      row = []
    }
    while i < c.count {
      let ch = c[i]
      if quoted {
        if ch != "\"" {
          cell.append(ch)
        } else if i + 1 < c.count, c[i + 1] == "\"" {
          cell.append(ch)
          i += 1
        } else {
          quoted = false
        }
      } else if ch == "\"", cell.isEmpty {
        quoted = true
      } else if ch == sep {
        flush()
      } else if ch.isNewline {
        close()
      } else {
        cell.append(ch)
      }
      i += 1
    }
    close()
    return rows
  }

  static func column(_ rows: [[String]], _ m: Mapping) -> [String] {
    rows.dropFirst(m.header ? 1 : 0).compactMap { r in
      m.date.flatMap { r.indices.contains($0) ? r[$0] : nil }
    }
  }

  /// Every known format that reads all samples. More than one means the caller must confirm.
  static func formats(_ samples: [String], zone: TimeZone = .current) -> [String] {
    let s = samples.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
      !$0.isEmpty
    }
    guard !s.isEmpty else { return [] }
    return known.filter { p in
      let f = fmt(p, zone)
      return s.allSatisfy { $0.contains(":") == p.contains(":") && f.date(from: $0) != nil }
    }
  }

  static func guess(_ rows: [[String]], zone: TimeZone = .current) -> Mapping {
    var m = Mapping()
    guard let h = rows.first?.map({ $0.lowercased() }) else { return m }
    func find(_ words: [String]) -> Int? {
      h.firstIndex { c in words.contains { c.contains($0) } }
    }
    let t = find(["title", "task", "name", "summary", "subject"])
    let d = find(["due", "deadline", "start", "date"])
    if t != nil || d != nil {
      m.header = true
      m.title = t
      m.date = d
      m.course = find(["course", "class", "category"])
      m.end = find(["end"])
      if m.end == m.date { m.end = nil }
    }
    m.format = formats(column(rows, m), zone: zone).first ?? known[0]
    return m
  }

  /// IDs derive from course, title and repeat order, so a re-import with new dates is an update.
  static func items(_ rows: [[String]], _ m: Mapping, zone: TimeZone) -> Parsed {
    var out = Parsed()
    var seen = [String: Int]()
    let f = fmt(m.format, zone)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    for (n, r) in rows.enumerated().dropFirst(m.header ? 1 : 0) {
      func cell(_ i: Int?) -> String {
        guard let i, r.indices.contains(i) else { return "" }
        return r[i].components(separatedBy: .newlines).joined(separator: " ")
          .trimmingCharacters(in: .whitespaces)
      }
      let title = cell(m.title)
      let course = cell(m.course).isEmpty ? "Imported" : cell(m.course)
      guard !title.isEmpty, let d = f.date(from: cell(m.date)) else {
        out.skipped.append("Row \(n + 1): missing title or unreadable date")
        continue
      }
      var span = Span(start: d.minute, end: d.minute)
      let last = cell(m.end)
      if !last.isEmpty {
        guard let e = f.date(from: last), e.minute > d.minute else {
          out.skipped.append("Row \(n + 1): unreadable end or end before start")
          continue
        }
        span.end = e.minute
      } else if !m.format.contains(":") {
        span.end = cal.date(byAdding: .day, value: 1, to: d)!.minute - 1
        span.start = span.end
      }
      let base = "import:csv:\(course.lowercased())|\(title.lowercased())"
      let k = seen[base, default: 0]
      seen[base] = k + 1
      out.items.append(
        Item(
          id: base + (k > 0 ? "#\(k)" : ""), title: title, course: course, span: span,
          deadline: last.isEmpty))
    }
    return out
  }

  // MARK: ICS

  static func prop(_ line: String) -> (String, Prop)? {
    var q = false
    let hit = line.firstIndex { ch in
      if ch == "\"" { q.toggle() }
      return ch == ":" && !q
    }
    guard let i = hit else { return nil }
    let parts = line[..<i].split(separator: ";").map(String.init)
    var p = Prop(value: String(line[line.index(after: i)...]))
    for s in parts.dropFirst() {
      let kv = s.split(separator: "=", maxSplits: 1).map(String.init)
      if kv.count == 2 {
        p.params[kv[0].uppercased()] = kv[1].replacingOccurrences(of: "\"", with: "")
      }
    }
    return (parts.first?.uppercased() ?? "", p)
  }

  static func stamp(_ raw: String, _ tzid: String?, _ zone: TimeZone) -> Stamp? {
    let v = raw.trimmingCharacters(in: .whitespaces)
    let day = v.count == 8
    let z: TimeZone? =
      v.hasSuffix("Z")
      ? TimeZone(identifier: "UTC") : tzid == nil ? zone : TimeZone(identifier: tzid!)
    guard let z,
      let d = fmt(day ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss", z).date(from: String(v.prefix(15)))
    else { return nil }
    return (d.minute, day, z)
  }

  static func minutes(_ d: String) -> Int {
    let unit: [Character: Int] = ["W": 10080, "D": 1440, "H": 60, "M": 1]
    var n = 0
    var total = 0
    for ch in d.uppercased() {
      if let v = ch.wholeNumberValue {
        guard n < 100000 else { return 0 }
        n = n * 10 + v
      } else {
        total += n * (unit[ch] ?? 0)
        n = 0
      }
    }
    return total
  }

  static func unescape(_ s: String) -> String {
    s.replacingOccurrences(of: "\\\\[nN]", with: " ", options: .regularExpression)
      .replacingOccurrences(of: "\\\\(.)", with: "$1", options: .regularExpression)
  }

  /// All-day events become deadlines, timed events busy spans. Floating times use `zone`.
  static func ics(_ text: String, zone: TimeZone) -> Parsed {
    var out = Parsed()
    var index = [String: Int]()
    var ev: [String: [Prop]]?
    var depth = 0
    func event(_ e: [String: [Prop]]) {
      let title = unescape(e["SUMMARY"]?.first?.value ?? "Untitled")
      let uid = e["UID"]?.first?.value ?? ""
      func fail(_ why: String) { out.skipped.append("\(title): \(why)") }
      func at(_ k: String) -> Stamp? {
        e[k]?.first.flatMap { stamp($0.value, $0.params["TZID"], zone) }
      }
      if uid.hasPrefix("weekharbor-") { return fail("exported from Weekharbor") }
      if e["STATUS"]?.first?.value.uppercased() == "CANCELLED" { return fail("cancelled") }
      guard let s = at("DTSTART") else { return fail("unreadable start or time zone") }
      let len =
        at("DTEND").map { $0.minute - s.minute } ?? e["DURATION"].map { minutes($0[0].value) }
        ?? (s.day ? 1440 : 0)
      guard len <= 527040 && len > 0 else { return fail("no duration") }
      var cal = Calendar(identifier: .gregorian)
      cal.timeZone = s.zone
      let first = Date(minute: s.minute)
      var starts = [first]
      if let r = e["RRULE"]?.first?.value {
        let rule = Dictionary(
          r.uppercased().split(separator: ";").compactMap { x -> (String, String)? in
            let kv = x.split(separator: "=").map(String.init)
            return kv.count == 2 ? (kv[0], kv[1]) : nil
          }, uniquingKeysWith: { a, _ in a })
        let days = rule["BYDAY"]?.split(separator: ",").map { codes.firstIndex(of: String($0)) }
        let count = rule["COUNT"].flatMap { Int($0) }
        let step = Int(rule["INTERVAL"] ?? "1") ?? 0
        let until = rule["UNTIL"].flatMap { u in
          stamp(u, nil, s.zone).map { $0.minute + ($0.day ? 1439 : 0) }
        }
        guard rule["FREQ"] == "WEEKLY", step > 0, count != nil || until != nil,
          Set(rule.keys).isSubset(of: ["FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY", "WKST"]),
          rule["WKST"] ?? "MO" == "MO", days?.contains(nil) != true
        else { return fail("unsupported recurrence") }
        let wd = cal.component(.weekday, from: first)
        let shift = (wd + 5) % 7
        let want = Set(days?.map { $0! + 1 } ?? [wd])
        starts = []
        for d in 0..<40000 {
          guard starts.count < min(count ?? 500, 500),
            let o = cal.date(byAdding: .day, value: d, to: first), o.minute <= until ?? .max
          else { break }
          if (d + shift) / 7 % step == 0, want.contains(cal.component(.weekday, from: o)) {
            starts.append(o)
          }
        }
        if starts.count == 500 { fail("recurrence truncated at 500 occurrences") }
        let ex = Set(
          (e["EXDATE"] ?? []).flatMap { p in
            p.value.split(separator: ",").compactMap {
              stamp(String($0), p.params["TZID"], zone)?.minute
            }
          })
        starts.removeAll { ex.contains($0.minute) }
      }
      let rec = at("RECURRENCE-ID")?.minute
      let multi = e["RRULE"] != nil
      let course = unescape(e["CATEGORIES"]?.first?.value ?? "Imported")
      for o in starts {
        let tag = multi ? o.minute : rec ?? (uid.isEmpty ? s.minute : nil)
        let id = "import:" + (uid.isEmpty ? "ics:" + title : uid) + (tag.map { "@\($0)" } ?? "")
        var span = Span(start: o.minute, end: o.minute + len)
        if s.day {
          span.end = cal.date(byAdding: .day, value: max(1, (len + 720) / 1440), to: o)!.minute - 1
          span.start = span.end
        }
        let item = Item(id: id, title: title, course: course, span: span, deadline: s.day)
        if let i = index[id] {
          if rec != nil { out.items[i] = item }  // a moved instance overrides the series
        } else {
          index[id] = out.items.count
          out.items.append(item)
        }
      }
    }
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
      .split(whereSeparator: \.isNewline)
    for raw in lines {
      guard let (k, p) = prop(String(raw)) else { continue }
      let v = p.value.uppercased()
      if k == "BEGIN" {
        if ev != nil { depth += 1 } else if v == "VEVENT" { ev = [:] }
      } else if k == "END" {
        if depth > 0 {
          depth -= 1
        } else if let e = ev, v == "VEVENT" {
          ev = nil
          event(e)
        }
      } else if depth == 0 {
        ev?[k, default: []].append(p)
      }
    }
    return out
  }

  // MARK: Merge

  /// Dry run: classifies items and returns the notebook that applying them would produce.
  static func merge(_ src: Parsed, into b: Notebook) -> Preview {
    var p = Preview(skipped: src.skipped, book: b)
    var seen = Set<String>()
    for it in src.items {
      let due = it.span.end
      var kind = 0  // 0 duplicate, 1 new, 2 changed
      if !seen.insert(it.id).inserted || b.completed.contains(it.id)
        || b.archived.contains(where: { $0.id == it.id })
      {
      } else if !it.deadline {
        if let old = p.book.imported[it.id] {
          kind = old == it.span ? 0 : 2
        } else if !p.book.imported.values.contains(it.span), !b.plan.busy.contains(it.span) {
          kind = 1
        }
        if kind > 0 { p.book.imported[it.id] = it.span }
      } else if let i = p.book.plan.jobs.firstIndex(where: { $0.id == it.id }) {
        var j = p.book.plan.jobs[i]
        if (j.title, j.course, j.due) != (it.title, it.course, due) {
          j.title = it.title
          j.course = it.course
          j.due = due
          j.release = min(j.release, due - 1)
          p.book.plan.jobs[i] = j
          kind = 2
        }
      } else if !p.book.plan.jobs.contains(where: {
        $0.title == it.title && $0.course == it.course && $0.due == due
      }) {
        p.book.plan.jobs.append(
          Job(
            id: it.id, title: it.title, course: it.course, release: min(b.asOf ?? b.day, due - 1),
            due: due, minutes: nil, minimum: 30, maximum: 120))
        kind = 1
      }
      if kind > 0, it.deadline, !p.book.courses.contains(it.course) {
        p.book.courses.append(it.course)
      }
      if kind == 0 {
        p.duplicate.append(it)
      } else if kind == 1 {
        p.new.append(it)
      } else {
        p.changed.append(it)
      }
    }
    return p
  }

  // MARK: Export

  static func table(_ b: Notebook, _ s: [Block]) -> [(Span, String, String)] {
    let jobs = Dictionary(
      (b.plan.jobs + b.archived).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    return s.sorted { $0.span.start < $1.span.start }.map {
      ($0.span, jobs[$0.job]?.course ?? "", jobs[$0.job]?.title ?? "Study")
    }
  }

  static func safe(_ s: String) -> String {
    let risky =
      s.trimmingCharacters(in: .whitespacesAndNewlines).first.map { "=+-@\t\r".contains($0) }
      ?? false
    return "\"" + (risky ? "'" : "") + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }

  static func scheduleCSV(_ b: Notebook, _ s: [Block]) -> String {
    let body = table(b, s).map { sp, c, t in
      [
        b.label(sp.start, "yyyy-MM-dd"), b.label(sp.start, "HH:mm"), b.label(sp.end, "HH:mm"),
        "\(sp.length)", c, t,
      ].map(safe).joined(separator: ",")
    }
    return (["Date,Start,End,Minutes,Course,Task"] + body).joined(separator: "\r\n") + "\r\n"
  }

  static func escape(_ s: String) -> String {
    s.replacingOccurrences(of: "([\\\\;,])", with: "\\\\$1", options: .regularExpression)
      .components(separatedBy: .newlines).joined(separator: "\\n")
  }

  static func fold(_ s: String) -> String {
    var out = ""
    var n = 0
    for ch in s {
      let k = ch.utf8.count
      if n + k > 75 {
        out += "\r\n "
        n = 1
      }
      out.append(ch)
      n += k
    }
    return out
  }

  static func scheduleICS(_ b: Notebook, _ s: [Block], neutral: Bool = true, now: Date = Date())
    -> String
  {
    let f = fmt("yyyyMMdd'T'HHmmss'Z'", TimeZone(identifier: "UTC")!)
    func z(_ m: Int) -> String { f.string(from: Date(minute: m)) }
    var out = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Weekharbor//Schedule//EN"]
    for (sp, c, t) in table(b, s) {
      let name = neutral ? "Study block" : escape(c.isEmpty ? t : c + ": " + t)
      out += [
        "BEGIN:VEVENT", "UID:weekharbor-\(sp.start)-\(sp.end)", "DTSTAMP:" + z(now.minute),
        "DTSTART:" + z(sp.start), "DTEND:" + z(sp.end), fold("SUMMARY:" + name), "END:VEVENT",
      ]
    }
    return (out + ["END:VCALENDAR"]).joined(separator: "\r\n") + "\r\n"
  }

  static func schedulePDF(_ b: Notebook, _ s: [Block]) -> Data {
    let text = NSMutableAttributedString()
    func add(_ line: String, _ font: NSFont) {
      text.append(NSAttributedString(string: line + "\n", attributes: [.font: font]))
    }
    add(b.term.isEmpty ? "Schedule" : b.term, .boldSystemFont(ofSize: 18))
    var day = ""
    for (sp, c, t) in table(b, s) {
      let d = b.label(sp.start, "EEEE, MMMM d, yyyy")
      if d != day {
        day = d
        add("\n" + d, .boldSystemFont(ofSize: 12))
      }
      let time = b.label(sp.start, "h:mm a") + " – " + b.label(sp.end, "h:mm a")
      add("\(time)   \(c.isEmpty ? t : c + " · " + t)", .systemFont(ofSize: 11))
    }
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
      let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)
    else { return Data() }
    let setter = CTFramesetterCreateWithAttributedString(text)
    let path = CGPath(rect: box.insetBy(dx: 54, dy: 54), transform: nil)
    var at = 0
    repeat {
      ctx.beginPDFPage(nil)
      let frame = CTFramesetterCreateFrame(setter, CFRange(location: at, length: 0), path, nil)
      CTFrameDraw(frame, ctx)
      ctx.endPDFPage()
      let shown = CTFrameGetVisibleStringRange(frame).length
      if shown == 0 { break }
      at += shown
    } while at < text.length
    ctx.closePDF()
    return data as Data
  }
}

struct FilesView: View {
  @ObservedObject var m: Harbor
  @Environment(\.dismiss) private var dismiss
  @State private var rows = [[String]]()
  @State private var map = Files.Mapping()
  @State private var ics: Files.Parsed?
  @State private var loaded = false
  @State private var sure = false
  @State private var neutral = true
  @State private var note = ""

  private var zone: TimeZone { m.book.calendar.timeZone }
  private var options: [String] {
    let o = Files.formats(Files.column(rows, map), zone: zone)
    return o.isEmpty ? Files.known : o
  }

  var body: some View {
    let p = Files.merge(ics ?? Files.items(rows, map, zone: zone), into: m.book)
    let ambiguous = ics == nil && options.count > 1
    let blocks = m.sessions
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("Import & export", systemImage: "arrow.left.arrow.right").font(.title2.bold())
        Text(m.book.plan.zone).foregroundStyle(H.muted)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          GroupBox("Import") {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Button("Open CSV or ICS…", action: open)
                Button("Paste rows") { load(NSPasteboard.general.string(forType: .string) ?? "") }
                Text("Nothing changes until you apply.").foregroundStyle(H.muted)
              }
              if loaded {
                if ics == nil {
                  Toggle("First row is a header", isOn: $map.header)
                  HStack {
                    pick("Title", $map.title)
                    pick("Course", $map.course)
                  }
                  HStack {
                    pick("Date", $map.date)
                    pick("End (busy)", $map.end)
                  }
                  Picker("Date format", selection: $map.format) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                  }
                  if ambiguous {
                    Toggle(
                      "These dates fit several formats. I confirm they use \(map.format).",
                      isOn: $sure
                    ).foregroundStyle(H.warning)
                  }
                }
                Text(
                  "All-day events and rows without an end become deadlines. Timed entries become busy time."
                ).font(.caption).foregroundStyle(H.muted)
                list("New", p.new.map(line))
                list("Changed", p.changed.map(line))
                list("Duplicate", p.duplicate.map(line))
                list("Skipped", p.skipped)
                Button("Apply \(p.new.count + p.changed.count) changes") {
                  guard p.book != m.book else { return }
                  if m.save(p.book) {
                    note = "Imported \(p.new.count) new and \(p.changed.count) changed items."
                    loaded = false
                    rows = []
                    ics = nil
                  } else {
                    note = "Saving failed. Nothing was imported."
                  }
                }
                .buttonStyle(.borderedProminent).tint(H.brandTeal)
                .disabled(p.book == m.book || ambiguous && !sure)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
          }
          GroupBox("Export schedule") {
            VStack(alignment: .leading, spacing: 8) {
              Toggle("Neutral titles in calendar file", isOn: $neutral)
              HStack {
                Button("CSV…") {
                  save("schedule.csv", Data(Files.scheduleCSV(m.book, blocks).utf8))
                }
                Button("Calendar (ICS)…") {
                  save(
                    "schedule.ics",
                    Data(Files.scheduleICS(m.book, blocks, neutral: neutral).utf8))
                }
                Button("PDF…") { save("schedule.pdf", Files.schedulePDF(m.book, blocks)) }
              }.disabled(blocks.isEmpty)
              if blocks.isEmpty {
                Text("No scheduled sessions to export yet.").foregroundStyle(H.muted)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
          }
        }
      }
      if !note.isEmpty { Text(note).font(.callout).foregroundStyle(H.muted) }
    }
    .padding(20).frame(width: 748, height: loaded ? 560 : 350)
    .background(HarborBackdrop()).tint(H.teal).foregroundStyle(H.ink)
    .onChange(of: map) {
      sure = false
      if !options.contains(map.format) { map.format = options[0] }
    }
  }

  private func pick(_ label: String, _ sel: Binding<Int?>) -> some View {
    Picker(label, selection: sel) {
      Text("None").tag(Int?.none)
      ForEach(0..<(rows.map(\.count).max() ?? 0), id: \.self) { i in
        Text(
          map.header && rows[0].indices.contains(i) && !rows[0][i].isEmpty
            ? rows[0][i] : "Column \(i + 1)"
        ).tag(Int?.some(i))
      }
    }
  }

  private func list(_ name: String, _ a: [String]) -> some View {
    DisclosureGroup("\(name) (\(a.count))") {
      LazyVStack(alignment: .leading, spacing: 2) {
        ForEach(Array(a.enumerated()), id: \.offset) { Text($0.element).font(.callout) }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.disabled(a.isEmpty)
  }

  private func line(_ i: Files.Item) -> String {
    i.deadline
      ? "Deadline · \(i.title) · \(i.course) · due \(m.dt(i.span.end, "EEE d MMM yyyy, h:mm a"))"
      : "Busy · \(i.title) · \(m.dt(i.span.start, "EEE d MMM yyyy")), \(m.span(i.span))"
  }

  private func open() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText, .calendarEvent]
    guard p.runModal() == .OK, let u = p.url else { return }
    guard
      let t = (try? String(contentsOf: u, encoding: .utf8))
        ?? (try? String(contentsOf: u, encoding: .isoLatin1))
    else {
      note = "Could not read \(u.lastPathComponent)."
      return
    }
    load(t)
  }

  private func load(_ t: String) {
    guard t.utf8.count < 5_000_000 else {
      note = "File too large. Import fewer than 5 MB at once."
      loaded = false
      return
    }
    sure = false
    note = ""
    if t.range(of: "BEGIN:VCALENDAR", options: .caseInsensitive) != nil {
      ics = Files.ics(t, zone: zone)
      rows = []
    } else {
      ics = nil
      rows = Files.csv(t)
      map = Files.guess(rows, zone: zone)
    }
    loaded = ics != nil || !rows.isEmpty
    if !loaded { note = "Nothing to import." }
  }

  private func save(_ name: String, _ data: Data) {
    let p = NSSavePanel()
    p.nameFieldStringValue = name
    guard p.runModal() == .OK, let u = p.url else { return }
    do {
      try ExportFile.write(data, to: u)
      note = "Saved \(u.lastPathComponent)."
    } catch {
      note = error.localizedDescription
    }
  }
}
