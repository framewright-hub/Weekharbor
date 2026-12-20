import Foundation
import SQLite3
import XCTest

@testable import Weekharbor

final class RecoveryTests: XCTestCase {
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString)
  private var path: String { directory.appendingPathComponent("plans.sqlite").path }

  override func setUpWithError() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: directory)
  }

  private func sql(_ query: String) throws {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open(path, &db) == SQLITE_OK, sqlite3_exec(db, query, nil, nil, nil) == SQLITE_OK
    else {
      throw Store.Failure(text: String(cString: sqlite3_errmsg(db)))
    }
  }

  private func checkIntegrity() throws {
    var db: OpaquePointer?
    var result: OpaquePointer?
    defer {
      sqlite3_finalize(result)
      sqlite3_close(db)
    }
    XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
    XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA integrity_check", -1, &result, nil), SQLITE_OK)
    XCTAssertEqual(sqlite3_step(result), SQLITE_ROW)
    XCTAssertEqual(String(cString: try XCTUnwrap(sqlite3_column_text(result, 0))), "ok")
    XCTAssertEqual(sqlite3_step(result), SQLITE_DONE)
  }

  // Literal 0.1 profile, independent of the current encoder. No data or preferredHour keys.
  private func seedLegacy() throws {
    try sql(
      """
      CREATE TABLE plans(profile TEXT PRIMARY KEY, payload BLOB NOT NULL);
      PRAGMA user_version=1;
      INSERT INTO plans VALUES('0',CAST('{"plan":{"windows":[],"busy":[],"pinned":[],"dailyLimit":120,"zone":"UTC","jobs":[{"id":"a","course":"Math","title":"Ćwiczenia","release":30,"due":200,"minutes":45,"minimum":30,"maximum":60,"deep":false,"priority":1,"requires":[]}]},"archived":[],"courses":["Math"],"projects":{},"term":"Old","day":0,"notes":{"a":"Keep"},"revision":7}' AS BLOB));
      """)
    try Store(path).save(.demo(), demo: true)
  }

  func testLegacyProfilesMigrateOnceWithoutReplacingEarlierCopies() throws {
    try seedLegacy()
    let original = try XCTUnwrap(Store(path).read(false))
    XCTAssertNil(original.data)
    let stale = directory.appendingPathComponent("Plan-before-0.5.json")
    try Data("older file".utf8).write(to: stale)
    let db = try Store.local(in: directory)
    var expected = original
    expected.data = Extra()
    XCTAssertEqual(try db.read(false), expected)
    XCTAssertFalse(try XCTUnwrap(db.read(true)).confirmed.isEmpty)
    let files = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil)
    let copy = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("Plan-before-0.5-") })
    XCTAssertEqual(try Backup.load(copy), original)
    XCTAssertEqual(try Data(contentsOf: stale), Data("older file".utf8))
    XCTAssertEqual(
      try Backup.load(directory.appendingPathComponent("Sample-before-0.5.json")), .demo())
    XCTAssertEqual(try Store.local(in: directory).read(false), expected)
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: directory.path).count, files.count)
    try checkIntegrity()
  }

  func testFailedSecondWriteRollsBackBothProfilesAndCanRetry() throws {
    try seedLegacy()
    let old = try Store(path).read(false)
    try sql(
      """
      CREATE TRIGGER fail BEFORE INSERT ON plans WHEN NEW.profile='1'
      BEGIN SELECT RAISE(ABORT,'write failure'); END;
      """)
    XCTAssertThrowsError(try Store.local(in: directory))
    XCTAssertEqual(try Store(path).read(false), old)
    XCTAssertEqual(try Store(path).read(true), .demo())
    try checkIntegrity()
    try sql("DROP TRIGGER fail")
    XCTAssertNotNil(try Store.local(in: directory).read(false)?.data)
    XCTAssertEqual(try Backup.load(directory.appendingPathComponent("Plan-before-0.5.json")), old)
    try checkIntegrity()
  }

  func testCrashDuringTransactionKeepsCommittedTimerAndPendingExport() throws {
    var b = Notebook.demo()
    let session = try XCTUnwrap(Snapshot(b).report.sessions.first)
    b.confirmed = [session]
    b.queue = ["pending": session]
    b.extra.active = session
    b.extra.elapsed = 126
    try Store(path).save(b, demo: false)

    // Start a real writer with a tiny page cache to force dirty pages to disk.
    let writer = Process()
    let input = Pipe()
    writer.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    writer.arguments = ["-batch", "-bail", "-init", "/dev/null", path]
    writer.currentDirectoryURL = directory
    writer.standardInput = input
    try writer.run()
    defer {
      if writer.isRunning { writer.terminate() }
      try? input.fileHandleForWriting.close()
    }
    let commands = """
      PRAGMA cache_size=2;
      BEGIN IMMEDIATE;
      UPDATE plans SET payload=zeroblob(1048576);
      .once ready
      SELECT 1;

      """
    try input.fileHandleForWriting.write(contentsOf: Data(commands.utf8))
    let ready = directory.appendingPathComponent("ready")
    let deadline = Date().addingTimeInterval(5)
    while writer.isRunning && Date() < deadline
      && !FileManager.default.fileExists(atPath: ready.path)
    {
      Thread.sleep(forTimeInterval: 0.01)
    }
    guard writer.isRunning, FileManager.default.fileExists(atPath: ready.path) else {
      return XCTFail("SQLite did not reach the uncommitted write")
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: path + "-journal"))
    XCTAssertEqual(kill(writer.processIdentifier, SIGKILL), 0)
    writer.waitUntilExit()
    XCTAssertEqual(writer.terminationReason, .uncaughtSignal)
    XCTAssertEqual(try Store.local(in: directory).read(false), b)
    try checkIntegrity()
  }

  func testFailedExportPreservesPreviousFileAndDatabase() throws {
    var b = Notebook.demo()
    b.data = Extra()
    try Store(path).save(b, demo: false)
    let file = directory.appendingPathComponent("backup.json")
    try Backup(plan: b).writeVerified(to: file)
    XCTAssertThrowsError(try ExportFile.write(Data(), to: file))
    XCTAssertThrowsError(
      try Backup(plan: b).writeVerified(to: file.appendingPathComponent("invalid.json")))
    var invalid = b
    invalid.plan.jobs.append(invalid.plan.jobs[0])
    XCTAssertThrowsError(try Backup(plan: invalid).writeVerified(to: file))
    XCTAssertEqual(try Backup.load(file), b)
    XCTAssertEqual(try Store(path).read(false), b)
    try checkIntegrity()
  }

  func testInvalidBackupsCannotReplacePlan() throws {
    let b = Notebook.blank()
    try Store(path).save(b, demo: false)
    let file = directory.appendingPathComponent("broken.json")
    var bad = b
    bad.extra.active = Block(job: "missing", span: Span(start: 1, end: 2))
    var history = Revision(b, "Old")
    history.afterBusy = [Span(start: .min, end: .max)]
    var invalidHistory = b
    invalidHistory.extra.named = [history]
    var log = b
    log.extra.log = [WorkEntry(id: "a", title: "Task", actual: .min, remaining: 0, units: "")]
    let encoder = JSONEncoder()
    for data in try [
      Data("{".utf8), encoder.encode(Backup(schema: 2, plan: b)),
      encoder.encode(Backup(plan: bad)), encoder.encode(Backup(plan: invalidHistory)),
      encoder.encode(Backup(plan: log)),
    ] {
      try data.write(to: file)
      XCTAssertThrowsError(try Store(path).save(Backup.load(file), demo: false))
      XCTAssertEqual(try Store(path).read(false), b)
    }
    try checkIntegrity()
  }

  func testNewerDatabaseAndCorruptPayloadStayUntouched() throws {
    try seedLegacy()
    try sql("PRAGMA user_version=2")
    XCTAssertThrowsError(try Store.local(in: directory))
    try sql("PRAGMA user_version=1; UPDATE plans SET payload=x'ff' WHERE profile='1'")
    XCTAssertThrowsError(try Store.local(in: directory))
    XCTAssertThrowsError(try Store(path).read(true))
    XCTAssertNil(try Store(path).read(false)?.data)
    try checkIntegrity()
  }
}
