import CoreServices
import CryptoKit
import SwiftUI

struct ReleaseVersion: Comparable, CustomStringConvertible {
  private let parts: [Int]
  init?(_ value: String) {
    let fields = value.split(separator: ".", omittingEmptySubsequences: false)
    let numbers = fields.compactMap { Int($0) }
    guard fields.count == 3, numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
      numbers.map(String.init).joined(separator: ".") == value
    else { return nil }
    parts = numbers
  }
  var description: String { parts.map(String.init).joined(separator: ".") }
  static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

enum UpdateError: LocalizedError {
  case unavailable, limited, invalid, integrity
  var errorDescription: String? {
    switch self {
    case .unavailable: return "Release unavailable. Try again later or visit GitHub Releases."
    case .limited: return "GitHub is limiting requests. Please try again later."
    case .invalid: return "Could not verify the release details. Check GitHub Releases."
    case .integrity: return "The download failed verification. No ZIP was saved. Check again."
    }
  }
}

struct AppUpdate {
  static let repository = "framewright-hub/Weekharbor"
  static let releases = URL(string: "https://github.com/\(repository)/releases")!
  static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
  static let filename = "Weekharbor-macOS-arm64.zip"
  let version: ReleaseVersion
  let size: Int
  let digest: String
  var notes: URL { Self.releases.appendingPathComponent("tag/v\(version)") }
  var downloadURL: URL {
    Self.releases.appendingPathComponent("download/v\(version)/\(Self.filename)")
  }

  private struct Release: Decodable {
    let tag_name: String
    let draft, prerelease: Bool
    let assets: [Asset]
    struct Asset: Decodable {
      let name, state: String
      let size: Int
      let digest: String?
    }
  }

  static func parse(_ data: Data, current: ReleaseVersion) throws -> AppUpdate? {
    guard let r = try? JSONDecoder().decode(Release.self, from: data),
      !r.draft, !r.prerelease, r.tag_name.hasPrefix("v"),
      let version = ReleaseVersion(String(r.tag_name.dropFirst()))
    else { throw UpdateError.invalid }
    guard version > current else { return nil }
    // Derive both URLs locally. Never follow a link supplied in release metadata or notes.
    let matches = r.assets.filter { $0.name == filename }
    guard matches.count == 1, let asset = matches.first, asset.state == "uploaded",
      (1...100_000_000).contains(asset.size), let digest = asset.digest,
      digest.hasPrefix("sha256:"), digest.utf8.count == 71,
      digest.dropFirst(7).allSatisfy({ "0123456789abcdef".contains($0) })
    else { throw UpdateError.invalid }
    return AppUpdate(version: version, size: asset.size, digest: String(digest.dropFirst(7)))
  }

  static func validate(_ response: URLResponse) throws {
    guard let http = response as? HTTPURLResponse, http.url?.scheme == "https"
    else { throw UpdateError.invalid }
    switch http.statusCode {
    case 200: return
    case 403, 429: throw UpdateError.limited
    default: throw UpdateError.unavailable
    }
  }

  static func check(current: ReleaseVersion) async throws -> AppUpdate? {
    let session = URLSession(configuration: .ephemeral)
    defer { session.finishTasksAndInvalidate() }
    var request = URLRequest(url: endpoint, timeoutInterval: 20)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("Weekharbor", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await session.data(for: request)
    try validate(response)
    return try parse(data, current: current)
  }

  func save(_ data: Data, in folder: URL) throws -> URL {
    guard data.count == size,
      SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
    else { throw UpdateError.integrity }
    let file = folder.appendingPathComponent(
      "Weekharbor-\(version)-\(UUID().uuidString.prefix(8)).zip")
    try data.write(to: file, options: .withoutOverwriting)
    do {
      // Preserve macOS download protections even though the archive was verified in memory.
      let properties: [String: Any] = [
        kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
        kLSQuarantineDataURLKey as String: downloadURL,
      ]
      try (file as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
      return file
    } catch {
      try? FileManager.default.removeItem(at: file)
      throw error
    }
  }

  func download() async throws -> URL {
    let session = URLSession(configuration: .ephemeral)
    defer { session.finishTasksAndInvalidate() }
    let (temp, response) = try await session.download(from: downloadURL)
    defer { try? FileManager.default.removeItem(at: temp) }
    try Self.validate(response)
    guard try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else {
      throw UpdateError.integrity
    }
    let downloads = try FileManager.default.url(
      for: .downloadsDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true)
    return try save(Data(contentsOf: temp), in: downloads)
  }
}

@MainActor final class UpdateController: ObservableObject {
  static let shared = UpdateController()
  let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
  let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
  @Published var update: AppUpdate?
  @Published var saved: URL?
  @Published var busy = false
  @Published var status = "Check GitHub for a stable release. Your plan stays on this Mac."

  func check() {
    guard !busy, let current, let version = ReleaseVersion(current) else { return }
    busy = true
    update = nil
    saved = nil
    status = "Checking GitHub…"
    Task {
      defer { busy = false }
      do {
        update = try await AppUpdate.check(current: version)
        status =
          update.map { "Weekharbor \($0.version) is available for Apple silicon." }
          ?? "You’re up to date."
      } catch { status = error.localizedDescription }
    }
  }

  func download() {
    guard !busy, let update else { return }
    busy = true
    status = "Downloading Weekharbor \(update.version)…"
    Task {
      defer { busy = false }
      do {
        let file = try await update.download()
        saved = file
        status =
          "SHA-256 verified. Back up your plan, quit Weekharbor, unzip the download and replace Weekharbor in Applications."
        NSWorkspace.shared.activateFileViewerSelecting([file])
      } catch { status = error.localizedDescription }
    }
  }
}

struct UpdatePanel: View {
  @ObservedObject private var model = UpdateController.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Updates", systemImage: "arrow.triangle.2.circlepath").font(.headline)
        Spacer()
        if let version = model.current, let build = model.build {
          Text("Version \(version) (\(build))").foregroundStyle(H.muted)
        }
      }
      if model.current != nil {
        Text(model.status).fixedSize(horizontal: false, vertical: true)
        HStack {
          if model.busy { ProgressView().controlSize(.small) }
          Button("Check for updates") { model.check() }.disabled(model.busy)
          if let file = model.saved {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
          } else if let update = model.update {
            Button("Download \(update.version.description)") { model.download() }
              .buttonStyle(.borderedProminent).tint(H.brandTeal).disabled(model.busy)
          }
          Link(
            model.update == nil ? "GitHub Releases" : "Release notes",
            destination: model.update?.notes ?? AppUpdate.releases)
        }
        if model.update != nil {
          Text("Manual installation. Check the release notes for signing and macOS requirements.")
            .font(.callout).foregroundStyle(H.muted)
        }
      } else {
        Text("Use the packaged app to check for updates.")
        Link("GitHub Releases", destination: AppUpdate.releases)
      }
    }.panel()
  }
}
