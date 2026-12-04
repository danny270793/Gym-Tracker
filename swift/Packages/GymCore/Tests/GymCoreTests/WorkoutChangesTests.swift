import Foundation
import Testing

@testable import GymCore

private let when = Date(timeIntervalSince1970: 1_800_000_000)

private func workout() -> Workout {
  Workout(
    id: "w", date: when, title: "Legs",
    exercises: [
      WorkoutExercise(id: "e1", exerciseId: "squat", sets: [WorkoutSet(reps: 8, load: 198), WorkoutSet(reps: 8, load: 198)])
    ],
    createdAt: when, updatedAt: when)
}

@Suite struct WorkoutChangesTests {
  @Test func aCopyIsTheSameContent() {
    #expect(workout().hasSameContent(as: workout()))
  }

  @Test func onlyUpdatedAtChangingIsNotAChange() {
    var edited = workout()
    edited.updatedAt = when.addingTimeInterval(60)
    #expect(edited.hasSameContent(as: workout()))
  }

  @Test func changingARepIsAChange() {
    var edited = workout()
    edited.exercises[0].sets[0].reps = 10
    #expect(!edited.hasSameContent(as: workout()))
  }

  @Test func addingASetIsAChange() {
    var edited = workout()
    edited.exercises[0].sets.append(WorkoutSet(reps: 8, load: 198))
    #expect(!edited.hasSameContent(as: workout()))
  }

  @Test func puttingTheValueBackIsNotAChange() {
    var edited = workout()
    edited.exercises[0].sets[0].reps = 10
    edited.updatedAt = when.addingTimeInterval(30)
    edited.exercises[0].sets[0].reps = 8
    edited.updatedAt = when.addingTimeInterval(60)
    #expect(edited.hasSameContent(as: workout()))
  }

  @Test func renamingAndFinishingAreChanges() {
    var renamed = workout()
    renamed.title = "Legs 2"
    #expect(!renamed.hasSameContent(as: workout()))
    var finished = workout()
    finished.finishedAt = when
    #expect(!finished.hasSameContent(as: workout()))
  }
}
