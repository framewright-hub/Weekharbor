import AppKit
import SwiftUI

// MARK: - Theme

enum HarborTheme {
  static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(
      srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
      blue: CGFloat(v & 0xFF) / 255, alpha: a)
  }
  private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(
      nsColor: NSColor(name: nil) { app in
        app.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(dark) : hex(light)
      })
  }
  static let teal = dyn(0x006D72, 0x4FC3C6)
  static let warning = dyn(0x884109, 0xFFD19A)
  static let muted = dyn(0x445C6B, 0xBBCFD6)
  static let ink = dyn(0x10334B, 0xEAF3F5)
  static let mist = dyn(0xDFEDEF, 0x1B3445)
  static let amber = dyn(0xFFB45F, 0xFFC37E)
  static let paper = dyn(0xFAFDFC, 0x0C1D29)

  // Fixed brand colors for artwork that stays dark in both appearances.
  static let brandNavy = Color(nsColor: hex(0x10334B))
  static let brandDeep = Color(nsColor: hex(0x0A2232))
  static let brandTeal = Color(nsColor: hex(0x006D72))
  static let brandAmber = Color(nsColor: hex(0xFFB45F))

  static func duration(_ minutes: Int) -> String {
    let v = max(0, minutes)
    let h = v / 60
    let m = v % 60
    var parts: [String] = []
    if h > 0 { parts.append("\(h)h") }
    if m > 0 || h == 0 { parts.append("\(m)m") }
    return parts.joined(separator: " ")
  }
}

// MARK: - Shared vector art

private enum Beacon {
  static func wave(
    _ w: CGFloat, _ bottom: CGFloat, y: CGFloat, amp: CGFloat, len: CGFloat, phase: CGFloat
  ) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: -2, y: bottom))
    for x in stride(from: CGFloat(-2), through: w + 4, by: max(0.5, w / 140)) {
      p.addLine(to: CGPoint(x: x, y: y + sin((x / len + phase) * .pi * 2) * amp))
    }
    p.addLine(to: CGPoint(x: w + 4, y: bottom))
    p.closeSubpath()
    return p
  }

  static func lighthouse(_ c: GraphicsContext, x: CGFloat, base: CGFloat, h: CGFloat, beam: CGFloat)
  {
    let amber = HarborTheme.brandAmber
    let bw = h * 0.24
    let tw = h * 0.15
    let top = base - h * 0.6
    let gy = top - h * 0.035
    let lh = h * 0.13
    let ly = gy - lh / 2
    let lw = tw * 0.72
    let lamp = CGPoint(x: x, y: ly)
    c.fill(
      Path(ellipseIn: CGRect(x: x - h * 0.24, y: ly - h * 0.24, width: h * 0.48, height: h * 0.48)),
      with: .radialGradient(
        Gradient(colors: [amber.opacity(0.55), amber.opacity(0)]),
        center: lamp, startRadius: 0, endRadius: h * 0.24))
    if beam > 0 {
      var b = Path()
      b.move(to: lamp)
      b.addLine(to: CGPoint(x: x - beam, y: ly - h * 0.2))
      b.addLine(to: CGPoint(x: x - beam, y: ly + h * 0.16))
      b.closeSubpath()
      c.fill(
        b,
        with: .linearGradient(
          Gradient(colors: [amber.opacity(0.6), amber.opacity(0)]),
          startPoint: lamp, endPoint: CGPoint(x: x - beam, y: ly)))
    }
    c.fill(
      Path(ellipseIn: CGRect(x: x - bw * 1.5, y: base - h * 0.05, width: bw * 3, height: h * 0.17)),
      with: .color(HarborTheme.brandDeep))
    var t = Path()
    t.move(to: CGPoint(x: x - bw / 2, y: base))
    t.addLine(to: CGPoint(x: x - tw / 2, y: top))
    t.addLine(to: CGPoint(x: x + tw / 2, y: top))
    t.addLine(to: CGPoint(x: x + bw / 2, y: base))
    t.closeSubpath()
    c.fill(t, with: .color(.white))
    c.drawLayer { l in
      l.clip(to: t)
      l.fill(
        Path(CGRect(x: x - bw, y: base - h * 0.36, width: bw * 2, height: h * 0.1)),
        with: .color(amber))
      l.fill(
        Path(CGRect(x: x + h * 0.01, y: top, width: bw, height: h)),
        with: .color(.black.opacity(0.1)))
      l.fill(
        Path(
          roundedRect: CGRect(
            x: x - bw * 0.12, y: base - h * 0.09, width: bw * 0.24, height: h * 0.1),
          cornerRadius: bw * 0.1), with: .color(HarborTheme.brandNavy))
    }
    c.fill(
      Path(
        roundedRect: CGRect(x: x - tw * 0.78, y: gy, width: tw * 1.56, height: h * 0.035),
        cornerRadius: h * 0.01), with: .color(.white))
    c.fill(Path(CGRect(x: x - lw / 2, y: gy - lh, width: lw, height: lh)), with: .color(amber))
    c.fill(
      Path(CGRect(x: x - h * 0.006, y: gy - lh, width: h * 0.012, height: lh)),
      with: .color(HarborTheme.brandNavy.opacity(0.55)))
    var cap = Path()
    cap.move(to: CGPoint(x: x - lw * 0.78, y: gy - lh))
    cap.addLine(to: CGPoint(x: x, y: gy - lh - h * 0.11))
    cap.addLine(to: CGPoint(x: x + lw * 0.78, y: gy - lh))
    cap.closeSubpath()
    c.fill(cap, with: .color(.white))
  }

  static func sun(_ c: GraphicsContext, _ p: CGPoint, _ r: CGFloat) {
    let a = HarborTheme.brandAmber
    c.fill(
      Path(ellipseIn: CGRect(x: p.x - r * 2.4, y: p.y - r * 2.4, width: r * 4.8, height: r * 4.8)),
      with: .radialGradient(
        Gradient(colors: [a.opacity(0.35), a.opacity(0)]), center: p, startRadius: r,
        endRadius: r * 2.4))
    c.fill(
      Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(a))
  }

  static func sea(
    _ c: GraphicsContext, _ w: CGFloat, _ h: CGFloat, mid: CGFloat, near: CGFloat, scale: CGFloat
  ) {
    let midWave = wave(w, h, y: mid, amp: scale * 0.022, len: scale * 0.55, phase: 0.2)
    c.fill(midWave, with: .color(HarborTheme.brandTeal))
    c.stroke(
      wave(w, h + 40, y: mid, amp: scale * 0.022, len: scale * 0.55, phase: 0.2).trimmedPath(
        from: 0.1, to: 0.45),
      with: .color(.white.opacity(0.28)), lineWidth: max(0.5, scale * 0.008))
    c.fill(
      wave(w, h, y: near, amp: scale * 0.026, len: scale * 0.42, phase: 0.65),
      with: .color(Color(nsColor: HarborTheme.hex(0x13898C))))
  }
}

// MARK: - BeaconHero

struct BeaconHero: View {
  let title: String
  let detail: String
  let action: () -> Void

  var body: some View {
    GeometryReader { g in
      let artW = min(380, max(230, g.size.width * 0.46))
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 6) {
          Text("Up next".uppercased())
            .font(.system(size: 11, weight: .semibold)).tracking(1.4)
            .foregroundStyle(HarborTheme.brandAmber)
          Text(title)
            .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
            .lineLimit(2).minimumScaleFactor(0.75)
          Text(detail)
            .font(.custom("Menlo", size: 12)).foregroundStyle(.white.opacity(0.8))
            .lineLimit(1).minimumScaleFactor(0.8)
          Button(action: action) {
            Label("See schedule", systemImage: "calendar")
              .font(.system(size: 12, weight: .semibold))
              .padding(.horizontal, 14).padding(.vertical, 7)
              .background(Capsule().fill(.white))
              .foregroundStyle(HarborTheme.brandNavy)
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .padding(.top, 8)
        }
        .padding(.leading, 28).padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        BeaconArt().frame(width: artW)
      }
      .frame(width: g.size.width, height: g.size.height)
    }
    .frame(minWidth: 500, maxWidth: 850)
    .frame(height: 182)
    .background(
      LinearGradient(
        colors: [HarborTheme.brandDeep, HarborTheme.brandNavy], startPoint: .leading,
        endPoint: .trailing)
    )
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}

private struct BeaconArt: View {
  var body: some View {
    Canvas { c, s in
      let w = s.width
      let h = s.height
      c.fill(
        Path(CGRect(origin: .zero, size: s)),
        with: .linearGradient(
          Gradient(colors: [
            HarborTheme.brandDeep, HarborTheme.brandNavy, Color(nsColor: HarborTheme.hex(0x2A5A6E)),
          ]),
          startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.78)))
      for i in 0..<16 {
        let x = CGFloat((i * 73 + 11) % 100) / 100 * w
        let y = CGFloat((i * 37) % 62) + 8
        let r: CGFloat = i % 3 == 0 ? 1.3 : 0.8
        c.fill(
          Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
          with: .color(.white.opacity(i % 2 == 0 ? 0.7 : 0.4)))
      }
      Beacon.sun(c, CGPoint(x: w * 0.34, y: h * 0.72), 24)
      c.fill(
        Beacon.wave(w, h, y: h * 0.76, amp: 2.5, len: 70, phase: 0),
        with: .color(Color(nsColor: HarborTheme.hex(0x1C6478))))
      Beacon.lighthouse(c, x: w * 0.75, base: h * 0.82, h: 132, beam: w * 0.62)
      Beacon.sea(c, w, h, mid: h * 0.85, near: h * 0.93, scale: 182)
    }
    .mask(
      LinearGradient(
        stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.24)],
        startPoint: .leading, endPoint: .trailing)
    )
    .accessibilityHidden(true)
  }
}

// MARK: - HarborIcon

struct HarborIcon: View {
  var body: some View {
    GeometryReader { g in
      let s = min(g.size.width, g.size.height)
      let side = s * 0.84
      let shape = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
      ZStack {
        shape.fill(
          LinearGradient(
            colors: [HarborTheme.brandDeep, HarborTheme.brandNavy, HarborTheme.brandTeal],
            startPoint: .top, endPoint: .bottom))
        Canvas { c, sz in
          let w = sz.width
          Beacon.sun(c, CGPoint(x: w * 0.3, y: w * 0.62), w * 0.13)
          c.fill(
            Beacon.wave(w, w, y: w * 0.67, amp: w * 0.012, len: w * 0.33, phase: 0),
            with: .color(Color(nsColor: HarborTheme.hex(0x1C6478))))
          Beacon.lighthouse(c, x: w * 0.63, base: w * 0.8, h: w * 0.64, beam: w * 0.55)
          Beacon.sea(c, w, w, mid: w * 0.8, near: w * 0.9, scale: w)
        }
        .clipShape(shape)
        shape.strokeBorder(.white.opacity(0.14), lineWidth: max(0.5, side * 0.006))
      }
      .frame(width: side, height: side)
      .shadow(color: .black.opacity(0.25), radius: side * 0.03, y: side * 0.015)
      .frame(width: g.size.width, height: g.size.height)
    }
    .aspectRatio(1, contentMode: .fit)
    .frame(minWidth: 16, maxWidth: 1024, minHeight: 16, maxHeight: 1024)
    .accessibilityElement()
    .accessibilityLabel("Weekharbor")
  }
}

// MARK: - SoundingsChart

struct SoundingsChart: View {
  let labels: [String]
  let minutes: [Int]
  let baseline: [Int]

  private enum Kind { case kept, added, lost }
  private var count: Int { min(7, labels.count) }
  private func m(_ i: Int) -> Int { i < minutes.count ? max(0, minutes[i]) : 0 }
  private func b(_ i: Int) -> Int { i < baseline.count ? max(0, baseline[i]) : 0 }
  private var scale: Int {
    let top = (0..<count).map { max(m($0), b($0)) }.max() ?? 0
    return max(120, Int((Double(top) / 30).rounded(.up)) * 30)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Study windows")
          .font(.custom("Georgia", size: 16, relativeTo: .headline)).foregroundStyle(
            HarborTheme.ink)
        HStack(spacing: 14) {
          swatch(.kept, "Available")
          swatch(.added, "Added")
          swatch(.lost, "Removed")
        }
        .accessibilityElement(children: .combine)
      }
      VStack(spacing: 6) {
        ForEach(0..<count, id: \.self) { row($0) }
      }
    }
    .frame(minWidth: 340, maxWidth: 780, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func swatch(_ kind: Kind, _ text: String) -> some View {
    HStack(spacing: 5) {
      Canvas { c, s in paint(c, CGRect(origin: .zero, size: s), kind) }.frame(width: 14, height: 10)
      Text(text).font(.caption).foregroundStyle(.secondary)
    }
  }

  private func row(_ i: Int) -> some View {
    let mi = m(i)
    let bi = b(i)
    let total = scale
    return HStack(spacing: 10) {
      Text(labels[i]).font(.caption.weight(.semibold)).foregroundStyle(HarborTheme.ink)
        .lineLimit(1).frame(width: 40, alignment: .leading)
      Canvas { c, s in draw(c, s, mi, bi, total) }.frame(height: 16)
      Text(HarborTheme.duration(mi)).font(.custom("Menlo", size: 11)).foregroundStyle(
        HarborTheme.ink
      )
      .lineLimit(1).frame(width: 108, alignment: .trailing)
    }
    .frame(height: 22)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(summary(labels[i], mi, bi))
  }

  private func summary(_ label: String, _ mi: Int, _ bi: Int) -> String {
    let d = mi - bi
    let t = HarborTheme.duration(mi)
    let dd = HarborTheme.duration(abs(d))
    return "\(label): \(t) available, "
      + (d == 0 ? "unchanged" : d > 0 ? "\(dd) added" : "\(dd) removed")
  }

  private func draw(_ c: GraphicsContext, _ s: CGSize, _ mi: Int, _ bi: Int, _ total: Int) {
    let unit = s.width / CGFloat(total)
    let lo = min(mi, bi)
    let hi = max(mi, bi)
    c.fill(
      Path(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: 3),
      with: .color(HarborTheme.mist.opacity(0.55)))
    guard hi > 0 else { return }
    var marks = Set(stride(from: 0, through: hi, by: 30))
    marks.insert(lo)
    marks.insert(hi)
    let pts = marks.sorted()
    for (a, z) in zip(pts, pts.dropFirst()) where z > a {
      let kind: Kind = z <= lo ? .kept : (mi > bi ? .added : .lost)
      let r = CGRect(
        x: CGFloat(a) * unit, y: 0, width: max(1, CGFloat(z - a) * unit - 2), height: s.height)
      paint(c, r, kind)
    }
  }

  private func paint(_ c: GraphicsContext, _ r: CGRect, _ kind: Kind) {
    let p = Path(roundedRect: r, cornerRadius: 2)
    switch kind {
    case .kept: c.fill(p, with: .color(HarborTheme.teal))
    case .added: c.fill(p, with: .color(HarborTheme.amber))
    case .lost:
      c.drawLayer { l in
        l.clip(to: p)
        var h = Path()
        var x = r.minX - r.height
        while x < r.maxX {
          h.move(to: CGPoint(x: x, y: r.maxY))
          h.addLine(to: CGPoint(x: x + r.height, y: r.minY))
          x += 4
        }
        l.stroke(h, with: .color(HarborTheme.ink.opacity(0.5)), lineWidth: 1)
      }
      c.stroke(p, with: .color(HarborTheme.ink.opacity(0.45)), lineWidth: 0.75)
    }
  }
}

// MARK: - AlmanacRow

struct AlmanacRow: View {
  let number: Int
  let title: String
  let detail: String
  let duration: String

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 14) {
      Text(String(format: "%02d", number)).fixedSize()
        .font(.custom("Menlo", size: 15, relativeTo: .body).weight(.semibold))
        .foregroundStyle(HarborTheme.teal)
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.custom("Georgia", size: 17, relativeTo: .headline))
          .foregroundStyle(HarborTheme.ink)
          .fixedSize(horizontal: false, vertical: true)
        if !detail.isEmpty {
          Text(detail).font(.subheadline).foregroundStyle(HarborTheme.ink.opacity(0.76))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .layoutPriority(1)
      Text(duration)
        .font(.custom("Menlo", size: 13, relativeTo: .body))
        .foregroundStyle(HarborTheme.ink)
        .lineLimit(1).fixedSize()
    }
    .padding(.vertical, 10)
    .overlay(alignment: .bottom) { Rectangle().fill(HarborTheme.mist).frame(height: 1) }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "\("No.") \(number), \(title). \(detail). \(duration)")
  }
}

extension HarborTheme {
  static func course(_ name: String, in book: Notebook) -> Color {
    courseColor(book.courses.firstIndex(of: name) ?? 0)
  }
  static func courseColor(_ index: Int) -> Color {
    let palette = [
      teal, dyn(0x99520E, 0xFFC37E), dyn(0x5854AF, 0xABA9FF),
      dyn(0xA43269, 0xF598BD), dyn(0x346835, 0x93D397), dyn(0x235F99, 0x83BFFF),
    ]
    return palette[index % palette.count]
  }
  static let onCourse = dyn(0xFFFFFF, 0x102331)
}

struct HarborBackdrop: View {
  @Environment(\.accessibilityReduceTransparency) var solid
  @Environment(\.colorSchemeContrast) var contrast
  var body: some View {
    ZStack {
      H.paper
      if !solid && contrast != .increased {
        GeometryReader { geo in
          let r = max(geo.size.width, geo.size.height)
          RadialGradient(
            colors: [H.teal.opacity(0.17), .clear], center: .topLeading, startRadius: 0,
            endRadius: r * 0.75)
          RadialGradient(
            colors: [H.amber.opacity(0.10), .clear], center: UnitPoint(x: 0.72, y: 0.4),
            startRadius: 0, endRadius: r * 0.44)
          RadialGradient(
            colors: [H.teal.opacity(0.12), .clear], center: .bottomTrailing, startRadius: 0,
            endRadius: r * 0.58)
        }
      }
    }.ignoresSafeArea().allowsHitTesting(false)
  }
}

enum AppTheme: String, CaseIterable {
  case system = "System"
  case light = "Light"
  case dark = "Dark"

  var symbol: String {
    switch self {
    case .system: return "desktopcomputer"
    case .light: return "sun.max.fill"
    case .dark: return "moon.fill"
    }
  }

  var override: NSAppearance? {
    switch self {
    case .system: return nil
    case .light: return NSAppearance(named: .aqua)
    case .dark: return NSAppearance(named: .darkAqua)
    }
  }
}

struct AppearancePicker: View {
  @AppStorage("appearance") var appearance = AppTheme.system
  var body: some View {
    Picker("Appearance", selection: $appearance) {
      ForEach(AppTheme.allCases, id: \.self) { mode in
        Image(systemName: mode.symbol).accessibilityLabel(mode.rawValue)
          .help(mode.rawValue).tag(mode)
      }
    }.labelsHidden().pickerStyle(.segmented).frame(width: 110)
      .help("Appearance · " + appearance.rawValue + " (System, Light, Dark)")
  }
}
