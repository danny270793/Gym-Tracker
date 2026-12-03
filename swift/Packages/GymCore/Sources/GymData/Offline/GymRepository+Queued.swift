import Foundation
import GymCore

/// The queued path: each write becomes one action on the device copy, which is shown at
/// once and sent to the server by `LedgerSync`. Used only while a device copy is attached.
///
/// A write returns as soon as the change is on disk. The send runs in the background, so a slow
/// or missing connection never keeps the user waiting.
extension GymRepository {
  /// Tries to send what is waiting, without delaying the caller.
  private func sendSoon(_ sync: LedgerSync) {
    let queue = ledgerQueue
    Task {
      _ = await sync.sync(pull: false)
      await queue.notify()
    }
  }

  private func enqueue(_ built: LedgerBuilders.Built?, sync: LedgerSync) async throws {
    guard let built else { return }
    try await sync.enqueue(built.action, rows: built.rows)
    sendSoon(sync)
  }

  private func enqueue(_ action: LedgerAction, sync: LedgerSync) async throws {
    try await sync.enqueue(action)
    sendSoon(sync)
  }

  // MARK: Exercises

  func queuedSaveExercise(_ exercise: Exercise, sync: LedgerSync) async throws -> Exercise {
    let ledger = await sync.current
    let previous = ledger.exercises[exercise.id]
    try await enqueue(
      LedgerBuilders.saveExercise(exercise, previous: previous, base: previous == nil ? nil : ledger.version(of: exercise.id)),
      sync: sync)
    return exercise
  }

  func queuedDeleteExercise(_ exercise: Exercise, sync: LedgerSync) async throws {
    let ledger = await sync.current
    try await enqueue(
      LedgerBuilders.deleteExercise(id: exercise.id, name: exercise.name, base: ledger.version(of: exercise.id)),
      sync: sync)
  }

  // MARK: Plan

  func queuedSaveRoutine(_ routine: Routine, sync: LedgerSync) async throws -> Routine {
    let ledger = await sync.current
    let previous = ledger.routines[routine.id]
    try await enqueue(
      LedgerBuilders.saveRoutine(routine, previous: previous, base: previous == nil ? nil : ledger.version(of: routine.id)),
      sync: sync)
    return routine
  }

  func queuedDeleteRoutine(id: String, sync: LedgerSync) async throws -> WeeklyPlan {
    let ledger = await sync.current
    let name = ledger.routines[id]?.title ?? ""
    try await enqueue(LedgerBuilders.deleteRoutine(id: id, name: name, base: ledger.version(of: id)), sync: sync)
    return LedgerReads.plan(await sync.current)
  }

  func queuedSetDay(weekday: Int, routineId: String?, sync: LedgerSync) async throws -> WeeklyPlan {
    let ledger = await sync.current
    let name = (routineId ?? ledger.plan.routineId(for: weekday)).flatMap { ledger.routines[$0]?.title } ?? ""
    try await enqueue(LedgerBuilders.setDay(weekday: weekday, routineId: routineId, name: name), sync: sync)
    return LedgerReads.plan(await sync.current)
  }

  // MARK: Workouts

  func queuedSaveWorkout(_ workout: Workout, sync: LedgerSync) async throws -> Workout {
    let ledger = await sync.current
    let previous = ledger.workouts[workout.id]
    try await enqueue(
      LedgerBuilders.saveWorkout(workout, previous: previous, base: previous == nil ? nil : ledger.version(of: workout.id)),
      sync: sync)
    return workout
  }

  func queuedDeleteWorkout(id: String, sync: LedgerSync) async throws {
    let ledger = await sync.current
    let name = ledger.workouts[id]?.title ?? ""
    try await enqueue(LedgerBuilders.deleteWorkout(id: id, name: name, base: ledger.version(of: id)), sync: sync)
  }

  // MARK: Nutrition

  func queuedSaveProfile(_ profile: NutritionProfile, sync: LedgerSync) async throws {
    let ledger = await sync.current
    try await enqueue(
      LedgerBuilders.saveProfile(profile, previous: ledger.profile, base: ledger.profile == nil ? nil : ledger.version(of: "profile")),
      sync: sync)
  }

  func queuedSaveFood(_ entry: FoodEntry, sync: LedgerSync) async throws {
    let ledger = await sync.current
    let previous = ledger.foods[entry.id]
    try await enqueue(
      LedgerBuilders.saveFood(entry, previous: previous, base: previous == nil ? nil : ledger.version(of: entry.id)),
      sync: sync)
  }

  func queuedDeleteFood(id: String, sync: LedgerSync) async throws {
    let ledger = await sync.current
    let name = ledger.foods[id]?.details ?? ""
    try await enqueue(LedgerBuilders.deleteFood(id: id, name: name, base: ledger.version(of: id)), sync: sync)
  }

  // MARK: Sleep

  func queuedSaveSleep(_ entry: SleepEntry, sync: LedgerSync) async throws {
    let ledger = await sync.current
    let previous = ledger.sleeps[entry.id]
    try await enqueue(
      LedgerBuilders.saveSleep(entry, previous: previous, base: previous == nil ? nil : ledger.version(of: entry.id)),
      sync: sync)
  }

  func queuedDeleteSleep(id: String, sync: LedgerSync) async throws {
    let ledger = await sync.current
    try await enqueue(LedgerBuilders.deleteSleep(id: id, base: ledger.version(of: id)), sync: sync)
  }
}
