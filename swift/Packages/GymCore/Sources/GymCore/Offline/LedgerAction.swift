import Foundation

/// A JSON value that keeps its type, so `null` clears a column and numbers stay numbers.
public enum JSONValue: Codable, Hashable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let b = try? c.decode(Bool.self) {
      self = .bool(b)
    } else if let n = try? c.decode(Double.self) {
      self = .number(n)
    } else if let s = try? c.decode(String.self) {
      self = .string(s)
    } else if let a = try? c.decode([JSONValue].self) {
      self = .array(a)
    } else {
      self = .object(try c.decode([String: JSONValue].self))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .null: try c.encodeNil()
    case .bool(let b): try c.encode(b)
    case .number(let n): try c.encode(n)
    case .string(let s): try c.encode(s)
    case .array(let a): try c.encode(a)
    case .object(let o): try c.encode(o)
    }
  }

  public static func optional(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
  public static func optional(_ value: Double?) -> JSONValue { value.map(JSONValue.number) ?? .null }
  public static func optional(_ value: Int?) -> JSONValue { value.map { .number(Double($0)) } ?? .null }
  public static func optional(_ value: Date?) -> JSONValue { value.map { .string(LedgerDates.string($0)) } ?? .null }
}

/// One row written by a user action. The server applies all items of an action
/// in a single transaction (`gym_apply_action`), in array order.
public struct LedgerItem: Codable, Hashable, Sendable {
  public enum Entity: String, Codable, Sendable {
    case exercise
    /// A routine with its planned exercises (they travel inside `row`).
    case routine
    /// One weekday of the weekly plan; the item id is the weekday, "1" (Monday) to "7".
    case planDay = "plan_day"
    /// A workout with its exercises and sets (they travel inside `row`).
    case workout
    case food
    case sleep
    /// The nutrition profile: one row per user, the item id is "profile".
    case profile
  }
  public enum Op: String, Codable, Sendable { case upsert, delete }

  public var entity: Entity
  public var op: Op
  public var id: String
  /// The version (`updatedAt`) this device last saw on the server, or nil for a new row.
  /// The server keeps it for old clients and does not compare it with the value.
  public var base: Date?
  /// The full row to write (upsert only). Shape matches `gym_apply_action`.
  public var row: [String: JSONValue]?
  /// The columns the user changed. Only these are written, so an edit of one field does not
  /// undo an edit of another made elsewhere. Nil writes the whole row (creates).
  public var fields: [String]?
  /// "Keep mine" on a row deleted elsewhere: write it and bring it back.
  public var restore: Bool?
  /// What to call the row in the sync screen. Stays on the device: it is not sent.
  public var name: String?

  public init(
    entity: Entity, op: Op, id: String, base: Date? = nil, row: [String: JSONValue]? = nil,
    fields: [String]? = nil, restore: Bool? = nil, name: String? = nil
  ) {
    self.entity = entity
    self.op = op
    self.id = id
    self.base = base
    self.row = row
    self.fields = fields
    self.restore = restore
    self.name = name
  }

  /// Key that tells rows of different entities apart (a weekday "1" is not an exercise id).
  public var key: String { "\(entity.rawValue)/\(id)" }
}

/// What the user did once, as the server receives it. Queued on the device until sent.
public struct LedgerAction: Codable, Identifiable, Hashable, Sendable {
  public enum Status: String, Codable, Sendable {
    /// Waiting to be sent (also the state while offline).
    case pending
    /// The server refused the action; the user has to decide.
    case conflict
  }

  /// Also the idempotency key: sending the same action twice writes once.
  public var id: UUID
  public var label: String
  public var items: [LedgerItem]
  public var status: Status
  /// Ids of the rows that were deleted on the server (set when `status == .conflict`).
  public var conflictIds: [String]
  public var createdAt: Date

  public init(
    id: UUID = UUID(), label: String, items: [LedgerItem], status: Status = .pending, conflictIds: [String] = [],
    createdAt: Date = .now
  ) {
    self.id = id
    self.label = label
    self.items = items
    self.status = status
    self.conflictIds = conflictIds
    self.createdAt = createdAt
  }
}

/// ISO-8601 with fractional seconds, which Postgres `timestamptz` reads exactly.
public enum LedgerDates {
  /// A version (a row's updatedAt) that survives being written back as text with milliseconds.
  ///
  /// A `Date` is a floating point number, so a server time like `.592` can sit a hair below
  /// it (`.59199999`), and writing it back cuts it to `.591`: one millisecond older than the
  /// server's copy. This rounds to the nearest millisecond and sits 0.2 ms above it, so
  /// cutting to milliseconds gives that value.
  public static func version(_ date: Date) -> Date {
    Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000 + 0.0002)
  }

  public static func string(_ date: Date) -> String {
    GymJSON.formatTimestamp(date)
  }
}
