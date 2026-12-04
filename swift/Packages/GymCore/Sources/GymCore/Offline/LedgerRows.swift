import Foundation

/// The `row` JSON of each entity, with the column names `gym_apply_action` reads.
extension LedgerItem {
  public static func exerciseRow(_ e: Exercise) -> [String: JSONValue] {
    [
      "name": .string(e.name),
      "primaryMuscles": .array(e.primaryMuscles.map { .string($0.rawValue) }),
      "secondaryMuscles": .array(e.secondaryMuscles.map { .string($0.rawValue) }),
      "equipment": .string(e.equipment.rawValue),
      "loadType": .string(e.loadType.rawValue),
      "notes": .optional(e.notes),
      "imagePaths": .array(e.imagePaths.map(JSONValue.string)),
      "createdAt": .optional(e.createdAt),
    ]
  }

  /// A routine with its planned exercises, which the server replaces as a whole.
  public static func routineRow(_ r: Routine) -> [String: JSONValue] {
    [
      "title": .string(r.title),
      "notes": .optional(r.notes),
      "createdAt": .optional(r.createdAt),
      "exercises": .array(
        r.exercises.map { p in
          .object([
            "exerciseId": .string(p.exerciseId),
            "sets": .number(Double(p.sets)),
            "reps": .number(Double(p.reps)),
            "load": .optional(p.load),
            "notes": .optional(p.notes),
          ])
        }),
    ]
  }

  public static func planDayRow(routineId: String) -> [String: JSONValue] {
    ["routineId": .string(routineId)]
  }

  /// A workout with its exercises and sets, which the server replaces as a whole.
  public static func workoutRow(_ w: Workout) -> [String: JSONValue] {
    [
      "date": .optional(w.date),
      "routineId": .optional(w.routineId),
      "title": .string(w.title),
      "notes": .optional(w.notes),
      "finishedAt": .optional(w.finishedAt),
      "createdAt": .optional(w.createdAt),
      "exercises": .array(w.exercises.map(workoutExerciseValue)),
    ]
  }

  private static func workoutExerciseValue(_ e: WorkoutExercise) -> JSONValue {
    var planned: JSONValue = .null
    if let p = e.planned {
      planned = .object(["sets": .number(Double(p.sets)), "reps": .number(Double(p.reps)), "load": .optional(p.load)])
    }
    return .object([
      "id": .string(e.id),
      "exerciseId": .string(e.exerciseId),
      "planned": planned,
      "notes": .optional(e.notes),
      "sets": .array(
        e.sets.map { s in
          .object([
            "reps": .number(Double(s.reps)), "load": .number(s.load), "completed": .bool(s.completed),
            "restSeconds": .optional(s.restSeconds),
          ])
        }),
    ])
  }

  public static func foodRow(_ f: FoodEntry) -> [String: JSONValue] {
    [
      "date": .optional(f.date),
      "meal": .string(f.meal.rawValue),
      "proteinGrams": .number(f.proteinGrams),
      "calories": .number(f.calories),
      "details": .string(f.details),
    ]
  }

  public static func sleepRow(_ s: SleepEntry) -> [String: JSONValue] {
    [
      "startAt": .optional(s.start),
      "endAt": .optional(s.end),
      "isNap": .bool(s.isNap),
      "deepPercent": .optional(s.deepPercent),
      "remPercent": .optional(s.remPercent),
      "awakenings": .optional(s.awakenings),
      "awakeMinutes": .optional(s.awakeMinutes),
    ]
  }

  public static func profileRow(_ p: NutritionProfile) -> [String: JSONValue] {
    [
      "sex": .string(p.sex.rawValue),
      "age": .number(Double(p.age)),
      "weightKg": .number(p.weightKg),
      "heightCm": .number(p.heightCm),
      "activity": .string(p.activity.rawValue),
      "goal": .string(p.goal.rawValue),
    ]
  }
}
