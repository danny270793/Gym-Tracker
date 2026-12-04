import Foundation
import Testing

@testable import GymCore

private let when = Date(timeIntervalSince1970: 1_800_000_000)

private func decode(_ json: String) throws -> WorkoutSet {
  try JSONDecoder().decode(WorkoutSet.self, from: Data(json.utf8))
}

@Suite struct RestTimeFormatTests {
  @Test func formatsMinutesAndSeconds() {
    #expect(RestTime.text(120) == "02:00")
    #expect(RestTime.text(75) == "01:15")
    #expect(RestTime.text(0) == "00:00")
    #expect(RestTime.text(3599) == "59:59")
  }

  @Test func notRecordedReadsAsDashes() {
    #expect(RestTime.text(nil) == "--:--")
  }

  @Test func splitsAndJoinsForThePicker() {
    #expect(RestTime.parts(125) == (2, 5))
    #expect(RestTime.parts(nil) == (0, 0))
    #expect(RestTime.seconds(minutes: 2, seconds: 5) == 125)
  }

  @Test func staysWithinTheAllowedRange() {
    #expect(RestTime.seconds(minutes: 99, seconds: 0) == RestTime.maxSeconds)
    #expect(RestTime.seconds(minutes: 0, seconds: -5) == 0)
    #expect(RestTime.parts(10_000).minutes == 20)
  }
}

@Suite struct WorkoutSetRestTests {
  @Test func aSetSavedBeforeRestExistedHasNone() throws {
    let old = try decode(#"{"reps":8,"load":198,"completed":true}"#)
    #expect(old.restSeconds == nil)
    #expect(old.reps == 8)
  }

  @Test func readsTheRestFromTheDatabaseRow() throws {
    #expect(try decode(#"{"reps":8,"load":50,"completed":true,"restSeconds":120}"#).restSeconds == 120)
    // PostgREST can hand numbers back as text or as decimals; both read.
    #expect(try decode(#"{"reps":8,"load":50,"restSeconds":"90"}"#).restSeconds == 90)
    #expect(try decode(#"{"reps":8,"load":50,"restSeconds":60.0}"#).restSeconds == 60)
  }

  @Test func nullOrJunkMeansNotRecorded() throws {
    #expect(try decode(#"{"reps":8,"load":50,"restSeconds":null}"#).restSeconds == nil)
    #expect(try decode(#"{"reps":8,"load":50,"restSeconds":"soon"}"#).restSeconds == nil)
  }

  @Test func theRestTravelsInTheJsonOnlyWhenThereIsOne() throws {
    let with = try JSONSerialization.jsonObject(
      with: JSONEncoder().encode(WorkoutSet(reps: 8, load: 50, restSeconds: 120))) as? [String: Any]
    #expect(with?["restSeconds"] as? Int == 120)
    let without = try JSONSerialization.jsonObject(
      with: JSONEncoder().encode(WorkoutSet(reps: 8, load: 50))) as? [String: Any]
    #expect(without?["restSeconds"] == nil)
  }

  @Test func aSavedDraftRoundTripsWithItsRest() throws {
    let workout = Workout(
      id: "w", date: when, title: "Legs",
      exercises: [WorkoutExercise(id: "e", exerciseId: "x", sets: [WorkoutSet(reps: 8, load: 50, restSeconds: 90), WorkoutSet(reps: 8, load: 50)])],
      createdAt: when, updatedAt: when)
    let back = try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(workout))
    #expect(back.exercises[0].sets.map(\.restSeconds) == [90, nil])
  }

  @Test func theLedgerRowCarriesTheRestOrNull() {
    let workout = Workout(
      id: "w", date: when, title: "Legs",
      exercises: [WorkoutExercise(id: "e", exerciseId: "x", sets: [WorkoutSet(reps: 8, load: 50, restSeconds: 120), WorkoutSet(reps: 8, load: 50)])],
      createdAt: when, updatedAt: when)
    guard case .array(let exercises)? = LedgerItem.workoutRow(workout)["exercises"],
      case .object(let first)? = exercises.first, case .array(let sets)? = first["sets"],
      case .object(let a) = sets[0], case .object(let b) = sets[1]
    else {
      Issue.record("the workout row has no sets")
      return
    }
    #expect(a["restSeconds"] == .number(120))
    #expect(b["restSeconds"] == JSONValue.null)
  }

  @Test func newSetsFromTheLastSessionGetTheDefaultsNotItsRest() {
    let last = Workout(
      id: "old", date: when, title: "Legs",
      exercises: [WorkoutExercise(id: "e", exerciseId: "x", sets: [WorkoutSet(reps: 8, load: 50, restSeconds: 45), WorkoutSet(reps: 6, load: 55, restSeconds: 45)])],
      createdAt: when, updatedAt: when)
    let entry = BuildWorkout().adHocEntry("x", [last])
    #expect(entry.sets.map(\.reps) == [8, 6])
    #expect(entry.sets.map(\.restSeconds) == [120, 180])
  }
}
