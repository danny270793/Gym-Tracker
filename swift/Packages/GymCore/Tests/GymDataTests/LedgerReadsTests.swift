import Foundation
import GymCore
import Testing

@testable import GymData

private let when = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct LedgerReadsTests {
  private func ledger() -> LocalLedger {
    var l = LocalLedger(userId: "u")
    let routines = [
      Routine(id: "r1", title: "pull", createdAt: when, updatedAt: when),
      Routine(id: "r2", title: "Push", createdAt: when, updatedAt: when),
    ]
    l.merge(
      LedgerSnapshot(
        exercises: [
          Exercise(id: "b", name: "squat", createdAt: when, updatedAt: when),
          Exercise(id: "a", name: "Bench", createdAt: when, updatedAt: when),
        ],
        routines: routines,
        plan: WeeklyPlan(routineIdByWeekday: [1: "r1", 2: "gone"]),
        workouts: [
          Workout(id: "old", date: when, title: "Old", createdAt: when, updatedAt: when),
          Workout(id: "new", date: when.addingTimeInterval(86400), title: "New", createdAt: when, updatedAt: when),
        ],
        foods: [
          FoodEntry(id: "f1", date: when, meal: .lunch, proteinGrams: 1, calories: 1, details: "a"),
          FoodEntry(id: "f2", date: when.addingTimeInterval(60), meal: .lunch, proteinGrams: 1, calories: 1, details: "b"),
        ],
        sleeps: [
          SleepEntry(id: "s1", start: when, end: when.addingTimeInterval(3600)),
          SleepEntry(id: "s2", start: when, end: when.addingTimeInterval(7200)),
        ]))
    return l
  }

  @Test func exercisesAndRoutinesComeSortedByNameIgnoringCase() {
    #expect(LedgerReads.exercises(ledger()).map(\.name) == ["Bench", "squat"])
    #expect(LedgerReads.routines(ledger()).map(\.title) == ["pull", "Push"])
  }

  @Test func workoutsFoodAndSleepComeNewestFirst() {
    #expect(LedgerReads.workouts(ledger()).map(\.id) == ["new", "old"])
    #expect(LedgerReads.foods(ledger()).map(\.id) == ["f2", "f1"])
    #expect(LedgerReads.sleeps(ledger()).map(\.id) == ["s2", "s1"])
  }

  @Test func theWeeklyPlanLeavesOutRoutinesTheDeviceDoesNotKnow() {
    #expect(LedgerReads.plan(ledger()).routineIdByWeekday == [1: "r1"])
  }
}
