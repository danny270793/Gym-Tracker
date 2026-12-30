import Foundation
import GymCore
import GymData
import SwiftUI

/// Signed-in data for every tab. Writes update the in-memory lists and, through the repository,
/// the device copy (sent to Supabase when online) or Supabase directly when no copy is attached yet.
@MainActor @Observable
final class AppModel {
  private(set) var repo: GymRepository?
  private(set) var isSignedIn = false
  private(set) var exercises: [Exercise] = []
  private(set) var routines: [Routine] = []
  private(set) var plan = WeeklyPlan()
  private(set) var workouts: [Workout] = []
  private(set) var fromCache = false
  private(set) var loading = false
  private(set) var loaded = false
  var loadError: String?
  var actionError: String?
  /// Bumped after each sync, so screens that load on their own (health tabs) reload.
  private(set) var dataVersion = 0
  /// Changes saved on this device and not sent yet.
  private(set) var ledgerPending = 0
  /// Changes the server refused because the row was deleted elsewhere; the user decides.
  private(set) var ledgerConflicts: [LedgerAction] = []
  private(set) var isOnline = true
  /// The device copy for the signed-in user (nil without a session or without a server config).
  private var deviceLedger: DeviceLedger?
  private var networkTask: Task<Void, Never>?
  /// Opening the device copy (a disk read, never the network). Reads wait for it so they come
  /// from the copy and not from the server.
  private var deviceStart: Task<Void, Never>?
  /// Only the newest load may replace the lists: an older one that finishes late is stale.
  private var reloadToken = 0
  private var migratingLegacy = false

  /// Changes that would be lost if the user signed out now.
  var unsentCount: Int { ledgerPending + ledgerConflicts.count }

  init() {
    repo = GymConfig.fromBundle().map { GymRepository(config: $0) }
    isSignedIn = repo?.hasSession ?? false
    if let repo {
      Task { await observeAuth(repo) }
    }
    if isSignedIn { attachLedger() }
  }

  // MARK: Device copy

  /// Opens the device copy for the signed-in user and keeps it in step with the network.
  func attachLedger() {
    guard let repo, repo.userId != nil, deviceLedger == nil else { return }
    let device = DeviceLedger(repo: repo)
    deviceLedger = device
    deviceStart = Task { [weak self] in
      // A background send finished: refresh what the banner counts.
      await device.onChange { [weak self] in await self?.refreshLedgerStatus() }
      await device.start()
      await self?.refreshLedgerStatus()
    }
    // Show what is saved at once; the download and the send run on their own afterwards.
    Task { [weak self] in await self?.loadIfNeeded() }
    Task { [weak self] in await self?.syncNow() }
    networkTask?.cancel()
    networkTask = Task {
      for await online in NetworkMonitor().updates {
        isOnline = online
        if online { await syncNow() }
      }
    }
  }

  /// Waits until the device copy is open (a disk read), so a read never goes to the server first.
  func waitForDeviceCopy() async { await deviceStart?.value }

  /// Sends what is waiting, brings the server's changes in and reloads the lists, in the
  /// background: screens already show the saved data and only change if the sync brought news.
  func syncNow() async {
    await waitForDeviceCopy()
    let before = await deviceLedger?.snapshot()
    await deviceLedger?.syncNow()
    let after = await deviceLedger?.snapshot()
    await refreshLedgerStatus()
    guard let after else {
      await reload()
      dataVersion += 1
      return
    }
    // Nothing visible changed (offline, or the server had nothing new): leave the screens alone.
    if loaded, let before, before.lastPulledAt != nil, before.showsSame(as: after) { return }
    await reload()
    dataVersion += 1
  }

  /// Pull to refresh: syncs when a device copy exists, otherwise reloads from the server.
  func refresh() async {
    if deviceLedger != nil { await syncNow() } else { await reload() }
  }

  /// Counts what is pending and what needs a decision, from the device copy.
  func refreshLedgerStatus() async {
    guard let ledger = await deviceLedger?.snapshot() else {
      ledgerPending = 0
      ledgerConflicts = []
      return
    }
    ledgerPending = ledger.pendingCount
    ledgerConflicts = ledger.outbox.filter { $0.status == .conflict }
  }

  /// The device copy, for the sync screen.
  func currentLedger() async -> LocalLedger? { await deviceLedger?.snapshot() }

  /// "Keep mine": send the conflicted change again so it brings the row back.
  func keepMine(_ id: UUID) async {
    await deviceLedger?.keepMine(id)
    await syncNow()
  }

  /// "Use the other version": drop my change and keep what the server has.
  func useServer(_ id: UUID) async {
    await deviceLedger?.useServer(id)
    await syncNow()
  }

  /// Stores call this after a write, so the banner counts the new change.
  func didWrite() async { await refreshLedgerStatus() }

  private func observeAuth(_ repo: GymRepository) async {
    for await (_, session) in repo.client.auth.authStateChanges {
      let signedIn = session != nil
      if signedIn != isSignedIn {
        isSignedIn = signedIn
        if signedIn {
          attachLedger()
        } else {
          // The session ended without the user signing out: keep the files (unsent changes stay).
          networkTask?.cancel()
          networkTask = nil
          await deviceLedger?.detach()
          deviceLedger = nil
          deviceStart = nil
          ledgerPending = 0
          ledgerConflicts = []
          clearLists()
        }
      }
    }
  }

  func exercise(_ id: String) -> Exercise? { exercises.first { $0.id == id } }
  func routine(_ id: String) -> Routine? { routines.first { $0.id == id } }
  func workout(_ id: String) -> Workout? { workouts.first { $0.id == id } }

  func routinesUsing(exerciseId: String) -> [Routine] {
    routines.filter { $0.exercises.contains { $0.exerciseId == exerciseId } }
  }

  func routineForToday(now: Date = .now) -> Routine? {
    guard let id = plan.routineId(for: weekdayMondayBased(now)) else { return nil }
    return routine(id)
  }

  func loadIfNeeded() async {
    guard isSignedIn, !loaded, !loading else { return }
    await reload()
  }

  func reload() async {
    guard let repo, isSignedIn else { return }
    await waitForDeviceCopy()
    reloadToken += 1
    let token = reloadToken
    loading = true
    defer { if token == reloadToken { loading = false } }
    do {
      async let exerciseResult = repo.exercises()
      async let planResult = repo.plan()
      async let workoutResult = repo.workouts()
      let (exerciseServed, planServed, workoutServed) = try await (exerciseResult, planResult, workoutResult)
      guard token == reloadToken else { return }
      // Assign only what changed, so a refresh that found nothing new does not redraw the screens.
      let newExercises = exerciseServed.value.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
      let newRoutines = planServed.value.routines.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
      if exercises != newExercises { exercises = newExercises }
      if routines != newRoutines { routines = newRoutines }
      if plan != planServed.value.plan { plan = planServed.value.plan }
      if workouts != workoutServed.value { workouts = workoutServed.value }
      let newFromCache = exerciseServed.fromCache || planServed.fromCache || workoutServed.fromCache
      if fromCache != newFromCache { fromCache = newFromCache }
      if loadError != nil { loadError = nil }
      loaded = true
      migrateLegacyInBackground()
    } catch {
      GymLog.error("load failed", error)
      guard token == reloadToken else { return }
      if !loaded { loadError = L("loadError") }
    }
  }

  /// Uploads data left by the device-only first version. It runs after the screens have their
  /// data, never in front of them, and reloads once it has uploaded something.
  private func migrateLegacyInBackground() {
    guard let repo, !migratingLegacy else { return }
    migratingLegacy = true
    Task { [weak self] in
      defer { self?.migratingLegacy = false }
      guard await repo.hasLegacyData() else { return }
      do {
        if try await repo.migrateLegacyIfNeeded() { await self?.reload() }
      } catch {
        GymLog.error("legacy upload failed", error)
      }
    }
  }

  func signIn(email: String, password: String) async throws {
    guard let repo else { throw GymError.notConfigured }
    try await repo.signIn(email: email, password: password)
    isSignedIn = true
    loaded = false
    attachLedger()
    await reload()
  }

  /// Signs out and erases this user's device copy, changes not yet sent included. The sign-out
  /// screen warns about them first (`unsentCount`).
  func signOut() async {
    networkTask?.cancel()
    networkTask = nil
    await deviceLedger?.stop()
    deviceLedger = nil
    deviceStart = nil
    ledgerPending = 0
    ledgerConflicts = []
    try? await repo?.signOut()
    isSignedIn = false
    clearLists()
  }

  private func clearLists() {
    exercises = []
    routines = []
    plan = WeeklyPlan()
    workouts = []
    fromCache = false
    loaded = false
    loadError = nil
  }

  @discardableResult
  func saveExercise(_ exercise: Exercise) async -> Bool {
    guard let repo else { return false }
    upsertExercise(exercise)
    do {
      _ = try await repo.saveExercise(exercise)
      await refreshLedgerStatus()
      return true
    } catch {
      GymLog.error("save exercise", error)
      actionError = L("saveFailed")
      return false
    }
  }

  @discardableResult
  func deleteExercise(_ exercise: Exercise) async -> Bool {
    guard let repo else { return false }
    exercises.removeAll { $0.id == exercise.id }
    do {
      try await repo.deleteExercise(exercise)
      await refreshLedgerStatus()
      return true
    } catch {
      GymLog.error("delete exercise", error)
      actionError = L("saveFailed")
      return false
    }
  }

  @discardableResult
  func saveRoutine(_ routine: Routine) async -> Bool {
    guard let repo else { return false }
    if let index = routines.firstIndex(where: { $0.id == routine.id }) {
      routines[index] = routine
    } else {
      routines.append(routine)
    }
    routines.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    do {
      _ = try await repo.saveRoutine(routine)
      await refreshLedgerStatus()
      return true
    } catch {
      GymLog.error("save routine", error)
      actionError = L("saveFailed")
      return false
    }
  }

  @discardableResult
  func deleteRoutine(id: String) async -> Bool {
    guard let repo else { return false }
    routines.removeAll { $0.id == id }
    plan = plan.withoutRoutine(id)
    do {
      plan = try await repo.deleteRoutine(id: id)
      await refreshLedgerStatus()
      return true
    } catch {
      GymLog.error("delete routine", error)
      actionError = L("saveFailed")
      return false
    }
  }

  @discardableResult
  func setDay(weekday: Int, routineId: String?) async -> Bool {
    guard let repo else { return false }
    plan = plan.withDay(weekday, routineId: routineId)
    do {
      plan = try await repo.setDay(weekday: weekday, routineId: routineId)
      await refreshLedgerStatus()
      return true
    } catch {
      GymLog.error("set day", error)
      actionError = L("saveFailed")
      return false
    }
  }

  func startWorkout(date: Date, title: String, routine: Routine?, restBetween: Int) async -> Workout? {
    let built = BuildWorkout(between: restBetween)(date: date, title: title, routine: routine, history: workouts)
    guard await saveWorkout(built) else { return nil }
    return built
  }

  @discardableResult
  func saveWorkout(_ workout: Workout) async -> Bool {
    guard let repo else { return false }
    if let index = workouts.firstIndex(where: { $0.id == workout.id }) {
      workouts[index] = workout
    } else {
      workouts.append(workout)
    }
    workouts.sort { $0.date > $1.date }
    do {
      _ = try await repo.saveWorkout(workout)
      await refreshLedgerStatus()
      return true
    } catch {
      GymLog.error("save workout", error)
      actionError = L("saveFailed")
      return false
    }
  }

  /// After a session, raises each planned load in the routine to the heaviest set logged for it.
  /// Loads are never lowered, and exercises without a planned load are left alone.
  func raisePlanLoads(from workout: Workout) async {
    guard let routineId = workout.routineId, var routine = routine(routineId) else { return }
    var changed = false
    for index in routine.exercises.indices {
      let planned = routine.exercises[index]
      guard let target = planned.load,
        let top = workout.exercises.filter({ $0.exerciseId == planned.exerciseId }).flatMap(\.sets).map(\.load).max(),
        top > target
      else { continue }
      routine.exercises[index].load = top
      changed = true
    }
    if changed {
      routine.updatedAt = .now
      await saveRoutine(routine)
    }
  }

  @discardableResult
  func deleteWorkout(id: String) async -> Bool {
    guard let repo else { return false }
    workouts.removeAll { $0.id == id }
    do {
      try await repo.deleteWorkout(id: id)
      await refreshLedgerStatus()
      return true
    } catch {
      GymLog.error("delete workout", error)
      actionError = L("saveFailed")
      return false
    }
  }

  private func upsertExercise(_ exercise: Exercise) {
    if let index = exercises.firstIndex(where: { $0.id == exercise.id }) {
      exercises[index] = exercise
    } else {
      exercises.append(exercise)
    }
    exercises.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
}
