import Foundation
import GymCore
import Testing

@testable import GymData

private let when = Date(timeIntervalSince1970: 1_800_000_000)

private func exercise(_ id: String = "x") -> Exercise {
  Exercise(
    id: id, name: "Press", primaryMuscles: [.chest], equipment: .dumbbell, notes: "slow", createdAt: when,
    updatedAt: when)
}

private func routine() -> Routine {
  Routine(
    id: "r", title: "Push", exercises: [PlannedExercise(exerciseId: "x"), PlannedExercise(exerciseId: "y", sets: 4, load: 60)],
    createdAt: when, updatedAt: when)
}

private func workout() -> Workout {
  Workout(
    id: "w", date: when, routineId: "r", title: "Push",
    exercises: [
      WorkoutExercise(
        id: "we", exerciseId: "x", planned: PlannedTarget(sets: 2, reps: 8, load: 50),
        sets: [WorkoutSet(reps: 8, load: 50), WorkoutSet(reps: 7, load: 50)])
    ], createdAt: when, updatedAt: when)
}

@Suite struct LedgerBuildersTests {
  @Test func aNewExerciseSendsTheWholeRowWithoutFields() throws {
    let built = try #require(LedgerBuilders.saveExercise(exercise(), previous: nil, base: nil))
    #expect(built.action.items[0].fields == nil)
    #expect(built.action.items[0].base == nil)
    #expect(built.rows.exercises.map(\.id) == ["x"])
  }

  @Test func onlyTheChangedColumnsAreSent() throws {
    var edited = exercise()
    edited.name = "Bench"
    let built = try #require(LedgerBuilders.saveExercise(edited, previous: exercise(), base: when))
    #expect(built.action.items[0].fields == ["name"])
    #expect(built.action.items[0].base == when)
  }

  @Test func savingWithoutChangesBuildsNothing() {
    #expect(LedgerBuilders.saveExercise(exercise(), previous: exercise(), base: when) == nil)
    #expect(LedgerBuilders.saveRoutine(routine(), previous: routine(), base: when) == nil)
    #expect(LedgerBuilders.saveWorkout(workout(), previous: workout(), base: when) == nil)
  }

  @Test func aRoutineIsOneActionWithOneItemThatCarriesItsExercises() throws {
    let built = try #require(LedgerBuilders.saveRoutine(routine(), previous: nil, base: nil))
    #expect(built.action.items.count == 1)
    guard case .array(let planned)? = built.action.items[0].row?["exercises"], case .object(let second) = planned[1] else {
      Issue.record("planned exercises missing from the row")
      return
    }
    #expect(second["exerciseId"] == .string("y"))
    #expect(second["sets"] == .number(4))
    #expect(second["load"] == .number(60))
  }

  @Test func editingARoutinesExercisesSendsThemAsAField() throws {
    var edited = routine()
    edited.exercises.removeLast()
    let built = try #require(LedgerBuilders.saveRoutine(edited, previous: routine(), base: when))
    #expect(built.action.items[0].fields == ["exercises"])
  }

  @Test func aWorkoutIsOneItemWithItsExercisesAndSets() throws {
    let built = try #require(LedgerBuilders.saveWorkout(workout(), previous: nil, base: nil))
    #expect(built.action.items.count == 1)
    guard case .array(let exercises)? = built.action.items[0].row?["exercises"], case .object(let first) = exercises[0],
      case .array(let sets)? = first["sets"], case .object(let planned)? = first["planned"]
    else {
      Issue.record("exercises and sets missing from the row")
      return
    }
    #expect(first["id"] == .string("we"))
    #expect(sets.count == 2)
    #expect(planned["load"] == .number(50))
  }

  @Test func finishingAWorkoutSendsTheFinishTimeAndTheSets() throws {
    var done = workout()
    done.finishedAt = when.addingTimeInterval(3600)
    done.exercises[0].sets[1].reps = 9
    let built = try #require(LedgerBuilders.saveWorkout(done, previous: workout(), base: when))
    #expect(Set(built.action.items[0].fields ?? []) == ["finishedAt", "exercises"])
  }

  @Test func aSleepChangeSendsEveryColumnSoTheRowStaysValid() throws {
    let night = SleepEntry(id: "s", start: when, end: when.addingTimeInterval(8 * 3600), deepPercent: 20)
    var moved = night
    moved.end = when.addingTimeInterval(9 * 3600)
    let built = try #require(LedgerBuilders.saveSleep(moved, previous: night, base: when))
    #expect(built.action.items[0].fields?.count == 7)
    #expect(LedgerBuilders.saveSleep(night, previous: night, base: when) == nil)
  }

  @Test func foodAndProfileSendOnlyWhatChanged() throws {
    let food = FoodEntry(id: "f", date: when, meal: .lunch, proteinGrams: 30, calories: 500, details: "rice")
    var edited = food
    edited.calories = 650
    #expect(try #require(LedgerBuilders.saveFood(edited, previous: food, base: when)).action.items[0].fields == ["calories"])
    var profile = NutritionProfile()
    profile.age = 31
    let built = try #require(LedgerBuilders.saveProfile(profile, previous: NutritionProfile(), base: when))
    #expect(built.action.items[0].fields == ["age"])
    #expect(built.action.items[0].id == "profile")
  }

  @Test func aDeleteKeepsTheNameForTheSyncScreen() {
    let action = LedgerBuilders.deleteExercise(id: "x", name: "Press", base: when)
    #expect(action.items[0].op == .delete)
    #expect(action.items[0].name == "Press")
    #expect(action.items[0].base == when)
  }

  @Test func theWeeklyPlanItemUsesTheWeekdayAsItsId() {
    let set = LedgerBuilders.setDay(weekday: 3, routineId: "r", name: "Push")
    #expect(set.items[0].entity == .planDay)
    #expect(set.items[0].id == "3")
    #expect(set.items[0].row?["routineId"] == .string("r"))
    let rest = LedgerBuilders.setDay(weekday: 3, routineId: nil, name: "Push")
    #expect(rest.items[0].op == .delete)
  }

  @Test func theWholeSessionFlowAppliesToTheDeviceCopy() throws {
    // Create an exercise, a routine that uses it and a workout from it, all offline.
    var ledger = LocalLedger(userId: "u")
    let created = try #require(LedgerBuilders.saveExercise(exercise(), previous: nil, base: nil))
    ledger.enqueue(created.action, rows: created.rows)
    let r = try #require(LedgerBuilders.saveRoutine(routine(), previous: nil, base: nil))
    ledger.enqueue(r.action, rows: r.rows)
    ledger.enqueue(LedgerBuilders.setDay(weekday: 1, routineId: "r", name: "Push"))
    let w = try #require(LedgerBuilders.saveWorkout(workout(), previous: nil, base: nil))
    ledger.enqueue(w.action, rows: w.rows)
    #expect(ledger.pendingCount == 4)
    #expect(LedgerReads.plan(ledger).routineId(for: 1) == "r")
    #expect(LedgerReads.workouts(ledger).first?.totalSetCount == 2)
    // The order of the queue is the order the server must apply them in.
    #expect(ledger.outbox.map(\.label) == ["save exercise", "save routine", "set day", "save workout"])
  }
}
