import Foundation
import GymCore

/// Reads from the device copy in the same order the server queries use, so a screen shows
/// the same rows online and offline. Pure functions.
///
/// What the server joins or computes is already inside the rows of the copy: a routine holds its
/// planned exercises and a workout its exercises and sets, in the order the user made them (the
/// server numbers them by position). Nothing here needs a name lookup.
public enum LedgerReads {
  /// Same as `order("name")`.
  public static func exercises(_ ledger: LocalLedger) -> [Exercise] {
    ledger.exercises.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  public static func routines(_ ledger: LocalLedger) -> [Routine] {
    ledger.routines.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
  }

  /// Weekdays that point at a routine the device knows.
  public static func plan(_ ledger: LocalLedger) -> WeeklyPlan {
    WeeklyPlan(routineIdByWeekday: ledger.plan.routineIdByWeekday.filter { ledger.routines[$0.value] != nil })
  }

  /// Same as `order("date", ascending: false)`.
  public static func workouts(_ ledger: LocalLedger) -> [Workout] {
    ledger.workouts.values.sorted { $0.date > $1.date }
  }

  /// Same as `order("date", ascending: false)`.
  public static func foods(_ ledger: LocalLedger) -> [FoodEntry] {
    ledger.foods.values.sorted { $0.date > $1.date }
  }

  /// Same as `order("endAt", ascending: false)`.
  public static func sleeps(_ ledger: LocalLedger) -> [SleepEntry] {
    ledger.sleeps.values.sorted { $0.end > $1.end }
  }
}
