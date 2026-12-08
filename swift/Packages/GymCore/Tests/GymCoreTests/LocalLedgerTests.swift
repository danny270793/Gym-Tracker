import Foundation
import Testing

@testable import GymCore

private let when = Date(timeIntervalSince1970: 1_800_000_000)

private func exercise(_ id: String, name: String = "Press") -> Exercise {
  Exercise(id: id, name: name, primaryMuscles: [.chest], equipment: .dumbbell, createdAt: when, updatedAt: when)
}

private func upsert(_ e: Exercise, base: Date? = nil, fields: [String]? = nil) -> LedgerAction {
  LedgerAction(
    label: "save exercise",
    items: [
      LedgerItem(
        entity: .exercise, op: .upsert, id: e.id, base: base, row: LedgerItem.exerciseRow(e), fields: fields,
        name: e.name)
    ])
}

private func remove(_ id: String, name: String = "Press") -> LedgerAction {
  LedgerAction(
    label: "delete exercise", items: [LedgerItem(entity: .exercise, op: .delete, id: id, base: when, name: name)])
}

@Suite struct LocalLedgerTests {
  @Test func aChangeShowsAtOnceAndWaitsInTheOutbox() {
    var ledger = LocalLedger(userId: "u")
    let e = exercise("x")
    ledger.enqueue(upsert(e), rows: LedgerRows(exercises: [e]))
    #expect(ledger.exercises["x"] == e)
    #expect(ledger.pendingCount == 1)
    #expect(ledger.hasPendingChange(for: "x"))
  }

  @Test func aRoutineWithItsExercisesIsOneAction() {
    var ledger = LocalLedger(userId: "u")
    let routine = Routine(
      id: "r", title: "Push", exercises: [PlannedExercise(exerciseId: "x"), PlannedExercise(exerciseId: "y", sets: 4)],
      createdAt: when, updatedAt: when)
    let action = LedgerAction(
      label: "save routine",
      items: [LedgerItem(entity: .routine, op: .upsert, id: "r", row: LedgerItem.routineRow(routine))])
    ledger.enqueue(action, rows: LedgerRows(routines: [routine]))
    #expect(ledger.outbox.count == 1)
    #expect(ledger.routines["r"]?.exercises.count == 2)
    guard case .array(let planned)? = ledger.outbox[0].items[0].row?["exercises"] else {
      Issue.record("the planned exercises must travel inside the row")
      return
    }
    #expect(planned.count == 2)
  }

  @Test func aDeleteRemovesTheRowAtOnce() {
    var ledger = LocalLedger(userId: "u")
    let e = exercise("x")
    ledger.merge(LedgerSnapshot(exercises: [e], versions: ["x": when]))
    ledger.enqueue(remove("x"))
    #expect(ledger.exercises["x"] == nil)
    #expect(ledger.pendingCount == 1)
  }

  @Test func deletingARoutineClearsItsWeekdays() {
    var ledger = LocalLedger(userId: "u")
    let r = Routine(id: "r", title: "Push", createdAt: when, updatedAt: when)
    ledger.merge(LedgerSnapshot(routines: [r], plan: WeeklyPlan(routineIdByWeekday: [1: "r", 3: "r"])))
    ledger.enqueue(LedgerAction(label: "delete routine", items: [LedgerItem(entity: .routine, op: .delete, id: "r")]))
    #expect(ledger.plan.trainingDays == 0)
  }

  @Test func theWeeklyPlanIsChangedByItsItems() {
    var ledger = LocalLedger(userId: "u")
    let r = Routine(id: "r", title: "Push", createdAt: when, updatedAt: when)
    ledger.merge(LedgerSnapshot(routines: [r]))
    ledger.enqueue(
      LedgerAction(
        label: "set day",
        items: [LedgerItem(entity: .planDay, op: .upsert, id: "2", row: LedgerItem.planDayRow(routineId: "r"))]))
    #expect(ledger.plan.routineId(for: 2) == "r")
    ledger.enqueue(
      LedgerAction(label: "clear day", items: [LedgerItem(entity: .planDay, op: .delete, id: "2")]))
    #expect(ledger.plan.routineId(for: 2) == nil)
  }

  @Test func appliedActionLeavesTheOutbox() {
    var ledger = LocalLedger(userId: "u")
    let a = upsert(exercise("x"))
    ledger.enqueue(a, rows: LedgerRows(exercises: [exercise("x")]))
    ledger.markApplied(a.id)
    #expect(ledger.outbox.isEmpty)
    #expect(ledger.exercises["x"] != nil)
  }

  @Test func anAppliedDeleteForgetsTheVersion() {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(exercises: [exercise("x")], versions: ["x": when]))
    let a = remove("x")
    ledger.enqueue(a)
    ledger.markApplied(a.id)
    #expect(ledger.version(of: "x") == nil)
  }

  @Test func appliedStampsBecomeTheRowsVersionAndRebaseWaitingChanges() {
    var ledger = LocalLedger(userId: "u")
    let e = exercise("x")
    let create = upsert(e)
    ledger.enqueue(create, rows: LedgerRows(exercises: [e]))
    // Edited before the create was sent: the edit's base is the device clock.
    var edited = e
    edited.name = "Bench"
    let edit = upsert(edited, base: ledger.version(of: "x"), fields: ["name"])
    ledger.enqueue(edit, rows: LedgerRows(exercises: [edited]))

    let stamp = Date(timeIntervalSince1970: 1_800_000_900)
    ledger.markApplied(create.id, stamps: ["x": stamp])
    #expect(ledger.version(of: "x") == stamp)
    #expect(ledger.exercises["x"]?.updatedAt == stamp)
    #expect(ledger.outbox[0].items[0].base == stamp)
  }

  @Test func aCreateWithoutABaseStaysWithoutOne() {
    var ledger = LocalLedger(userId: "u")
    let a = upsert(exercise("x"))
    ledger.enqueue(a, rows: LedgerRows(exercises: [exercise("x")]))
    let other = upsert(exercise("y"))
    ledger.enqueue(other, rows: LedgerRows(exercises: [exercise("y")]))
    ledger.markApplied(a.id, stamps: ["x": when.addingTimeInterval(5)])
    #expect(ledger.outbox[0].items[0].base == nil)
  }

  @Test func conflictStaysInTheOutboxUntilTheUserDecides() {
    var ledger = LocalLedger(userId: "u")
    let a = upsert(exercise("x"), base: when, fields: ["name"])
    ledger.enqueue(a, rows: LedgerRows(exercises: [exercise("x")]))
    ledger.markConflict(a.id, ids: ["x"])
    #expect(ledger.conflictCount == 1)
    #expect(ledger.pendingCount == 0)
    #expect(ledger.readyActions.isEmpty)
  }

  @Test func keepMineSendsTheWholeRowAsARestoreWithoutABase() {
    var ledger = LocalLedger(userId: "u")
    let a = upsert(exercise("x"), base: when, fields: ["name"])
    ledger.enqueue(a, rows: LedgerRows(exercises: [exercise("x")]))
    ledger.markConflict(a.id, ids: ["x"])
    ledger.keepMine(a.id)
    let item = ledger.outbox[0].items[0]
    #expect(item.restore == true)
    #expect(item.base == nil)
    #expect(item.fields == nil)
    #expect(ledger.outbox[0].status == .pending)
    #expect(ledger.outbox[0].conflictIds.isEmpty)
  }

  @Test func useTheOtherVersionDropsMyEditOfARowDeletedElsewhere() {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(exercises: [exercise("x")], versions: ["x": when]))
    let a = upsert(exercise("x", name: "Mine"), base: when, fields: ["name"])
    ledger.enqueue(a, rows: LedgerRows(exercises: [exercise("x", name: "Mine")]))
    ledger.markConflict(a.id, ids: ["x"])
    ledger.useServer(a.id)
    #expect(ledger.outbox.isEmpty)
    #expect(ledger.exercises["x"] == nil)
  }

  @Test func useTheOtherVersionKeepsRowsTheServerStillHas() {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(exercises: [exercise("x"), exercise("y")], versions: ["x": when, "y": when]))
    let action = LedgerAction(
      label: "two edits",
      items: [
        LedgerItem(entity: .exercise, op: .upsert, id: "x", base: when, row: LedgerItem.exerciseRow(exercise("x"))),
        LedgerItem(entity: .exercise, op: .upsert, id: "y", base: when, row: LedgerItem.exerciseRow(exercise("y"))),
      ])
    ledger.enqueue(action)
    ledger.markConflict(action.id, ids: ["x"])
    ledger.useServer(action.id)
    #expect(ledger.exercises["x"] == nil)
    #expect(ledger.exercises["y"] != nil)
  }

  @Test func useTheOtherVersionRemovesARowThisActionCreated() {
    var ledger = LocalLedger(userId: "u")
    let a = upsert(exercise("new"))
    ledger.enqueue(a, rows: LedgerRows(exercises: [exercise("new")]))
    ledger.markConflict(a.id, ids: ["other"])
    ledger.useServer(a.id)
    #expect(ledger.exercises["new"] == nil)
  }

  @Test func pulledRowsDoNotOverwriteUnsentChanges() {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(exercises: [exercise("x"), exercise("y", name: "Row")], versions: ["x": when, "y": when]))
    var mine = exercise("x", name: "Mine")
    mine.updatedAt = when
    ledger.enqueue(upsert(mine, base: when, fields: ["name"]), rows: LedgerRows(exercises: [mine]))
    ledger.merge(
      LedgerSnapshot(
        exercises: [exercise("x", name: "Server"), exercise("y", name: "Row 2"), exercise("z")],
        versions: ["x": when.addingTimeInterval(9), "y": when.addingTimeInterval(9), "z": when]))
    #expect(ledger.exercises["x"]?.name == "Mine")
    #expect(ledger.exercises["y"]?.name == "Row 2")
    #expect(ledger.exercises["z"] != nil)
    // The version of the row I changed is the one I based my change on.
    #expect(ledger.version(of: "x") == when)
    #expect(ledger.version(of: "y") == when.addingTimeInterval(9))
  }

  @Test func aRowDeletedHereStaysDeletedAfterAPullThatStillHasIt() {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(exercises: [exercise("x")]))
    ledger.enqueue(remove("x"))
    ledger.merge(LedgerSnapshot(exercises: [exercise("x")]))
    #expect(ledger.exercises["x"] == nil)
  }

  @Test func aRowDeletedOnTheServerDisappearsAtThePull() {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(exercises: [exercise("x")]))
    ledger.merge(LedgerSnapshot())
    #expect(ledger.exercises.isEmpty)
  }

  @Test func aPullKeepsMyUnsentWeekdayAndDropsDaysOfMissingRoutines() {
    var ledger = LocalLedger(userId: "u")
    let r = Routine(id: "r", title: "Push", createdAt: when, updatedAt: when)
    ledger.merge(LedgerSnapshot(routines: [r], plan: WeeklyPlan(routineIdByWeekday: [1: "r"])))
    ledger.enqueue(LedgerAction(label: "clear", items: [LedgerItem(entity: .planDay, op: .delete, id: "1")]))
    ledger.merge(LedgerSnapshot(routines: [r], plan: WeeklyPlan(routineIdByWeekday: [1: "r", 2: "gone"])))
    #expect(ledger.plan.routineId(for: 1) == nil)
    #expect(ledger.plan.routineId(for: 2) == nil)
  }

  @Test func aPullKeepsMyUnsentProfile() {
    var ledger = LocalLedger(userId: "u")
    let mine = NutritionProfile(age: 40)
    let action = LedgerAction(
      label: "profile",
      items: [LedgerItem(entity: .profile, op: .upsert, id: "profile", row: LedgerItem.profileRow(mine))])
    ledger.enqueue(action, rows: LedgerRows(profile: mine))
    ledger.merge(LedgerSnapshot(profile: NutritionProfile(age: 20)))
    #expect(ledger.profile?.age == 40)
    ledger.markApplied(action.id)
    ledger.merge(LedgerSnapshot(profile: NutritionProfile(age: 20)))
    #expect(ledger.profile?.age == 20)
  }

  @Test func aNewLedgerHasNeverPulled() {
    #expect(LocalLedger(userId: "u").lastPulledAt == nil)
  }

  @Test func aPullRecordsWhenItHappenedAndSurvivesRestart() throws {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(), now: when)
    let data = try GymJSON.encode(ledger)
    let back = try GymJSON.decode(LocalLedger.self, from: data)
    #expect(back.lastPulledAt?.timeIntervalSince1970 == when.timeIntervalSince1970)
  }

  @Test func aFileSavedBeforeNewFieldsExistedStillLoads() throws {
    let json = #"{"userId":"u","outbox":[]}"#
    let ledger = try GymJSON.decode(LocalLedger.self, from: Data(json.utf8))
    #expect(ledger.userId == "u")
    #expect(ledger.exercises.isEmpty)
    #expect(ledger.lastPulledAt == nil)
  }

  @Test func everyKindOfRowAndTheOutboxRoundTripThroughTheFile() throws {
    var ledger = LocalLedger(userId: "u")
    let w = Workout(
      id: "w", date: when, title: "Push",
      exercises: [WorkoutExercise(id: "we", exerciseId: "x", planned: PlannedTarget(sets: 3, reps: 8), sets: [WorkoutSet(reps: 8, load: 50)])],
      createdAt: when, updatedAt: when)
    let food = FoodEntry(id: "f", date: when, meal: .lunch, proteinGrams: 30, calories: 500, details: "rice")
    let sleep = SleepEntry(id: "s", start: when, end: when.addingTimeInterval(8 * 3600), deepPercent: 20)
    let action = LedgerAction(
      label: "all",
      items: [
        LedgerItem(entity: .workout, op: .upsert, id: "w", row: LedgerItem.workoutRow(w), name: "Push"),
        LedgerItem(entity: .food, op: .upsert, id: "f", row: LedgerItem.foodRow(food)),
        LedgerItem(entity: .sleep, op: .upsert, id: "s", row: LedgerItem.sleepRow(sleep)),
      ], createdAt: when)
    ledger.enqueue(action, rows: LedgerRows(workouts: [w], foods: [food], sleeps: [sleep], profile: NutritionProfile()))
    let back = try GymJSON.decode(LocalLedger.self, from: try GymJSON.encode(ledger))
    #expect(back.workouts["w"]?.exercises.first?.sets.first?.load == 50)
    #expect(back.foods["f"] == food)
    #expect(back.sleeps["s"]?.deepPercent == 20)
    #expect(back.profile == NutritionProfile())
    #expect(back.outbox == ledger.outbox)
  }

  @Test func theSyncScreenNamesADeletedRowFromTheNameKeptWithTheChange() {
    var ledger = LocalLedger(userId: "u")
    ledger.merge(LedgerSnapshot(exercises: [exercise("x", name: "Squat")]))
    let a = remove("x", name: "Squat")
    ledger.enqueue(a)
    #expect(ledger.displayName(for: a.items[0]) == "Squat")
  }
}

@Suite struct ShowsSameTests {
  @Test func aDownloadThatBringsNothingNewShowsTheSame() {
    var before = LocalLedger(userId: "u")
    before.merge(LedgerSnapshot(exercises: [exercise("x")]), now: when)
    var after = before
    after.merge(LedgerSnapshot(exercises: [exercise("x")]), now: when.addingTimeInterval(60))
    #expect(before != after || before.lastPulledAt != after.lastPulledAt)
    #expect(before.showsSame(as: after))
  }

  @Test func aNewRowShowsDifferent() {
    var before = LocalLedger(userId: "u")
    before.merge(LedgerSnapshot(exercises: [exercise("x")]), now: when)
    var after = before
    after.merge(LedgerSnapshot(exercises: [exercise("x"), exercise("y", name: "Row")]), now: when.addingTimeInterval(60))
    #expect(!before.showsSame(as: after))
  }
}
