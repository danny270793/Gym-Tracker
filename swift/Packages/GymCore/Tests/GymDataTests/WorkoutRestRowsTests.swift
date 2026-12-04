import Foundation
import Testing

@testable import GymCore
@testable import GymData

/// A workout as PostgREST returns it: the sets come nested under each exercise row.
private func rows(sets: String) -> Data {
  Data(
    """
    [{"id":"w1","date":"2026-12-03T10:00:00Z","routineId":null,"title":"Legs","notes":null,
      "finishedAt":null,"createdAt":"2026-12-03T10:00:00Z","updatedAt":"2026-12-03T10:00:00Z",
      "gym_workout_exercises":[{"id":"e1","exerciseId":"x1","position":1,"notes":null,
        "plannedSets":null,"plannedReps":null,"plannedLoad":null,
        "gym_workout_sets":\(sets)}]}]
    """.utf8)
}

@Suite struct WorkoutRestRowsTests {
  @Test func readsTheRestFromTheDatabaseRows() throws {
    let workouts = try workoutsFromRows(
      rows(sets: #"[{"position":1,"reps":8,"load":198,"completed":true,"restSeconds":120},{"position":2,"reps":8,"load":198,"completed":true,"restSeconds":null}]"#))
    #expect(workouts[0].exercises[0].sets.map(\.restSeconds) == [120, nil])
  }

  @Test func rowsSavedBeforeTheColumnExistedHaveNoRest() throws {
    let workouts = try workoutsFromRows(
      rows(sets: #"[{"position":1,"reps":8,"load":198,"completed":true},{"position":2,"reps":5,"load":198,"completed":true}]"#))
    #expect(workouts[0].exercises[0].sets.map(\.restSeconds) == [nil, nil])
    #expect(workouts[0].exercises[0].sets.map(\.reps) == [8, 5])
  }

  @Test func theRestStaysWithItsSetWhenTheRowsComeOutOfOrder() throws {
    let workouts = try workoutsFromRows(
      rows(sets: #"[{"position":2,"reps":5,"load":1,"restSeconds":60},{"position":1,"reps":8,"load":1,"restSeconds":120}]"#))
    #expect(workouts[0].exercises[0].sets.map(\.reps) == [8, 5])
    #expect(workouts[0].exercises[0].sets.map(\.restSeconds) == [120, 60])
  }
}
