import XCTest

@testable import Weekharbor

final class UpdateTests: XCTestCase {
  let current = ReleaseVersion("1.1.0")!
  let testDigest = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  func release(
    _ tag: String = "v1.2.0", draft: Bool = false, preview: Bool = false,
    name: String = AppUpdate.filename, digest: String? = nil, size: Int = 3,
    state: String = "uploaded", count: Int = 1
  ) throws -> AppUpdate? {
    let asset: [String: Any] = [
      "name": name, "digest": digest ?? testDigest, "size": size,
      "state": state, "browser_download_url": "https://example.com/other.zip",
    ]
    let metadata: [String: Any] = [
      "tag_name": tag, "draft": draft, "prerelease": preview,
      "assets": Array(repeating: asset, count: count),
    ]
    return try AppUpdate.parse(JSONSerialization.data(withJSONObject: metadata), current: current)
  }
  func testOrder() throws {
    XCTAssertNil(try release("v1.1.0"))
    XCTAssertNil(try release("v1.0.99"))
    XCTAssertNotNil(try release("v1.1.1"))
    XCTAssertGreaterThan(ReleaseVersion("1.10.0")!, ReleaseVersion("1.9.9")!)
    XCTAssertGreaterThan(ReleaseVersion("2.0.0")!, ReleaseVersion("1.10.0")!)
  }
  func testOnlyStableVersions() {
    for tag in ["v2.0", "v2.0.0-rc.1", "v2..1", "2.0.0", "v2.0.0/../x", "v-2.0.0", "v02.0.0"] {
      XCTAssertThrowsError(try release(tag))
    }
    XCTAssertThrowsError(try release(draft: true))
    XCTAssertThrowsError(try release(preview: true))
    XCTAssertThrowsError(try AppUpdate.parse(Data(), current: current))
  }
  func testAsset() throws {
    XCTAssertThrowsError(try release(name: "other.zip"))
    XCTAssertThrowsError(try release(count: 0))
    XCTAssertThrowsError(try release(count: 2))
    XCTAssertThrowsError(try release(size: 100_000_001))
    XCTAssertThrowsError(try release(state: "pending"))
    XCTAssertThrowsError(try release(digest: "sha256:abc"))
    XCTAssertThrowsError(try release(digest: String(testDigest.dropLast()) + "z"))
    let asset = try XCTUnwrap(release())
    XCTAssertEqual(
      asset.downloadURL.absoluteString,
      "https://github.com/framewright-hub/Weekharbor/releases/download/v1.2.0/Weekharbor-macOS-arm64.zip"
    )
    XCTAssertEqual(
      asset.notes.absoluteString,
      "https://github.com/framewright-hub/Weekharbor/releases/tag/v1.2.0")
  }
  func testVerificationBeforeSaving() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let asset = try XCTUnwrap(release())
    for bad in ["abd", "ab", "abcd"] {
      XCTAssertThrowsError(try asset.save(Data(bad.utf8), in: dir))
    }
    XCTAssertTrue(try fm.contentsOfDirectory(atPath: dir.path).isEmpty)
    let bytes = Data("abc".utf8)
    let file = try asset.save(bytes, in: dir)
    XCTAssertEqual(try Data(contentsOf: file), bytes)
    XCTAssertNotNil(
      try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
    XCTAssertNotEqual(try asset.save(bytes, in: dir), file)
  }
  func testHTTP() throws {
    for code in [200, 403, 404, 429, 500] {
      let r = HTTPURLResponse(
        url: AppUpdate.endpoint, statusCode: code, httpVersion: nil, headerFields: nil)!
      if code == 200 {
        try AppUpdate.validate(r)
      } else {
        XCTAssertThrowsError(try AppUpdate.validate(r))
      }
    }
  }
}
