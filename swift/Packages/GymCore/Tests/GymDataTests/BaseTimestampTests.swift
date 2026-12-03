import Foundation
import GymCore
import Supabase
import Testing

@testable import GymData

/// The version a row was last seen at goes from the server's text, to a `Date` (a floating
/// point number), and back to text in the RPC payload. It must come back as the same
/// millisecond the server has, or an edit would look like a change made elsewhere.
@Suite struct BaseTimestampTests {
  /// What the server has: its updatedAt cut to milliseconds, as UTC text.
  private func serverFloor(_ raw: String) -> String { String(raw.prefix(23)) + "Z" }

  private func sentBase(_ date: Date) throws -> String {
    let item = LedgerItem(entity: .exercise, op: .delete, id: "x", base: date)
    guard case .array(let items) = try GymRepository.itemsPayload([item]),
      case .object(let first) = items.first, case .string(let base) = first["base"]
    else { throw CocoaError(.coderInvalidValue) }
    return base
  }

  @Test func theBaseKeepsTheMillisecondTheServerHas() throws {
    var wrong: [String] = []
    for ms in 0..<1000 {
      let raw = "2026-12-03T19:16:37.\(String(format: "%03d", ms))827+00:00"
      let date = try #require(GymJSON.parseTimestamp(raw))
      let sent = try sentBase(date)
      if sent != serverFloor(raw) { wrong.append("\(raw) -> \(sent)") }
    }
    #expect(wrong.isEmpty, "\(wrong.count) of 1000 changed millisecond, first: \(wrong.first ?? "")")
  }

  @Test func theStampTheServerReturnsKeepsItsMillisecondToo() throws {
    var wrong = 0
    for ms in 0..<1000 {
      // The server answers with microseconds, UTC.
      let raw = "2026-12-03T19:16:37.\(String(format: "%03d", ms))\(String(format: "%03d", (ms * 7) % 1000))Z"
      let date = try #require(GymJSON.parseTimestamp(raw))
      if try sentBase(date) != String(raw.prefix(23)) + "Z" { wrong += 1 }
    }
    #expect(wrong == 0)
  }

  @Test func theVersionHelperLandsInsideTheMillisecond() {
    for ms in 0..<1000 {
      let exact = 1_800_000_000 + Double(ms) / 1000
      // A value a hair below, as a Date round trip can produce.
      let below = Date(timeIntervalSince1970: exact - 0.00000001)
      let v = LedgerDates.version(below).timeIntervalSince1970
      #expect(v >= exact && v < exact + 0.001)
    }
  }
}
