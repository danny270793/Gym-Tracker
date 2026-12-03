import Foundation
import GymCore
import Supabase
import Testing

@testable import GymData

private let when = Date(timeIntervalSince1970: 1_800_000_000.123)

@Suite struct GymRemotePayloadTests {
  private func payload(_ items: [LedgerItem]) throws -> [[String: AnyJSON]] {
    guard case .array(let list) = try GymRepository.itemsPayload(items) else {
      Issue.record("payload is not an array")
      return []
    }
    return list.compactMap { if case .object(let o) = $0 { o } else { nil } }
  }

  @Test func itemsGoOutWithTheColumnsTheRpcReads() throws {
    let e = Exercise(
      id: "x", name: "Press", primaryMuscles: [.chest, .triceps], equipment: .dumbbell, notes: nil,
      imagePaths: ["u/a.jpg"], createdAt: when, updatedAt: when)
    let item = LedgerItem(
      entity: .exercise, op: .upsert, id: "x", base: when, row: LedgerItem.exerciseRow(e), fields: ["name"])
    let first = try #require(try payload([item]).first)
    #expect(first["entity"] == .string("exercise"))
    #expect(first["op"] == .string("upsert"))
    #expect(first["id"] == .string("x"))
    #expect(first["fields"] == .array([.string("name")]))
    // Millisecond precision. Written literally: the plain date formatter cuts .123 to .122.
    #expect(first["base"] == .string("2027-01-15T08:00:00.123Z"))
    guard case .object(let row) = first["row"] else {
      Issue.record("row is not an object")
      return
    }
    #expect(row["name"] == .string("Press"))
    #expect(row["notes"] == .null)
    #expect(row["primaryMuscles"] == .array([.string("chest"), .string("triceps")]))
    #expect(row["imagePaths"] == .array([.string("u/a.jpg")]))
  }

  @Test func theNameForTheSyncScreenStaysOnTheDevice() throws {
    let item = LedgerItem(entity: .exercise, op: .delete, id: "x", name: "Press")
    let first = try #require(try payload([item]).first)
    #expect(first["name"] == nil)
  }

  @Test func aNewRowSendsNoBaseAndNoFields() throws {
    let item = LedgerItem(
      entity: .food, op: .upsert, id: "f",
      row: LedgerItem.foodRow(FoodEntry(id: "f", date: when, meal: .lunch, proteinGrams: 30, calories: 500, details: "rice")))
    let first = try #require(try payload([item]).first)
    #expect(first["base"] == nil || first["base"] == .null)
    #expect(first["fields"] == nil || first["fields"] == .null)
    #expect(first["entity"] == .string("food"))
  }

  @Test func theWeekdayAndProfileItemsUseTheNamesTheServerExpects() throws {
    let day = LedgerItem(entity: .planDay, op: .upsert, id: "3", row: LedgerItem.planDayRow(routineId: "r"))
    let profile = LedgerItem(entity: .profile, op: .upsert, id: "profile", row: LedgerItem.profileRow(NutritionProfile()))
    let items = try payload([day, profile])
    #expect(items[0]["entity"] == .string("plan_day"))
    #expect(items[1]["entity"] == .string("profile"))
  }

  @Test func aRestoreItemSaysSo() throws {
    let item = LedgerItem(entity: .routine, op: .upsert, id: "r", restore: true)
    let first = try #require(try payload([item]).first)
    #expect(first["restore"] == .bool(true))
  }

  @Test func aWorkoutCarriesItsExercisesAndSetsInsideTheRow() throws {
    let w = Workout(
      id: "w", date: when, routineId: "r", title: "Push",
      exercises: [
        WorkoutExercise(id: "we", exerciseId: "x", planned: PlannedTarget(sets: 1, reps: 8, load: 50), sets: [WorkoutSet(reps: 8, load: 50)])
      ], finishedAt: when, createdAt: when, updatedAt: when)
    let first = try #require(try payload([LedgerItem(entity: .workout, op: .upsert, id: "w", row: LedgerItem.workoutRow(w))]).first)
    guard case .object(let row) = first["row"], case .array(let exercises)? = row["exercises"],
      case .object(let exercise) = exercises[0], case .array(let sets)? = exercise["sets"],
      case .object(let set) = sets[0]
    else {
      Issue.record("shape of the workout row is wrong")
      return
    }
    #expect(exercise["id"] == .string("we"))
    #expect(set["completed"] == .bool(true))
    #expect(row["finishedAt"] == .string("2027-01-15T08:00:00.123Z"))
  }
}
