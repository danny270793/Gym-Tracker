import Foundation
import Testing

@testable import GymCore

private func sets(_ rests: [Int?]) -> [WorkoutSet] { rests.map { WorkoutSet(reps: 8, load: 50, restSeconds: $0) } }

@Suite struct RestDefaultsTests {
  @Test func theValuesAreTwoAndThreeMinutes() {
    #expect(RestDefaults.between == 120)
    #expect(RestDefaults.afterLast == 180)
  }

  @Test func aNewWorkoutGetsTwoMinutesAndThreeAfterTheLast() {
    let result = RestDefaults.applied(to: sets([nil, nil, nil]))
    #expect(result.map(\.restSeconds) == [120, 120, 180])
  }

  @Test func theSettingChangesTheRestBetweenSets() {
    let result = RestDefaults.applied(to: sets([nil, nil, nil]), between: 180)
    #expect(result.map(\.restSeconds) == [180, 180, 180])
  }

  @Test func aSingleSetGetsTheLastSetRest() {
    #expect(RestDefaults.applied(to: sets([nil])).map(\.restSeconds) == [180])
  }

  @Test func noSetsStaysEmpty() {
    #expect(RestDefaults.applied(to: []).isEmpty)
  }

  @Test func theDefaultsKeepRepsAndLoad() {
    let result = RestDefaults.applied(to: [WorkoutSet(reps: 5, load: 100), WorkoutSet(reps: 3, load: 110)])
    #expect(result.map(\.reps) == [5, 3])
    #expect(result.map(\.load) == [100, 110])
  }

  @Test func addingASetMakesItTheLastAndMovesTheThreeMinutesToIt() {
    let result = RestDefaults.appending(WorkoutSet(reps: 8, load: 50), to: sets([120, 120, 180]))
    #expect(result.map(\.restSeconds) == [120, 120, 120, 180])
  }

  @Test func addingASetKeepsARestTheUserChangedOnTheLastOne() {
    let result = RestDefaults.appending(WorkoutSet(reps: 8, load: 50), to: sets([120, 90]))
    #expect(result.map(\.restSeconds) == [120, 90, 180])
  }

  @Test func addingTheFirstSetGivesItThreeMinutes() {
    #expect(RestDefaults.appending(WorkoutSet(reps: 8, load: 50), to: []).map(\.restSeconds) == [180])
  }

  @Test func aSetAddedAfterOldDataWithoutRestOnlyGetsItsOwn() {
    let result = RestDefaults.appending(WorkoutSet(reps: 8, load: 50), to: sets([nil, nil]))
    #expect(result.map(\.restSeconds) == [nil, nil, 180])
  }

  @Test func removingTheLastSetMovesTheThreeMinutesBack() {
    let result = RestDefaults.removing(at: 3, from: sets([120, 120, 120, 180]))
    #expect(result.map(\.restSeconds) == [120, 120, 180])
  }

  @Test func removingAMiddleSetChangesNothingElse() {
    let result = RestDefaults.removing(at: 1, from: sets([120, 120, 180]))
    #expect(result.map(\.restSeconds) == [120, 180])
  }

  @Test func removingTheLastKeepsARestTheUserChanged() {
    let result = RestDefaults.removing(at: 2, from: sets([120, 90, 180]))
    #expect(result.map(\.restSeconds) == [120, 90])
  }

  @Test func removingOutOfRangeDoesNothing() {
    #expect(RestDefaults.removing(at: 5, from: sets([120, 180])).map(\.restSeconds) == [120, 180])
  }
}
