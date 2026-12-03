import Foundation
import GymCore
import Supabase

/// The server answered with a status this app does not know.
struct UnexpectedApplyStatus: LocalizedError {
  var status: String
  var errorDescription: String? { "Unexpected status from gym_apply_action: \(status)" }
}

/// Supabase side of the offline sync: reads every live row, and sends one
/// `LedgerAction` through `gym_apply_action`.
extension GymRepository: LedgerRemote {
  private struct ApplyResponse: Decodable {
    var status: String
    var conflicts: [String]?
    /// Row id to the updatedAt the server gave it.
    var updatedAt: [String: String]?
  }

  private struct Stamp: Decodable {
    var id: String?
    var updatedAt: String?
  }

  /// The JSON array the RPC reads as `p_items`. The row name that only the sync screen uses
  /// stays on the device, and dates go out at millisecond precision.
  static func itemsPayload(_ items: [LedgerItem]) throws -> AnyJSON {
    let items = items.map { item -> LedgerItem in
      var item = item
      // The version each row was last seen at must reach the server as the exact millisecond.
      item.base = item.base.map(LedgerDates.version)
      item.name = nil
      return item
    }
    let data = try GymJSON.encoder.encode(items)
    return try JSONDecoder().decode(AnyJSON.self, from: data)
  }

  /// Every live row of [table], newest page by page (the server returns at most 1000 at a time).
  private func fetchAll(_ table: String, select: String = "*", live: Bool = true, order: String = "id") async throws
    -> Data
  {
    var rows: [Any] = []
    var from = 0
    let page = 1000
    while true {
      var query = client.from(table).select(select)
      if live { query = query.is("deletedAt", value: nil) }
      let data = try await query.order(order).range(from: from, to: from + page - 1).execute().data
      let batch = try JSONSerialization.jsonObject(with: data) as? [Any] ?? []
      rows += batch
      if batch.count < page { break }
      from += page
    }
    return try JSONSerialization.data(withJSONObject: rows)
  }

  private func stamps(_ data: Data) -> [String: Date] {
    let list = (try? GymJSON.decode([Stamp].self, from: data)) ?? []
    var out: [String: Date] = [:]
    for row in list {
      if let id = row.id, let raw = row.updatedAt, let date = GymJSON.parseTimestamp(raw) { out[id] = date }
    }
    return out
  }

  public func pullLedger() async throws -> LedgerSnapshot {
    var snapshot = LedgerSnapshot()

    let exerciseData = try await fetchAll("gym_exercises")
    snapshot.exercises = try GymJSON.decode([Exercise].self, from: exerciseData)

    let routineData = try await fetchAll("gym_routines", select: "*, gym_routine_exercises(*)")
    snapshot.routines = try routinesFromRows(routineData)

    let days: [PlanDayRow] = try await client.from("gym_weekly_plan").select().execute().value
    var map: [Int: String] = [:]
    for day in days { map[day.weekday] = day.routineId }
    snapshot.plan = WeeklyPlan(routineIdByWeekday: map)

    let workoutData = try await fetchAll("gym_workouts", select: "*, gym_workout_exercises(*, gym_workout_sets(*))")
    snapshot.workouts = try workoutsFromRows(workoutData)

    let foodData = try await fetchAll("gym_food_entries")
    snapshot.foods = try GymJSON.decode([FoodEntry].self, from: foodData)

    let sleepData = try await fetchAll("gym_sleep_entries")
    snapshot.sleeps = try GymJSON.decode([SleepEntry].self, from: sleepData)

    let profileData = try await client.from("gym_nutrition_profiles").select().execute().data
    snapshot.profile = try GymJSON.decode([NutritionProfile].self, from: profileData).first

    // The server's updatedAt of every row, which the next change to it is based on.
    var versions = stamps(exerciseData)
    for data in [foodData, sleepData] { versions.merge(stamps(data)) { $1 } }
    for row in snapshot.routines { versions[row.id] = row.updatedAt }
    for row in snapshot.workouts { versions[row.id] = row.updatedAt }
    if snapshot.profile != nil,
      let raw = (try? JSONSerialization.jsonObject(with: profileData) as? [[String: Any]])?.first?["updatedAt"] as? String,
      let date = GymJSON.parseTimestamp(raw)
    {
      versions["profile"] = date
    }
    snapshot.versions = versions
    return snapshot
  }

  public func apply(_ action: LedgerAction) async throws -> ApplyOutcome {
    let response: ApplyResponse = try await client.rpc(
      "gym_apply_action",
      params: [
        "p_action_id": AnyJSON.string(action.id.uuidString.lowercased()),
        "p_items": try Self.itemsPayload(action.items),
      ]
    ).execute().value
    switch response.status {
    case "applied":
      let stamps = (response.updatedAt ?? [:]).compactMapValues { GymJSON.parseTimestamp($0) }
      return .applied(stamps: stamps)
    case "duplicate": return .duplicate
    case "conflict": return .conflict(ids: response.conflicts ?? [])
    default: throw UnexpectedApplyStatus(status: response.status)
    }
  }
}
