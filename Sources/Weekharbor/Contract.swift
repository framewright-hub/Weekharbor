import Foundation

// Instants are UTC minutes since 1970. All intervals are half-open.
struct Span: Codable, Equatable, Sendable {
  var start: Int
  var end: Int
  var length: Int { max(0, end - start) }
}
struct Job: Codable, Equatable, Sendable, Identifiable {
  var id = UUID().uuidString
  var title: String
  var course: String
  var release: Int
  var due: Int
  var minutes: Int?
  var minimum: Int
  var maximum: Int
  var deep = false
  var priority = 1
  var preferredHour: Int?
  var requires: [String] = []
}
struct Window: Codable, Equatable, Sendable, Identifiable {
  var id = UUID().uuidString
  var span: Span
  var focused = true
}
struct Block: Codable, Equatable, Sendable {
  var job: String
  var span: Span
}
struct PlanInput: Codable, Equatable, Sendable {
  var windows: [Window]
  var busy: [Span]
  var jobs: [Job]
  var pinned: [Block] = []
  var dailyLimit = 1440
  var zone = "America/New_York"
}
enum Verdict: String, Sendable { case fits, conflict, unknown, limited }
struct Report: Sendable {
  var status: Verdict
  var sessions: [Block]
  var free: [Window]  // after busy and pinned, before newly scheduled jobs
  var capacity: Int  // free minutes after daily limits + pinned
  var missing: [String: Int]  // job ID -> unscheduled minutes
  var longest: [String: Int]  // longest compatible unoccupied study window per job before solver placements
}
// Provide enum Scheduler with static func solve(_ input: PlanInput, budget: Int = 25000) -> Report
