import Foundation
import GymCore

/// Builds the actions the repository queues. Pure functions: no network, no disk.
///
/// A save of an existing row sends only the columns that changed (`fields`), so an edit of
/// one field does not undo an edit of another made elsewhere. A new row sends the whole row.
/// When nothing changed, a save builds no action at all.
public enum LedgerBuilders {
  /// An action and the rows to show on the device while it waits.
  public struct Built: Sendable {
    public var action: LedgerAction
    public var rows: LedgerRows
  }

  private static func upsert(
    _ entity: LedgerItem.Entity, id: String, name: String, base: Date?, row: [String: JSONValue], fields: [String]?
  ) -> LedgerItem {
    LedgerItem(
      entity: entity, op: .upsert, id: id, base: base, row: row, fields: fields, name: name)
  }

  private static func delete(_ entity: LedgerItem.Entity, id: String, name: String, base: Date?) -> LedgerAction {
    LedgerAction(
      label: "delete \(entity.rawValue)",
      items: [LedgerItem(entity: entity, op: .delete, id: id, base: base, name: name)])
  }

  // MARK: Exercises

  public static func saveExercise(_ new: Exercise, previous: Exercise?, base: Date?) -> Built? {
    let fields = previous.map { changedFields(from: $0, to: new) }
    if let fields, fields.isEmpty { return nil }
    let item = upsert(
      .exercise, id: new.id, name: new.name, base: base, row: LedgerItem.exerciseRow(new), fields: fields)
    return Built(action: LedgerAction(label: "save exercise", items: [item]), rows: LedgerRows(exercises: [new]))
  }

  public static func changedFields(from old: Exercise, to new: Exercise) -> [String] {
    var out: [String] = []
    if old.name != new.name { out.append("name") }
    if old.primaryMuscles != new.primaryMuscles { out.append("primaryMuscles") }
    if old.secondaryMuscles != new.secondaryMuscles { out.append("secondaryMuscles") }
    if old.equipment != new.equipment { out.append("equipment") }
    if old.loadType != new.loadType { out.append("loadType") }
    if old.notes != new.notes { out.append("notes") }
    if old.imagePaths != new.imagePaths { out.append("imagePaths") }
    return out
  }

  public static func deleteExercise(id: String, name: String, base: Date?) -> LedgerAction {
    delete(.exercise, id: id, name: name, base: base)
  }

  // MARK: Routines and the weekly plan

  /// A routine with all its planned exercises: ONE item, so the server replaces them together.
  public static func saveRoutine(_ new: Routine, previous: Routine?, base: Date?) -> Built? {
    let fields = previous.map { changedFields(from: $0, to: new) }
    if let fields, fields.isEmpty { return nil }
    let item = upsert(
      .routine, id: new.id, name: new.title, base: base, row: LedgerItem.routineRow(new), fields: fields)
    return Built(action: LedgerAction(label: "save routine", items: [item]), rows: LedgerRows(routines: [new]))
  }

  public static func changedFields(from old: Routine, to new: Routine) -> [String] {
    var out: [String] = []
    if old.title != new.title { out.append("title") }
    if old.notes != new.notes { out.append("notes") }
    if old.exercises != new.exercises { out.append("exercises") }
    return out
  }

  /// The server also clears the routine's weekdays; the device copy does the same when it applies the action.
  public static func deleteRoutine(id: String, name: String, base: Date?) -> LedgerAction {
    delete(.routine, id: id, name: name, base: base)
  }

  /// Assigns [routineId] to [weekday] (1 = Monday ... 7 = Sunday), or makes it a rest day when nil.
  public static func setDay(weekday: Int, routineId: String?, name: String) -> LedgerAction {
    guard let routineId else {
      return LedgerAction(
        label: "set day", items: [LedgerItem(entity: .planDay, op: .delete, id: String(weekday), name: name)])
    }
    return LedgerAction(
      label: "set day",
      items: [
        LedgerItem(
          entity: .planDay, op: .upsert, id: String(weekday), row: LedgerItem.planDayRow(routineId: routineId),
          name: name)
      ])
  }

  // MARK: Workouts

  /// A workout with all its exercises and sets: ONE item, so the server replaces them together.
  public static func saveWorkout(_ new: Workout, previous: Workout?, base: Date?) -> Built? {
    let fields = previous.map { changedFields(from: $0, to: new) }
    if let fields, fields.isEmpty { return nil }
    let item = upsert(
      .workout, id: new.id, name: new.title, base: base, row: LedgerItem.workoutRow(new), fields: fields)
    return Built(action: LedgerAction(label: "save workout", items: [item]), rows: LedgerRows(workouts: [new]))
  }

  public static func changedFields(from old: Workout, to new: Workout) -> [String] {
    var out: [String] = []
    if old.date != new.date { out.append("date") }
    if old.routineId != new.routineId { out.append("routineId") }
    if old.title != new.title { out.append("title") }
    if old.notes != new.notes { out.append("notes") }
    if old.finishedAt != new.finishedAt { out.append("finishedAt") }
    if old.exercises != new.exercises { out.append("exercises") }
    return out
  }

  public static func deleteWorkout(id: String, name: String, base: Date?) -> LedgerAction {
    delete(.workout, id: id, name: name, base: base)
  }

  // MARK: Nutrition

  public static func saveFood(_ new: FoodEntry, previous: FoodEntry?, base: Date?) -> Built? {
    let fields = previous.map { changedFields(from: $0, to: new) }
    if let fields, fields.isEmpty { return nil }
    let item = upsert(.food, id: new.id, name: new.details, base: base, row: LedgerItem.foodRow(new), fields: fields)
    return Built(action: LedgerAction(label: "save food", items: [item]), rows: LedgerRows(foods: [new]))
  }

  public static func changedFields(from old: FoodEntry, to new: FoodEntry) -> [String] {
    var out: [String] = []
    if old.date != new.date { out.append("date") }
    if old.meal != new.meal { out.append("meal") }
    if old.proteinGrams != new.proteinGrams { out.append("proteinGrams") }
    if old.calories != new.calories { out.append("calories") }
    if old.details != new.details { out.append("details") }
    return out
  }

  public static func deleteFood(id: String, name: String, base: Date?) -> LedgerAction {
    delete(.food, id: id, name: name, base: base)
  }

  public static func saveProfile(_ new: NutritionProfile, previous: NutritionProfile?, base: Date?) -> Built? {
    let fields = previous.map { changedFields(from: $0, to: new) }
    if let fields, fields.isEmpty { return nil }
    let item = upsert(
      .profile, id: "profile", name: "", base: base, row: LedgerItem.profileRow(new), fields: fields)
    return Built(action: LedgerAction(label: "save profile", items: [item]), rows: LedgerRows(profile: new))
  }

  public static func changedFields(from old: NutritionProfile, to new: NutritionProfile) -> [String] {
    var out: [String] = []
    if old.sex != new.sex { out.append("sex") }
    if old.age != new.age { out.append("age") }
    if old.weightKg != new.weightKg { out.append("weightKg") }
    if old.heightCm != new.heightCm { out.append("heightCm") }
    if old.activity != new.activity { out.append("activity") }
    if old.goal != new.goal { out.append("goal") }
    return out
  }

  // MARK: Sleep

  public static func saveSleep(_ new: SleepEntry, previous: SleepEntry?, base: Date?) -> Built? {
    let fields = previous.map { changedFields(from: $0, to: new) }
    if let fields, fields.isEmpty { return nil }
    let item = upsert(.sleep, id: new.id, name: "", base: base, row: LedgerItem.sleepRow(new), fields: fields)
    return Built(action: LedgerAction(label: "save sleep", items: [item]), rows: LedgerRows(sleeps: [new]))
  }

  /// The columns of a sleep entry depend on each other (the end must be after the start, a nap has
  /// no stages), so when any of them changes all of them are sent and the row stays valid.
  public static func changedFields(from old: SleepEntry, to new: SleepEntry) -> [String] {
    guard old != new else { return [] }
    return ["startAt", "endAt", "isNap", "deepPercent", "remPercent", "awakenings", "awakeMinutes"]
  }

  public static func deleteSleep(id: String, base: Date?) -> LedgerAction {
    delete(.sleep, id: id, name: "", base: base)
  }
}
